// The four panes unrolled into one strip: s runs around the tank in metres, y up. Shared by the drops on the glass
// (glass.wgsl), the spray that makes them and the renderer.
// The outside of the same panes follows behind: s + paneW. Neither side runs on into the other.
const GCELL = 0.02; // m, search grid for drops; drops reach at most half a cell
fn paneW(L: vec3f) -> f32 { return 2.0 * (L.x + L.z); }
/// Cell c + k on a ring of n cells: goes around the corner, but stays on its side of the glass.
fn onSide(c: i32, k: i32, n: i32) -> i32 { let b = select(0, n, c >= n); return b + (c + k - b + n) % n; }
/// Strip coordinate of a place next to a pane.
fn paneS(p: vec3f, L: vec3f) -> f32 {
  let d = vec4f(p.z, L.x - p.x, L.z - p.z, p.x); let m = min(min(d.x, d.y), min(d.z, d.w));
  if (m == d.x) { return clamp(p.x, 0.0, L.x); } if (m == d.y) { return L.x + clamp(p.z, 0.0, L.z); } if (m == d.z) { return L.x + L.z + clamp(L.x - p.x, 0.0, L.x); } return 2.0 * L.x + L.z + clamp(L.z - p.z, 0.0, L.z);
}
fn paneP(s: f32, y: f32, L: vec3f) -> vec3f {
  if (s < L.x) { return vec3f(s, y, 0.0); } if (s < L.x + L.z) { return vec3f(L.x, y, s - L.x); } if (s < 2.0 * L.x + L.z) { return vec3f(2.0 * L.x + L.z - s, y, L.z); } return vec3f(0.0, y, 2.0 * (L.x + L.z) - s);
}
/// Normal into the tank, and the direction in which s grows.
fn paneN(s: f32, L: vec3f) -> vec3f { if (s < L.x) { return vec3f(0.0, 0.0, 1.0); } if (s < L.x + L.z) { return vec3f(-1.0, 0.0, 0.0); } if (s < 2.0 * L.x + L.z) { return vec3f(0.0, 0.0, -1.0); } return vec3f(1.0, 0.0, 0.0); }
fn paneT(s: f32, L: vec3f) -> vec3f { if (s < L.x) { return vec3f(1.0, 0.0, 0.0); } if (s < L.x + L.z) { return vec3f(0.0, 0.0, 1.0); } if (s < 2.0 * L.x + L.z) { return vec3f(-1.0, 0.0, 0.0); } return vec3f(0.0, 0.0, -1.0); }
/// A flying drop of radius r that hits the glass at x, going along it at v (m/s): one that hits head on spatters around itself, one that
/// comes in at a slant smears out into a row of ever smaller beads. splats() of them, k = 0 is what sticks in the middle.
fn splats(v: f32) -> i32 { return 3 + i32(clamp(v, 0.0, 5.0)); }
fn splat(x: vec2f, v: vec2f, r: f32, k: i32) -> vec4f {
  if (k == 0) { return vec4f(x, r, 0.0); } let sp = length(v); if (sp < 1.0) { let a = 6.283 * rnd(); return vec4f(x + vec2f(cos(a), sin(a)) * r * (1.5 + 2.0 * rnd()), r * (0.25 + 0.3 * rnd()), 0.0); }
  let d = v / sp; let far = 1.35 + f32(k - 1) * (0.8 + 0.22 * sp * rnd()); return vec4f(x + r * (d * far + vec2f(-d.y, d.x) * (rnd() - 0.5) * 0.25 * far), r * 0.55 * pow(0.82, f32(k)) * (0.75 + 0.5 * rnd()), 0.0);
}
