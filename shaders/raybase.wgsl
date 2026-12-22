// Random numbers and boxes, shared by everything that traces rays.
const PI = 3.14159265;
fn hash(x: u32) -> u32 { let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
var<private> seed: u32;
fn rnd() -> f32 { seed = hash(seed); return f32(seed >> 8u) / 16777216.0; }

fn boxHit(ro: vec3f, rd: vec3f, lo: vec3f, hi: vec3f) -> vec2f {
  let i = 1.0 / rd; let a = (lo - ro) * i; let b = (hi - ro) * i; let mn = min(a, b); let mx = max(a, b);
  return vec2f(max(mn.x, max(mn.y, mn.z)), min(mx.x, min(mx.y, mx.z)));
}
fn boxN(p: vec3f, lo: vec3f, hi: vec3f) -> vec3f { // outward normal of the closest face
  let c = (lo + hi) * 0.5; let q = (p - c) / (hi - lo); let a = abs(q);
  if (a.x > a.y && a.x > a.z) { return vec3f(sign(q.x), 0.0, 0.0); } if (a.y > a.z) { return vec3f(0.0, sign(q.y), 0.0); } return vec3f(0.0, 0.0, sign(q.z));
}
