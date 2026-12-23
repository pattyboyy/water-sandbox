//#include grid.wgsl
//#include sdf.wgsl
//#include cells.wgsl

// ============================== particle sort (counting sort by cell) =====================
//#kernel count
//#use CT:r pos:r cellCount:a slot:rw
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= CT[0]) { return; } if (gone(pos[i])) { slot[i] = 0xffffffffu; return; }
  let c = sidx(vec3i(place(pos[i]))); slot[i] = c | (atomicAdd(&cellCount[c], 1u) << CELLB); // the cell goes along, so that `reorder` need not work it out again
}
//#kernel reduce256
//#use src:r:u32 dst:rw:u32
var<workgroup> w: array<u32, 256>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32, @builtin(workgroup_id) wid: vec3u) {
  w[l] = select(0u, src[g.x], g.x < arrayLength(&src)); workgroupBarrier();
  for (var s = 128u; s > 0u; s >>= 1u) { if (l < s) { w[l] += w[l + s]; } workgroupBarrier(); }
  if (l == 0u) { dst[wid.x] = w[0]; }
}
//#kernel scan256
//#use src:r:u32 carry:r:u32 dst:rw:u32
var<workgroup> w: array<array<u32, 256>, 2>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32, @builtin(workgroup_id) wid: vec3u) {
  // exclusive prefix sum of one 256-block plus the carry of the preceding blocks
  w[0][l] = 0u; if (l > 0u && g.x - 1u < arrayLength(&src)) { w[0][l] = src[g.x - 1u]; }
  workgroupBarrier();
  var a = 0u;
  for (var s = 1u; s < 256u; s <<= 1u) {
    var v = w[a][l]; if (l >= s) { v += w[a][l - s]; }
    w[1u - a][l] = v; workgroupBarrier(); a = 1u - a;
  }
  if (g.x < arrayLength(&dst)) { dst[g.x] = w[a][l] + carry[wid.x]; }
}
//#kernel scanTop
//#use src:r:u32 dst:rw:u32
// Phones: the middle of the sort in one step. Up to 1024 blocks: where each one starts.
var<workgroup> w: array<array<u32, 256>, 2>;
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = arrayLength(&src); var v = vec4u(0u); for (var k = 0u; k < 4u; k++) { let i = l * 4u + k; if (i < n) { v[k] = src[i]; } }
  w[0][l] = v.x + v.y + v.z + v.w; workgroupBarrier(); var a = 0u;
  for (var s = 1u; s < 256u; s <<= 1u) { var t = w[a][l]; if (l >= s) { t += w[a][l - s]; } w[1u - a][l] = t; workgroupBarrier(); a = 1u - a; }
  var at = 0u; if (l > 0u) { at = w[a][l - 1u]; }
  for (var k = 0u; k < 4u; k++) { let i = l * 4u + k; if (i < n) { dst[i] = at; } at += v[k]; }
}
//#kernel reorder
//#use CT:u:vec4u pos:r vel:r aff:r slot:r cellStart:r pos2:rw vel2:rw aff2:rw
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= CT[0]) { return; } let s = slot[i]; if (s == 0xffffffffu) { return; }
  let j = cellStart[s & ((1u << CELLB) - 1u)] + (s >> CELLB); pos2[j] = pos[i]; vel2[j] = vel[i]; aff2[j] = aff[i];
}
//#kernel sortEnd
//#use CT:rw cellStart:r cellCount:r args:rw
// How many there are, now that what is gone has been left out.
@compute @workgroup_size(1) fn main() { let e = u32(NX * NY * NZ) - 1u; let n = cellStart[e] + cellCount[e]; CT[0] = n; CT[1] = n; args[0] = (n + 255u) / 256u; args[1] = 1u; args[2] = 1u; args[3] = 0u; }

// ============================== particle sources ==========================================
//#kernel emit
//#use P:u E:u CT:r pos:rw vel:rw aff:rw srcA:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (g.x >= E.count) { return; }
  let i = CT[0] + g.x; if (i >= u32(MAXP)) { return; }
  seed = hash(g.x * 7919u + E.seed);
  let d = normalize(E.vel.xyz + vec3f(1e-5, 0.0, 0.0));
  let t = normalize(cross(d, select(vec3f(0.0, 1.0, 0.0), vec3f(1.0, 0.0, 0.0), abs(d.y) > 0.9))); let b = cross(d, t);
  var o: vec3f;
  if (E.shape == 0u) { // jet: a disc swept along the direction of travel, filled evenly (R2 sequence), without a seam between frames, and starting one step behind the outlet, as it moves before it is drawn
    let k = E.first + g.x; let r = E.pos.w * sqrt(f32(k * 3242174889u) / 4294967296.0); let a = f32(k * 2447445414u) / 4294967296.0 * 2.0 * PI;
    o = t * cos(a) * r + b * sin(a) * r - d * (f32(g.x) + 1.0 - E.acc) / E.rate * length(E.vel.xyz) * P.frameDt / P.h + (rnd3() - 0.5) * 0.12;
  } else if (E.shape == 1u) { // ball
    let r = E.pos.w * pow(rnd(), 1.0 / 3.0); let z = rnd() * 2.0 - 1.0; let a = rnd() * 2.0 * PI; let s = sqrt(1.0 - z * z);
    o = r * vec3f(s * cos(a), z, s * sin(a));
  } else { o = (rnd3() * 2.0 - 1.0) * E.ext.xyz; } // box
  let p = E.pos.xyz + o;
  if (any(p < vec3f(0.02)) || any(p > Nf - 0.02)) { pos[i] = GONE; return; }
  if (E.shape == 0u) { atomicAdd(&srcA[idx(vec3i(p))], 1u); } // see setup
  var turb = (rnd3() - 0.5) * E.vel.w;
  if (E.shape == 0u) { // eddies about as wide as the pipe: neighbours move together, so the stream sways and folds instead of fraying
    let q = vec3f(dot(o, t), dot(o, b), dot(o, d) - P.time * length(E.vel.xyz) / P.h) / E.pos.w; turb = vec3f(0.0); let s0 = E.pos.x * 3.1 + E.pos.z * 1.7;
    for (var m = 0; m < 5; m++) { let f = 1.0 + 0.55 * f32(m); let c = vec3f(sin(f32(m) * 2.4 + s0), cos(f32(m) * 2.4 + s0), 0.55 + 0.3 * sin(f32(m) * 4.1 + s0)); let e = cross(c, vec3f(sin(f32(m) * 5.1), cos(f32(m) * 3.3), sin(f32(m) * 1.9 + 1.0))); let w = sin(dot(q, c) * f + f32(m) * 1.3 + s0) / f; turb += (t * e.x + b * e.y + d * e.z) * w; }
    turb *= E.vel.w * E.sway;
  }
  pos[i] = placed(p, u32(rnd() * 64.0)); vel[i] = kept(vec4f(E.vel.xyz + turb, 0.0), 0x1000u); aff[i] = vec4u(0u);
}
//#kernel emitEnd
//#use E:u CT:rw args:rw
@compute @workgroup_size(1) fn main() {
  CT[0] = min(CT[0] + E.count, u32(MAXP)); args[0] = (CT[0] + 255u) / 256u;
}
//#kernel fill
//#use P:u F:u CT:a pos:rw vel:rw aff:rw solidTex:t smp:s
// Seeds the initial liquid: PPC jittered particles in every cell covered by the scene's fluid volumes.
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec3i(g); if (!inb(c)) { return; }
  for (var k = 0; k < 8; k++) {
    seed = hash(idx(c) * 8u + u32(k) + 77u);
    let p = vec3f(c) + (vec3f(vec3i(k & 1, (k >> 1) & 1, k >> 2)) + 0.5 + (rnd3() - 0.5) * 0.6) * 0.5;
    if (textureSampleLevel(solidTex, smp, p / Nf, 0.0).x < 0.12) { continue; }
    let m = p * P.h; var v = vec3f(0.0); var hit = false;
    for (var j = 0; j < i32(F.n); j++) {
      let a = F.a[j]; let b = F.b[j];
      if (b.w < 0.0) { if (all(m >= a.xyz) && all(m <= b.xyz)) { hit = true; v = F.v[j].xyz; } }
      else if (distance(m, a.xyz) < b.w) { hit = true; v = F.v[j].xyz; }
    }
    if (!hit) { continue; }
    let i = atomicAdd(&CT[0], 1u); if (i >= u32(MAXP)) { return; }
    pos[i] = placed(p, u32(rnd() * 64.0)); vel[i] = kept(vec4f(v, 0.0), 0x1000u); aff[i] = vec4u(0u);
  }
}
//#kernel fillEnd
//#use CT:rw args:rw
@compute @workgroup_size(1) fn main() {
  CT[0] = min(CT[0], u32(MAXP)); args[0] = (CT[0] + 255u) / 256u; args[1] = 1u; args[2] = 1u;
}

