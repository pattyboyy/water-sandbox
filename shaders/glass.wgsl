//#include grid.wgsl
//#include rill.wgsl
// Drops on the panes, inside and outside. A drop is held where it is by its edge, which clings to the glass, until it has
// grown too heavy; then it slides, swallows what is in its way and leaves small ones behind until it is light enough
// to stick again. The water it loses on the way stays as a track (rill.wgsl); drops that touch one run on in it, faster and at
// less cost, and so make it a stream. They come from spray that hits the glass and from the film that receding water leaves behind;
// outside, that is the water that spills over the rim (outer.wgsl).
// gDrop = place on the strip (m), radius (m, 0 = none), speed (m/s). Volumes are counted as radius cubed.
const RW = 2 * (NX + NZ); const VOL = 8e12; // (1/20000 m)^3 = 1
fn size3() -> vec3f { return Nf * P.h; }
/// Place d (cells) in front of the pane at x (strip coordinates), on the side of the glass that x is on.
fn before(x: vec2f, d: f32, L: vec3f) -> vec3f { let W = paneW(L); let s = select(x.x, x.x - W, x.x >= W); return paneP(s, x.y, L) + paneN(s, L) * select(d, -d, x.x >= W) * P.h; }
/// Many small drops, few large ones.
fn dropR(u: f32) -> f32 { return min(0.0012 * pow(max(1.0 - u, 1e-4), -0.47), 0.0066); }
//#kernel film
//#use P:u phiTex:t solidTex:t outIdx:r phiO:t smp:s gFilm:rw gDrop:rw GN:a gBin:a paneOut:w
fn outPhi(p: vec3f) -> f32 { // the water outside, as in scene.wgsl
  let g = p * 2.0 / P.h + vec3f(f32(QF), f32(QG), f32(QF)) * 8.0; let b = vec3i(floor(g / 8.0)); if (any(b < vec3i(0)) || any(b >= vec3i(QX, QY, QZ))) { return 2.5; } let s = outIdx[u32(b.x + QX * (b.y + QY * b.z))] & 0xffffu; if (s == 0u) { return 2.5; } let k = s - 1u;
  return textureSampleLevel(phiO, smp, (vec3f(vec3u(k & 15u, (k >> 4u) & 15u, k >> 8u)) * 10.0 + 1.0 + g - vec3f(b) * 8.0) / vec3f(160.0, 160.0, f32(MAXQ / 256 * 10)), 0.0).x;
}
fn take() -> i32 { for (var k = 0; k < 3; k++) { let j = atomicAdd(&GN[0], 1u) % u32(MAXG); if (gDrop[j].z <= 0.0) { return i32(j); } } return -1; } // a full pane takes no more
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (i32(g.x) >= 2 * RW || i32(g.y) >= NY) { return; } let L = size3(); let i = g.x + g.y * u32(2 * RW); let c = (vec2f(g.xy) + 0.5) * P.h; let out = i32(g.x) >= RW; if (c.y > P.rim * P.h) { gFilm[i] = 0.0; textureStore(paneOut, g.xy, vec4f(0.0)); return; }
  let q = before(c, 0.5, L) / L; if (!out && P.hasSolid > 0u && textureSampleLevel(solidTex, smp, q, 0.0).x < 0.5) { gFilm[i] = 0.0; textureStore(paneOut, g.xy, vec4f(0.0)); return; }
  var a = gFilm[i]; var deep: bool; var skim: bool; // skim: a sheet too thin to fill the first cell, as it shoots over the glass after an impact
  if (out) { deep = outPhi(before(c, 0.3, L)) < 0.0; skim = outPhi(before(c, 0.8, L)) < 0.0; } else { deep = textureSampleLevel(phiTex, smp, q, 0.0).x < 0.0; skim = min(textureSampleLevel(phiTex, smp, before(c, 0.25, L) / L, 0.0).x, textureSampleLevel(phiTex, smp, before(c, 1.0, L) / L, 0.0).x) < 0.0; }
  if (skim) { a = max(a, 0.95); }
  // Was there any drop here lately? Streams last 90 s at most; after that the picture need not look for them.
  var any = max(gFilm[i + u32(2 * RW * NY)] - P.frameDt / 95.0, 0.0); let b0 = max(vec2i(floor((c - 0.5 * P.h - 0.006) / GCELL)), vec2i(0)); let b1 = min(vec2i(floor((c + 0.5 * P.h + 0.006) / GCELL)), vec2i(DROPX, DROPY) - 1);
  if (a > 0.02) { any = 1.0; } else { for (var y = b0.y; y <= b1.y; y++) { for (var x = b0.x; x <= b1.x; x++) { if (atomicLoad(&gBin[u32(x + y * DROPX) * 8u]) > 0u) { any = 1.0; } } } } gFilm[i + u32(2 * RW * NY)] = any;
  if ((deep && a < 1.0) || (i + P.frame) % 256u == 0u) { // rising water takes the streams with it; and very old ones go before their clock starts again
    let lo = vec2i(floor(vec2f(g.xy) * P.h / RD)); let hi = vec2i(floor(vec2f(g.xy + 1u) * P.h / RD)); for (var y = lo.y; y <= hi.y; y++) { for (var x = lo.x; x <= hi.x; x++) {
      if (y + 1 >= RNY) { break; } let s = rillSlot(vec2i(x, y + 1)) + 1u; if (deep || rillAge(atomicLoad(&gBin[s]), P.time) > 90.0) { atomicStore(&gBin[s], 0u); } } } }
  if (deep) { gFilm[i] = 1.0; textureStore(paneOut, g.xy, vec4f(1.0)); return; }
  // Thin film on a wall (Jeffreys 1930): it runs down at g h^2 / nu, so it drains from the top and stays thicker below. 1 = a third of a millimetre.
  var above = 0.0; if (c.y + P.h < P.rim * P.h && i32(g.y) + 1 < NY) { above = gFilm[i + u32(2 * RW)]; }
  let b = max(a - min(P.frameDt / P.h * a * a, 0.9) * max(a - above, 0.0), 0.0) / sqrt(1.0 + 0.5 * P.frameDt * a * a); gFilm[i] = b; textureStore(paneOut, g.xy, vec4f(b, any, 0.0, 0.0)); if (b < 0.02) { return; }
  seed = hash(i + hash(P.frame)); let n = P.beads * P.h * P.h * (clamp(a, 0.3, 0.85) - clamp(b, 0.3, 0.85)) / 0.55; let m = min(u32(n + rnd()), 4u); // the film tears and draws together into drops
  for (var k = 0u; k < m; k++) { let j = take(); if (j < 0) { return; } var x = c + (vec2f(rnd(), rnd()) - 0.5) * P.h; let r = dropR(rnd());
    if (r > 0.0028) { let l = vec2i(floor(x / RD)); for (var t = 0; t < 4; t++) { let q = l + vec2i(i32(rnd() * 7.0) - 3, 1); if (q.y >= RNY) { break; } let s = rillSlot(q); if (atomicLoad(&gBin[s + 1u]) == 0u) { continue; } // water that gathers takes the way that is there
        x.x = (f32(q.x) + rillWay(atomicLoad(&gBin[s])).x) * RD; x.y = f32(q.y) * RD - 1e-4; break; } }
    let s0 = select(0.0, paneW(L), out); gDrop[j] = vec4f(clamp(x.x, s0, s0 + paneW(L) - 1e-4), x.y, r, 0.0); }
}
//#kernel spat
//#use P:u OH:r outP:rw gDrop:rw GN:a
// Small drops that fly against the outside of the glass stick there. Once per frame, for the water in flight (spill.wgsl).
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= min(OH[5], u32(MAXO))) { return; } let q = outP[i * 2u]; let z = outP[i * 2u + 1u].w; if (q.w <= 0.0 || z > 0.5 || q.y <= 0.0 || q.y >= P.rim * P.h) { return; } let L = size3();
  let d = vec2f(max(-q.x, q.x - L.x), max(-q.z, q.z - L.z)); let e = max(d.x, d.y); if (e < 0.0 || e > 0.006 || min(d.x, d.y) > 0.0) { return; }
  seed = hash(i * 13u + hash(P.frame)); let r = 0.0011 + 0.0045 * z; let s = paneS(q.xyz, L); let v = outP[i * 2u + 1u].xyz; let along = vec2f(dot(v, paneT(s, L)), v.y);
  let n = splats(length(along)); for (var k = 0; k < n; k++) { let j = atomicAdd(&GN[0], 1u) % u32(MAXG); if (gDrop[j].z > 0.0) { continue; } gDrop[j] = splat(vec2f(s + paneW(L), q.y), along, r, k); }
  outP[i * 2u] = vec4f(q.xyz, 0.0);
}
//#kernel bin
//#use P:u gDrop:r gBin:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (g.x >= u32(MAXG)) { return; } let d = gDrop[g.x]; if (d.z <= 0.0) { return; } let c = vec2i(d.xy / GCELL); if (any(c < vec2i(0)) || c.x >= DROPX || c.y >= DROPY) { return; }
  let b = u32(c.x + c.y * DROPX) * 8u; let n = atomicAdd(&gBin[b], 1u); if (n < 7u) { atomicStore(&gBin[b + 1u + n], g.x); }
}
//#kernel join
//#use P:u gDrop:r gBin:r gGain:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(MAXG)) { return; } let d = gDrop[i]; if (d.z <= 0.0) { return; } let c = vec2i(d.xy / GCELL); var to = -1; var big = d.z;
  for (var k = 0; k < 9; k++) { let q = c + vec2i(k % 3, k / 3) - 1; if (q.y < 0 || q.y >= DROPY) { continue; } let b = u32(onSide(c.x, k % 3 - 1, DROPX / 2) + q.y * DROPX) * 8u; let n = min(gBin[b], 7u);
    for (var m = 1u; m <= n; m++) { let j = gBin[b + m]; if (j == i) { continue; } let o = gDrop[j]; if (o.z <= 0.0 || o.z < big || (o.z == big && j < i)) { continue; }
      if (distance(o.xy, d.xy) < 0.88 * (o.z + d.z)) { big = o.z; to = i32(j); } } }
  if (to >= 0) { atomicAdd(&gGain[to], u32(d.z * d.z * d.z * VOL)); atomicOr(&gGain[i], 0x80000000u); } // the larger one swallows the smaller
}
//#kernel slide
//#use P:u phiTex:t solidTex:t outIdx:r phiO:t smp:s gDrop:rw gGain:rw GN:a gBin:a
fn outPhi(p: vec3f) -> f32 { // the water outside, as in scene.wgsl
  let g = p * 2.0 / P.h + vec3f(f32(QF), f32(QG), f32(QF)) * 8.0; let b = vec3i(floor(g / 8.0)); if (any(b < vec3i(0)) || any(b >= vec3i(QX, QY, QZ))) { return 2.5; } let s = outIdx[u32(b.x + QX * (b.y + QY * b.z))] & 0xffffu; if (s == 0u) { return 2.5; } let k = s - 1u;
  return textureSampleLevel(phiO, smp, (vec3f(vec3u(k & 15u, (k >> 4u) & 15u, k >> 8u)) * 10.0 + 1.0 + g - vec3f(b) * 8.0) / vec3f(160.0, 160.0, f32(MAXQ / 256 * 10)), 0.0).x;
}
fn take() -> i32 { for (var k = 0; k < 3; k++) { let j = atomicAdd(&GN[0], 1u) % u32(MAXG); if (gDrop[j].z <= 0.0) { return i32(j); } } return -1; }
fn vn(p: vec2f) -> f32 { let i = vec2i(floor(p)); let f = fract(p); let u = f * f * (3.0 - 2.0 * f); var r = 0.0; for (var k = 0; k < 4; k++) { let o = vec2i(k & 1, k >> 1); let w = mix(1.0 - u, u, vec2f(o)); let n = i + o; r += w.x * w.y * f32(hash(u32(n.x) + hash(u32(n.y))) >> 8u) / 16777216.0; } return r; }
/// The nearest stream at x: how far its middle is (m), its half width now (0 = none), its age (s).
fn rillNear(x: vec2f) -> vec3f {
  let u = i32(floor(x.y / RD)) + 1; if (u >= RNY || u < 1) { return vec3f(0.0); } let s = f32(u) - x.y / RD; let c = i32(floor(x.x / RD)); var r = vec3f(1.0, 0.0, 0.0);
  for (var k = -2; k <= 2; k++) { let i = rillSlot(vec2i(onSide(c, k, RNX / 2), u)); let b = atomicLoad(&gBin[i + 1u]); if (b == 0u) { continue; } let w = rillWay(atomicLoad(&gBin[i])); if (s > w.z) { continue; } let age = rillAge(b, P.time); if (age > 40.0) { continue; }
    let dx = (f32(c + k) + mix(w.x, w.y, smoothstep(0.0, w.z, s))) * RD - x.x; if (abs(dx) < abs(r.x)) { r = vec3f(dx, rillWide(b, age), age); } } return r;
}
/// Leaves a piece of stream in row u, from `top` to `low` (m on the strip).
fn rillLay(top: f32, low: f32, u: i32, end: f32, R: f32) {
  if (u >= RNY || u < 1 || abs(low - top) > 1.6 * RD) { return; } let i = rillSlot(vec2i(i32(floor(top / RD)), u)); let b = atomicLoad(&gBin[i + 1u]);
  if (end < 1.0 && b != 0u && rillAge(b, P.time) > 0.0 && rillAge(b, P.time) < 20.0) { return; } // there is one already: it takes over once this row is done
  atomicStore(&gBin[i], rillPack(top / RD, low / RD, end)); atomicStore(&gBin[i + 1u], rillMark(P.time, R));
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(MAXG)) { return; } let gain = gGain[i]; gGain[i] = 0u; var d = gDrop[i]; if (d.z <= 0.0) { atomicStore(&gBin[RTOP + i], 0u); return; }
  var v3 = select(d.z * d.z * d.z, 0.0, (gain >> 31u) == 1u) + f32(gain & 0x7fffffffu) / VOL; let L = size3(); let W = paneW(L); let out = d.x >= W; let s0 = select(0.0, W, out); let q = before(d.xy, 0.5, L) / L;
  var gone: bool; if (out) { gone = outPhi(before(d.xy, 0.3, L)) < 0.0; } else { gone = textureSampleLevel(phiTex, smp, q, 0.0).x < 0.0 || (P.hasSolid > 0u && textureSampleLevel(solidTex, smp, q, 0.0).x < 0.5); } // washed away
  if (v3 < 2e-11 || d.y < 0.002 || d.y > P.rim * P.h || gone) { gDrop[i] = vec4f(0.0); atomicStore(&gBin[RTOP + i], 0u); return; }
  seed = hash(i * 7u + hash(P.frame)); let r = min(pow(v3, 1.0 / 3.0), 0.0082); let dt = P.frameDt;
  let near = rillNear(d.xy - vec2f(0.0, 0.5 * r)); let wet = near.y > 0.0 && abs(near.x) < r + near.y; // touches a stream
  let hold = 0.0040 * (0.72 + 0.56 * vn(d.xy * 90.0)) * select(1.0, mix(0.40, 0.85, smoothstep(2.0, 25.0, near.z)), wet); // the glass is not equally clean everywhere; where it is wet little holds a drop
  let to = clamp(9000.0 * (r * r - hold * hold), 0.0, 0.6); d.w += (to - d.w) * (1.0 - exp(-dt / 0.07)); if (d.w < 0.004) { d.w = 0.0; }
  let dy = d.w * dt; if (dy > 0.0) {
    let x0 = d.xy; d.y -= dy; var side = dy * (vn(d.xy * vec2f(60.0, 35.0) + 7.0) - 0.5) * 1.3; if (wet) { side = clamp(near.x * min(dy / 0.008, 1.0), -0.7 * dy, 0.7 * dy); } // winds its way down, or is drawn into the stream
    d.x += side; let own = 0.17 * r; let had = select(0.0, near.y, wet); let R = min(sqrt(had * had + own * own), 0.0026);
    var top = bitcast<f32>(atomicLoad(&gBin[RTOP + i])) - 1.0; var line = ceil(x0.y / RD) - 1.0; // the next line below
    for (var k = 0; k < 3; k++) { if (d.y > line * RD) { break; } let xl = mix(x0.x, d.x, (x0.y - line * RD) / dy); if (top >= 0.0) { rillLay(top, xl, i32(line) + 1, 1.0, R); } top = xl; line -= 1.0; }
    if (top >= 0.0) { rillLay(top, d.x, i32(line) + 1, line + 1.0 - d.y / RD, R); } atomicStore(&gBin[RTOP + i], bitcast<u32>(top + 1.0));
    if (d.x < s0 || d.x >= s0 + W) { d.x = s0 + fract((d.x - s0) / W) * W; atomicStore(&gBin[RTOP + i], 0u); }
    v3 = r * r * r - 0.56 * (R * R - had * had) * dy; // what stays behind
    if (rnd() < dy / (9.0 * r)) { let s = r * (0.16 + 0.22 * rnd()); let j = take(); if (j >= 0) { gDrop[j] = vec4f(d.x + (rnd() - 0.5) * 0.7 * r, d.y + 1.15 * r + s, s, 0.0); v3 -= s * s * s; } }
  } else { v3 = r * r * r; }
  gDrop[i] = vec4f(d.xy, pow(max(v3, 1e-12), 1.0 / 3.0), d.w);
}
