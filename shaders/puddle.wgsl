//#include grid.wgsl
// Puddles: water that stays in the hollows of the rocks. From a height map of the stone (four points per cell) follows how high each hollow can
// fill before it runs over: the level of a place is the lowest rim on the way out (found by relaxation, once per scene). Every hollow is one
// body of water with one level; film, spray and splashes that reach it fill it, and it dries within minutes.
const HX = 4 * NX; const HZ = 4 * NZ; const HN = u32(HX * HZ);
const UM = 1e-5; // heights are whole numbers of 0.01 mm
const OPEN = 0x3fffffffu;
// Parts of pud: height, level, name of the hollow (deepest point: depth in 0.05 mm << 19 | place), how full it is, then sums over the hollow: film, places,
// simulated water, spray and flow; then how restless it is, and the sum of what it can hold.
fn part9(k: u32, i: u32) -> u32 { return k * HN + i; }
fn cellOf(g: vec3u) -> vec2i { return vec2i(g.xy); }
fn inq(c: vec2i) -> bool { return all(c >= vec2i(0)) && c.x < HX && c.y < HZ; }
fn at(c: vec2i) -> u32 { return u32(c.x + HX * c.y); }
/// Middle of a place on the stone, in cells.
fn spot(c: vec2i, hgt: f32) -> vec3f { return vec3f((f32(c.x) + 0.5) * 0.25, hgt / P.h, (f32(c.y) + 0.5) * 0.25); }