// ============================== particles -> grid =========================================
//#kernel p2g
//#use CT:u:vec4u pos:r vel:r aff:r gridA:a args:a
// Momentum, weight and number. Really sorting the parcels is rare (fluid.js, encodeSort), but 512 in a row stay close together for many steps: each group finds the box
// that its parcels fill now, adds them up there in fast memory, and only the sums touch the shared grid. A box that does not fit is done in several windows; torn water writes to the grid directly.
const PER = 512u; const ROOM = 576; const MOST = 8;
struct Box { lo: vec3i, n: i32, size: vec3i, pad0: u32, win: vec3i, pad1: u32, times: vec3i, pad2: u32 };
var<workgroup> far: array<atomic<i32>, 6>; var<workgroup> box: Box; var<workgroup> loc: array<atomic<i32>, 4032>;
var<private> lo: vec3i; var<private> ws: vec3i; var<private> way: u32; // the window, and 0: all in it, 1: some in it, 2: straight to the grid
fn face(p: vec3f, a: u32, v: f32, C: vec3f) {
  var g = p - 0.5; g[a] = p[a]; let b = floor(g); let f = g - b; let bi = vec3i(b) - lo;
  for (var k = 0u; k < 8u; k++) {
    let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = bi + vec3i(o); if (way != 0u && (any(n < vec3i(0)) || any(n >= ws))) { continue; }
    let of3 = vec3f(o); let w3 = mix(1.0 - f, f, of3); let w = w3.x * w3.y * w3.z; let m = i32(w * (v + dot(C, of3 - f)) * FIX);
    if (way == 2u) { let j = idx(n) * 8u + a * 2u; atomicAdd(&gridA[j], m); atomicAdd(&gridA[j + 1u], i32(w * FIX)); }
    else { let j = u32(n.x + ws.x * (n.y + ws.y * n.z)) * 7u + a * 2u; atomicAdd(&loc[j], m); atomicAdd(&loc[j + 1u], i32(w * FIX)); }
  }
}
fn add(i: u32, p: vec3f) {
  let v = speed(vel[i]); let q = aff[i]; let a = unpack2x16float(q.x); let b = unpack2x16float(q.y); let c = unpack2x16float(q.z); let d = unpack2x16float(q.w);
  face(p, 0u, v.x, vec3f(a, b.x)); face(p, 1u, v.y, vec3f(b.y, c)); face(p, 2u, v.z, vec3f(d, v.w));
}
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32
//#if SUBGROUPS
  , @builtin(subgroup_invocation_id) sid: u32
//#endif
) {
  let first = wid.x * PER + l; let end = min((wid.x + 1u) * PER, CT[0]); var a = vec3i(4096); var b = vec3i(-4096);
  for (var i = first; i < end; i += 256u) { if (!gone(pos[i])) { let p = place(pos[i]); a = min(a, vec3i(floor(p - 0.5))); b = max(b, vec3i(p) + 1); } }
//#if SUBGROUPS
  a = subgroupMin(a); b = subgroupMax(b); if (sid == 0u)
//#endif
  { for (var k = 0u; k < 3u; k++) { atomicMax(&far[k], 4096 - a[k]); atomicMax(&far[k + 3u], 4096 + b[k]); } }
  workgroupBarrier();
  if (l == 0u) {
    let e = 4096 - vec3i(atomicLoad(&far[0]), atomicLoad(&far[1]), atomicLoad(&far[2])); let size = max(vec3i(atomicLoad(&far[3]), atomicLoad(&far[4]), atomicLoad(&far[5])) - 4095 - e, vec3i(0)); // nobody there: 0
    var w = max(size, vec3i(1)); for (var k = 0; k < 24; k++) { if (w.x * w.y * w.z <= ROOM) { break; } if (w.x >= w.y && w.x >= w.z) { w.x = (w.x + 1) / 2; } else if (w.y >= w.z) { w.y = (w.y + 1) / 2; } else { w.z = (w.z + 1) / 2; } }
    let t = (size + w - 1) / w; let n = t.x * t.y * t.z; box.lo = e; box.size = size; box.win = w; box.times = t; box.n = select(n, -1, n > MOST); if (n > 1) { atomicAdd(&args[3], u32(min(n - 1, MOST))); } // see fluid.js, due
  }
  let B = workgroupUniformLoad(&box);
  if (B.n < 0) { way = 2u; ws = N; for (var i = first; i < end; i += 256u) { if (!gone(pos[i])) { let p = place(pos[i]); add(i, p); atomicAdd(&gridA[idx(vec3i(p)) * 8u + 7u], 1); } } return; }
  way = select(0u, 1u, B.n > 1);
  for (var k = 0; k < B.n; k++) {
    lo = B.lo + vec3i(k % B.times.x, (k / B.times.x) % B.times.y, k / (B.times.x * B.times.y)) * B.win; ws = min(B.win, B.lo + B.size - lo);
    for (var i = first; i < end; i += 256u) {
      if (gone(pos[i])) { continue; } let p = place(pos[i]); let c = vec3i(p) - lo; if (way == 1u && (any(c < vec3i(-1)) || any(c > ws))) { continue; }
      add(i, p); if (all(c >= vec3i(0)) && all(c < ws)) { atomicAdd(&loc[u32(c.x + ws.x * (c.y + ws.y * c.z)) * 7u + 6u], 1); }
    }
    workgroupBarrier();
    for (var m = l; m < u32(ws.x * ws.y * ws.z) * 8u; m += 256u) { // eight threads side by side write the numbers of one cell, which lie in one line of memory
      let e = m & 7u; if (e == 6u) { continue; } let q = m >> 3u; let j = q * 7u + min(e, 6u); let v = atomicLoad(&loc[j]); if (v == 0) { continue; }
      let c = lo + vec3i(vec3u(q % u32(ws.x), (q / u32(ws.x)) % u32(ws.y), q / u32(ws.x * ws.y))); if (inb(c)) { atomicAdd(&gridA[idx(c) * 8u + e], v); } if (way == 1u) { atomicStore(&loc[j], 0); }
    }
    if (B.n > 1) { workgroupBarrier(); }
  }
}
//#kernel p2gRho
//#use CT:r pos:r gridR:a
// Density and number of parcels per cell, in the same way as p2g. The two numbers lie side by side at the front of gridA: less to empty, less to read.
const ROOM = 1536u;
var<workgroup> far: array<atomic<i32>, 6>; var<workgroup> sumR: array<atomic<i32>, ROOM>; var<workgroup> sumN: array<atomic<i32>, ROOM>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32) {
  let i = g.x; var p = vec3f(-1.0); if (i < CT[0] && !gone(pos[i])) { p = place(pos[i]); }
  let live = p.x >= 0.0; let q = p - 0.5; let b = floor(q); let f = q - b; let bi = vec3i(b);
  if (live) { for (var a = 0u; a < 3u; a++) { atomicMax(&far[a], 4096 - bi[a]); atomicMax(&far[a + 3u], 4096 + bi[a] + 2); } }
  workgroupBarrier();
  let lo = 4096 - vec3i(atomicLoad(&far[0]), atomicLoad(&far[1]), atomicLoad(&far[2])); let sz = vec3i(atomicLoad(&far[3]), atomicLoad(&far[4]), atomicLoad(&far[5])) - 4096 - lo; let n3 = vec3u(max(sz, vec3i(0))); let near = n3.x * n3.y <= ROOM && n3.x * n3.y * n3.z <= ROOM;
  if (live) {
    for (var k = 0u; k < 8u; k++) {
      let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = bi + vec3i(o); if (!inb(n)) { continue; } let w3 = mix(1.0 - f, f, vec3f(o)); let w = i32(w3.x * w3.y * w3.z * 65536.0);
      if (near) { let e = n - lo; atomicAdd(&sumR[e.x + sz.x * (e.y + sz.y * e.z)], w); } else { atomicAdd(&gridR[idx(n) * 2u], w); }
    }
    let c = vec3i(p); if (near) { let e = c - lo; atomicAdd(&sumN[e.x + sz.x * (e.y + sz.y * e.z)], 1); } else { atomicAdd(&gridR[idx(c) * 2u + 1u], 1); }
  }
  workgroupBarrier(); if (!near) { return; }
  for (var k = l; k < n3.x * n3.y * n3.z; k += 256u) {
    let w = atomicLoad(&sumR[k]); let n = atomicLoad(&sumN[k]); if (w == 0 && n == 0) { continue; } let j = idx(lo + vec3i(vec3u(k % n3.x, (k / n3.x) % n3.y, k / (n3.x * n3.y)))) * 2u;
    if (w != 0) { atomicAdd(&gridR[j], w); } if (n != 0) { atomicAdd(&gridR[j + 1u], n); }
  }
}

