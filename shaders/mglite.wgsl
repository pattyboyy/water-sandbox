// The solver of mg.wgsl for phones. There every separate step costs time to hand over, however small it is, so the same sums are done in fewer steps:
// the two smallest grids in one go, sums on the way, and two rounds of conjugate gradients written out (fluid.js, solve2).
struct Dummy { a: i32 };
fn lidx(c: vec3i, n: vec3i) -> u32 { return u32(c.x + n.x * (c.y + n.y * c.z)); }
fn tbase(t: u32, n: vec3i) -> vec3i {
  let q = (n + vec3i(7, 7, 3)) / vec3i(8, 8, 4); let i = i32(t);
  return vec3i(i % q.x, (i / q.x) % q.y, i / (q.x * q.y)) * vec3i(8, 8, 4);
}

//#kernel coarsen2
//#use L:u co:r:vec4f cc:rw:vec4f cd:rw:vec4f bc:rw:f32 tiles:rw tileArgs:a
// mg.coarsen twice: a group of 8x8x4 cells holds everything that its 4x4x2 cells of the next grid are made of.
var<workgroup> hot: atomic<u32>; var<workgroup> wr: array<vec4f, 256>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let m = L.c.xyz; let n = L.n.xyz; let c = vec3i(g); let st = vec3u(1u, u32(n.x), u32(n.x * n.y)); wr[l] = vec4f(0.0);
  if (all(c < m)) {
    var diag = 0.0; var off = vec3f(0.0); var big = 0.0;
    for (var k = 0; k < 8; k++) {
      let o = vec3i(k & 1, (k >> 1) & 1, k >> 2); let f = c * 2 + o; if (any(f >= n)) { continue; }
      let i = lidx(f, n); let q0 = co[i]; if (q0.x == 0.0) { continue; }
      diag += 1.0 / q0.x; big += 1.0 / q0.x;
      for (var q = 0; q < 3; q++) {
        let a = q0[q + 1]; if (f[q] == 0 || a == 0.0 || co[i - st[q]].x == 0.0) { continue; }
        if (o[q] == 1) { diag -= 2.0 * a; } else { off[q] += a; }
      }
    }
    let j = lidx(c, m); var r = vec4f(0.0);
    if (big > 0.0 && diag > 1e-4 * big) { r = vec4f(2.0 / diag, off * 0.5); atomicStore(&hot, 1u); }
    cc[j] = r; bc[j] = 0.0; wr[l] = r;
  }
  workgroupBarrier();
  if (l == 0u && atomicLoad(&hot) != 0u) {
    let tq = vec3u((m + vec3i(7, 7, 3)) / vec3i(8, 8, 4));
    tiles[u32(L.c.w) + atomicAdd(&tileArgs[u32(L.lv.x + 1) * 4u], 1u)] = wid.x + tq.x * (wid.y + tq.y * wid.z);
  }
  let e = vec3i(wid) * vec3i(4, 4, 2) + vec3i(lid); let m2 = m / 2; if (any(lid >= vec3u(4u, 4u, 2u)) || any(e >= m2)) { return; }
  var diag = 0.0; var off = vec3f(0.0); var big = 0.0; let s2 = vec3u(1u, 8u, 64u);
  for (var k = 0u; k < 8u; k++) {
    let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let f = lid * 2u + o; let i = f.x + 8u * f.y + 64u * f.z; let q0 = wr[i]; if (q0.x == 0.0) { continue; }
    diag += 1.0 / q0.x; big += 1.0 / q0.x;
    for (var q = 0; q < 3; q++) { let a = q0[q + 1]; if (a == 0.0) { continue; } if (o[q] == 1u) { if (wr[i - s2[q]].x != 0.0) { diag -= 2.0 * a; } } else { off[q] += a; } } // a wall or air beyond the group: a is 0 already
  }
  cd[lidx(e, m2)] = select(vec4f(0.0), vec4f(2.0 / diag, off * 0.5), big > 0.0 && diag > 1e-4 * big);
}

