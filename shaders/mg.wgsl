// Unsmoothed-aggregation algebraic multigrid (Shao et al. 2022) used as a CG preconditioner.
// Galerkin coarsening keeps a 7-point stencil on every level, so cut cells and free surfaces are
// handled exactly like on the finest grid. LEVEL0 reads the compact 8-bit face fractions.
struct Dummy { a: i32 };
fn lidx(c: vec3i, n: vec3i) -> u32 { return u32(c.x + n.x * (c.y + n.y * c.z)); }
fn tbase(t: u32, n: vec3i) -> vec3i {
  let q = (n + vec3i(7, 7, 3)) / vec3i(8, 8, 4); let i = i32(t);
  return vec3i(i % q.x, (i / q.x) % q.y, i / (q.x * q.y)) * vec3i(8, 8, 4);
}

//#kernel pre
//#if LEVEL0
//#use L:u tiles:r flags:r idiag:r b:r:f32 x:rw:f32
fn ID(i: u32) -> f32 { return idiag[i]; }
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
//#else
//#use L:u tiles:r co:r:vec4f b:r:f32 x:rw:f32
fn ID(i: u32) -> f32 { return co[i].x; }
fn A3(i: u32) -> vec3f { return co[i].yzw; }
//#endif
// First red-black sweep from a zero guess, both colours in one dispatch.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[u32(L.n.w) + wid.x], n) + vec3i(lid); if (any(c >= n)) { return; }
  let i = lidx(c, n); let d = ID(i); if (d == 0.0) { x[i] = 0.0; return; }
  var s = b[i];
  if (((c.x + c.y + c.z) & 1) == 1) {
    let a = A3(i); let sy = u32(n.x); let sz = u32(n.x * n.y);
    if (c.x > 0) { let j = i - 1u; s += a.x * b[j] * ID(j); }
    if (c.y > 0) { let j = i - sy; s += a.y * b[j] * ID(j); }
    if (c.z > 0) { let j = i - sz; s += a.z * b[j] * ID(j); }
    if (c.x + 1 < n.x) { let j = i + 1u; s += A3(j).x * b[j] * ID(j); }
    if (c.y + 1 < n.y) { let j = i + sy; s += A3(j).y * b[j] * ID(j); }
    if (c.z + 1 < n.z) { let j = i + sz; s += A3(j).z * b[j] * ID(j); }
  }
  x[i] = s * d;
}

//#kernel restrict
//#if LEVEL0
//#use L:u tiles:r flags:r idiag:r b:r:f32 x:r:f32 bc:rw:f32
fn ID(i: u32) -> f32 { return idiag[i]; }
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
//#else
//#use L:u tiles:r co:r:vec4f b:r:f32 x:r:f32 bc:rw:f32
fn ID(i: u32) -> f32 { return co[i].x; }
fn A3(i: u32) -> vec3f { return co[i].yzw; }
//#endif
// Residual restriction. After the black sweep black residuals vanish, so only red cells count.
fn res(c: vec3i, n: vec3i) -> f32 {
  if (any(c >= n)) { return 0.0; }
  let i = lidx(c, n); let d = ID(i); if (d == 0.0) { return 0.0; }
  var s = b[i] - x[i] / d; let a = A3(i); let sy = u32(n.x); let sz = u32(n.x * n.y);
  if (c.x > 0) { s += a.x * x[i - 1u]; } if (c.y > 0) { s += a.y * x[i - sy]; } if (c.z > 0) { s += a.z * x[i - sz]; }
  if (c.x + 1 < n.x) { s += A3(i + 1u).x * x[i + 1u]; }
  if (c.y + 1 < n.y) { s += A3(i + sy).y * x[i + sy]; }
  if (c.z + 1 < n.z) { s += A3(i + sz).z * x[i + sz]; }
  return s;
}
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let m = L.c.xyz; let c = tbase(tiles[u32(L.c.w) + wid.x], m) + vec3i(lid); if (any(c >= m)) { return; }
  let f = c * 2; let n = L.n.xyz;
  bc[lidx(c, m)] = res(f, n) + res(f + vec3i(1, 1, 0), n) + res(f + vec3i(1, 0, 1), n) + res(f + vec3i(0, 1, 1), n);
}