// ============================== grid setup ================================================
//#kernel wipe
//#if GHOST
//#use tiles:rw bandTiles:rw tileArgs:rw WH:rw
//#else
//#use tiles:rw bandTiles:rw tileArgs:rw
//#endif
// Empties the lists of tiles: of the grid and of the next smaller one (cg.coarsen). The lists of the other grids always name all tiles.
// One group starts per place in a list, not per tile (fluid.js, `full`): a place that stays empty names a tile far outside, where every shader stops.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let t = g.x; let all = u32(TN.x * TN.y * TN.z); let m = (TN + 1) / 2; if (t < 8u) { tileArgs[t * 4u] = 0u; tileArgs[t * 4u + 1u] = 1u; tileArgs[t * 4u + 2u] = 1u; }
  if (t < all) { bandTiles[t] = 1u << 20u; } if (t < all + u32(m.x * m.y * m.z)) { tiles[t] = 1u << 20u; }
//#if GHOST
  if (t == 0u) { WH[4] = 0u; WH[5] = 1u; WH[6] = 0u; WH[7] = 0u; WH[8] = 6u; WH[9] = 0u; WH[10] = 0u; WH[11] = 0u; } // while at it: this frame's lists of flying drops and of foam begin anew (whitewater.move)
//#endif
}
//#kernel classify
//#if GHOST
//#use P:u lag:u gridA:r solidF:r bodies:u flags:rw x:rw:f32 gridS:rw tiles:rw tileArgs:a tileFlag:rw phiTex:t solidTex:t smp:s
// Where to read the surface for a cell: its centre, pushed out of rocks and bodies that cover it.
fn probeAt(c: vec3i, near: bool) -> vec3f {
  var q = vec3f(c) + 0.5;
  if (P.hasSolid > 0u) {
    let d = textureSampleLevel(solidTex, smp, q / Nf, 0.0).x;
    if (d < 0.5) { let e = vec2f(0.5, 0.0); let g = vec3f(textureSampleLevel(solidTex, smp, (q + e.xyy) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.xyy) / Nf, 0.0).x,
      textureSampleLevel(solidTex, smp, (q + e.yxy) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.yxy) / Nf, 0.0).x, textureSampleLevel(solidTex, smp, (q + e.yyx) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.yyx) / Nf, 0.0).x);
      q += normalize(g + vec3f(0.0, 1e-5, 0.0)) * min(0.5 - d, 1.2); }
  }
  if (near) {
    var bd = 0.5 * P.h; var best = -1;
    for (var k = 0u; k < P.nBodies; k++) { if (distance(q * P.h, bodies[k].pos.xyz) > bodies[k].he.w + P.h) { continue; } let d = bodySdf(bodies[k], q * P.h); if (d < bd) { bd = d; best = i32(k); } }
    if (best >= 0) { q += bodyNormal(bodies[best], q * P.h) * min(0.5 - bd / P.h, 1.2); }
  }
  return q;
}
//#else
//#use P:u gridR:r solidF:r bodies:u flags:rw x:rw:f32 gridS:rw tiles:rw tileArgs:a tileFlag:rw
//#endif
// Dense sweep: open-face fractions (static solids + rigid bodies), cell types, active tiles.
// GHOST: a cell is liquid when its centre lies below the reconstructed surface (second-order free
// surface); without it, when it merely contains particles (used by the density projection).
var<workgroup> hot: atomic<u32>; var<workgroup> wet: atomic<u32>;
// The glass ends at P.rim. Above it the outermost ring of cells is open: water that reaches it
// pours over the edge. The sheet crossing a real edge still carries part of its own weight as pressure, which is what
// holds the discharge of a weir at about 0.6 of the ideal value; P.lip is that part (tools/weir.mjs).
fn beyond(c: vec3i) -> bool { return f32(c.y) >= P.rim && (c.x == 0 || c.z == 0 || c.x == NX - 1 || c.z == NZ - 1); }
fn bodyFrac(fr0: vec3f, c: vec3i) -> vec3f {
  var fr = fr0;
  for (var k = 0u; k < P.nBodies; k++) {
    let b = bodies[k]; let m = (vec3f(c) + 0.5) * P.h;
    if (distance(m, b.pos.xyz) > b.he.w + P.h * 1.8) { continue; }
    for (var a = 0; a < 3; a++) {
      var q = m; q[a] -= 0.5 * P.h; fr[a] = min(fr[a], clamp(0.5 + bodySdf(b, q) / P.h, 0.0, 1.0));
    }
  }
  return select(fr, vec3f(0.0), fr < vec3f(0.06));
}
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let c = vec3i(g);
  if (inb(c)) {
    let i = idx(c);
    //#if GHOST
    let cnt = gridA[i * 8u + 7u];
    //#else
    let cnt = gridR[i * 2u + 1u];
    //#endif
    var fr = frac3(solidF[i]); var near = 0u; var sv = vec3f(0.0);
    if (P.nBodies > 0u) {
      let m = (vec3f(c) + 0.5) * P.h;
      for (var k = 0u; k < P.nBodies; k++) {
        let b = bodies[k];
        if (distance(m, b.pos.xyz) > b.he.w + P.h * 1.8) { continue; }
        if (bodySdf(b, m) > P.h * 1.6) { continue; }
        near = NEARBODY;
        for (var a = 0; a < 3; a++) {
          var q = m; q[a] -= 0.5 * P.h; let o = clamp(0.5 + bodySdf(b, q) / P.h, 0.0, 1.0);
          sv[a] = bodyVel(b, q)[a];
          fr[a] = min(fr[a], o);
        }
      }
      fr = select(fr, vec3f(0.0), fr < vec3f(0.06));
      gridS[i] = vec4f(sv, 0.0);
    }
    var t = 0u; var probe = cnt > 0; if (cnt > 0) { atomicStore(&hot, 1u); }
    //#if GHOST
    var u = vec3f(0.0); var known = 1.0;
    for (var a = 0u; a < 3u; a++) { let w = f32(gridA[i * 8u + a * 2u + 1u]); if (w > 2.0) { u[a] = f32(gridA[i * 8u + a * 2u]) / w; } if (fr[a] > 0.0) { known = min(known, w / FIX); } }
    let ph = textureSampleLevel(phiTex, smp, (probeAt(c, near != 0u) - u * lag.k) / Nf, 0.0).x; probe = probe || ph < 0.0;
    //#endif
    if (probe && !beyond(c)) {
      var open = fr.x + fr.y + fr.z; var least = min(fr.x, min(fr.y, fr.z));
      for (var a = 0; a < 3; a++) {
        var e = vec3i(0); e[a] = 1; let n = c + e;
        if (n[a] < N[a]) { var f2 = frac3(solidF[idx(n)]); if (near != 0u) { f2 = bodyFrac(f2, n); } open += f2[a]; least = min(least, f2[a]);
          //#if GHOST
          if (f2[a] > 0.0) { known = min(known, f32(gridA[idx(n) * 8u + u32(a) * 2u + 1u]) / FIX); }
          //#endif
        }
      }
      //#if GHOST
      // Films thinner than half a cell on a floor stay in the solve by particle count. Cells cut by solids may be
      // too small to hold a particle and still belong to the liquid around them.
      if (open > 0.0 && ((cnt > 0 && (ph < 0.0 || fr.y == 0.0)) || (cnt == 0 && ph < 0.0 && (known > 0.05 || least < 0.999)))) { t = FLUID; }
      //#else
      if (open > 0.0) { t = FLUID; }
      //#endif
      if (t != 0u) { atomicStore(&wet, 1u); }
    }
    flags[i] = (pack4x8unorm(vec4f(fr, 0.0)) & 0xffffffu) | ((t | near) << 24u);
    //#if !GHOST
    x[i] = 0.0;
    //#else
    if (t == 0u) { x[i] = 0.0; }
    if (cnt > 0 && beyond(c)) {
      var d = 0.5 * min(f32(cnt) * 0.125, 1.0);
      for (var k = 1; k <= 20 && c.y + k < NY; k++) { let f = min(f32(gridA[(i + u32(k * NX)) * 8u + 7u]) * 0.125, 1.0); if (f <= 0.05) { break; } d += f; }
      x[i] = -P.lip * P.gravity.y * P.dt * d;
    }
    //#endif
  }
  workgroupBarrier();
  if (l == 0u) {
    let t = wid.x + u32(TN.x) * (wid.y + u32(TN.y) * wid.z); let h = atomicLoad(&wet);
    tileFlag[t] = (h << 1u) | atomicLoad(&hot); if (h != 0u) { tiles[atomicAdd(&tileArgs[0], 1u)] = t; }
  }
}
//#kernel band
//#use tileFlag:r bandTiles:rw tileArgs:a
// Tiles that contain liquid or touch a tile that does.
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let t = vec3i(g); if (any(t >= TN)) { return; }
  for (var z = -1; z <= 1; z++) { for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) {
    let n = t + vec3i(x, y, z); if (any(n < vec3i(0)) || any(n >= TN)) { continue; }
    if (tileFlag[n.x + TN.x * (n.y + TN.y * n.z)] != 0u) {
      bandTiles[atomicAdd(&tileArgs[28], 1u)] = u32(t.x + TN.x * (t.y + TN.y * t.z)); return;
    }
  } } }
}
//#kernel gridUpdate
//#use P:u gridA:r bandTiles:r flags:r gridS:r gridU:rw gridU0:rw
// Momentum -> velocity, then body forces, stirring and the wave machine.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); var u = vec3f(0.0); var ok = 0u;
  for (var a = 0u; a < 3u; a++) {
    let w = f32(gridA[i * 8u + a * 2u + 1u]);
    if (w > 2.0) { u[a] = f32(gridA[i * 8u + a * 2u]) / w; ok |= 1u << a; } else if (((flags[i] >> 24u) & NEARBODY) != 0u) { u[a] = gridS[i][a]; }
  }
  gridU0[i] = vec4f(u, bitcast<f32>(ok));
  u += P.gravity.xyz * P.dt;
  for (var a = 0; a < 3; a++) {
    var q = vec3f(c) + 0.5; q[a] -= 0.5;
    if (P.tool.w > 0.0) { // stirring brush: a capsule along the view ray
      let pa = q - P.tool.xyz; let t = clamp(dot(pa, P.toolDir.xyz), -P.toolDir.w, P.toolDir.w);
      let d = length(pa - P.toolDir.xyz * t) / P.tool.w;
      if (d < 1.0) { let k = (1.0 - d * d); u[a] = mix(u[a], P.toolVel[a], min(1.0, k * k * P.toolVel.w * P.dt * 60.0)); }
    }
    if (P.vortex.w != 0.0 && a != 1) { // whirlpool: relax towards a Lamb-Oseen vortex, which balances into a funnel
      let r = q.xz - P.vortex.xy; let d = max(length(r), 0.3); let rc = P.vortex.z; let wall = min(P.vortex.x, min(P.vortex.y, min(Nf.x - P.vortex.x, Nf.z - P.vortex.y)));
      let vt = P.vortex.w * 1.4 * rc / d * (1.0 - exp(-1.26 * d * d / (rc * rc))) * smoothstep(wall * 1.02, wall * 0.7, d); let k = 1.0 - exp(-P.dt * 1.6);
      let tq = select(r.x, -r.y, a == 0) / d * vt; u[a] = mix(u[a], tq, k * smoothstep(wall * 1.05, wall * 0.75, d));
    }
  }
  if (P.wave.x > 0.0) { // piston wave maker near x = 0
    let k = smoothstep(P.wave.z, 0.0, f32(c.x)) * smoothstep(P.wave.w * 1.25, P.wave.w * 0.95, f32(c.y));
    let target_ = P.wave.x * sin(P.wave.y * P.time) + 0.35 * P.wave.x * sin(P.wave.y * 0.53 * P.time + 1.0);
    u.x = mix(u.x, target_, k * min(1.0, P.dt * 14.0));
  }
  gridU[i] = vec4f(u, bitcast<f32>(ok));
}
//#kernel ghost
//#use P:u lag:u bandTiles:r flags:r bodies:u gridA:r gridU0:r gfm:rw srcA:r:u32 phiTex:t solidTex:t smp:s
// Where to read the surface for a cell: its centre, pushed out of rocks and bodies that cover it.
fn probeAt(c: vec3i, near: bool) -> vec3f {
  var q = vec3f(c) + 0.5;
  if (P.hasSolid > 0u) {
    let d = textureSampleLevel(solidTex, smp, q / Nf, 0.0).x;
    if (d < 0.5) { let e = vec2f(0.5, 0.0); let g = vec3f(textureSampleLevel(solidTex, smp, (q + e.xyy) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.xyy) / Nf, 0.0).x,
      textureSampleLevel(solidTex, smp, (q + e.yxy) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.yxy) / Nf, 0.0).x, textureSampleLevel(solidTex, smp, (q + e.yyx) / Nf, 0.0).x - textureSampleLevel(solidTex, smp, (q - e.yyx) / Nf, 0.0).x);
      q += normalize(g + vec3f(0.0, 1e-5, 0.0)) * min(0.5 - d, 1.2); }
  }
  if (near) {
    var bd = 0.5 * P.h; var best = -1;
    for (var k = 0u; k < P.nBodies; k++) { if (distance(q * P.h, bodies[k].pos.xyz) > bodies[k].he.w + P.h) { continue; } let d = bodySdf(bodies[k], q * P.h); if (d < bd) { bd = d; best = i32(k); } }
    if (best >= 0) { q += bodyNormal(bodies[best], q * P.h) * min(0.5 - bd / P.h, 1.2); }
  }
  return q;
}
// Where the surface crosses each liquid-air face, as a fraction of the cell spacing (ghost fluid method). The surface dates from the end of the last frame. In the second step of a frame it has moved on
// (lag): by the speed at the very face that it crosses. One cell deeper short waves move only half as fast, the surface would trail behind, and that feeds them: still water never came to rest.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let fi = isFluid(flags[i]); var th = vec3f(1.0); let st = vec3u(1u, u32(NX), u32(NX * NY));
  for (var a = 0; a < 3; a++) {
    if (c[a] == 0) { continue; } let j = i - st[a]; if (isFluid(flags[j]) == fi) { continue; }
    if (f32(c.y) >= P.rim && (min(c.x, c.z) == 0 || c.x == NX - 1 || c.z == NZ - 1 || (a != 1 && c[a] == 1))) { continue; } // the pressure in the open ring is known at its cell centres
    var e = vec3f(0.0); e[a] = select(0.25, -0.25, fi); var w = c; if (!fi) { w[a] -= 1; } var q = probeAt(w, ((flags[select(j, i, fi)] >> 24u) & NEARBODY) != 0u);
    var rest = 0.0;
    if (lag.k > 0.0) {
      let own = select(j, i, fi); var v = gridU0[own].xyz;
      for (var b = 0; b < 3; b++) { if (b != a && c[b] + 1 >= N[b]) { continue; } let F = gridU0[select(own + st[b], i, b == a)]; if (((bitcast<u32>(F.w) >> u32(b)) & 1u) != 0u) { v[b] = select(0.5 * (v[b] + F[b]), F[b], b == a); } }
      let d = v * lag.k; let whole = round(d[a] * 4.0) * 0.25; rest = (d[a] - whole) * select(1.0, -1.0, fi); q -= d; q[a] += d[a] - whole; // along the axis only by quarters of a cell, where the samples meet the texels; the rest is added exactly: a texture does not notice less than 1/512
    }
    var s0 = textureSampleLevel(phiTex, smp, q / Nf, 0.0).x; if (s0 >= 0.0) { th[a] = 0.0; continue; }
    for (var k = 1; k <= 5; k++) { let s1 = textureSampleLevel(phiTex, smp, (q + e * f32(k)) / Nf, 0.0).x; if (s1 >= 0.0) { th[a] = (f32(k - 1) + s0 / (s0 - s1)) * 0.25 + rest; break; } s0 = s1; }
  }
  var more = 0; if (srcA[i] > 0u) { more = clamp(gridA[i * 8u + 7u] - 8, 0, 8); } // an inlet fills this cell: how many parcels it has too many, see setup
  gfm[i] = putTh(clamp(th, vec3f(0.12), vec3f(1.0)), more);
}
//#kernel setup
//#use P:u tiles:r flags:r gridU:r gridS:r gfm:r x:r:f32 cell:rw:vec2u r:rw:f32
// The pressure system the way the solver wants it (cells.wgsl): the openings of every cell towards water, and what the last step's pressure still leaves of the divergence.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let t = tiles[wid.x]; let c = tileBase(t) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let k = tidx(t, lid); let fl = flags[i];
  if (!isFluid(fl)) { cell[k] = vec2u(0u); r[k] = 0.0; return; }
  let am = frac3(fl); let ti = getTh(gfm[i]); let st = vec3u(1u, u32(NX), u32(NX * NY)); let near = ((fl >> 24u) & NEARBODY) != 0u;
  var div = -dot(am, gridU[i].xyz); var lo = vec3f(0.0); var hi = vec3f(0.0); var air = 0.0; var ax = 0.0; if (near) { div -= dot(1.0 - am, gridS[i].xyz); }
  for (var a = 0; a < 3; a++) {
    if (c[a] > 0 && am[a] > 0.0) { let j = i - st[a]; ax += am[a] * x[j]; if (isFluid(flags[j])) { lo[a] = am[a]; } else { air += am[a] / ti[a]; } } // x is not zero in the open ring above the glass (classify)
    if (c[a] + 1 >= N[a]) { continue; }
    let j = i + st[a]; let f = flags[j]; let ap = frac3(f)[a]; div += ap * gridU[j][a]; if (near) { div += (1.0 - ap) * gridS[j][a]; }
    if (ap > 0.0) { ax += ap * x[j]; if (isFluid(f)) { hi[a] = ap; } else { air += ap / getTh(gfm[j])[a]; } }
  }
  div -= f32(gfm[i] >> 28u) * 0.125 * P.h / P.frameDt; // an inlet below the surface adds volume: the water around it has to make room, or it would only pack tighter
  if (P.blast.w > 0.0) { // underwater burst: a volume source opens a gas cavity (a velocity kick would be projected away)
    let d = distance(vec3f(c) + 0.5, P.blast.xyz) / P.blast.w; div -= P.blastV * P.h * smoothstep(1.0, 0.55, d);
  }
  let w = put0(lo, hi, air); cell[k] = w; r[k] = ax - (lo.x + lo.y + lo.z + hi.x + hi.y + hi.z + air0(w)) * x[i] - div;
}
//#kernel setupRho
//#use P:u tiles:r flags:r gridR:r restRho:r cell:rw:vec2u r:rw:f32
// Implicit density projection: ask for the displacement that restores rest density.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let t = tiles[wid.x]; let c = tileBase(t) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let k = tidx(t, lid); let fl = flags[i];
  if (!isFluid(fl)) { cell[k] = vec2u(0u); r[k] = 0.0; return; }
  let am = frac3(fl); let st = vec3u(1u, u32(NX), u32(NX * NY)); var lo = vec3f(0.0); var hi = vec3f(0.0); var air = 0.0;
  for (var a = 0; a < 3; a++) {
    if (c[a] > 0) { if (isFluid(flags[i - st[a]])) { lo[a] = am[a]; } else { air += am[a]; } }
    if (c[a] + 1 < N[a]) { let f = flags[i + st[a]]; let ap = frac3(f)[a]; if (isFluid(f)) { hi[a] = ap; } else { air += ap; } }
  }
  let rho = f32(gridR[i * 2u]) / 65536.0 / max(restRho[i], 1.0);
  var e = clamp(rho - 1.0, -0.5, 0.75);
  if (air > 0.0 || ((fl >> 24u) & NEARBODY) != 0u) { e = max(e, 0.0); }
  r[k] = e * P.densK; cell[k] = put0(lo, hi, air);
}
//#kernel project
//#if DENS
//#use P:u bandTiles:r flags:r x:r:f32 gridS:r gridU:rw
//#else
//#use P:u bandTiles:r flags:r x:r:f32 gridS:r gridU:rw gfm:r
//#endif
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let fl = flags[i]; let am = frac3(fl); let near = ((fl >> 24u) & NEARBODY) != 0u;
  var u = gridU[i].xyz; let had = bitcast<u32>(gridU[i].w); var ok = 0u; let st = vec3u(1u, u32(NX), u32(NX * NY));
  //#if DENS
  u = vec3f(0.0);
  //#endif
  for (var a = 0; a < 3; a++) {
    if (c[a] == 0) {
      if (a != 1 && f32(c.y) >= P.rim) { if ((had & (1u << u32(a))) != 0u) { ok |= 8u << u32(a); } continue; } // open side above the glass: takes the velocity next to it
      u[a] = 0.0; ok |= 1u << u32(a); continue;
    }
    let j = i - st[a];
    let fi = isFluid(fl); let fj = isFluid(flags[j]);
    //#if DENS
    if (am[a] > 0.0 && (fi || fj)) { u[a] -= x[i] - x[j]; ok |= 1u << u32(a); }
    //#else
    if (am[a] > 0.0 && (fi || fj)) { u[a] -= (x[i] - x[j]) / select(getTh(gfm[i])[a], 1.0, fi && fj); ok |= 65u << u32(a); }
    else if ((had & (1u << u32(a))) != 0u) { ok |= 8u << u32(a); } // spray in free flight
    if (near && am[a] < 1.0) { u[a] = mix(gridS[i][a], u[a], am[a]); if (am[a] == 0.0) { ok |= 65u << u32(a); } }
    //#endif
  }
  gridU[i] = vec4f(u, bitcast<f32>(ok));
}
//#kernel extrapolate
//#if SHIFT
//#use bandTiles:r src:r:vec4f difT:w
// Phones, last round of the volume correction: straight into a picture, for shift@TEX.
//#else
//#use bandTiles:r src:r:vec4f dst:rw:vec4f
//#endif
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let s = src[i]; var ok = bitcast<u32>(s.w);
  //#if LATER
  if ((ok & 0x207u) == 7u) { return; } // known for longer than one round: the round before last left it in dst
  //#endif
  //#if SHIFT
  if ((ok & 7u) == 7u) { textureStore(difT, c, vec4f(s.xyz, 0.0)); return; }
  //#else
  if ((ok & 7u) == 7u) { dst[i] = vec4f(s.xyz, bitcast<f32>(ok & 0x1ffu)); return; }
  //#endif
  var acc = vec3f(0.0); var w = vec3f(0.0); let st = vec3u(1u, u32(NX), u32(NX * NY));
  for (var a = 0; a < 3; a++) {
    if (c[a] > 0) { let q = src[i - st[a]]; let m = vec3f((vec3u(bitcast<u32>(q.w)) >> vec3u(0u, 1u, 2u)) & vec3u(1u)); acc += q.xyz * m; w += m; }
    if (c[a] + 1 < N[a]) { let q = src[i + st[a]]; let m = vec3f((vec3u(bitcast<u32>(q.w)) >> vec3u(0u, 1u, 2u)) & vec3u(1u)); acc += q.xyz * m; w += m; }
  }
  var u = s.xyz;
  for (var a = 0u; a < 3u; a++) {
    if ((ok & (1u << a)) != 0u) { continue; }
    if (w[a] > 0.0) { u[a] = acc[a] / w[a]; ok |= 1u << a; }
    //#if FIRST
    else if ((ok & (8u << a)) != 0u) { ok |= 1u << a; } // away from the bulk, ballistic velocities stand
    //#endif
    else { u[a] = 0.0; }
  }
  //#if SHIFT
  textureStore(difT, c, vec4f(u, 0.0));
  //#else
  if ((ok & 7u) == 7u) { ok |= 0x200u; } // new in this round
  dst[i] = vec4f(u, bitcast<f32>(ok & 0x3c7u));
  //#endif
}
//#kernel constrain
//#use P:u bandTiles:r flags:r solidTex:t smp:s gridU:rw
// Free-slip inside static solids: keep extrapolated tangential flow, drop flow into the wall.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let am = frac3(flags[i]);
  if (all(am > vec3f(0.0)) || ((flags[i] >> 24u) & NEARBODY) != 0u) { return; } var u = gridU[i];
  let q = (vec3f(c) + 0.5) / Nf; let e = 1.0 / Nf;
  var n = vec3f(textureSampleLevel(solidTex, smp, q + vec3f(e.x, 0, 0), 0.0).x - textureSampleLevel(solidTex, smp, q - vec3f(e.x, 0, 0), 0.0).x,
    textureSampleLevel(solidTex, smp, q + vec3f(0, e.y, 0), 0.0).x - textureSampleLevel(solidTex, smp, q - vec3f(0, e.y, 0), 0.0).x,
    textureSampleLevel(solidTex, smp, q + vec3f(0, 0, e.z), 0.0).x - textureSampleLevel(solidTex, smp, q - vec3f(0, 0, e.z), 0.0).x);
  if (dot(n, n) > 1e-8 && textureSampleLevel(solidTex, smp, q, 0.0).x < 1.0) {
    n = normalize(n); let d = dot(u.xyz, n);
    for (var a = 0; a < 3; a++) { if (am[a] <= 0.0 && c[a] > 0) { u[a] -= min(d, 0.0) * n[a]; } }
    gridU[i] = u;
  }
}

