//#include grid.wgsl
// Water that left the tank gets a surface of its own, on the same fine lattice as the one inside but stored in
// bricks of 8x8x8 fine cells that exist only where there is enough water. This file picks the bricks.
const QN = vec3i(QX, QY, QZ); const QOb = vec3i(QF, QG, QF); const BNi = vec3i(NX / 4, NY / 4, NZ / 4);
fn brick(q: vec3f) -> i32 { let b = vec3i(floor(q / 8.0)) + QOb; if (any(b < vec3i(0)) || any(b >= QN)) { return -1; } return b.x + QX * (b.y + QY * b.z); }
//#kernel count
//#use OH:r outArgs:rw
// Dispatch size for everything that goes through the drops in flight.
@compute @workgroup_size(1) fn main() { outArgs[0] = (min(OH[5], u32(MAXO)) + 255u) / 256u; outArgs[1] = 1u; outArgs[2] = 1u; }
//#kernel edge
//#use P:u CT:r idle:r:u32 pos:r edgeP:rw QA:a
// Water still in the tank but next to its open top or rim: it shapes the first cells outside. The solver hands water over
// a little below the top, so the outer surface takes over four cells further down, where both are complete.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) w: vec3u) {
  let i = g.x; if ((idle[w.x] & 2u) != 0u || i >= CT[0]) { return; } let p = pos[i].xyz; if (p.x < 0.0) { return; }
  let d = min(min(p.x, Nf.x - p.x), min(p.z, Nf.z - p.z)); if (p.y < Nf.y - 6.5 && (p.y < P.rim - 1.0 || d > 2.5)) { return; }
  let j = atomicAdd(&QA[0], 1u); if (j < u32(MAXE)) { edgeP[j] = vec4f(p * 2.0, 0.0); }
}
//#kernel both
//#use OH:r QA:r outArgs:rw
@compute @workgroup_size(1) fn main() { outArgs[4] = (min(OH[5], u32(MAXO)) + min(QA[0], u32(MAXE)) + 255u) / 256u; outArgs[5] = 1u; outArgs[6] = 1u; outArgs[7] = OH[8]; }
//#kernel rest
//#use P:u OH:rw outArgs:rw outBox:rw
// While no water is outside or near the rim, and with the lid on: only keep an eye on it (fluid.js, watch), and say that there is nothing to see out there.
@compute @workgroup_size(1) fn main() {
  outArgs[4] = (min(OH[5], u32(MAXO)) + 255u) / 256u; outArgs[5] = 1u; outArgs[6] = 1u; outArgs[7] = OH[8]; OH[8] = 0u;
  outBox[0] = vec4f(0.0); outBox[1] = vec4f(0.0, 0.0, 0.0, (Nf.y - select(0.0, 4.0, P.open > 0u)) * P.h);
}
//#kernel tally
//#use P:u OH:r outP:r edgeP:r QA:r QC:a
fn item(i: u32) -> vec4f { // drops in flight, then tank water that stands above the handover height; w < 0: skip
  let nO = min(OH[5], u32(MAXO)); if (i < nO) { let q = outP[i * 2u]; if (q.w <= 0.0 || outP[i * 2u + 1u].w < 0.5) { return vec4f(-1.0); } return vec4f(q.xyz * 2.0 / P.h, 1.0); }
  let e = i - nO; if (e >= min(QA[0], u32(MAXE))) { return vec4f(-1.0); } let q = edgeP[e]; return vec4f(q.xyz, select(-1.0, 1.0, q.y > Nf.y * 2.0 - 8.0));
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let q = item(g.x); if (q.w < 0.0) { return; }
  let b = brick(q.xyz); if (b >= 0) { atomicAdd(&QC[b], 1u); }
}
//#kernel mark
//#use P:u OH:r outP:r edgeP:r QA:r QC:a
// Lone drops stay sprites. Everything else needs its brick, and the neighbours that its kernel reaches into.
fn item(i: u32) -> vec4f { // drops in flight, then tank water that stands above the handover height; w < 0: skip
  let nO = min(OH[5], u32(MAXO)); if (i < nO) { let q = outP[i * 2u]; if (q.w <= 0.0 || outP[i * 2u + 1u].w < 0.5) { return vec4f(-1.0); } return vec4f(q.xyz * 2.0 / P.h, 1.0); }
  let e = i - nO; if (e >= min(QA[0], u32(MAXE))) { return vec4f(-1.0); } let q = edgeP[e]; return vec4f(q.xyz, select(-1.0, 1.0, q.y > Nf.y * 2.0 - 8.0));
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let q = item(g.x); if (q.w < 0.0) { return; }
  let p = q.xyz; let own = brick(p); if (own < 0) { return; } if ((atomicLoad(&QC[own]) & 0xffffffu) < 8u) { return; }
  let c = p * 0.5; let e = max(max(-c.x, c.x - Nf.x), max(-c.z, c.z - Nf.z)); let reach = select(2.6, 5.0, e >= 0.0 && e < 1.5 && c.y < P.rim); // films are smoothed over a wider area
  for (var k = 0u; k < 8u; k++) { let x = p + (vec3f(vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u)) * 2.0 - 1.0) * reach; let b = brick(x); if (b < 0) { continue; }
    let t = vec3i(floor(x / 8.0)); if (all(t >= vec3i(0)) && all(t < BNi) && f32(t.y * 8 + 8) < min(P.rim * 2.0, Nf.y * 2.0 - 8.0)) { continue; } // behind the glass
    atomicOr(&QC[b], 0x80000000u); }
}
//#kernel alloc
//#use QC:r outTmp:rw outList:rw QA:a QB:a
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(QX * QY * QZ)) { return; } var s = 0u;
  if ((QC[i] >> 31u) != 0u) { let k = atomicAdd(&QA[1], 1u);
    if (k < u32(MAXQ)) { s = k + 1u; outList[k] = i; let n = i32(i); let b = vec3i(n % QX, (n / QX) % QY, n / (QX * QY)); let t = b - QOb;
      if (any(t < vec3i(0)) || any(t >= BNi)) { for (var a = 0; a < 3; a++) { atomicMax(&QB[a], u32(1000 - b[a])); atomicMax(&QB[a + 3], u32(b[a] + 1)); } } } }
  outTmp[i] = s | select(0xf0000u, 0u, s > 0u);
}
//#kernel dist
//#use axis:u src:r:u32 dst:rw:u32
// Upper half of an entry: distance to the nearest brick with water, in bricks, one axis at a time. Rays use it to cross empty space.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(QX * QY * QZ)) { return; } let n = i32(i); let b = vec3i(n % QX, (n / QX) % QY, n / (QX * QY)); let e = axis.d.xyz; let st = e.x + QX * (e.y + QY * e.z); let c = dot(b, e); let N1 = dot(QN, e); var d = src[i] >> 16u;
  for (var k = 1; k < 15 && u32(k) < d; k++) { if (c + k < N1) { d = min(d, max(u32(k), src[n + k * st] >> 16u)); } if (c - k >= 0) { d = min(d, max(u32(k), src[n - k * st] >> 16u)); } }
  dst[i] = (src[i] & 0xffffu) | (d << 16u);
}
//#kernel args
//#use P:u QA:rw QB:r outBox:rw
@compute @workgroup_size(1) fn main() {
  let n = min(QA[1], u32(MAXQ)); QA[4] = n * 2u; QA[5] = 1u; QA[6] = 1u; QA[8] = n * 4u; QA[9] = 1u; QA[10] = 1u;
  let a = vec3f(1000.0 - f32(QB[0]), 1000.0 - f32(QB[1]), 1000.0 - f32(QB[2])) - vec3f(QOb); let b = vec3f(f32(QB[3]), f32(QB[4]), f32(QB[5])) - vec3f(QOb);
  outBox[0] = vec4f(a * 4.0 * P.h, select(0.0, 1.0, n > 0u && QB[3] > 0u)); outBox[1] = vec4f(b * 4.0 * P.h, (Nf.y - select(0.0, 4.0, P.open > 0u)) * P.h); // w: where the surface inside the tank ends
}
