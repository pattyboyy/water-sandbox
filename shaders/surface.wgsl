//#include grid.wgsl
//#include sdf.wgsl
// Liquid surface: particles are binned on a 2x finer grid with sub-cell moments, convolved with a
// smooth kernel, and turned into a Zhu-Bridson style signed distance |x - mean(x)| - r.
const FN = vec3i(NX * 2, NY * 2, NZ * 2);
const BN = vec3i(NX / 4, NY / 4, NZ / 4);
fn fidx(c: vec3i) -> u32 { return u32(c.x + FN.x * (c.y + FN.y * c.z)); }
fn bidx(c: vec3i) -> u32 { return u32(c.x + BN.x * (c.y + BN.y * c.z)); }
fn fineCell(tile: u32, sub: u32, lid: vec3u) -> vec3i {
  return tileBase(tile) * 2 + vec3i(vec3u(sub & 1u, (sub >> 1u) & 1u, sub >> 2u) * vec3u(8u, 8u, 4u) + lid);
}
//#kernel args
//#use tileArgs:r surfArgs:rw
@compute @workgroup_size(1) fn main() { surfArgs[0] = tileArgs[28]; surfArgs[1] = 8u; surfArgs[2] = 1u; } // eight blocks per tile as a second dimension: a GPU silently skips an indirect dispatch of more than 65535 groups along one
//#kernel bin
//#use CT:r pos:r binA:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= CT[0]) { return; } let q = pos[i].xyz * 2.0; if (q.x < 0.0) { return; }
  let c = min(vec3i(q), FN - 1); let o = vec3u(clamp((q - vec3f(c)) * 64.0, vec3f(0.0), vec3f(63.0))); let j = fidx(c) * 2u;
  atomicAdd(&binA[j], 0x1000000u | (o.y << 12u) | o.x); atomicAdd(&binA[j + 1u], o.z);
}
//#kernel look
//#use binA:r blkSeen:rw
// Phones, first half: what lies in each block of 4 x 4 x 4 cells? Bit 8: any water. Bits 0 to 7: an eighth of the block with a gap, that is a cell-sized window with fewer than two parcels.
var<workgroup> cnt: array<u32, 729>; var<workgroup> gaps: atomic<u32>; var<workgroup> some: atomic<u32>;
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b = vec3i(wid); for (var k = l; k < 729u; k += 64u) { let o = vec3u(k % 9u, (k / 9u) % 9u, k / 81u); let n = binA[fidx(min(b * 8 + vec3i(o), FN - 1)) * 2u] >> 24u; cnt[k] = n; if (n > 0u && all(o < vec3u(8u))) { atomicStore(&some, 1u); } }
  if (workgroupUniformLoad(&some) == 0u) { if (l == 0u) { blkSeen[bidx(b)] = 255u; } return; } var m = 0u;
  for (var k = l; k < 512u; k += 64u) {
    let c = vec3u(k & 7u, (k >> 3u) & 7u, k >> 6u); let j = c.x + 9u * (c.y + 9u * c.z);
    if (cnt[j] + cnt[j + 1u] + cnt[j + 9u] + cnt[j + 10u] + cnt[j + 81u] + cnt[j + 82u] + cnt[j + 90u] + cnt[j + 91u] < 2u) { m |= 1u << ((c.x >> 2u) | ((c.y >> 2u) << 1u) | ((c.z >> 2u) << 2u)); }
  }
  if (m != 0u) { atomicOr(&gaps, m); } workgroupBarrier(); if (l == 0u) { blkSeen[bidx(b)] = atomicLoad(&gaps) | 256u; }
}
//#kernel kind
//#use P:u blkSeen:r blkKind:rw sA:w sB:w phiTex:w phiTmp:w
// Second half: 1 near the surface, the only blocks the kernels below work on; 2 air with no water within four cells; 3 water without a gap within two cells.
// Air and deep water look the same everywhere, so they are filled in once, when a block becomes one of them.
var<workgroup> fill: u32;
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b = vec3i(wid);
  if (l == 0u) {
    var near = false; var deep = f32(b.y + 1) * 4.0 <= P.rim - 1.0 && b.y + 1 < BN.y; // the lip at the open edge is shaped cell by cell
    for (var k = 0; k < 27; k++) {
      let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; let n = b + o; if (any(n < vec3i(0)) || any(n >= BN)) { continue; } let v = blkSeen[bidx(n)]; near = near || v > 255u;
      let m = select(select(255u, 0xaau, o.x < 0), 0x55u, o.x > 0) & select(select(255u, 0xccu, o.y < 0), 0x33u, o.y > 0) & select(select(255u, 0xf0u, o.z < 0), 0x0fu, o.z > 0); /* the eighths that touch this block */ if ((v & m) != 0u) { deep = false; }
    }
    let now = select(select(2u, 1u, near), 3u, deep); let i = bidx(b); if (now != blkKind[i]) { blkKind[i] = now; fill = now; }
  }
  let f = workgroupUniformLoad(&fill); if (f < 2u) { return; }
  for (var k = 0u; k < 8u; k++) {
    let c = b * 8 + vec3i(lid + vec3u(0u, 0u, k)); let s = vec4f(0.0, 0.0, 0.0, select(0.0, P.w0, f == 3u)); let d = vec4f(select(2.5, (0.62 - 1.0) * 2.6, f == 3u), 0.0, 0.0, 0.0); // as in phi, for water of the usual density
    textureStore(sA, c, s); textureStore(sB, c, s); textureStore(phiTex, c, d); textureStore(phiTmp, c, d);
  }
}
//#kernel gather
//#if BLOCKS
//#use blkKind:r binA:r out:w
const HZ = 10u; const GT = 64u;
//#else
//#use bandTiles:r binA:r out:w
const HZ = 6u; const GT = 256u;
//#endif
var<workgroup> hood: array<vec2u, 100u * HZ>; // the cells of this group and one more on every side: middle of the parcels in each in 16 bits per axis, and how many. Read once, not by every cell that needs them
fn load(at: vec3i, l: u32) {
  for (var k = l; k < 100u * HZ; k += GT) {
    let n = at + vec3i(vec3u(k % 10u, (k / 10u) % 10u, k / 100u)) - 1; let m = clamp(n, vec3i(0), FN - 1); let j = fidx(m) * 2u; let a = binA[j]; if (a == 0u) { hood[k] = vec2u(0u); continue; }
    let cnt = f32(a >> 24u); let q = (vec3f(vec3u(a & 0xfffu, (a >> 12u) & 0xfffu, binA[j + 1u])) / 64.0 + 0.5 / 64.0 * cnt) / cnt;
    let r = select(q, 1.0 - q, n != m); hood[k] = vec2u(pack2x16unorm(r.xy), (pack2x16unorm(vec2f(r.z, 0.0)) << 16u) | (a >> 24u)); // mirror across tank walls
  }
  workgroupBarrier();
}
fn one(c: vec3i, g: vec3u) { // g: the cell within the group
  var W = 0.0; var M = vec3f(0.0); let i0 = g.x + 10u * (g.y + 10u * g.z);
  for (var oz = 0u; oz < 3u; oz++) { for (var oy = 0u; oy < 3u; oy++) { for (var ox = 0u; ox < 3u; ox++) {
    let e = hood[i0 + ox + 10u * (oy + 10u * oz)]; if (e.y == 0u) { continue; } let cnt = f32(e.y & 0xffffu);
    let r = vec3f(f32(ox), f32(oy), f32(oz)) - 1.5 + vec3f(unpack2x16unorm(e.x), f32(e.y >> 16u) / 65535.0); let d2 = dot(r, r) / 2.25; if (d2 >= 1.0) { continue; }
    let w = (1.0 - d2) * (1.0 - d2) * (1.0 - d2) * cnt; W += w; M += w * r;
  } } }
  textureStore(out, c, vec4f(M, W));
}
//#if BLOCKS
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } load(b * 8, l); for (var k = 0u; k < 8u; k += 1u) { let q = lid + vec3u(0u, 0u, k); one(b * 8 + vec3i(q), q); } // a whole block per group
}
//#else
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let at = fineCell(bandTiles[wid.x], wid.y, vec3u(0u)); if (at.z >= FN.z) { return; } load(at, l); let c = at + vec3i(lid); if (any(c >= FN)) { return; } one(c, lid);
}
//#endif
//#kernel blur
//#if BLOCKS
//#use blkKind:r src:t axis:u out:w
//#else
//#use bandTiles:r src:t axis:u out:w
//#endif
fn one(c: vec3i) {
  let e = axis.d.xyz; let ef = vec3f(e); var s = textureLoad(src, c, 0) * 2.0;
  for (var k = -1; k <= 1; k += 2) {
    let n = c + e * k; let m = clamp(n, vec3i(0), FN - 1); var q = textureLoad(src, m, 0);
    if (any(n != m)) { q = vec4f(q.xyz * (1.0 - 2.0 * ef), q.w); }
    s += vec4f(q.xyz + ef * f32(k) * q.w, q.w);
  }
  textureStore(out, c, s * 0.25);
}
//#if BLOCKS
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } for (var k = 0; k < 8; k += 4) { one(b * 8 + vec3i(lid) + vec3i(0, 0, k)); } // a whole block per group
}
//#else
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = fineCell(bandTiles[wid.x], wid.y, lid); if (any(c >= FN)) { return; } one(c);
}
//#endif
//#kernel blur3
//#use blkKind:r src:t smp:s out:w
// Phones: the three blurs in one go. Eight looks halfway between the cells, each the mean of eight of them, add up to the same weights.
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } let i = 1.0 / vec3f(FN);
  for (var z = 0; z < 8; z++) {
    let c = b * 8 + vec3i(lid) + vec3i(0, 0, z); let q = vec3f(c) + 0.5; var s = vec4f(0.0); var g = vec3f(0.0);
    for (var k = 0; k < 8; k++) { let o = vec3f(f32(k & 1), f32((k >> 1) & 1), f32(k >> 2)) - 0.5; let v = textureSampleLevel(src, smp, (q + o) * i, 0.0); s += v; g += o * v.w; }
    s = vec4f(s.xyz + g * 2.0, s.w) * 0.125; let lo = c == vec3i(0); let hi = c == FN - 1;
    if (any(lo) || any(hi)) { for (var a = 0; a < 3; a++) { if (!lo[a] && !hi[a]) { continue; } // beyond a wall lies the mirror image, but the sampler repeats the cell as it is
      var m = 0.0; for (var k = 0; k < 4; k++) { var o = vec3f(0.0); o[(a + 1) % 3] = f32(k & 1) - 0.5; o[(a + 2) % 3] = f32(k >> 1) - 0.5; m += textureSampleLevel(src, smp, (q + o) * i, 0.0)[a]; } s[a] -= m * 0.125; } }
    textureStore(out, c, s);
  }
}
//#kernel phiClear
//#use phiTex:w phiTmp:w
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u) { textureStore(phiTex, g, vec4f(2.5, 0.0, 0.0, 0.0)); textureStore(phiTmp, g, vec4f(2.5, 0.0, 0.0, 0.0)); }
//#kernel phi
//#if BLOCKS
//#use P:u blkKind:r src:t solidTex:t smp:s bodies:u outIdx:r phiQi:r out:w
//#else
//#use P:u bandTiles:r src:t solidTex:t smp:s bodies:u outIdx:r phiQi:r out:w
//#endif
fn outside(q: vec3i) -> f32 { // the surface just outside, from outer.wgsl
  let g = q + vec3i(QF, QG, QF) * 8; let b = g >> vec3u(3u); if (any(b < vec3i(0)) || any(b >= vec3i(QX, QY, QZ))) { return 2.5; } let s = outIdx[u32(b.x + QX * (b.y + QY * b.z))] & 0xffffu; if (s == 0u) { return 2.5; }
  let l = g & vec3i(7); return phiQi[(s - 1u) * 512u + u32(l.x + 8 * (l.y + 8 * l.z))];
}
fn sol(q: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, q / vec3f(FN), 0.0).x * 2.0; }
fn dens(w: f32) -> f32 { return (0.62 - w / P.w0) * 2.6; }
fn mw(c: vec3i) -> f32 { return textureLoad(src, clamp(c, vec3i(0), FN - 1), 0).w; }
/// Thin sheets and strands: a round kernel tears them into grid-sized lumps, so find the direction in which the
/// water is thin and gather only across the others (anisotropic kernels, after Yu and Turk 2013). The negative
/// Hessian of log(density) is large along the thin direction, both inside a sheet and beside it.
fn sheet(c: vec3i, q: vec3f, s: vec4f, d0: f32) -> f32 {
  let X = vec3i(1, 0, 0); let Y = vec3i(0, 1, 0); let Z = vec3i(0, 0, 1); let W = s.w;
  let xp = mw(c + X); let xm = mw(c - X); let yp = mw(c + Y); let ym = mw(c - Y); let zp = mw(c + Z); let zm = mw(c - Z);
  let g = vec3f(xp - xm, yp - ym, zp - zm) * 0.5 / W;
  let xy = (mw(c + X + Y) + mw(c - X - Y) - mw(c + X - Y) - mw(c - X + Y)) * 0.25 / W; let xz = (mw(c + X + Z) + mw(c - X - Z) - mw(c + X - Z) - mw(c - X + Z)) * 0.25 / W; let yz = (mw(c + Y + Z) + mw(c - Y - Z) - mw(c + Y - Z) - mw(c - Y + Z)) * 0.25 / W;
  let dg = vec3f(xp + xm, yp + ym, zp + zm) / W - 2.0;
  let A = mat3x3f(vec3f(g.x * g.x - dg.x, g.x * g.y - xy, g.x * g.z - xz), vec3f(g.x * g.y - xy, g.y * g.y - dg.y, g.y * g.z - yz), vec3f(g.x * g.z - xz, g.y * g.z - yz, g.z * g.z - dg.z));
  var B = A + mat3x3f(vec3f(0.3, 0.0, 0.0), vec3f(0.0, 0.3, 0.0), vec3f(0.0, 0.0, 0.3)); for (var k = 0; k < 4; k++) { B = B * B; B = B * (1.0 / max(abs(B[0].x) + abs(B[1].y) + abs(B[2].z), 1e-9)); }
  var n = B[0]; if (dot(B[1], B[1]) > dot(n, n)) { n = B[1]; } if (dot(B[2], B[2]) > dot(n, n)) { n = B[2]; } let nl = dot(n, n); if (!(nl > 1e-12)) { return d0; } n *= inverseSqrt(nl);
  let kn = dot(n, A * n); if (kn < 0.15) { return d0; } let inv = 1.0 / vec3f(FN);
  var hi = W; for (var k = 0; k < 4; k++) { hi = max(hi, textureSampleLevel(src, smp, (q + n * array<f32, 4>(1.6, -1.6, 3.2, -3.2)[k]) * inv, 0.0).w); } hi /= P.w0; let thin = 1.0 - smoothstep(0.42, 0.66, hi); if (thin <= 0.0) { return d0; }
  let t = normalize(cross(n, select(vec3f(1.0, 0.0, 0.0), vec3f(0.0, 1.0, 0.0), abs(n.x) > 0.7))); let b = cross(n, t); var m = s; var gs = 1.0;
  for (var k = 0; k < 12; k++) {
    let a = f32(k) * 1.0471976 + select(0.0, 0.5235988, k > 5); let e = t * cos(a) + b * sin(a); let flat_ = clamp(1.0 - 1.6 * dot(e, A * e) / kn, 0.0, 1.0); if (flat_ <= 0.0) { continue; }
    let o = e * select(1.8, 3.4, k > 5); let f = textureSampleLevel(src, smp, (q + o) * inv, 0.0); let w = flat_ * select(0.8, 0.45, k > 5); m += w * vec4f(f.xyz + o * f.w, f.w); gs += w;
  }
  let w = m.w / gs; let l = m.xyz / m.w; let ln = dot(l, n); let lt = l - n * ln; let bulk = smoothstep(0.24, 0.58, w);
  let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, w)) * bulk - 1.2 * (1.0 - bulk);
  return mix(d0, min(sqrt(ln * ln + 0.12 * dot(lt, lt)) - r, 2.5), thin * min((gs - 1.0) * 0.5, 1.0));
}
/// How well this water hangs together with more water around it: 0 for a flake or lump about one grid cell wide, 1 from a strand upwards.
/// Surface tension and air tear such lumps into drops within milliseconds, so they are drawn as drops instead (kernel drops).
fn holds(q: vec3f) -> f32 {
  var n = 0.0; let inv = 1.0 / vec3f(FN);
  for (var k = 0; k < 14; k++) {
    var o = vec3f(f32((k & 1) * 2 - 1), f32((k & 2) - 1), f32((k & 4) / 2 - 1)) * 2.6; if (k > 7) { o = vec3f(0.0); o[(k - 8) >> 1u] = f32((k & 1) * 2 - 1) * 4.5; }
    var x = q + o; x = select(x, -x, x < vec3f(0.0)); x = select(x, 2.0 * vec3f(FN) - x, x > vec3f(FN)); n += smoothstep(0.12, 0.45, textureSampleLevel(src, smp, x * inv, 0.0).w);
  }
  return smoothstep(0.5, 2.2, n);
}
/// Water lying thinly on a rock or an object. A blob around each particle would be a lump of a grid cell, so draw as much height as there is
/// water: the density summed outwards from the surface. sd is the distance from the surface and n its normal, in fine cells.
fn lies(d: f32, sd: f32, q: vec3f, n: vec3f) -> f32 {
  let o = q - n * sd; let i = 1.0 / vec3f(FN); var w: array<f32, 5>; for (var k = 0; k < 5; k++) { w[k] = min(textureSampleLevel(src, smp, (o + n * (0.75 + f32(k))) * i, 0.0).w / P.w0, 1.0); }
  let low = 1.3 * w[0] + 1.1 * w[1]; let m = low + w[2] + w[3] + w[4]; let on = smoothstep(0.25, 0.5, low / (m + 1e-3)) * (1.0 - smoothstep(1.5, 3.2, m)); // the first samples miss the part of the kernel that lies in the surface
  return mix(d, min(sd - 0.75 * max(m - 0.22, -1.0) * (0.45 + 0.35 * min(m, 1.6)), 2.5), on); // thin water has run off further than particles can: it drains with the cube of its thickness
}
fn one(c: vec3i) {
  let s = textureLoad(src, c, 0); var d = 2.5; let q = vec3f(c) + 0.5;
  if (s.w > 1e-3) {
    let bulk = smoothstep(0.5, 1.1, s.w); // stray particles are drawn as droplets instead (kernel drops)
    let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, s.w)) * bulk - 1.2 * (1.0 - bulk);
    d = min(length(s.xyz / s.w) - r, 2.5); // moment distance: keeps thin sheets
    d = min(d, dens(s.w));  // density test: solid interior
    if (P.sheets > 0u && s.w > 0.05 && s.w < 0.75 * P.w0) { d = sheet(c, q, s, d); }
    if (P.sheets > 0u && d < 1.0 && s.w < 1.1 * P.w0) { d = min(d + 2.2 * (1.0 - holds(q)), 2.5); }
  }
  // Particles cannot enter solids, so the density fades next to them. Continue the liquid into the solid from
  // just outside, which closes the gap on wetted rocks and objects.
  if (P.hasSolid > 0u) {
    let sd = sol(q); if (sd < 4.5 && sd > -2.5) { let e = vec2f(1.0, 0.0); let n = normalize(vec3f(sol(q + e.xyy) - sol(q - e.xyy), sol(q + e.yxy) - sol(q - e.yxy), sol(q + e.yyx) - sol(q - e.yyx)) + vec3f(0.0, 1e-5, 0.0));
      if (sd < 1.6) { d = min(d, max(dens(textureSampleLevel(src, smp, (q + n * (1.6 - sd)) / vec3f(FN), 0.0).w * 1.12), -1.0)); } d = lies(d, sd, q, n); }
  }
  let m = q * 0.5 * P.h;
  for (var k = 0u; k < P.nBodies; k++) {
    if (distance(m, bodies[k].pos.xyz) > bodies[k].he.w + 2.3 * P.h) { continue; } let sd = bodySdf(bodies[k], m) / P.h * 2.0;
    if (sd < 4.5 && sd > -2.5) { let n = bodyNormal(bodies[k], m); if (sd < 1.6) { d = min(d, max(dens(textureSampleLevel(src, smp, (q + n * (1.6 - sd)) / vec3f(FN), 0.0).w * 1.12), -1.0)); } d = lies(d, sd, q, n); }
  }
  if (q.y * 0.5 > P.rim - 1.0) { // no glass up here: water that stands over the edge ends in a rounded lip, unless it runs on outside
    let e = min(min(q.x, f32(FN.x) - q.x), min(q.z, f32(FN.z) - q.z)); var o = c; if (e == q.x) { o.x = -1; } else if (e == f32(FN.x) - q.x) { o.x = FN.x; } else if (e == q.z) { o.z = -1; } else { o.z = FN.z; }
    let runs = smoothstep(0.6, -0.2, min(outside(o), outside(o - vec3i(0, 1, 0)))); let lip = mix(-9.0, 0.7 - e, smoothstep(P.rim - 1.0, P.rim + 0.5, q.y * 0.5) * (1.0 - runs));
    let k = max(3.0 - abs(d - lip), 0.0) / 3.0; d = min(max(d, lip) + k * k * 0.75, 2.5);
  }
  textureStore(out, c, vec4f(d, 0.0, 0.0, 0.0));
}
//#if BLOCKS
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } for (var k = 0; k < 8; k++) { one(b * 8 + vec3i(lid) + vec3i(0, 0, k)); } // a whole block per group
}
//#else
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = fineCell(bandTiles[wid.x], wid.y, lid); if (any(c >= FN)) { return; } one(c);
}
//#endif
//#kernel drops
//#use CT:r P:u bodies:u solidTex:t pos:r src:t phiT:t smp:s dropIdx:rw DA:a mistA:a
// Lists particles too isolated to form a surface; the renderer splits each into a few refracting droplets.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= CT[0]) { return; } let p = pos[i].xyz; if (p.x < 0.0) { return; }
  let e = textureSampleLevel(phiT, smp, p / Nf, 0.0).x; if (e <= 0.15) { return; } /* well inside: nothing below could change that */ let w = textureSampleLevel(src, smp, p / Nf, 0.0).w; let hug = smoothstep(0.4, 0.9, w);
  let a = smoothstep(mix(0.15, 0.5, hug), mix(0.7, 1.2, hug), e) * max(1.0 - smoothstep(1.0, 1.8, w), smoothstep(0.9, 1.4, e)); if (a < 0.02) { return; } // outside the drawn surface; what only just sticks out of a thick stream belongs to it
  if (P.hasSolid > 0u && textureSampleLevel(solidTex, smp, p / Nf, 0.0).x < 1.1) { return; } for (var k = 0u; k < P.nBodies; k++) { let m = p * P.h; if (distance(m, bodies[k].pos.xyz) < bodies[k].he.w + P.h && bodySdf(bodies[k], m) < 1.1 * P.h) { return; } } // part of the film on a surface
  let x = p * 0.5 - 0.5; let b = floor(x); let f = x - b;
  for (var k = 0u; k < 8u; k++) { let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = clamp(vec3i(b) + vec3i(o), vec3i(0), N / 2 - 1); let v = mix(1.0 - f, f, vec3f(o)); atomicAdd(&mistA[u32(n.x + N.x / 2 * (n.y + N.y / 2 * n.z))], u32(a * v.x * v.y * v.z * 256.0)); }
  let j = atomicAdd(&DA[1], 1u); if (j < u32(MAXW)) { dropIdx[j] = i | (u32(a * 255.0) << 24u); }
}
//#kernel dropsEnd
//#use DA:rw
@compute @workgroup_size(1) fn main() { DA[0] = 3u * SHOWN; DA[1] = min(DA[1], u32(MAXW)); DA[2] = 0u; DA[3] = 0u; }
//#kernel mist
//#if DROPS
//#use mistA:r:u32 foamB:rw DA:rw out:w
//#else
//#use mistA:r:u32 foamB:rw out:w
//#endif
// Droplets per coarse cell, for sunlight, reflections and refractions. Marks the bricks that rays must not skip.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
//#if DROPS
  if (all(g == vec3u(0u))) { DA[0] = 3u * SHOWN; DA[1] = min(DA[1], u32(MAXW)); DA[2] = 0u; DA[3] = 0u; } // dropsEnd, without a step of its own