// ============================== grid -> particles =========================================
//#kernel blend
//#if TEX
//#use P:u bandTiles:r gridU:r gridU0:r velT:w difT:w
//#else
//#use P:u bandTiles:r gridU:r velT:w
//#endif
// The grid as a picture, for everything that only has to know where the water goes: velocity, and whether the grid knows it. Phones: also what this step changed.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(bandTiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let u = gridU[i]; textureStore(velT, c, vec4f(u.xyz, select(0.0, 1.0, (bitcast<u32>(u.w) & 7u) == 7u)));
  //#if TEX
  textureStore(difT, c, vec4f(u.xyz - gridU0[i].xyz, 0.0));
  //#endif
}
//#kernel g2p
//#if TEX
//#use P:u CT:u:vec4u pos:rw vel:rw aff:rw gridU:r velT:t difT:t bodies:u outP:rw OH:a idle:rw solidTex:t cohT:t smp:s
//#else
//#use P:u CT:u:vec4u pos:rw vel:rw aff:rw gridU:r gridU0:r velT:t bodies:u outP:rw OH:a idle:rw solidTex:t cohT:t smp:s
//#endif
// One component from a picture of the grid, blended by the texture unit; its fourth channel; and the share of faces that exist: there is none beyond the last, except above the glass.
fn look(t: texture_3d<f32>, p: vec3f, a: u32) -> vec3f {
  var q = p; q[a] += 0.5; let s = textureSampleLevel(t, smp, q / Nf, 0.0);
  let there = select(1.0, 1.0 - clamp(p[a] - f32(N[a] - 1), 0.0, 1.0), a == 1u || p.y - 0.5 < P.rim); return vec3f(s[a] * there, s.w, there);
}
fn leaves(q: vec3f) -> bool { return q.y > Nf.y - 6.5 || (q.y > P.rim - 1.0 && min(min(q.x, Nf.x - q.x), min(q.z, Nf.z - q.z)) < 2.5); }
struct Smp { v: f32, g: vec3f, v0: f32, wet: f32 };
fn comp(p: vec3f, a: u32) -> Smp { // value, gradient (per cell) and pre-force value of one component
  var g = p - 0.5; g[a] = p[a]; let b = floor(g); let f = g - b; let bi = vec3i(b); var s: Smp;
  for (var k = 0u; k < 8u; k++) {
    let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = bi + vec3i(o); if (n[a] >= N[a] && (a == 1u || f32(n.y) < P.rim)) { continue; }
    let i = idx(clamp(n, vec3i(0), N - 1)); let U = gridU[i]; let u = U[a]; let of3 = vec3f(o);
    let w = mix(1.0 - f, f, of3); let sg = of3 * 2.0 - 1.0; let ww = w.x * w.y * w.z;
    //#if !TEX
    s.v0 += ww * gridU0[i][a];
    //#endif
    s.v += ww * u; s.wet += ww * f32((bitcast<u32>(U.w) >> (6u + a)) & 1u);
    s.g += u * sg * vec3f(w.y * w.z, w.x * w.z, w.x * w.y);
  }
  return s;
}
// Falls back to `def` where the grid holds no velocity, or a lone drop would sample the empty air ahead of it and hover.
fn velAt(p: vec3f, def: vec3f) -> vec3f {
  var r: vec3f;
  for (var a = 0u; a < 3u; a++) {
    let t = look(velT, p, a); if (t.y > 0.995) { r[a] = t.x + (1.0 - t.z) * def[a]; continue; } // nearly always
    var g = p - 0.5; g[a] = p[a]; let b = floor(g); let f = g - b; let bi = vec3i(b); var s = 0.0; var ws = 0.0;
    for (var k = 0u; k < 8u; k++) {
      let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = bi + vec3i(o); if (n[a] >= N[a] && (a == 1u || f32(n.y) < P.rim)) { continue; }
      let w = mix(1.0 - f, f, vec3f(o)); let U = gridU[idx(clamp(n, vec3i(0), N - 1))]; let ww = w.x * w.y * w.z * f32((bitcast<u32>(U.w) >> a) & 1u); s += ww * U[a]; ws += ww;
    }
    r[a] = s + (1.0 - ws) * def[a];
  }
  return r;
}
fn sol(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / Nf, 0.0).x; }
/// Moves one parcel. Answers what the steps after this one need to know about it: 1 = it is fast enough to make foam, 2 = it is near the open top or the rim.
fn one(i: u32) -> u32 {
  let q0 = pos[i]; if (gone(q0)) { return 0u; } var p = place(q0); let id = q0.y >> 26u;
  let sx = comp(p, 0u); let sy = comp(p, 1u); let sz = comp(p, 2u);
  let pic = vec3f(sx.v, sy.v, sz.v);
  //#if TEX
  let old = pic - vec3f(look(difT, p, 0u).x, look(difT, p, 1u).x, look(difT, p, 2u).x);
  //#else
  let old = vec3f(sx.v0, sy.v0, sz.v0);
  //#endif
  let was = speed(vel[i]).xyz; var v = pic + P.flip * (was - old);
  // Water that left the bulk (no pressure on the faces around it) is ballistic: averaging it on the grid would make
  // droplets drag each other along and slowly pump energy into them.
  var free = 1.0 - smoothstep(0.0, 0.35, (sx.wet + sy.wet + sz.wet) / 3.0);
  if (P.tool.w > 0.0) { let pa = p - P.tool.xyz; let t = clamp(dot(pa, P.toolDir.xyz), -P.toolDir.w, P.toolDir.w); if (length(pa - P.toolDir.xyz * t) < P.tool.w) { free = 0.0; } }
  var fly = was + P.gravity.xyz * P.dt;
  if (free > 0.0 && P.cohere.x > 0.0) {
    // Surface tension of thin water in the air: every parcel is drawn to the middle of the water around it, and loses speed as
    // it runs together (only then: holding back water that moves apart would let a falling stream drag more over an edge, see tools/weir.mjs). That is what makes a sheet gather into a web of threads, and the threads into drops. The pull stops where the water is as dense as the bulk.
    let s = textureSampleLevel(cohT, smp, p / Nf, 0.0); let w = s.w / P.w0;
    if (w > 0.01) { let near = (1.0 - smoothstep(P.cohere.z, P.cohere.z + 0.4, w)) * smoothstep(0.02, 0.12, w); let o = s.xyz / s.w; let l = max(length(o), 1e-4); fly += o * (0.5 * P.h * P.cohere.x * near * P.dt); fly -= o / l * max(dot(fly - pic, o / l), 0.0) * (1.0 - exp(-P.dt * P.cohere.y)) * smoothstep(0.1, 0.4, w) * smoothstep(0.05, 0.3, l); }
  }
  v = mix(v, fly, free);
  let sp = length(v); if (sp > P.vmax) { v *= P.vmax / sp; }
  if (((i + P.frame) & 7u) == 0u) { let hit = distance(v, was + P.gravity.xyz * P.dt); if (hit > 0.5) { atomicAdd(&OH[16u + part(p)], u32(min(hit * hit, 60.0) * 8.0)); } } // for sound.js: water that is stopped hard, one parcel in eight
  // midpoint (RK2) advection through the projected, divergence-free field
  let k = P.dt / P.h; let mid = clamp(p + 0.5 * k * pic, vec3f(0.01), Nf - 0.01);
  p += k * mix(velAt(mid, pic), v, free);
  let eps = 0.02 + 0.03 * f32(hash(i) & 255u) / 255.0;
  if (P.hasSolid > 0u) {
    let d = sol(clamp(p, vec3f(0.0), Nf));
    if (d < 0.05) {
      let e = vec2f(0.5, 0.0);
      let n = normalize(vec3f(sol(p + e.xyy) - sol(p - e.xyy), sol(p + e.yxy) - sol(p - e.yxy), sol(p + e.yyx) - sol(p - e.yyx)) + vec3f(0.0, 1e-6, 0.0));
      p += n * (0.05 - d); v -= min(dot(v, n), 0.0) * n;
    }
  }
  for (var b = 0u; b < P.nBodies; b++) {
    let B = bodies[b]; let m = p * P.h; if (distance(m, B.pos.xyz) > B.he.w + 0.1 * P.h) { continue; }
    let d = bodySdf(B, m) / P.h;
    if (d < 0.05) { let n = bodyNormal(B, m); p += n * min(0.05 - d, 1.0); let rel = v - bodyVel(B, m); v -= min(dot(rel, n), 0.0) * n; }
  }
  if (P.open > 0u && p.y > Nf.y - 1.5) { // over the rim: hand it to spill.wgsl
    let j = atomicAdd(&OH[5], 1u); if (j < u32(MAXO)) { outP[j * 2u] = vec4f(p * P.h, 1.0 + f32(id) / 64.0); outP[j * 2u + 1u] = vec4f(mix(pic, v, free), 2.0 - free); pos[i] = GONE; return 0u; }
  }
  if (p.y > P.rim && (any(p.xz < vec2f(0.0)) || any(p.xz > Nf.xz))) { // over the side
    let j = atomicAdd(&OH[5], 1u); if (j < u32(MAXO)) { outP[j * 2u] = vec4f(p * P.h, 1.0 + f32(id) / 64.0); outP[j * 2u + 1u] = vec4f(mix(pic, v, free), 2.0 - free); pos[i] = GONE; return 0u; }
  }
  let lo = p < vec3f(eps); let hi = p > Nf - eps;
  v = select(v, max(v, vec3f(0.0)), lo); v = select(v, min(v, vec3f(0.0)), hi);
  p = clamp(p, vec3f(eps), Nf - eps);
  if (P.sink.w > 0.0) { // axis-aligned outlet
    if (all(abs(p - P.sink.xyz) < P.sinkExt.xyz)) { pos[i] = GONE; return 0u; }
  }
  // For fluid.js, watch: 2 = it is at the open top or the rim or will be in a tenth of a second, 1 = in three tenths.
  let r = v / P.h; var soon = 0u; if (P.open > 0u && max(p.y, p.y + r.y * 0.3) > P.rim - 1.0) { soon = select(select(0u, 4u, leaves(p + r * 0.3) || leaves(p + r * 0.2)), 8u, leaves(p) || leaves(p + r * 0.1)); }
  let ap = (1.0 - P.affDamp) * (1.0 - free);
  pos[i] = placed(p, id); vel[i] = kept(vec4f(v, sz.g.z * ap), u32(fract(f32(P.frame & 1023u) * 0.618034) * 8192.0));
  aff[i] = vec4u(pack2x16float(sx.g.xy * ap), pack2x16float(vec2f(sx.g.z, sy.g.x) * ap), pack2x16float(sy.g.yz * ap), pack2x16float(sz.g.xy * ap));
  return soon | select(0u, 1u, 0.5 * dot(v, v) > 0.999 * P.foamE.x) | select(0u, 2u, p.y > Nf.y - 9.0 || (p.y > P.rim - 3.5 && min(min(p.x, Nf.x - p.x), min(p.z, Nf.z - p.z)) < 5.0)); // 2.5 cells more than outlist.edge asks for: `shift` still moves it, next to stone by up to 2.4
}
// Most groups of 256 parcels lie in calm water or deep down. whitewater.spawn and outlist.edge leave those out: bit 0 = nothing fast, bit 1 = nothing near the rim.
var<workgroup> note: atomic<u32>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) w: vec3u, @builtin(local_invocation_index) l: u32) {
  if (g.x < CT[0]) { let f = one(g.x); if (f != 0u) { atomicOr(&note, f); } } workgroupBarrier(); if (l == 0u) { let f = atomicLoad(&note); idle[w.x] = 3u & ~f; if (f > 3u) { atomicMax(&OH[8], select(1u, 2u, f > 7u)); } }
}
//#kernel shift
//#if TEX
//#use P:u CT:r pos:rw difT:t gridR:r solidTex:t smp:s
//#else
//#use P:u CT:r pos:rw gridU:r gridR:r binA:a solidTex:t smp:s
//#endif
fn sol(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / Nf, 0.0).x; }
// Applies the density-projection displacement to positions only (adds no kinetic energy).
fn moved(i: u32, q0: vec2u) -> vec2u {
  let p0 = place(q0);
  var d: vec3f;
  for (var a = 0u; a < 3u; a++) {
//#if TEX
    var q = p0.xyz; q[a] += 0.5; d[a] = textureSampleLevel(difT, smp, q / Nf, 0.0)[a] * select(1.0, 1.0 - clamp(p0[a] - f32(N[a] - 1), 0.0, 1.0), a == 1u || p0.y - 0.5 < P.rim); // see g2p@TEX
//#else
    var q = p0.xyz - 0.5; q[a] = p0[a]; let b = floor(q); let f = q - b; let bi = vec3i(b); var s = 0.0;
    for (var k = 0u; k < 8u; k++) {
      let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = bi + vec3i(o); if (n[a] >= N[a] && (a == 1u || f32(n.y) < P.rim)) { continue; }
      let w = mix(1.0 - f, f, vec3f(o)); s += w.x * w.y * w.z * gridU[idx(clamp(n, vec3i(0), N - 1))][a];
    }
    d[a] = s;
//#endif
  }
  let l = length(d); if (l > 0.4) { d *= 0.4 / l; }
  var p = clamp(p0.xyz + d, vec3f(0.02), Nf - 0.02);
  // Pockets of rough solids smaller than a cell are invisible to the grid, so particles would pile up in them forever.
  let crowd = clamp((f32(gridR[idx(vec3i(p0.xyz)) * 2u + 1u]) - 16.0) / 32.0, 0.0, 1.0);
  if (crowd > 0.0) {
    seed = hash(i * 7u + P.frame * 2654435761u); var o = (rnd3() * 2.0 - 1.0) * crowd;
    if (P.hasSolid > 0u && sol(p) < 1.0) { let e = vec2f(0.5, 0.0); o += normalize(vec3f(sol(p + e.xyy) - sol(p - e.xyy), sol(p + e.yxy) - sol(p - e.yxy), sol(p + e.yyx) - sol(p - e.yyx)) + vec3f(0.0, 1e-5, 0.0)) * crowd; }
    let q = clamp(p + o, vec3f(0.02), Nf - 0.02); if (P.hasSolid == 0u || sol(q) > 0.05) { p = q; }
  }
  if (P.hasSolid > 0u && sol(p) < 0.03) { return q0; }
  return placed(p, q0.y >> 26u);
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= CT[0] || gone(pos[i])) { return; } let q = moved(i, pos[i]); pos[i] = q;
//#if !TEX
  // While at it, the bins of the surface (surface.bin). On phones that memory is still in use for something else (fluid.js, encodeOuter).
  let u = place(q) * 2.0; let c = min(vec3i(u), N * 2 - 1); let o = vec3u(clamp((u - vec3f(c)) * 64.0, vec3f(0.0), vec3f(63.0))); let j = u32(c.x + 2 * NX * (c.y + 2 * NY * c.z)) * 2u;
  atomicAdd(&binA[j], 0x1000000u | (o.y << 12u) | o.x); atomicAdd(&binA[j + 1u], o.z);
//#endif
}

// ============================== diagnostics ===============================================
//#kernel stats
//#use P:u CT:r pos:r vel:r stat:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x;
  if (i < CT[0] && !gone(pos[i])) {
    let v = length(speed(vel[i]).xyz); atomicMax(&stat[0], u32(v * 1000.0)); atomicAdd(&stat[6], 1u);
    atomicAdd(&stat[1], u32(min(0.5 * v * v, 4000.0) * 8.0)); atomicAdd(&stat[2], u32(place(pos[i]).y * 4.0));
  }
}
//#kernel statsGrid
//#use tiles:r flags:r r:r:f32 stat:a
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let t = tiles[wid.x]; let c = tileBase(t) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); if (!isFluid(flags[i])) { return; } let e = abs(r[tidx(t, lid)]);
  atomicAdd(&stat[3], 1u); atomicAdd(&stat[4], u32(e * 1e4)); atomicMax(&stat[5], u32(e * 1e5));
}
