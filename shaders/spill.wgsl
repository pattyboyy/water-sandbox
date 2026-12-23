//#include grid.wgsl
// Water outside the tank. Particles that rise past the rim leave the solver and fly on their own: they fall back in,
// run down the glass or land, where they feed a thin film that spreads, fills hollows and joints, and slowly dries.
const MARGIN = 0.18; const GY = -0.32; /* bottom of the drop cloud map */ const REACH = 2.6;
fn ext() -> vec2f { return Nf.xz * P.h + 2.0 * REACH; }
// OH: 1 landed so far, 2 drops to move in this step, 5 drops in flight, 8 water at the rim (fluid.g2p), 12..15 draw arguments
// (outer.hide), from 16 on for the sound. The list is rebuilt packed every step, so new drops never overwrite old ones.
//#kernel begin
//#use P:u OH:rw outArgs:rw
@compute @workgroup_size(1) fn main() {
  let n = min(OH[5], u32(MAXO)); outArgs[0] = (n + 255u) / 256u; outArgs[1] = 1u; outArgs[2] = 1u; OH[2] = n; OH[5] = 0u; OH[8] = 0u; if (P.h < 0.0) { OH[1] = u32(ext().x); }
}
//#kernel move
//#use P:u CT:a pos:rw vel:rw aff:rw outP:r outP2:rw OH:a phiTex:t foamTex:t smp:s
//#if FLOOR
//#use wetA:a
fn deposit(xz: vec2f) { // one particle lands as five uneven drops
  let t = ext() / vec2f(f32(WX), f32(WY)); let mm = P.h * P.h * P.h * 125.0 / (t.x * t.y);
  for (var k = 0; k < 5; k++) {
    let r = select(0.075 * sqrt(rnd()), 0.0, k == 0); let a = rnd() * 2.0 * PI; let u = (xz + vec2f(cos(a), sin(a)) * r + REACH) / t - 0.5; let c = vec2i(floor(u)); let f = u - floor(u); let m = mm * array<f32, 5>(0.42, 0.26, 0.16, 0.10, 0.06)[k] * 1024.0;
    for (var j = 0; j < 4; j++) { let o = vec2i(j & 1, j >> 1); let n = c + o; if (any(n < vec2i(0)) || n.x >= WX || n.y >= WY) { continue; } let w = mix(1.0 - f, f, vec2f(o)); atomicAdd(&wetA[u32(n.x + WX * n.y)], u32(m * w.x * w.y)); }
  }
}
//#else
fn deposit(xz: vec2f) {} // phones show a dry floor
//#endif
var<private> P1: vec4f; var<private> V1: vec4f; // the drop after this step
/// Moves drop i. False if it is gone: on the ground, or back in the tank.
fn moved(i: u32) -> bool {
  let q = outP[i * 2u]; if (q.w <= 0.0) { return false; }
  var id = q.w; if (id < 2.0) { let air = 1.0 - (1.0 - 0.7 * smoothstep(2.0, 6.5, length(outP[i * 2u + 1u].xyz))) * exp(-2.0 * textureSampleLevel(foamTex, smp, (q.xyz / P.h - vec3f(0.0, 3.0, 0.0)) / Nf, 0.0).x); id = 2.0 + floor(air * 15.0) + fract(id); } // takes its air bubbles along, and pulls in more the faster it is thrown: whole part 2..17
  let dt = P.dt; let L = Nf * P.h; let G = P.rim * P.h; /* top of the glass */ let p0 = q.xyz; let ov = outP[i * 2u + 1u]; let big = ov.w > 0.5; var sz = ov.w;
  seed = hash(i * 13u + P.frame * 2654435761u); var v0 = ov.xyz; if (sz > 1.97) { sz = 1.95; let a = rnd3() + rnd3() - 1.0; v0 += a * vec3f(1.0, 0.6, 1.0) * (0.05 + 0.035 * length(v0)); } // jets fan out as they break up
  if (big) { sz = max(sz - dt * 3.2, 1.0); } // 2..1: still a coherent lump of water .. spray
  var v = (v0 + P.gravity.xyz * dt) * exp(-dt * select(0.9, 0.15, big));
  if (big && p0.y < G && p0.y > 0.0) { // adhesion: a slow sheet that leaves the rim bends back and clings to the glass (the teapot effect)
    let d = vec2f(max(-p0.x, p0.x - L.x), max(-p0.z, p0.z - L.z)); let e = max(d.x, d.y); let rch = 0.09;
    if (e > 0.0 && min(d.x, d.y) < 0.0 && e < rch) { var n = vec3f(0.0); if (d.x > d.y) { n.x = select(1.0, -1.0, p0.x < 0.0); } else { n.z = select(1.0, -1.0, p0.z < 0.0); } v -= n * 26.0 * (1.0 - 0.7 * e / rch) * smoothstep(1.2, 0.5, dot(v, n)) * dt; }
  }
  var p = p0 + v * dt; let top = L.y - 2.0 * P.h;
  let in0 = all(p0.xz > vec2f(0.0)) && all(p0.xz < L.xz); if (in0 && p.y < G) { p = vec3f(clamp(p.x, 0.004, L.x - 0.004), p.y, clamp(p.z, 0.004, L.z - 0.004)); }
  if (all(p.xz > vec2f(0.0)) && all(p.xz < L.xz) && (in0 || p.y >= G)) {
    if (p.y < top) { // back into the tank
      if (!big) { return false; }
      p = clamp(p, vec3f(0.004), L - 0.004);
      if (G < L.y - P.h || textureSampleLevel(phiTex, smp, vec3f(p.x, top, p.z) / L, 0.0).x > -0.5) {
        let j = atomicAdd(&CT[0], 1u); if (j < u32(MAXP)) { pos[j] = placed(p / P.h, u32(fract(q.w) * 64.0)); vel[j] = kept(vec4f(v, 0.0), 0x1000u); aff[j] = vec4u(0u); } else { atomicMin(&CT[0], u32(MAXP)); } return false;
      }
      // brimful: run over the nearest edge
      let d = vec4f(p.x, L.x - p.x, p.z, L.z - p.z); let m = min(min(d.x, d.y), min(d.z, d.w)); let s = 0.25 + 0.3 * rnd(); p.y = L.y + 0.004; v = vec3f(0.0);
      if (m == d.x) { p.x = -0.004; v.x = -s; } else if (m == d.y) { p.x = L.x + 0.004; v.x = s; } else if (m == d.z) { p.z = -0.004; v.z = -s; } else { p.z = L.z + 0.004; v.z = s; }
    }
  } else if (p.y < G) { // outside: the glass stops it and it trickles down
    if (all(p.xz > vec2f(-0.004)) && all(p.xz < L.xz + 0.004)) {
      if (p0.x <= 0.0) { p.x = -0.004; v.x = min(v.x, 0.0); } else if (p0.x >= L.x) { p.x = L.x + 0.004; v.x = max(v.x, 0.0); } else if (p0.z <= 0.0) { p.z = -0.004; v.z = min(v.z, 0.0); } else { p.z = L.z + 0.004; v.z = max(v.z, 0.0); }
      v *= exp(-dt * 6.0);
    }
  }
  let onP = all(p.xz > vec2f(-MARGIN)) && all(p.xz < L.xz + MARGIN); var fy = P.gy;
  if (onP && p0.y >= 0.0) { fy = 0.0; } else if (onP) { // side of the plinth
    if (p0.x <= -MARGIN) { p.x = -MARGIN - 0.002; v.x *= -0.1; } else if (p0.x >= L.x + MARGIN) { p.x = L.x + MARGIN + 0.002; v.x *= -0.1; } else if (p0.z <= -MARGIN) { p.z = -MARGIN - 0.002; v.z *= -0.1; } else { p.z = L.z + MARGIN + 0.002; v.z *= -0.1; }
  }
  if (p.y < fy + 0.002) {
    let sp = -v.y; if (big) { if (P.gy > -0.4) { deposit(p.xz); } atomicAdd(&OH[1], 1u); }
    if (!big || sp < 1.0 || rnd() > 0.6) { return false; }
    let a = rnd() * 2.0 * PI; let o = sp * mix(0.05, 0.35, rnd()); v = vec3f(v.x * 0.25 + cos(a) * o, sp * mix(0.1, 0.36, rnd()), v.z * 0.25 + sin(a) * o); sz = 0.12 + 0.3 * rnd(); p.y = fy + 0.004; // small splash
  }
  P1 = vec4f(p, id); V1 = vec4f(v, sz); return true;
}
var<workgroup> left: array<atomic<u32>, 8>; // which drops of this group fly on, one bit each
var<workgroup> to: u32;
// Packed again, in the same order. A group takes its places all at once: one counter that every drop adds to by itself would hold them all up.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32) {
  if (l == 0u) { to = atomicLoad(&OH[2]); } let on = g.x < workgroupUniformLoad(&to) && moved(g.x); let w = l >> 5u; if (on) { atomicOr(&left[w], 1u << (l & 31u)); } workgroupBarrier();
  var n = countOneBits(atomicLoad(&left[w]) & ((1u << (l & 31u)) - 1u)); for (var k = 0u; k < 8u; k++) { if (k < w || l == 0u) { n += countOneBits(atomicLoad(&left[k])); } }
  if (l == 0u) { to = atomicAdd(&OH[5], n); } workgroupBarrier(); if (!on) { return; }
  let j = to + select(n, 0u, l == 0u); outP2[j * 2u] = P1; outP2[j * 2u + 1u] = V1;
}
//#kernel end
//#use P:u CT:rw args:rw
// Only while the script does not know yet how many parcels there can be (fluid.js, sizes).
@compute @workgroup_size(1) fn main() { args[0] = (CT[0] + 255u) / 256u; if (P.h < 0.0) { args[0] = u32(ext().x); } }
//#kernel sweep
//#use P:u OH:r outArgs:rw cloudF:rw cloudA:rw:u32 cloudV:rw
// Empties the cells of the cloud that got anything in the run before, in blocks of 8x8x4. cloudF: 1 = drops nearby in this run, 2 = in the one before.
// Also counts the groups for the drops in flight.
var<workgroup> was: u32;
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) w: vec3u, @builtin(local_invocation_index) l: u32) {
  let b = w.x + 12u * (w.y + 8u * w.z);
  if (l == 0u) { let f = cloudF[b] & 1u; was = f; cloudF[b] = f << 1u; if (b == 0u) { outArgs[0] = (min(OH[5], u32(MAXO)) + 255u) / 256u; outArgs[1] = 1u; outArgs[2] = 1u; } if (P.h < 0.0) { cloudF[b] = u32(ext().x); } }
  if (workgroupUniformLoad(&was) == 0u) { return; }
  for (var k = l; k < 256u; k += 64u) { let c = w * vec3u(8u, 8u, 4u) + vec3u(k & 7u, (k >> 3u) & 7u, k >> 6u); let i = c.x + 96u * (c.y + 64u * c.z); cloudA[i] = 0u; cloudV[4u * i] = 0; cloudV[4u * i + 1u] = 0; cloudV[4u * i + 2u] = 0; cloudV[4u * i + 3u] = 0; }
}
//#kernel cloud
//#include brick.wgsl
//#if FLOOR
//#include pane.wgsl
//#use P:u outP:rw OH:r cloudA:a cloudV:a cloudF:rw QC:a gDrop:rw GN:a
/// Small drops that fly against the outside of the glass stick there (glass.wgsl).
fn stick(i: u32, q: vec4f, v: vec3f, z: f32) {
  if (z > 0.5 || q.w <= 0.0 || q.y <= 0.0 || q.y >= P.rim * P.h || P.beads <= 0.0 || P.open == 0u) { return; } let L = Nf * P.h;
  let d = vec2f(max(-q.x, q.x - L.x), max(-q.z, q.z - L.z)); let e = max(d.x, d.y); if (e < 0.0 || e > 0.006 || min(d.x, d.y) > 0.0) { return; }
  seed = hash(i * 13u + hash(P.frame)); let r = 0.0011 + 0.0045 * z; let s = paneS(q.xyz, L); let along = vec2f(dot(v, paneT(s, L)), v.y);
  let n = splats(length(along)); for (var k = 0; k < n; k++) { let j = atomicAdd(&GN[0], 1u) % u32(MAXG); if (gDrop[j].z > 0.0) { continue; } gDrop[j] = splat(vec2f(s + paneW(L), q.y), along, r, k); }
  outP[i * 2u] = vec4f(q.xyz, 0.0);
}
//#else
//#use P:u outP:r OH:r cloudA:a cloudV:a cloudF:rw QC:a
fn stick(i: u32, q: vec4f, v: vec3f, z: f32) {} // phones draw no drops on the glass
//#endif
// One walk through all drops in flight, once per frame. The coarse density of the cloud they form, so that dense jets shade themselves: 96x64x64 cells of about
// 8 cm; cloudV: momentum, and in the last entry the number of drops (upper half) and their air (lower half). And how many of them are water enough for a surface
// of their own, per block (outlist.wgsl).
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= min(OH[5], u32(MAXO))) { return; } let q = outP[i * 2u]; let w = outP[i * 2u + 1u]; let S = vec3f(96.0, 64.0, 64.0); let L = Nf * P.h;
  if (q.w > 0.0 && w.w >= 0.5) { let b = brick(q.xyz * 2.0 / P.h); if (b >= 0) { atomicAdd(&QC[b], 1u); } }
  let x = (q.xyz - vec3f(-1.28, GY, -1.28)) / vec3f(L.x + 2.56, 5.12, L.z + 2.56) * S - 0.5; let b = floor(x); let f = x - b;
  { // the blocks that its eight cells lie in. Not atomically: all who write there write the same
    let lo = max(vec3i(b), vec3i(0)) / vec3i(8, 8, 4); let hi = min(vec3i(b) + 1, vec3i(95, 63, 63)); if (all(hi >= vec3i(0)) && all(b < S)) { let up = hi / vec3i(8, 8, 4); for (var z = lo.z; z <= up.z; z++) { for (var y = lo.y; y <= up.y; y++) { for (var x = lo.x; x <= up.x; x++) { let h = x + 12 * (y + 8 * z); let was = cloudF[h]; if ((was & 1u) == 0u) { cloudF[h] = was | 1u; } } } } }
  }
  let m = vec3i(round(x)); if (q.w > 0.0 && all(m >= vec3i(0)) && all(vec3f(m) < S)) { let j = (m.x + 96 * (m.y + 64 * m.z)) * 4; let v = vec3i(w.xyz * 64.0); atomicAdd(&cloudV[j], v.x); atomicAdd(&cloudV[j + 1], v.y); atomicAdd(&cloudV[j + 2], v.z); atomicAdd(&cloudV[j + 3], 65536 + clamp(i32(q.w) - 2, 0, 15)); }
  for (var k = 0u; k < 8u; k++) { let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = vec3i(b) + vec3i(o); if (any(n < vec3i(0)) || any(vec3f(n) >= S)) { continue; } let w = mix(1.0 - f, f, vec3f(o)); atomicAdd(&cloudA[u32(n.x + 96 * (n.y + 64 * n.z))], u32(w.x * w.y * w.z * 256.0)); }
  stick(i, q, w.xyz, w.w);
}
//#kernel cloudMap
//#use P:u cloudA:r:u32 cloudV:r cloudF:r cloudOut:w
var<workgroup> some: u32; // anything in this block or next to it, now or in the run before?
var<workgroup> hood: array<vec2u, 600>; // the cells of this group and one more on every side
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  if (l == 0u) { var f = 0u; for (var k = 0; k < 27; k++) { let n = clamp(vec3i(wid) + vec3i(k % 3, (k / 3) % 3, k / 9) - 1, vec3i(0), vec3i(11, 7, 15)); f |= cloudF[n.x + 12 * (n.y + 8 * n.z)]; } some = f; }
  if (workgroupUniformLoad(&some) == 0u) { return; }
  for (var k = l; k < 600u; k += 256u) { let n = clamp(vec3i(wid * vec3u(8u, 8u, 4u) + vec3u(k % 10u, (k / 10u) % 10u, k / 100u)) - 1, vec3i(0), vec3i(95, 63, 63)); let i = n.x + 96 * (n.y + 64 * n.z); hood[k] = vec2u(cloudA[u32(i)], bitcast<u32>(cloudV[i * 4 + 3])); } workgroupBarrier();
  var v = 0u; var air = 0; var cnt = 0; for (var k = 0; k < 27; k++) { let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; let q = vec3i(lid) + 1 + o; let e = hood[q.x + 10 * (q.y + 10 * q.z)]; let c = bitcast<i32>(e.y); air += c & 0xffff; cnt += c >> 16u; v += e.x * u32((2 - abs(o.x)) * (2 - abs(o.y)) * (2 - abs(o.z))) / 4u; }
  if (P.h < 0.0) { v = u32(ext().x); }
  textureStore(cloudOut, g, vec4f(f32(v) / 4096.0, f32(air) / (15.0 * f32(max(cnt, 1))), 0.0, 0.0));
}
//#kernel wetInit
//#use P:u wetA:rw:u32 wetOut:w noiseTex:t smpR:s
// Channels: film depth in mm, dampness, height of the ground in mm.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec2i(g.xy); if (c.x >= WX || c.y >= WY) { return; } wetA[u32(c.x + WX * c.y)] = 0u;
  let L = Nf.xz * P.h; let xz = (vec2f(c) + 0.5) / vec2f(f32(WX), f32(WY)) * ext() - REACH; var h: f32;
  if (all(xz > vec2f(0.0)) && all(xz < L)) { h = 5000.0; } else if (all(xz > vec2f(-MARGIN)) && all(xz < L + MARGIN)) { h = 320.0; }
  else { // the hollows match the puddles drawn on the terrace, and the slab joints are grooves
    let a = textureSampleLevel(noiseTex, smpR, xz * 0.23, 0.0); let b = textureSampleLevel(noiseTex, smpR, xz * 0.061 + 0.37, 0.0); let q = abs(fract(xz / 1.8) - 0.5) * 1.8; let d = 0.9 - max(q.x, q.y);
    h = -14.0 * (b.r * 0.62 + b.a * 0.45 - 0.5) + 1.2 * (a.r - 0.5) + 0.5 * (a.g - 0.5) - 2.5 * smoothstep(0.016, 0.006, d);
    if (P.ground > 0.5) { h = -5.0 * (b.r * 0.62 + b.a * 0.45 - 0.5) + 1.2 * (a.r - 0.5) + 0.5 * (a.g - 0.5); } if (P.ground > 1.5) { h -= 0.8 * smoothstep(0.016, 0.006, 0.18 - abs(fract(xz.y / 0.36) - 0.5) * 0.36); } if (P.ground > 2.5) { h = 1.2 * (a.r - 0.5) + 0.5 * (a.g - 0.5); } // no slabs in the forest, floorboards in the bedroom, smooth on black
  }
  textureStore(wetOut, c, vec4f(0.0, 0.0, h, 0.0));
}
//#kernel wet
//#use P:u wetA:rw:u32 wetIn:t wetOut:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec2i(g.xy); if (c.x >= WX || c.y >= WY) { return; }
  if (P.ground > 2.5) { let q = (vec2f(c) + 0.5) / vec2f(f32(WX), f32(WY)) * ext() - REACH; let e = MARGIN + 0.1; if (any(q < vec2f(-e)) || any(q > Nf.xz * P.h + e)) { return; } } // on black nobody sees the ground, only the top of the plinth, and that lies too high for water to come back up
  let i = u32(c.x + WX * c.y); let me = textureLoad(wetIn, c, 0); var f = me.r + f32(wetA[i]) / 1024.0; wetA[i] = 0u;
  for (var k = 0; k < 4; k++) {
    let n = c + array<vec2i, 4>(vec2i(1, 0), vec2i(-1, 0), vec2i(0, 1), vec2i(0, -1))[k]; if (any(n < vec2i(0)) || n.x >= WX || n.y >= WY) { continue; }
    let o = textureLoad(wetIn, n, 0); let dh = o.r + o.b - me.r - me.b; let up = select(me.r, o.r, dh > 0.0); // films under a quarter millimetre stay put
    f += clamp(dh * clamp((up - 0.25) * 0.12, 0.0, 0.2), -me.r * 0.22, o.r * 0.22);
  }
  f = max(f - 0.004 * P.frameDt, 0.0); if (P.h < 0.0) { f = ext().x; }
  textureStore(wetOut, c, vec4f(f, max(me.g * exp(-P.frameDt / 45.0), smoothstep(0.01, 0.15, f)), me.b, 0.0));
}