//#endif
  let H = vec3u(N) / 2u; if (any(g >= H)) { return; } var v = 0u;
  for (var k = 0; k < 27; k++) { let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; let n = clamp(vec3i(g) + o, vec3i(0), vec3i(H) - 1); v += mistA[u32(n.x + N.x / 2 * (n.y + N.y / 2 * n.z))] * u32((2 - abs(o.x)) * (2 - abs(o.y)) * (2 - abs(o.z))); }
  v /= 64u; textureStore(out, g, vec4f(f32(v) / 256.0, 0.0, 0.0, 0.0)); if (v > 6u) { foamB[bidx(vec3i(g) / 2)] = 1u; }
}
//#kernel smooth2
//#use blkKind:r src:t out:w
// Phones: the kernel below twice in one go, on a copy of the block and its surroundings.
var<workgroup> box: array<f32, 1728>;
fn cell(k: u32, n: u32) -> vec3i { return vec3i(vec3u(k % n, (k / n) % n, k / (n * n))); }
fn even(c: vec3i, lo3: vec3i, hi3: vec3i) -> f32 {
  let p = box[c.x + 12 * (c.y + 12 * c.z)]; if (p > 2.4 || p < -1.6) { return p; } var s = 0.0; var lo = 9.0; let a = max(c - 1, lo3); let b = min(c + 1, hi3); let Y = vec3i(a.y, c.y, b.y) * 12; let Z = vec3i(a.z, c.z, b.z) * 144; let g = vec3f(1.0, 2.0, 1.0);
  for (var z = 0; z < 3; z++) { for (var y = 0; y < 3; y++) { let r = Y[y] + Z[z]; let q = vec3f(box[r + a.x], box[r + c.x], box[r + b.x]); s += dot(q, g) * g[y] * g[z]; lo = min(lo, min(q.x, min(q.y, q.z))); } }
  return mix(p, s / 64.0, smoothstep(-0.35, -0.85, lo));
}
@compute @workgroup_size(8, 8, 1) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } let at = b * 8 - 2; let lo3 = max(-at, vec3i(0)); let hi3 = min(FN - 1 - at, vec3i(11));
  for (var k = l; k < 1728u; k += 64u) { box[k] = textureLoad(src, clamp(at + cell(k, 12u), vec3i(0), FN - 1), 0).x; } workgroupBarrier();
  var t: array<f32, 16>; for (var k = l; k < 1000u; k += 64u) { let c = cell(k, 10u) + 1; if (all(c == clamp(c, lo3, hi3))) { t[k >> 6u] = even(c, lo3, hi3); } } workgroupBarrier();
  for (var k = l; k < 1000u; k += 64u) { let c = cell(k, 10u) + 1; box[c.x + 12 * (c.y + 12 * c.z)] = t[k >> 6u]; } workgroupBarrier();
  for (var z = 0; z < 8; z++) { let g = vec3i(lid) + vec3i(0, 0, z); textureStore(out, b * 8 + g, vec4f(even(g + 2, lo3, hi3), 0.0, 0.0, 0.0)); }
}
//#kernel smooth
//#if BLOCKS
//#use blkKind:r src:t out:w
//#else
//#use bandTiles:r src:t out:w
//#endif
// Curvature flow on the bulk surface: removes particle-scale bumps, leaves small drops alone.
fn one(c: vec3i) {
  let p = textureLoad(src, c, 0).x; if (p > 2.4 || p < -1.6) { textureStore(out, c, vec4f(p)); return; }
  var s = 0.0; var lo = 9.0;
  for (var k = 0; k < 27; k++) {
    let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; let w = f32((2 - abs(o.x)) * (2 - abs(o.y)) * (2 - abs(o.z)));
    let q = textureLoad(src, clamp(c + o, vec3i(0), FN - 1), 0).x; s += q * w; lo = min(lo, q);
  }
  s /= 64.0; textureStore(out, c, vec4f(mix(p, s, smoothstep(-0.35, -0.85, lo)), 0.0, 0.0, 0.0));
}
//#if BLOCKS
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let b = vec3i(wid); if (blkKind[bidx(b)] != 1u) { return; } for (var k = 0; k < 8; k += 4) { one(b * 8 + vec3i(lid) + vec3i(0, 0, k)); } // a whole block per group
}
//#else
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = fineCell(bandTiles[wid.x], wid.y, lid); if (any(c >= FN)) { return; } one(c);
}
//#endif
//#kernel bricks
//#if BLOCKS
//#use src:t foamB:r blkKind:r bricksA:rw
//#else
//#use src:t foamB:r bricksA:rw
//#endif
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let b = vec3i(g); if (any(b >= BN)) { return; } var lo = 9.0; var hi = -9.0;
//#if BLOCKS
  let kd = blkKind[bidx(b)]; if (kd > 1u) { bricksA[bidx(b)] = select(15u, 15u << 8u, kd == 3u) | (select(15u, 0u, foamB[bidx(b)] != 0u) << 16u); return; }