//#kernel deep
//#use L:u co:r:vec4f cd:r:vec4f b:r:f32 x:rw:f32
// The two smallest grids: pre, restrict, bottom, postB and postR of mg.wgsl in a single group. One colour of the larger grid (at most 4096 cells) takes a thread seven turns.
var<workgroup> wx: array<f32, 512>; var<workgroup> wb: array<f32, 512>; var<workgroup> wc: array<vec4f, 512>;
fn cell(k: u32, col: i32, n: vec3i) -> vec3i { let h = n.x / 2; let i = i32(k); var c = vec3i((i % h) * 2, (i / h) % n.y, i / (h * n.y)); c.x += (c.y + c.z + col) & 1; return c; }
// what the six neighbours bring in
fn flow(c: vec3i, i: u32, a: vec3f, n: vec3i) -> f32 {
  let sy = u32(n.x); let sz = u32(n.x * n.y); var s = 0.0;
  if (c.x > 0) { s += a.x * x[i - 1u]; } if (c.y > 0) { s += a.y * x[i - sy]; } if (c.z > 0) { s += a.z * x[i - sz]; }
  if (c.x + 1 < n.x) { s += co[i + 1u].y * x[i + 1u]; }
  if (c.y + 1 < n.y) { s += co[i + sy].z * x[i + sy]; }
  if (c.z + 1 < n.z) { s += co[i + sz].w * x[i + sz]; }
  return s;
}
fn sweep(l: u32, col: i32, n: vec3i, half: u32) {
  for (var k = l; k < half; k += 256u) { let c = cell(k, col, n); let i = lidx(c, n); let q = co[i]; if (q.x != 0.0) { x[i] = (b[i] + flow(c, i, q.yzw, n)) * q.x; } }
}
fn res(c: vec3i, n: vec3i) -> f32 { let i = lidx(c, n); let q = co[i]; if (q.x == 0.0) { return 0.0; } return b[i] - x[i] / q.x + flow(c, i, q.yzw, n); }
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = L.n.xyz; let m = L.c.xyz; let half = u32(n.x * n.y * n.z) / 2u; let cnt = u32(m.x * m.y * m.z); let hc = cnt / 2u;
  for (var k = l; k < half; k += 256u) { let i = lidx(cell(k, 0, n), n); x[i] = b[i] * co[i].x; let j = lidx(cell(k, 1, n), n); if (co[j].x == 0.0) { x[j] = 0.0; } }
  storageBarrier(); sweep(l, 1, n, half); storageBarrier();
  for (var k = l; k < cnt; k += 256u) { let c = vec3i(i32(k) % m.x, (i32(k) / m.x) % m.y, i32(k) / (m.x * m.y)); let f = c * 2; wx[k] = 0.0; wc[k] = cd[k];
    wb[k] = res(f, n) + res(f + vec3i(1, 1, 0), n) + res(f + vec3i(1, 0, 1), n) + res(f + vec3i(0, 1, 1), n); }
  workgroupBarrier(); let sy = u32(m.x); let sz = u32(m.x * m.y);
  for (var it = 0; it < 25; it++) { // see mg.bottom
    for (var k = l; k < hc; k += 256u) { let c = cell(k, it & 1, m); let i = lidx(c, m); let q = wc[i]; if (q.x == 0.0) { continue; } var s = wb[i];
      if (c.x > 0) { s += q.y * wx[i - 1u]; } if (c.y > 0) { s += q.z * wx[i - sy]; } if (c.z > 0) { s += q.w * wx[i - sz]; }
      if (c.x + 1 < m.x) { s += wc[i + 1u].y * wx[i + 1u]; } if (c.y + 1 < m.y) { s += wc[i + sy].z * wx[i + sy]; } if (c.z + 1 < m.z) { s += wc[i + sz].w * wx[i + sz]; }
      wx[i] = s * q.x; }
    workgroupBarrier();
  }
  for (var k = l; k < half; k += 256u) { let c = cell(k, 0, n); let i = lidx(c, n); if (co[i].x != 0.0) { x[i] += wx[lidx(c >> vec3u(1u), m)]; } }
  storageBarrier(); sweep(l, 1, n, half); storageBarrier(); sweep(l, 0, n, half);
}

//#kernel last
//#use L:u tiles:r flags:r idiag:r b:r:f32 x:rw:f32 psum:rw
// mg.postR on the finest grid, the last step of a cycle, adding up b x on the way. Every thread has a red cell and the black one beside it, which is final already.
fn A3(i: u32) -> vec3f { return unpack4x8unorm(flags[i]).xyz; }
var<workgroup> ws: array<f32, 128>; var<workgroup> wp: array<f32, 16>;
@compute @workgroup_size(4, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32) {
  let n = L.n.xyz; var c = tbase(tiles[wid.x], n) + vec3i(lid) * vec3i(2, 1, 1); var dotv = 0.0;
  if (all(c < n)) {
    let black = lidx(c, n) + 1u - u32((c.y + c.z) & 1); dotv = b[black] * x[black]; c.x += (c.y + c.z) & 1; let i = lidx(c, n); let d = idiag[i];
    if (d != 0.0) {
      var s = b[i]; let a = A3(i); let sy = u32(n.x); let sz = u32(n.x * n.y);
      if (c.x > 0) { s += a.x * x[i - 1u]; } if (c.y > 0) { s += a.y * x[i - sy]; } if (c.z > 0) { s += a.z * x[i - sz]; }
      if (c.x + 1 < n.x) { s += A3(i + 1u).x * x[i + 1u]; }
      if (c.y + 1 < n.y) { s += A3(i + sy).y * x[i + sy]; }
      if (c.z + 1 < n.z) { s += A3(i + sz).z * x[i + sz]; }
      s *= d; x[i] = s; dotv += b[i] * s;
    }
  }
  ws[li] = dotv; workgroupBarrier();
  if (li < 16u) { var q = 0.0; for (var k = 0u; k < 8u; k++) { q += ws[li * 8u + k]; } wp[li] = q; }
  workgroupBarrier();
  if (li == 0u) { var q = 0.0; for (var k = 0u; k < 16u; k++) { q += wp[k]; } psum[wid.x] = q; }
}