//#kernel postB
//#if LEVEL0
//#use L:u tiles:r flags:r idiag:r b:r:f32 x:rw:f32 xc:r:f32
fn ID(i: u32) -> f32 { return idiag[i]; }
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
//#else
//#use L:u tiles:r co:r:vec4f b:r:f32 x:rw:f32 xc:r:f32
fn ID(i: u32) -> f32 { return co[i].x; }
fn A3(i: u32) -> vec3f { return co[i].yzw; }
//#endif
// Black sweep reading red neighbours with the coarse correction prolongated on the fly.
fn X(c: vec3i, j: u32) -> f32 { if (ID(j) == 0.0) { return 0.0; } return x[j] + xc[lidx(c >> vec3u(1u), L.c.xyz)]; }
@compute @workgroup_size(4, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; var c = tbase(tiles[u32(L.n.w) + wid.x], n) + vec3i(lid) * vec3i(2, 1, 1); c.x += (c.y + c.z + 1) & 1;
  if (any(c >= n)) { return; }
  let i = lidx(c, n); let d = ID(i); if (d == 0.0) { return; }
  var s = b[i]; let a = A3(i); let sy = u32(n.x); let sz = u32(n.x * n.y); let e = vec2i(1, 0);
  if (c.x > 0) { s += a.x * X(c - e.xyy, i - 1u); } if (c.y > 0) { s += a.y * X(c - e.yxy, i - sy); } if (c.z > 0) { s += a.z * X(c - e.yyx, i - sz); }
  if (c.x + 1 < n.x) { s += A3(i + 1u).x * X(c + e.xyy, i + 1u); }
  if (c.y + 1 < n.y) { s += A3(i + sy).y * X(c + e.yxy, i + sy); }
  if (c.z + 1 < n.z) { s += A3(i + sz).z * X(c + e.yyx, i + sz); }
  x[i] = s * d;
}

//#kernel postR
//#if LEVEL0
//#use L:u tiles:r flags:r idiag:r b:r:f32 x:rw:f32
fn ID(i: u32) -> f32 { return idiag[i]; }
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
//#else
//#use L:u tiles:r co:r:vec4f b:r:f32 x:rw:f32
fn ID(i: u32) -> f32 { return co[i].x; }
fn A3(i: u32) -> vec3f { return co[i].yzw; }
//#endif
@compute @workgroup_size(4, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; var c = tbase(tiles[u32(L.n.w) + wid.x], n) + vec3i(lid) * vec3i(2, 1, 1); c.x += (c.y + c.z) & 1;
  if (any(c >= n)) { return; }
  let i = lidx(c, n); let d = ID(i); if (d == 0.0) { return; }
  var s = b[i]; let a = A3(i); let sy = u32(n.x); let sz = u32(n.x * n.y);
  if (c.x > 0) { s += a.x * x[i - 1u]; } if (c.y > 0) { s += a.y * x[i - sy]; } if (c.z > 0) { s += a.z * x[i - sz]; }
  if (c.x + 1 < n.x) { s += A3(i + 1u).x * x[i + 1u]; }
  if (c.y + 1 < n.y) { s += A3(i + sy).y * x[i + sy]; }
  if (c.z + 1 < n.z) { s += A3(i + sz).z * x[i + sz]; }
  x[i] = s * d;
}

//#kernel coarsen
//#if LEVEL0
//#use L:u flags:r idiag:r cc:rw:vec4f xc:rw:f32 bc:rw:f32 tiles:rw tileArgs:a
fn ID(i: u32) -> f32 { return idiag[i]; }
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
//#else
//#use L:u co:r:vec4f cc:rw:vec4f xc:rw:f32 bc:rw:f32 tiles:rw tileArgs:a
fn ID(i: u32) -> f32 { return co[i].x; }
fn A3(i: u32) -> vec3f { return co[i].yzw; }
//#endif
// Galerkin product with piecewise-constant 2x2x2 aggregates, rescaled by 1/2.
var<workgroup> hot: atomic<u32>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let m = L.c.xyz; let n = L.n.xyz; let c = vec3i(g); let st = vec3u(1u, u32(n.x), u32(n.x * n.y));
  if (all(c < m)) {
    var diag = 0.0; var off = vec3f(0.0); var big = 0.0;
    for (var k = 0; k < 8; k++) {
      let o = vec3i(k & 1, (k >> 1) & 1, k >> 2); let f = c * 2 + o; if (any(f >= n)) { continue; }
      let i = lidx(f, n); let d = ID(i); if (d == 0.0) { continue; }
      diag += 1.0 / d; big += 1.0 / d; let a = A3(i);
      for (var q = 0; q < 3; q++) {
        if (f[q] == 0 || a[q] == 0.0 || ID(i - st[q]) == 0.0) { continue; }
        if (o[q] == 1) { diag -= 2.0 * a[q]; } else { off[q] += a[q]; }
      }
    }
    let j = lidx(c, m); var r = vec4f(0.0);
    if (big > 0.0 && diag > 1e-4 * big) { r = vec4f(2.0 / diag, off * 0.5); atomicStore(&hot, 1u); }
    cc[j] = r; xc[j] = 0.0; bc[j] = 0.0;
  }
  workgroupBarrier();
  if (l == 0u && atomicLoad(&hot) != 0u) {
    let tq = vec3u((m + vec3i(7, 7, 3)) / vec3i(8, 8, 4));
    tiles[u32(L.c.w) + atomicAdd(&tileArgs[u32(L.lv.x + 1) * 4u], 1u)] = wid.x + tq.x * (wid.y + tq.y * wid.z);
  }
}

