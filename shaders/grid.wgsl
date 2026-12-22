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
// Parcel speed with a ninth of the gradient in w. Phones keep it in 8 bytes instead of 16, as exact as the gradients next to it: their memory is slow.
//#if HALF
fn speed(q: vec2u) -> vec4f { return vec4f(unpack2x16float(q.x), unpack2x16float(q.y)); }
// Many graphics chips cut off the digits that do not fit. Every speed would shrink a little in every step, 2 % of the energy each second: so round first.
fn kept(v: vec4f) -> vec2u { let r = bitcast<vec4f>((bitcast<vec4u>(v) + 0x1000u) & vec4u(0xffffe000u)); return vec2u(pack2x16float(r.xy), pack2x16float(r.zw)); }
//#else
fn speed(v: vec4f) -> vec4f { return v; }
fn kept(v: vec4f) -> vec4f { return v; }
//#endif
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
