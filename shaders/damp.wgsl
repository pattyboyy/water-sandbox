//#include grid.wgsl
//#include sdf.wgsl
//#include dew.wgsl
// Which rocks and objects are wet. State is a film of running water (1 is about a third of a millimetre) and dampness (dries in about
// a minute), fed by the liquid and the spray that touch the surface. Rocks use the simulation grid, objects a small
// unwrapped map each.
/// s = (film, dampness) at a surface whose adjacent air or water is q (cells); above = film running down from higher up.
fn soak(s: vec2f, q: vec3f, above: f32, up: f32) -> vec2f {
  let dt = P.frameDt; if (any(q < vec3f(0.0)) || any(q > Nf)) { return s * exp(-dt / vec2f(3.0, 45.0)); }
  let touch = smoothstep(0.75, 0.2, textureSampleLevel(phiTex, smp, q / Nf, 0.0).x); let hits = textureSampleLevel(mistTex, smp, q / Nf, 0.0).x * 0.0122;
  // A draining film thins as one over the square root of time: fast while it is thick, then it clings for many seconds.
  var film = s.x / sqrt(1.0 + 2.0 * dt * mix(0.55, 0.16, smoothstep(0.2, 0.9, up)) * s.x * s.x) * exp(-dt / 25.0); film = max(film, mix(film, above * 0.97, clamp(0.35 * dt / P.h, 0.0, 0.8)));
  film = max(film, touch); film += (1.0 - film) * (1.0 - exp(-dt * hits * 40.0));
  let damp = s.y * exp(-dt / 45.0); return vec2f(film, damp + (1.0 - damp) * (1.0 - exp(-dt * film * 9.0)));
}
//#kernel solid
//#use P:u solidTex:t phiTex:t mistTex:t smp:s damp:rw out:w gDrop:rw GN:a
fn sol(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / Nf, 0.0).x; }
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec3i(g); if (!inb(c)) { return; } let p = vec3f(c) + 0.5; let d = sol(p); if (abs(d) > 2.0) { return; }
  let e = vec2f(0.5, 0.0); let n = normalize(vec3f(sol(p + e.xyy) - sol(p - e.xyy), sol(p + e.yxy) - sol(p - e.yxy), sol(p + e.yyx) - sol(p - e.yyx)) + vec3f(0.0, 1e-5, 0.0));
  let i = idx(c); var above = 0.0; if (c.y + 1 < NY) { above = unpack2x16unorm(damp[i + u32(NX)]).x; }
  let old = unpack2x16unorm(damp[i]).x; let s = soak(unpack2x16unorm(damp[i]), p + n * (0.65 - d), above * step(-0.3, n.y), n.y); damp[i] = pack2x16unorm(s); textureStore(out, c, vec4f(s, 0.0, 0.0));
  // The film gathers into streams: the steeper the stone and the thicker the film, the more it sends down (Nusselt: with the cube of its thickness).
  if (P.beads <= 0.0 || abs(d) > 0.5 || s.x < 0.12 || any(c.xz < vec2i(1)) || any(c.xz > N.xz - 2) || textureSampleLevel(phiTex, smp, (p + n * (0.65 - d)) / Nf, 0.0).x < 0.1) { return; }
  let steep = sqrt(max(1.0 - n.y * n.y, 0.0)); seed = hash(u32(i)); let at = rnd3(); let much = rnd(); /* springs stay where they are, few of them strong */ seed = hash(u32(i) + hash(P.frame * 5u)); let want = P.h * P.h * (3500.0 * 4.0 * much * much * much * s.x * s.x * s.x * steep * P.frameDt + 0.3 * P.beads * max(clamp(old, 0.15, 0.85) - clamp(s.x, 0.15, 0.85), 0.0)); if (rnd() > want) { return; }
  let j = DEW0 + 2u * (atomicAdd(&GN[1], 1u) % u32(MAXD)); if (gDrop[j].w > 0.0) { return; } var a = p + (at - 0.5) * 0.9; a -= n * sol(a); gDrop[j] = vec4f(a * P.h, 0.0028 + 0.0022 * rnd()); gDrop[j + 1u] = vec4f(0.0, 0.0, 0.0, f32(STONE));
}
//#kernel bodies
//#use P:u bodies:r phiTex:t mistTex:t smp:s damp:rw out:w gDrop:rw GN:a
/// Drops left on a patch of n of them on average.
fn dew(b: Body, k: u32, uv: vec2f, want: f32) {
  let m = min(u32(want + rnd()), 5u); for (var a = 0u; a < m; a++) { let j = DEW0 + 2u * (atomicAdd(&GN[1], 1u) % u32(MAXD)); if (gDrop[j].w > 0.0) { continue; }
    gDrop[j] = vec4f(bodyPoint(b, fract(uv + (vec2f(rnd(), rnd()) - 0.5) / f32(BM))), min(0.0017 * pow(max(1.0 - rnd(), 1e-4), -0.45), 0.0070)); gDrop[j + 1u] = vec4f(0.0, 0.0, 0.0, f32(k)); } // many small ones, few large ones
}
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let k = g.x / BM; if (k >= P.nBodies || g.y >= BM) { return; } let b = bodies[k]; let uv = (vec2f(f32(g.x % BM), f32(g.y)) + 0.5) / f32(BM);
  let w = b.pos.xyz + qrot(b.q, bodyPoint(b, uv)); let n = bodyNormal(b, w); let i = u32(NX * NY * NZ) + g.x + g.y * BM * 24u;
  // Plastic and metal shed water: the film breaks up within seconds and draws together into drops. Wood keeps most of it.
  let wood = b.w.w > 0.5 && b.w.w < 1.5; let old = unpack2x16unorm(damp[i]); let q = w / P.h + n * 0.65; var s = soak(vec2f(old.x * select(exp(-0.7 * P.frameDt), 1.0, wood), old.y), q, 0.0, n.y); if (!wood) { s.y = old.y * exp(-P.frameDt / 1.5); } /* nothing soaks in: here it says that streams ran by (cling.wgsl) */ damp[i] = pack2x16unorm(s); textureStore(out, g.xy, vec4f(s, 0.0, 0.0));
  if (P.beads <= 0.0) { return; } let torn = clamp(old.x, 0.3, 0.85) - clamp(s.x, 0.3, 0.85); var hits = 0.0; if (all(q > vec3f(0.0)) && all(q < Nf)) { hits = textureSampleLevel(mistTex, smp, q / Nf, 0.0).x * 0.0122 * step(0.3, textureSampleLevel(phiTex, smp, q / Nf, 0.0).x); }
  if (torn <= 0.0 && hits <= 0.0) { return; } let e = vec2f(0.5 / f32(BM), 0.0); let area = 0.5 * length(cross(bodyPoint(b, uv + e.xy) - bodyPoint(b, uv - e.xy), bodyPoint(b, uv + e.yx) - bodyPoint(b, uv - e.yx)));
  seed = hash(i + hash(P.frame * 3u)); dew(b, k, uv, min(area, 0.002) * (P.beads * 2.2 * select(1.0, 0.2, wood) * max(torn, 0.0) / 0.55 + 6e4 * hits * P.frameDt));
}