//#kernel bottom
//#use L:u co:r:vec4f b:r:f32 x:rw:f32
// Coarsest level (at most 512 cells): many palindromic red-black sweeps in one workgroup.
var<workgroup> wx: array<f32, 512>;
var<workgroup> wc: array<vec4f, 512>;
fn upd(i: u32, col: i32, n: vec3i) {
  let c = vec3i(i32(i) % n.x, (i32(i) / n.x) % n.y, i32(i) / (n.x * n.y));
  if (any(c >= n) || ((c.x + c.y + c.z) & 1) != col) { return; }
  let q = wc[i]; if (q.x == 0.0) { return; } let sy = u32(n.x); let sz = u32(n.x * n.y); var s = b[i];
  if (c.x > 0) { s += q.y * wx[i - 1u]; } if (c.y > 0) { s += q.z * wx[i - sy]; } if (c.z > 0) { s += q.w * wx[i - sz]; }
  if (c.x + 1 < n.x) { s += wc[i + 1u].y * wx[i + 1u]; }
  if (c.y + 1 < n.y) { s += wc[i + sy].z * wx[i + sy]; }
  if (c.z + 1 < n.z) { s += wc[i + sz].w * wx[i + sz]; }
  wx[i] = s * q.x;
}
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = L.n.xyz; let cnt = u32(n.x * n.y * n.z);
  for (var k = l; k < 512u; k += 256u) { wx[k] = 0.0; if (k < cnt) { wc[k] = co[k]; } else { wc[k] = vec4f(0.0); } }
  workgroupBarrier();
  for (var it = 0; it < 25; it++) { // an odd number keeps the sweeps palindromic; 41 made the pressure no better (error after 2 and 4 rounds within 0.1 %)
    for (var k = l; k < cnt; k += 256u) { upd(k, it & 1, n); }
    workgroupBarrier();
  }
  for (var k = l; k < cnt; k += 256u) { x[k] = wx[k]; }
}

//#kernel residual
//#use L:u tiles:r flags:r idiag:r x:r:f32 r:rw:f32
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); if (any(c >= n)) { return; }
  let i = lidx(c, n); let d = idiag[i]; if (d == 0.0) { r[i] = 0.0; return; }
  let sy = u32(n.x); let sz = u32(n.x * n.y); let a = unpack4x8unorm(flags[i]).xyz; var s = r[i] - x[i] / d;
  if (c.x > 0) { s += a.x * x[i - 1u]; } if (c.y > 0) { s += a.y * x[i - sy]; } if (c.z > 0) { s += a.z * x[i - sz]; }
  if (c.x + 1 < n.x) { s += unpack4x8unorm(flags[i + 1u]).x * x[i + 1u]; }
  if (c.y + 1 < n.y) { s += unpack4x8unorm(flags[i + sy]).y * x[i + sy]; }
  if (c.z + 1 < n.z) { s += unpack4x8unorm(flags[i + sz]).z * x[i + sz]; }
  r[i] = s;
}

// Conjugate gradient. Each tile writes a partial dot product, one workgroup reduces them.
//#kernel spmv
//#use L:u tiles:r flags:r idiag:r p:r:f32 Ap:rw:f32 psum:rw
//#if SUBGROUPS
var<workgroup> ws: array<f32, 64>; var<workgroup> wn: atomic<u32>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32, @builtin(subgroup_invocation_id) sid: u32) {
//#else
var<workgroup> ws: array<f32, 256>; var<workgroup> wp: array<f32, 16>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32) {
//#endif
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); var dotv = 0.0;
  if (all(c < n)) {
    let i = lidx(c, n); let d = idiag[i]; var s = 0.0;
    if (d != 0.0) {
      let sy = u32(n.x); let sz = u32(n.x * n.y); let a = unpack4x8unorm(flags[i]).xyz; s = p[i] / d;
      if (c.x > 0) { s -= a.x * p[i - 1u]; } if (c.y > 0) { s -= a.y * p[i - sy]; } if (c.z > 0) { s -= a.z * p[i - sz]; }
      if (c.x + 1 < n.x) { s -= unpack4x8unorm(flags[i + 1u]).x * p[i + 1u]; }
      if (c.y + 1 < n.y) { s -= unpack4x8unorm(flags[i + sy]).y * p[i + sy]; }
      if (c.z + 1 < n.z) { s -= unpack4x8unorm(flags[i + sz]).z * p[i + sz]; }
      dotv = s * p[i];
    }
    Ap[i] = s;
  }
