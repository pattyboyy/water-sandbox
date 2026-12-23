//#include grid.wgsl
// Water that left the tank gets a surface of its own, on the same fine lattice as the one inside but stored in
// bricks of 8x8x8 fine cells that exist only where there is enough water. This file picks the bricks.
//#include brick.wgsl
//#kernel edge
//#use P:u CT:r idle:r:u32 pos:r edgeP:rw QA:a QC:a
// Water still in the tank but next to its open top or rim: it shapes the first cells outside. The solver hands water over
// a little below the top, so the outer surface takes over four cells further down, where both are complete. What stands above that
// counts for its block (QC), like the drops in flight (spill.cloud).
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) w: vec3u) {
  let i = g.x; if ((idle[w.x] & 2u) != 0u || i >= CT[0] || gone(pos[i])) { return; } let p = place(pos[i]);
  let d = min(min(p.x, Nf.x - p.x), min(p.z, Nf.z - p.z)); if (p.y < Nf.y - 6.5 && (p.y < P.rim - 1.0 || d > 2.5)) { return; }
  let j = atomicAdd(&QA[0], 1u); if (j < u32(MAXE)) { edgeP[j] = vec4f(p * 2.0, 0.0); if (p.y > Nf.y - 4.0) { let b = brick(p * 2.0); if (b >= 0) { atomicAdd(&QC[b], 1u); } } }
}
//#kernel both
//#use OH:rw QA:r outArgs:rw
// Dispatch sizes for everything that goes through the drops in flight, and for those that also look at the water next to the rim.
@compute @workgroup_size(1) fn main() { let n = min(OH[5], u32(MAXO)); outArgs[0] = (n + 255u) / 256u; outArgs[1] = 1u; outArgs[2] = 1u; outArgs[4] = (n + min(QA[0], u32(MAXE)) + 255u) / 256u; outArgs[5] = 1u; outArgs[6] = 1u; outArgs[7] = OH[8]; OH[12] = 0u; OH[13] = 1u; } // the last two: outer.hide lists the drops to draw
//#kernel rest
//#use P:u OH:rw outArgs:rw outBox:rw
// While no water is outside or near the rim, and with the lid on: only keep an eye on it (fluid.js, watch), and say that there is nothing to see out there.
@compute @workgroup_size(1) fn main() {
  let n = (min(OH[5], u32(MAXO)) + 255u) / 256u; outArgs[0] = n; outArgs[1] = 1u; outArgs[2] = 1u; outArgs[4] = n; outArgs[5] = 1u; outArgs[6] = 1u; outArgs[7] = OH[8]; OH[8] = 0u; OH[12] = 0u; OH[13] = 1u;
  outBox[0] = vec4f(0.0); outBox[1] = vec4f(0.0, 0.0, 0.0, (Nf.y - select(0.0, 4.0, P.open > 0u)) * P.h);
}
//#kernel mark
//#use P:u OH:r outP:r edgeP:r QA:r QC:rw:u32
// Lone drops stay sprites. Everything else needs its brick, and the neighbours that its kernel reaches into.
fn item(i: u32) -> vec4f { // drops in flight, then tank water that stands above the handover height; w < 0: skip
  let nO = min(OH[5], u32(MAXO)); if (i < nO) { let q = outP[i * 2u]; if (q.w <= 0.0 || outP[i * 2u + 1u].w < 0.5) { return vec4f(-1.0); } return vec4f(q.xyz * 2.0 / P.h, 1.0); }
  let e = i - nO; if (e >= min(QA[0], u32(MAXE))) { return vec4f(-1.0); } let q = edgeP[e]; return vec4f(q.xyz, select(-1.0, 1.0, q.y > Nf.y * 2.0 - 8.0));
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let q = item(g.x); if (q.w < 0.0) { return; }
  let p = q.xyz; let own = brick(p); if (own < 0) { return; } if (QC[own] < 8u) { return; }
  let c = p * 0.5; let e = max(max(-c.x, c.x - Nf.x), max(-c.z, c.z - Nf.z)); let reach = select(2.6, 5.0, e >= 0.0 && e < 1.5 && c.y < P.rim); // films are smoothed over a wider area
  let lo = max(vec3i(floor((p - reach) / 8.0)), -QOb); let hi = min(vec3i(floor((p + reach) / 8.0)), QN - 1 - QOb); // for a film that is up to three bricks to a side: the one in the middle must not be left out
  for (var z = lo.z; z <= hi.z; z++) { for (var y = lo.y; y <= hi.y; y++) { for (var x = lo.x; x <= hi.x; x++) {
    let t = vec3i(x, y, z); if (all(t >= vec3i(0)) && all(t < BNi) && f32(t.y * 8 + 8) < min(P.rim * 2.0, Nf.y * 2.0 - 8.0)) { continue; } // behind the glass
    let c = t + QOb; QC[QX * QY * QZ + c.x + QX * (c.y + QY * c.z)] = 1u; } } } // the second half of the list. Not atomically: whoever writes here writes the same, and a quarter of a million drops that wait for each other take five times as long
}
//#kernel alloc
//#use QC:r outTmp:rw outIdx:rw:u32 outList:rw QA:a
// outer.smooth takes back the zero in the upper half where a block turns out to hold no surface: that is only known at the end.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(QX * QY * QZ)) { return; } var s = 0u;
  if (QC[u32(QX * QY * QZ) + i] != 0u) { let k = atomicAdd(&QA[1], 1u); if (k < u32(MAXQ)) { s = k + 1u; outList[k] = i; } }
  outTmp[i] = s | select(0xf0000u, 0u, s > 0u); outIdx[i] = s;
}
//#kernel dist
//#use axis:u src:r:u32 dst:rw:u32
//#if FIRST
//#use P:u QB:r outBox:rw
fn frame() { // the box around the blocks with water
  let a = vec3f(1000.0 - f32(QB[0]), 1000.0 - f32(QB[1]), 1000.0 - f32(QB[2])) - vec3f(QOb); let b = vec3f(f32(QB[3]), f32(QB[4]), f32(QB[5])) - vec3f(QOb);
  outBox[0] = vec4f(a * 4.0 * P.h, select(0.0, 1.0, QB[3] > 0u)); outBox[1] = vec4f(b * 4.0 * P.h, (Nf.y - select(0.0, 4.0, P.open > 0u)) * P.h); // w: where the surface inside the tank ends
}
//#else
fn frame() {}
//#endif
// Upper half of an entry: distance to the nearest block with a surface in it, in blocks, one axis at a time. Rays use it to cross empty space, and more than half of all blocks
// are empty: only drops fly there, or none at all, and a neighbour's water reaches in.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i == 0u) { frame(); } if (i >= u32(QX * QY * QZ)) { return; } let n = i32(i); let b = vec3i(n % QX, (n / QX) % QY, n / (QX * QY)); let e = axis.d.xyz; let st = e.x + QX * (e.y + QY * e.z); let c = dot(b, e); let N1 = dot(QN, e); var d = src[i] >> 16u;
  for (var k = 1; k < 15 && u32(k) < d; k++) { if (c + k < N1) { d = min(d, max(u32(k), src[n + k * st] >> 16u)); } if (c - k >= 0) { d = min(d, max(u32(k), src[n - k * st] >> 16u)); } }
  dst[i] = (src[i] & 0xffffu) | (d << 16u);
}
