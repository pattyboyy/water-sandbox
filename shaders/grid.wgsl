// Shared helpers for the staggered (MAC) simulation grid. Positions are in cell units,
// velocities in m/s. Face component a of cell c lives on the minus side of the cell.
const N = vec3i(NX, NY, NZ);
const Nf = vec3f(f32(NX), f32(NY), f32(NZ));
const TILE = vec3i(8, 8, 4);
const TN = vec3i((NX + 7) / 8, (NY + 7) / 8, (NZ + 3) / 4);
const FLUID = 1u; const NEARBODY = 4u;
const FIX = 131072.0;
const PI = 3.14159265;

fn idx(c: vec3i) -> u32 { return u32(c.x + NX * (c.y + NY * c.z)); }
// The place of a cell in the order the parcels are sorted in: cubes of 16 cells one after the other, inside along a Hilbert curve (after Skilling 2004).
// So parcels that follow each other in memory are neighbours in the water, wherever a group of them begins: 512 fill about 4 x 4 x 4 cells.
fn sidx(c: vec3i) -> u32 {
  let b = c / 16; var x = vec3u(c & vec3i(15));
  for (var q = 8u; q > 1u; q >>= 1u) { let p = q - 1u; for (var i = 0u; i < 3u; i++) { if ((x[i] & q) != 0u) { x.x ^= p; } else { let t = (x.x ^ x[i]) & p; x.x ^= t; x[i] ^= t; } } }
  x.y ^= x.x; x.z ^= x.y; var t = 0u; for (var q = 8u; q > 1u; q >>= 1u) { if ((x.z & q) != 0u) { t ^= q - 1u; } } x ^= vec3u(t);
  var r = 0u; for (var k = 0u; k < 4u; k++) { let e = (x >> vec3u(3u - k)) & vec3u(1u); r = (r << 3u) | (e.x << 2u) | (e.y << 1u) | e.z; }
  return u32(b.x + NX / 16 * (b.y + NY / 16 * b.z)) * 4096u + r;
}
fn inb(c: vec3i) -> bool { return all(c >= vec3i(0)) && all(c < N); }
fn tileBase(t: u32) -> vec3i {
  let i = i32(t); return vec3i(i % TN.x, (i / TN.x) % TN.y, i / (TN.x * TN.y)) * TILE;
}
// Drops drawn for a loose parcel and for a piece of spray (spray.wgsl), three corners each.
//#if HALF
const SHOWN = 16u; const FINE = 3u;
//#else
const SHOWN = 8u; const FINE = 1u;
//#endif
//#include parcel.wgsl
fn frac3(f: u32) -> vec3f { return unpack4x8unorm(f).xyz; }
fn isFluid(f: u32) -> bool { return ((f >> 24u) & FLUID) != 0u; }

fn hash(x: u32) -> u32 { // pcg
  let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w;
}
var<private> seed: u32;
fn rnd() -> f32 { seed = hash(seed); return f32(seed >> 8u) / 16777216.0; }
fn rnd3() -> vec3f { return vec3f(rnd(), rnd(), rnd()); }
/// Water thrown out together stays together: without drag, the velocity a drop would have had at time zero never changes in flight.
/// Noise over that velocity (0 to 1, mean about 0.5) picks out the same threads and clumps of drops for as long as they fly.
fn thrown(v: vec3f, g: vec3f, t: f32) -> f32 {
  let w = v - g * t; var r = 0.0; for (var o = 0; o < 2; o++) { let q = w * select(2.4, 6.5, o == 1); let i = vec3i(floor(q)); let f = fract(q); let u = f * f * (3.0 - 2.0 * f); var s = 0.0;
    for (var k = 0u; k < 8u; k++) { let c = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = i + vec3i(c); let x = mix(1.0 - u, u, vec3f(c)); s += x.x * x.y * x.z * f32(hash(bitcast<u32>(n.x) + hash(bitcast<u32>(n.y) + hash(bitcast<u32>(n.z) + u32(o) * 77u))) >> 8u) / 16777216.0; }
    r += s * select(0.6, 0.4, o == 1); } return r; }
/// The tank in eight parts, for sound: four along x, two along z.
fn part(p: vec3f) -> u32 { return u32(clamp(p.x / Nf.x * 4.0, 0.0, 3.0)) + select(0u, 4u, p.z > Nf.z * 0.5); }