//#kernel top
//#use P:u solidTex:t smp:s pud:a
fn sol(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / Nf, 0.0).x; }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); var y = Nf.y - 0.1; var s0 = sol(spot(c, y * P.h)); var top = y;
  if (s0 > 0.0) { loop { let y1 = y - 0.25; if (y1 < 0.0) { top = 0.0; break; } let s1 = sol(spot(c, y1 * P.h)); if (s1 <= 0.0) { top = y - 0.25 * s0 / (s0 - s1); break; } y = y1; s0 = s1; } }
  let H = u32(top * P.h / UM); atomicStore(&pud[part9(0u, i)], H); atomicStore(&pud[part9(1u, i)], select(OPEN, 0u, H == 0u)); // the open floor lets everything out
  for (var k = 2u; k < 10u; k++) { atomicStore(&pud[part9(k, i)], 0u); }
}
//#kernel fill
//#use P:u pud:a
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); let H = atomicLoad(&pud[part9(0u, i)]); let L = atomicLoad(&pud[part9(1u, i)]); if (L <= H) { return; } var low = L;
  for (var k = 0; k < 9; k++) { let q = c + vec2i(k % 3 - 1, k / 3 - 1); if (k != 4 && inq(q)) { low = min(low, atomicLoad(&pud[part9(1u, at(q))])); } }
  atomicStore(&pud[part9(1u, i)], max(H, low));
}
//#kernel name
//#use P:u pud:a
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); let H = atomicLoad(&pud[part9(0u, i)]); let L = atomicLoad(&pud[part9(1u, i)]); if (L >= OPEN || L < H + 40u) { return; }
  var me = max(atomicLoad(&pud[part9(2u, i)]), (min((L - H) / 5u, 8191u) << 19u) | i);
  for (var k = 0; k < 9; k++) { let q = c + vec2i(k % 3 - 1, k / 3 - 1); if (k == 4 || !inq(q)) { continue; } let j = at(q); let M = atomicLoad(&pud[part9(1u, j)]); if (max(L, M) - min(L, M) <= 4u) { me = max(me, atomicLoad(&pud[part9(2u, j)])); } }
  atomicStore(&pud[part9(2u, i)], me);
}
//#kernel gain
//#use P:u dampTex:t phiTex:t mistTex:t velT:t smp:s pud:a
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); let K = atomicLoad(&pud[part9(2u, i)]); if (K == 0u) { return; } let j = K & 0x7ffffu;
  let p = spot(c, f32(atomicLoad(&pud[part9(0u, i)])) * UM); let film = textureSampleLevel(dampTex, smp, (p + vec3f(0.0, 0.3, 0.0)) / Nf, 0.0).x; let q = (p + vec3f(0.0, 0.6, 0.0)) / Nf;
  // Simulated water that stands here belongs to the puddle: how deep it is, no more than fits below the rim, in 0.2 mm.
  let room = f32(atomicLoad(&pud[part9(1u, i)]) - atomicLoad(&pud[part9(0u, i)])) * UM; var sum = 0.0; let n = clamp(ceil(room / (0.25 * P.h)), 1.0, 12.0); let dy = room / n;
  for (var a = 0.5; a < n; a += 1.0) { sum += dy * clamp(0.5 - textureSampleLevel(phiTex, smp, (p + vec3f(0.0, a * dy / P.h, 0.0)) / Nf, 0.0).x * P.h / dy, 0.0, 1.0); }
  let u = textureLoad(velT, clamp(vec3i(p + vec3f(0.0, 0.6, 0.0)), vec3i(0), N.xyz - 1), 0).xyz; let flow = select(0.0, clamp(length(u) * 1.5 - 0.15, 0.0, 1.0), sum > 0.0);
  atomicAdd(&pud[part9(4u, j)], u32(film * 63.0)); atomicAdd(&pud[part9(5u, j)], 1u); atomicAdd(&pud[part9(6u, j)], u32(sum * 5000.0)); atomicAdd(&pud[part9(9u, j)], u32(room * 5000.0));
  atomicAdd(&pud[part9(7u, j)], u32(63.0 * max(flow, min(textureSampleLevel(mistTex, smp, q, 0.0).x * 0.0122 * 60.0, 1.0))));
}
//#kernel live
//#use P:u pud:a
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); let K = atomicLoad(&pud[part9(2u, i)]); if (K == 0u || (K & 0x7ffffu) != i) { return; }
  let dt = 2.0 * P.frameDt; /* runs every second frame */ let n = max(f32(atomicLoad(&pud[part9(5u, i)])), 1.0); let film = f32(atomicLoad(&pud[part9(4u, i)])) / (63.0 * n); let has = f32(atomicLoad(&pud[part9(6u, i)])) / max(f32(atomicLoad(&pud[part9(9u, i)])), 1.0); let hits = f32(atomicLoad(&pud[part9(7u, i)])) / (63.0 * n);
  let D = max(f32(K >> 19u) * 5e-5, 0.003); var f = bitcast<f32>(atomicLoad(&pud[part9(3u, i)])); f = min(f + dt * (0.0022 * film / D + 4.0 * has), 1.0) * exp(-dt / 240.0); /* a full film brings about 2 mm a second; where simulated water has come in, more of it runs in than the coarse grid can show */ f = max(f, mix(f, min(has, 1.0), 1.0 - exp(-dt * 6.0)));
  var r = bitcast<f32>(atomicLoad(&pud[part9(8u, i)])); r = mix(r, hits, 1.0 - exp(-dt * 2.5));
  atomicStore(&pud[part9(3u, i)], bitcast<u32>(f)); atomicStore(&pud[part9(8u, i)], bitcast<u32>(r)); for (var k = 4u; k < 8u; k++) { atomicStore(&pud[part9(k, i)], 0u); } atomicStore(&pud[part9(9u, i)], 0u);
}
//#kernel show
//#use P:u pud:a out:w
/// Level of the water at a place (m), below 0 = none.
fn level(i: u32) -> f32 { let K = atomicLoad(&pud[part9(2u, i)]); if (K == 0u) { return -1.0; } let f = bitcast<f32>(atomicLoad(&pud[part9(3u, K & 0x7ffffu)])); return f32(atomicLoad(&pud[part9(1u, i)])) * UM - f32(K >> 19u) * 5e-5 * (1.0 - sqrt(f)) - 0.001 * step(f, 0.0); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = cellOf(g); if (!inq(c)) { return; } let i = at(c); var w = level(i); var from_ = i; let H = f32(atomicLoad(&pud[part9(0u, i)])) * UM;
  if (w < 0.0) { for (var k = 0; k < 25; k++) { let q = c + vec2i(k % 5 - 2, k / 5 - 2); if (!inq(q)) { continue; } let v = level(at(q)); if (v > w && H > v - 6e-4) { w = v; from_ = at(q); } } } // the level goes on under the rim, so that the edge follows the stone and not the cells; not where the water would run off
  if (w < 0.0) { textureStore(out, c, vec4f(-0.05, 0.0, 0.0, 0.0)); return; }
  let restless = bitcast<f32>(atomicLoad(&pud[part9(8u, atomicLoad(&pud[part9(2u, from_)]) & 0x7ffffu)])); let hi = floor(w * 64.0) / 64.0;
  textureStore(out, c, vec4f(clamp(w - H, -0.05, 0.5), restless, hi, w - hi)); // depth, unrest, and the level in two parts: a half float alone is too coarse for it
}