//#endif
  for (var z = -1; z <= 8; z++) { for (var y = -1; y <= 8; y++) { for (var x = -1; x <= 8; x++) {
    let p = textureLoad(src, clamp(b * 8 + vec3i(x, y, z), vec3i(0), FN - 1), 0).x; lo = min(lo, p); hi = max(hi, p);
  } } }
  bricksA[bidx(b)] = select(0u, 15u, lo > 0.02) | (select(0u, 15u, hi < -0.02) << 8u) | (select(15u, 0u, foamB[bidx(b)] != 0u) << 16u);
}
//#kernel brickDist
//#use axis:u src:r:u32 dst:rw:u32
// Separable Chebyshev distance to the nearest brick that is not pure air / not pure water.
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let b = vec3i(g); if (any(b >= BN)) { return; } var a = 15; var w = 15; var f = 15;
  for (var k = -15; k <= 15; k++) {
    let n = b + axis.d.xyz * k; if (any(n < vec3i(0)) || any(n >= BN)) { continue; } let v = src[bidx(n)];
    a = min(a, max(abs(k), i32(v & 255u))); w = min(w, max(abs(k), i32((v >> 8u) & 255u))); f = min(f, max(abs(k), i32((v >> 16u) & 255u)));
  }
  dst[bidx(b)] = u32(a) | (u32(w) << 8u) | (u32(f) << 16u);
}