//#kernel spmv
//#if TWO
//#use L:u tiles:r flags:r idiag:r p:r:f32 Ap:r:f32 psum:rw
//#else
//#use L:u tiles:r flags:r idiag:r p:r:f32 Ap:rw:f32 psum:rw
//#endif
// First round: Ap and p Ap. Second round (TWO): p stands for z, and only the sums z Az and z Ap are wanted, with Ap from the first.
var<workgroup> ws: array<vec2f, 256>; var<workgroup> wp: array<vec2f, 16>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) li: u32) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); var dotv = vec2f(0.0);
  if (all(c < n)) {
    let i = lidx(c, n); let d = idiag[i]; var s = 0.0;
    if (d != 0.0) {
      let sy = u32(n.x); let sz = u32(n.x * n.y); let a = unpack4x8unorm(flags[i]).xyz; let v = p[i]; s = v / d;
      if (c.x > 0) { s -= a.x * p[i - 1u]; } if (c.y > 0) { s -= a.y * p[i - sy]; } if (c.z > 0) { s -= a.z * p[i - sz]; }
      if (c.x + 1 < n.x) { s -= unpack4x8unorm(flags[i + 1u]).x * p[i + 1u]; }
      if (c.y + 1 < n.y) { s -= unpack4x8unorm(flags[i + sy]).y * p[i + sy]; }
      if (c.z + 1 < n.z) { s -= unpack4x8unorm(flags[i + sz]).z * p[i + sz]; }
//#if TWO
      dotv = vec2f(s, Ap[i]) * v;
//#else
      dotv.x = s * v;
//#endif
    }
//#if !TWO
    Ap[i] = s;
//#endif
  }
  ws[li] = dotv; workgroupBarrier();
  if (li < 16u) { var q = vec2f(0.0); for (var k = 0u; k < 16u; k++) { q += ws[li * 16u + k]; } wp[li] = q; }
  workgroupBarrier();
  if (li == 0u) { var q = vec2f(0.0); for (var k = 0u; k < 16u; k++) { q += wp[k]; } let T = arrayLength(&psum) / 3u; psum[T + wid.x] = q.x; psum[2u * T + wid.x] = q.y; }
}

//#kernel sums
//#use psum:r tileArgs:r S:rw
// S = [r z, step length, beta, first r z], and for the second round the lengths along the first direction and along z that together finish the job.
var<workgroup> w: array<vec3f, 256>;
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = tileArgs[0]; let T = arrayLength(&psum) / 3u; var s = vec3f(0.0); for (var k = l; k < n; k += 256u) { s += vec3f(psum[k], psum[T + k], psum[2u * T + k]); }
  w[l] = s; workgroupBarrier();
  for (var q = 128u; q > 0u; q >>= 1u) { if (l < q) { w[l] += w[l + q]; } workgroupBarrier(); }
  if (l != 0u) { return; } let t = w[0];
//#if TWO
  let be = select(0.0, t.x / S[0], S[0] > 1e-20); let old = select(0.0, S[0] / S[1], S[1] > 0.0); let pAp = t.y + be * (2.0 * t.z + be * old); // p = z + be p', so p Ap = z Az + 2 be z Ap' + be be p' Ap'
  let al = select(0.0, t.x / pAp, pAp > 1e-20); S[4] = S[1] + al * be; S[5] = al; S[0] = t.x; S[1] = al; S[2] = be;
//#else
  S[0] = t.x; S[1] = select(0.0, t.x / t.y, t.y > 1e-20); S[2] = 0.0; S[3] = t.x;
//#endif
}

//#kernel less
//#use L:u tiles:r S:r Ap:r:f32 r:rw:f32
// What is left after the first round. The pressure itself waits for the second.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); if (any(c >= n)) { return; } let i = lidx(c, n); r[i] -= S[1] * Ap[i];
}

//#kernel done
//#use L:u tiles:r S:r p:r:f32 z:r:f32 x:rw:f32
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let n = L.n.xyz; let c = tbase(tiles[wid.x], n) + vec3i(lid); if (any(c >= n)) { return; } let i = lidx(c, n);
//#if LEFT
  x[i] = S[5] * (z[i] + S[2] * p[i]); // tests only (fluid.js, stats): what the second round added
//#else
  x[i] += S[4] * p[i] + S[5] * z[i];
//#endif
}
