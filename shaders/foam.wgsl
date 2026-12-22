//#include grid.wgsl
// Foam on the water, seen from above, as a small simulation of its own (texels of 2.5 mm).
//   Birth: every whitewater particle at the surface lays down its own few millimetres of froth. There is no drawn pattern.
//   Drift: what is left rides on the real surface flow. Small upwellings, too small for the grid, bring up clear water and sweep
//   the foam to their edges, which leaves threads around open holes.
//   Death: bubbles pop, thin foam first.
const LACE = 0.8; // metres per tile of the patterns
fn hp(p: vec2i, per: i32, s: u32) -> f32 { let q = vec2u(((p % per) + per) % per); return f32(hash(q.x + hash(q.y + hash(s))) >> 8u) / 16777216.0; }
fn vn(p: vec2f, per: i32, s: u32) -> f32 { let i = vec2i(floor(p)); let f = fract(p); let u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hp(i, per, s), hp(i + vec2i(1, 0), per, s), u.x), mix(hp(i + vec2i(0, 1), per, s), hp(i + vec2i(1, 1), per, s), u.x), u.y); }
fn fbm(uv: vec2f, p0: i32, n: i32, s: u32) -> f32 { var a = 0.5; var r = 0.0; var w = 0.0; var p = p0; for (var i = 0; i < n; i++) { r += a * vn(uv * f32(p), p, s + u32(i)); w += a; p *= 2; a *= 0.5; } return r / w; }
// The patterns ride on the water in patches of a hand's width. Each patch moves as a whole, with the water at its centre, so a pattern is never
// stretched; the three nearest patches are blended over a narrow seam. o = what to take off the position, w = weights, k = keeps the contrast.
const PATCH = 0.075; struct Rag { a: vec2f, b: vec2f, c: vec2f, w: vec3f, k: f32 };
fn rag(p: vec2f, L: vec2f, drift: texture_2d<f32>) -> Rag {
  let s = vec2f(p.x - p.y * 0.57735, p.y * 1.1547) / PATCH; let i = floor(s); let f = s - i; let far = f.x + f.y > 1.0; var r: Rag; let n = vec2f(textureDimensions(drift));
  let v = array<vec2f, 3>(i + select(vec2f(0.0), vec2f(1.0), far), i + vec2f(1.0, 0.0), i + vec2f(0.0, 1.0)); var w = select(vec3f(1.0 - f.x - f.y, f.x, f.y), vec3f(f.x + f.y - 1.0, 1.0 - f.y, 1.0 - f.x), far); w = w * w * w; w = select(w, vec3f(0.0), w < vec3f(0.02 * (w.x + w.y + w.z))); w /= w.x + w.y + w.z; // what hardly counts is left out
  var o: array<vec2f, 3>; for (var q = 0; q < 3; q++) { let c = vec2f(v[q].x + 0.5 * v[q].y, v[q].y * 0.8660254) * PATCH; o[q] = textureLoad(drift, vec2i(clamp(c / L * n, vec2f(0.0), n - 1.0)), 0).xy; }
  r.a = o[0]; r.b = o[1]; r.c = o[2]; r.w = w; r.k = 1.0 / sqrt(dot(w, w)); return r;
}
//#kernel lace
//#use laceTex:w
// Fixed grain, tileable: where in a thinning film the first holes open. r = clumps of 1 to 3 cm, g = single bubbles.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let uv = (vec2f(g.xy) + 0.5) / vec2f(textureDimensions(laceTex)); var r = 0.0;
  let w = uv + (vec2f(fbm(uv, 9, 4, 10u), fbm(uv, 9, 4, 50u)) - 0.5) * 0.09;
  r = clamp((fbm(w, 46, 4, 100u) - 0.5) * 2.1 + 0.5, 0.0, 1.0);
  // Second channel: the bubbles the foam is made of, 5 to 12 mm wide, packed like cells. Bright where two walls meet, clear in the middle, with a glint.
  var b = 0.0; let big = smoothstep(0.42, 0.62, fbm(uv, 9, 3, 130u)); let wb = uv + (vec2f(fbm(uv, 40, 2, 140u), fbm(uv, 40, 2, 145u)) - 0.5) * 0.012;
  for (var k = 0; k < 2; k++) { let per = array<i32, 2>(150, 76)[k]; let c = wb * f32(per); let i = vec2i(floor(c)); var d1 = 9.0; var d2 = 9.0; var at = vec2f(0.0); var id = 0.0;
    for (var y = -2; y <= 2; y++) { for (var x = -2; x <= 2; x++) { let q = i + vec2i(x, y); let o = c - vec2f(q) - vec2f(hp(q, per, 150u + u32(k)), hp(q, per, 155u + u32(k))); let l = length(o) - 0.28 * hp(q, per, 160u + u32(k)); if (l < d1) { d2 = d1; d1 = l; at = o; id = hp(q, per, 165u + u32(k)); } else if (l < d2) { d2 = l; } } }
    let wall = 1.0 - smoothstep(0.03, 0.34, d2 - d1); let glint = smoothstep(0.17, 0.05, distance(at, vec2f(-0.16, -0.14))); b += select(1.0 - big, big, k == 1) * min(wall * 0.85 + 0.16 + 0.2 * id * id + 0.5 * glint, 1.0); }
  // Third and fourth: the push of small eddies, 2 cm and finer, with no order in it (mean 0, about 1 rms together).
  let e = (vec2f(fbm(uv, 40, 3, 170u), fbm(uv, 40, 3, 180u)) - 0.5) * 4.6;
  textureStore(laceTex, g.xy, vec4f(r, b, e));
}
//#kernel boil
//#use boilTex:w
// Upwellings of two sizes (13 and 5 cm): rg = flow away from the nearest centre, b = its divergence in 1/m.
fn away(uv: vec2f) -> vec2f { var v = vec2f(0.0); let w = uv + (vec2f(fbm(uv, 11, 3, 210u), fbm(uv, 11, 3, 250u)) - 0.5) * 0.05;
  for (var k = 0; k < 2; k++) { let per = array<i32, 2>(6, 16)[k]; let c = w * f32(per); let i = vec2i(floor(c)); let s = 300u + 20u * u32(k); var d = 9.0; var d2 = 9.0; var at = vec2f(0.0); var a = 0.0;
    for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { let q = i + vec2i(x, y); let o = c - vec2f(q) - vec2f(hp(q, per, s), hp(q, per, s + 1u)); let l = length(o); if (l < d) { d2 = d; d = l; at = o; a = 0.4 + 0.9 * hp(q, per, s + 2u); } else { d2 = min(d2, l); } } }
    v += at * a * smoothstep(0.0, 0.3, d2 - d) * array<f32, 2>(1.5, 0.8)[k]; } // slows down before it meets its neighbour, or the seam would draw a hairline
  return v; }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let n = vec2f(textureDimensions(boilTex)); let uv = (vec2f(g.xy) + 0.5) / n; let e = 1.0 / n.x; let px = LACE * e;
  var v: array<vec2f, 5>; for (var k = 0; k < 5; k++) { v[k] = away(uv + e * array<vec2f, 5>(vec2f(0.0), vec2f(1.0, 0.0), vec2f(-1.0, 0.0), vec2f(0.0, 1.0), vec2f(0.0, -1.0))[k]); } // a loop, not five calls: those took seconds to compile
  textureStore(boilTex, g.xy, vec4f(v[0], (v[1].x - v[2].x + v[3].y - v[4].y) / (2.0 * px), 0.0));
}
//#kernel mip
//#use laceIn:t laceTex:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let p = vec2i(g.xy) * 2; let m = vec2i(textureDimensions(laceIn)) - 1; var s = vec4f(0.0); for (var k = 0; k < 4; k++) { s += textureLoad(laceIn, min(p + vec2i(k & 1, k >> 1), m), 0); } textureStore(laceTex, g.xy, s * 0.25);
}
//#kernel top
//#use P:u gridU:r phiTex:t smp:s topTex:w
// The surface of the pool in every column: xy = its flow, z = its height in metres (negative: no water), w = how hard it is being torn (1/s).
fn uAt(c: vec3i) -> vec3f { let q = clamp(c, vec3i(0), N - 1); let a = gridU[idx(q)]; return 0.5 * vec3f(a.x + gridU[idx(min(q + vec3i(1, 0, 0), N - 1))].x, a.y + gridU[idx(min(q + vec3i(0, 1, 0), N - 1))].y, a.z + gridU[idx(min(q + vec3i(0, 0, 1), N - 1))].z); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (g.x >= u32(NX) || g.y >= u32(NZ)) { return; } var run = 0; var y0 = -1; var f0 = 0.0; // thin sheets and flying lumps do not count: at least three cells of water, or the floor
  for (var y = NY - 3; y >= 0; y--) { let f = textureSampleLevel(phiTex, smp, (vec3f(f32(g.x), f32(y), f32(g.y)) + 0.5) / Nf, 0.0).x; if (f < 0.0) { if (run == 0) { y0 = y; f0 = f; } run++; if (run >= 3) { break; } } else { run = 0; y0 = -1; } }
  if (y0 < 0) { textureStore(topTex, g.xy, vec4f(0.0, 0.0, -1.0, 0.0)); return; }
  let c = vec3i(i32(g.x), y0, i32(g.y)); let u = uAt(c); let b = max(c - vec3i(0, 1, 0), vec3i(0)); let dx = uAt(b + vec3i(1, 0, 0)) - uAt(b - vec3i(1, 0, 0)); let dz = uAt(b + vec3i(0, 0, 1)) - uAt(b - vec3i(0, 0, 1)); let dy = uAt(b) - uAt(b - vec3i(0, 2, 0));
  textureStore(topTex, g.xy, vec4f(u.xz, (f32(y0) + 0.5 + clamp(-f0, 0.0, 1.0)) * P.h, sqrt(dot(dx, dx) + dot(dy, dy) + dot(dz, dz)) / (2.0 * P.h)));
}
//#kernel shrink4
//#use foamIn:t map1:w map2:w map3:w map4:w
// Phones: all four at once. A group sees 16 by 16 texels of the map and hands its own results on.
var<workgroup> ws: array<vec4f, 64>;
fn mean(v: array<vec4f, 4>) -> vec4f { var s = vec4f(0.0); var w = 0.0; for (var k = 0; k < 4; k++) { let a = v[k].b + 1e-5 * f32(v[k].g > 0.0); s += vec4f(v[k].r, v[k].g * a, v[k].b, v[k].a); w += a; } return vec4f(s.r * 0.25, s.g / max(w, 1e-9), s.b * 0.25, s.a * 0.25); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let p = vec2i(g.xy) * 2; let l = lid.xy; let i = l.x + 8u * l.y;
  let a = mean(array<vec4f, 4>(textureLoad(foamIn, p, 0), textureLoad(foamIn, p + vec2i(1, 0), 0), textureLoad(foamIn, p + vec2i(0, 1), 0), textureLoad(foamIn, p + vec2i(1, 1), 0))); textureStore(map1, g.xy, a); ws[i] = a; workgroupBarrier();
  if (all((l & vec2u(1u)) == vec2u(0u))) { let b = mean(array<vec4f, 4>(ws[i], ws[i + 1u], ws[i + 8u], ws[i + 9u])); textureStore(map2, g.xy / 2u, b); ws[i] = b; } workgroupBarrier();
  if (all((l & vec2u(3u)) == vec2u(0u))) { let b = mean(array<vec4f, 4>(ws[i], ws[i + 2u], ws[i + 16u], ws[i + 18u])); textureStore(map3, g.xy / 4u, b); ws[i] = b; } workgroupBarrier();
  if (i == 0u) { textureStore(map4, g.xy / 8u, mean(array<vec4f, 4>(ws[0], ws[4], ws[32], ws[36]))); }
}
//#kernel shrink
//#use foamIn:t foamMap:w
// Smaller copies of the finished map for foam that is far away. The height counts only where there is foam.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let p = vec2i(g.xy) * 2; let m = vec2i(textureDimensions(foamIn)) - 1; var s = vec4f(0.0); var w = 0.0; for (var k = 0; k < 4; k++) { let v = textureLoad(foamIn, min(p + vec2i(k & 1, k >> 1), m), 0); let a = v.b + 1e-5 * f32(v.g > 0.0); s += vec4f(v.r, v.g * a, v.b, v.a); w += a; }
  textureStore(foamMap, g.xy, vec4f(s.r * 0.25, s.g / max(w, 1e-9), s.b * 0.25, s.a * 0.25));
}
//#kernel flow
//#use P:u Fl:u topTex:t flowA:t smp:s flowB:w
// flowB: how far the water has moved past this spot, in metres, modulo one tile of the patterns. Only read at the centres of the patches (see rag).
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let uv = (vec2f(g.xy) + 0.5) / vec2f(textureDimensions(flowB)); if (any(uv > vec2f(1.0))) { return; }
  let h = hash(g.x + hash(g.y + hash(P.frame))); let r = vec2f(f32(h & 65535u), f32(h >> 16u)) / 65536.0 - 0.5; if (Fl.fresh > 0.0) { textureStore(flowB, g.xy, vec4f(r * LACE, 0.0, 0.0)); return; } // every patch starts somewhere else
  // half floats round slow drift away; a little noise keeps its mean right
  let d = textureLoad(flowA, g.xy, 0).xy; let e = d + textureSampleLevel(topTex, smp, uv, 0.0).xy * P.frameDt + r * max(abs(d), vec2f(0.03)) * 0.00098; textureStore(flowB, g.xy, vec4f(e - LACE * round(e / LACE), 0.0, 0.0));
}
//#kernel sim
//#use P:u Fl:u foamSp:t topTex:t flowA:t boilTex:t laceTex:t foamQA:t smp:s smpL:s foamQB:w
// The foam itself: r = its thickness (1 = one closed layer of bubbles), g = the part of it that is fresh froth, b = how hard the
// water is torn here, a = height of the surface in metres. Nothing is drawn: every bit was laid down by a whitewater particle.
fn sharp(uv: vec2f) -> vec2f { // Catmull-Rom, so that threads a few millimetres wide survive being carried along
  let n = vec2f(textureDimensions(foamQA)); let x = uv * n; let c = floor(x - 0.5) + 0.5; let f = x - c;
  let w0 = f * (-0.5 + f * (1.0 - 0.5 * f)); let w1 = 1.0 + f * f * (-2.5 + 1.5 * f); let w2 = f * (0.5 + f * (2.0 - 1.5 * f)); let w3 = f * f * (-0.5 + 0.5 * f); let w = w1 + w2; let m = (c + w2 / w) / n; let a = (c - 1.0) / n; let b = (c + 2.0) / n;
  let mid = textureSampleLevel(foamQA, smp, m, 0.0).xy; let v = mid * w.x * w.y + textureSampleLevel(foamQA, smp, vec2f(m.x, a.y), 0.0).xy * w.x * w0.y + textureSampleLevel(foamQA, smp, vec2f(m.x, b.y), 0.0).xy * w.x * w3.y + textureSampleLevel(foamQA, smp, vec2f(a.x, m.y), 0.0).xy * w0.x * w.y + textureSampleLevel(foamQA, smp, vec2f(b.x, m.y), 0.0).xy * w3.x * w.y;
  return max(v / (w.x * w.y + w.x * (w0.y + w3.y) + w.y * (w0.x + w3.x)), vec2f(0.0));
}
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let uv = (vec2f(g.xy) + 0.5) / vec2f(textureDimensions(foamQB)); let L = Nf.xz * P.h; let dt = P.frameDt; let top = textureSampleLevel(topTex, smp, uv, 0.0); let s = textureLoad(foamSp, g.xy, 0); let e = 1.5 / Nf.xz;
  { // no foam here, and none within a frame's reach: nothing to do
    let a = uv - top.xy * dt / L; let r = 0.008 / L; let f0 = textureSampleLevel(foamQA, smp, a, 0.0); let some = s.x + f0.x + textureSampleLevel(foamQA, smp, a + r, 0.0).x + textureSampleLevel(foamQA, smp, a - r, 0.0).x + textureSampleLevel(foamQA, smp, a + vec2f(r.x, -r.y), 0.0).x + textureSampleLevel(foamQA, smp, a + vec2f(-r.x, r.y), 0.0).x;
    if (some < 0.004 || Fl.fresh > 0.0) { textureStore(foamQB, g.xy, vec4f(0.0, 0.0, smoothstep(3.0, 28.0, top.w), select(f0.w, top.z, top.z >= 0.0))); return; } }
  let spread = (textureSampleLevel(topTex, smp, uv + vec2f(e.x, 0.0), 0.0).x - textureSampleLevel(topTex, smp, uv - vec2f(e.x, 0.0), 0.0).x + textureSampleLevel(topTex, smp, uv + vec2f(0.0, e.y), 0.0).y - textureSampleLevel(topTex, smp, uv - vec2f(0.0, e.y), 0.0).y) / (3.0 * P.h);
  let R = rag(uv * L, L, flowA);
  let tear = smoothstep(3.0, 28.0, top.w); let U = Fl.boil * mix(0.6, 0.2, tear); let beat = P.time / Fl.beat; let i = u32(beat); let r0 = vec2f(hp(vec2i(i32(i % 4096u), 0), 4096, 7u), hp(vec2i(i32(i % 4096u), 1), 4096, 7u)); let r1 = vec2f(hp(vec2i(i32((i + 1u) % 4096u), 0), 4096, 7u), hp(vec2i(i32((i + 1u) % 4096u), 1), 4096, 7u));
  // Breaking water is full of eddies too small and too short-lived for the grid. They have no order, so they tear lines of foam apart instead of
  // rolling them up. Their speed follows from the shear the grid does see (Smagorinsky: u' = 0.3 h S). They ride along with the water.
  let small = textureDimensions(foamQB).x <= 1024u; let coarse = select(0.0, 2.0, small); // phones: ten texels of the pattern to one of the foam. Its third mip (theirs start at the first) fits, is much quicker to read and keeps 95 % of the push
  let bf = fract(beat); let W = mat3x3f(R.a.x, R.a.y, R.w.x, R.b.x, R.b.y, R.w.y, R.c.x, R.c.y, R.w.z); var b = vec3f(0.0); var ed = vec2f(0.0);
  for (var k = 0; k < 3; k++) { let v = W[k]; if (v.z <= 0.0) { continue; } let c = (uv * L - v.xy) / LACE; b += v.z * textureSampleLevel(boilTex, smpL, c, 0.0).xyz; ed += v.z * (textureSampleLevel(laceTex, smpL, c * Fl.fine + r0, coarse).zw * (1.0 - bf) + textureSampleLevel(laceTex, smpL, c * Fl.fine + r1, coarse).zw * bf); }
  b *= R.k; ed *= select(1.0, 1.052, small) * R.k / sqrt(1.0 - 2.0 * bf * (1.0 - bf)); let at = uv - (top.xy + b.xy * U + ed * Fl.shred * min(top.w, 60.0) * P.h) * dt / L; var q = sharp(at);
  // and millimetre by millimetre they stir it: thin ribbons are mixed away within a tenth of a second (eddy diffusivity Fl.stir in m2/s)
  let sr = sqrt(4.0 * Fl.stir * mix(0.05, 1.0, tear) * dt); let sx = vec2f(sr, 0.0) / L; let sy = vec2f(0.0, sr) / L; q = mix(q, 0.25 * (textureSampleLevel(foamQA, smp, at + sx, 0.0).xy + textureSampleLevel(foamQA, smp, at - sx, 0.0).xy + textureSampleLevel(foamQA, smp, at + sy, 0.0).xy + textureSampleLevel(foamQA, smp, at - sy, 0.0).xy), smoothstep(0.0, 0.0025, sr)); let y0 = textureSampleLevel(foamQA, smp, at, 0.0).w;
  // spreading water thins the foam, water that sinks gathers it; bubbles pop, the last lone ones soonest
  // (where torn water sinks it drags its bubbles under, so nothing piles up there)
  let div = spread * mix(Fl.gath.x, Fl.gath.y, tear) + b.z * U; q *= exp(clamp(-div * dt, -0.15, 0.15)); q = (q + s.xz * mix(0.4, 1.0, tear)) * vec2f(exp(-dt * Fl.pop * (1.0 + 2.2 * exp(-3.0 * q.x) + Fl.sunk * tear)), exp(-dt * 4.5));
  if (top.z < 0.0) { q *= exp(-dt * 6.0); } if (Fl.fresh > 0.0) { q = vec2f(0.0); }
  let y = select(select(y0, top.z, top.z >= 0.0), s.y / max(s.x, 1e-6), s.x > 2e-3); textureStore(foamQB, g.xy, vec4f(min(q, vec2f(4.0)), tear, mix(y0, y, select(0.45, 1.0, q.x < 0.02))));
}
//#kernel weave
//#use P:u Fl:u foamQA:t topTex:t flowA:t laceTex:t smp:s smpL:s foamMap:w
// What the eye sees. Output: r = coverage, g = height of the surface in metres, b = thickness, a = height of the froth itself in metres.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let uv = (vec2f(g.xy) + 0.5) / vec2f(textureDimensions(foamMap)); let q0 = textureSampleLevel(foamQA, smp, uv, 0.0); let L = Nf.xz * P.h;
  // Neither eye nor camera sees moving foam frozen: what passes a spot while the shutter is open (Fl.shut seconds) is averaged, which draws it out along the current.
  let way = textureSampleLevel(topTex, smp, uv, 0.0).xy * Fl.shut; var o = vec4f(0.0);
  if (q0.r < 0.01 && textureSampleLevel(foamQA, smp, uv - way * 0.4 / L, 0.0).r < 0.01 && textureSampleLevel(foamQA, smp, uv + way * 0.4 / L, 0.0).r < 0.01) { textureStore(foamMap, g.xy, vec4f(0.0)); return; }
  let fine = max(log2(L.x / f32(textureDimensions(foamMap).x) / LACE * f32(textureDimensions(laceTex).x)) - 1.5, 0.0); let R = rag(uv * L, L, flowA); let mean = textureSampleLevel(laceTex, smpL, vec2f(0.5), f32(textureNumLevels(laceTex)) - 1.0).xy; let far = length(way); let h = select(select(2, 1, far < 0.008), 0, far < 0.002); let part = 1.0 / f32(2 * h + 1); // one, three or five looks, about 3 mm apart
  for (var k = -h; k <= h; k++) {
    let m = way * f32(k) * part; let q = textureSampleLevel(foamQA, smp, uv + m / L, 0.0); if (q.r < 0.01) { continue; }
    let x = uv * L + m; var n = -mean; if (R.w.x > 0.0) { n += textureSampleLevel(laceTex, smpL, (x - R.a) / LACE, fine).xy * R.w.x; } if (R.w.y > 0.0) { n += textureSampleLevel(laceTex, smpL, (x - R.b) / LACE, fine).xy * R.w.y; } if (R.w.z > 0.0) { n += textureSampleLevel(laceTex, smpL, (x - R.c) / LACE, fine).xy * R.w.z; }
    n = clamp(mean + R.k * n, vec2f(0.0), vec2f(1.0));
    // A spot is either under a bubble or it is not: a thinning film opens hole by hole instead of turning into a veil.
    let hole = 0.04 + Fl.holes * (0.45 * n.x + 0.6 * (1.0 - n.y)); let edge = mix(0.3, 1.25, q.b); let raft = smoothstep(-0.09 * edge, 0.19 * edge, q.r - hole) * (0.40 + 0.58 * (1.0 - exp(-1.3 * q.r))) * mix(0.72 + 0.28 * n.y, 1.0, 0.6 * smoothstep(0.8, 2.5, q.r));
    let milk = Fl.milk * smoothstep(0.3, 1.8, q.r); let cov = 1.0 - (1.0 - raft) * (1.0 - milk); // milk: bubbles just below the surface, still on their way up
    o += vec4f(cov, 0.0, q.r, select(0.0, 1.0, k == 0) * ((mix(0.0045, Fl.lump, smoothstep(0.4, 2.0, q.r)) * n.x + 0.003 * n.y) * raft + 0.014 * (1.0 - exp(-0.45 * q.r)) + 0.010 * (1.0 - exp(-0.9 * q.g)))); // the relief stays sharp
  }
  textureStore(foamMap, g.xy, select(vec4f(0.0), vec4f(o.r * part, q0.w, o.b * part, o.a), o.r > 0.0));
}