//#if SUBGROUPS
  let t = subgroupAdd(dotv); if (sid == 0u) { ws[atomicAdd(&wn, 1u)] = t; }
  workgroupBarrier();
  if (li == 0u) { var q = 0.0; for (var k = 0u; k < atomicLoad(&wn); k++) { q += ws[k]; } psum[wid.x] = q; }
//#else
  ws[li] = dotv; workgroupBarrier();
  if (li < 16u) { var q = 0.0; for (var k = 0u; k < 16u; k++) { q += ws[li * 16u + k]; } wp[li] = q; }
  workgroupBarrier();
  if (li == 0u) { var q = 0.0; for (var k = 0u; k < 16u; k++) { q += wp[k]; } psum[wid.x] = q; }
//#endif
}
//#kernel dotRZ
//#use L:u tiles:r r:r:f32 z:r:f32 psum:rw
//#if SUBGROUPS
var<workgroup> ws: array<f32, 64>; var<workgroup> wn: atomic<u32>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32, @builtin(subgroup_invocation_id) sid: u32) {
//#else
var<workgroup> ws: array<f32, 256>; var<workgroup> wp: array<f32, 16>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32) {
//#endif
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); var dotv = 0.0;
  if (all(c < n)) { let i = lidx(c, n); dotv = r[i] * z[i]; }
//#if SUBGROUPS
  let t = subgroupAdd(dotv); if (sid == 0u) { ws[atomicAdd(&wn, 1u)] = t; }
  workgroupBarrier();
  if (li == 0u) { var q = 0.0; for (var k = 0u; k < atomicLoad(&wn); k++) { q += ws[k]; } psum[wid.x] = q; }
//#else
  ws[li] = dotv; workgroupBarrier();
  if (li < 16u) { var q = 0.0; for (var k = 0u; k < 16u; k++) { q += ws[li * 16u + k]; } wp[li] = q; }
  workgroupBarrier();
  if (li == 0u) { var q = 0.0; for (var k = 0u; k < 16u; k++) { q += wp[k]; } psum[wid.x] = q; }
//#endif
}
//#kernel reduce
//#use psum:r tileArgs:r S:rw
// S = [rho, alpha, beta, first rho]
var<workgroup> w: array<f32, 256>;
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = tileArgs[0]; var s = 0.0; for (var k = l; k < n; k += 256u) { s += psum[k]; }
  w[l] = s; workgroupBarrier();
  for (var q = 128u; q > 0u; q >>= 1u) { if (l < q) { w[l] += w[l + q]; } workgroupBarrier(); }
  //#if GATED
  if (n == 0u) { return; } // this round is left out
  //#endif
  if (l == 0u) {
    let t = w[0];
    //#if ALPHA
    S[1] = select(0.0, S[0] / t, t > 1e-20);
    //#else
    //#if BETA
    S[2] = select(0.0, t / S[0], S[0] > 1e-20); S[0] = t;
    //#else
    S[0] = t; S[2] = 0.0; S[3] = t;
    //#endif
    //#endif
  }
}
//#kernel gate
//#use tileArgs:r S:rw gateArgs:rw gate:u tiles:r gateTiles:rw
// Lists of tiles for one more round, or empty ones once the error is small. S[0] S[2] is where the next round would start if the
// error keeps falling as it did; per cell it does not depend on the size of the grid. S[4..5] extra rounds, S[6..7] error before them.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let e = S[0] * min(S[2], 1.0) / max(f32(tileArgs[0]) * 256.0, 1.0); let on = e > gate.d.x;
  if (g.x < arrayLength(&tiles)) { gateTiles[g.x] = select(1u << 20u, tiles[g.x], on); }
  if (g.x == 0u) { let k = u32(gate.d.y); if (gate.d.z > 0.0) { S[4u + k] = 0.0; S[6u + k] = e; } if (on) { S[4u + k] += 1.0; } gateArgs[0] = select(0u, tileArgs[0], on); }
}
//#kernel axpy
//#use L:u tiles:r S:r p:r:f32 Ap:r:f32 x:rw:f32 r:rw:f32
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); if (any(c >= n)) { return; }
  let i = lidx(c, n); let a = S[1]; x[i] += a * p[i]; r[i] -= a * Ap[i];
}
//#kernel dir
//#use L:u tiles:r S:r z:r:f32 p:rw:f32
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); if (any(c >= n)) { return; }
  let i = lidx(c, n); p[i] = z[i] + S[2] * p[i];
}
