// Primitive distance functions shared by solids, rigid bodies and the renderer.
fn qrot(q: vec4f, v: vec3f) -> vec3f { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
fn qinv(q: vec4f) -> vec4f { return vec4f(-q.xyz, q.w); }
fn qmul(a: vec4f, b: vec4f) -> vec4f {
  return vec4f(a.w * b.xyz + b.w * a.xyz + cross(a.xyz, b.xyz), a.w * b.w - dot(a.xyz, b.xyz));
}
fn smin(a: f32, b: f32, k: f32) -> f32 {
  if (k <= 0.0) { return min(a, b); }
  let h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25;
}
fn sdBox(p: vec3f, b: vec3f) -> f32 {
  let q = abs(p) - b; return length(max(q, vec3f(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}
fn sdCyl(p: vec3f, r: f32, hh: f32) -> f32 {
  let d = vec2f(length(p.xz) - r, abs(p.y) - hh); return min(max(d.x, d.y), 0.0) + length(max(d, vec2f(0.0)));
}
fn sdTorus(p: vec3f, R: f32, r: f32) -> f32 { return length(vec2f(length(p.xz) - R, p.y)) - r; }
fn sdEllipsoid(p: vec3f, r: vec3f) -> f32 {
  let k0 = length(p / r); let k1 = length(p / (r * r)); return k0 * (k0 - 1.0) / max(k1, 1e-4);
}
fn sdCapsule(p: vec3f, a: vec3f, b: vec3f, r: f32) -> f32 {
  let pa = p - a; let ba = b - a; let h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0); return length(pa - ba * h) - r;
}
/// Rubber duck, unit scale: body about 1 long, origin near the centre of buoyancy.
fn sdDuck(p0: vec3f) -> vec2f {
  let p = vec3f(p0.x, p0.y, abs(p0.z));
  var d = sdEllipsoid(p - vec3f(-0.04, 0.0, 0.0), vec3f(0.50, 0.30, 0.36));
  d = smin(d, sdEllipsoid(p - vec3f(-0.47, 0.17, 0.0), vec3f(0.17, 0.10, 0.13)), 0.22);
  d = smin(d, sdEllipsoid(p - vec3f(-0.10, 0.06, 0.30), vec3f(0.27, 0.15, 0.10)), 0.07);
  d = smin(d, length(p - vec3f(0.27, 0.45, 0.0)) - 0.245, 0.14);
  let beak = sdEllipsoid(p - vec3f(0.53, 0.40, 0.0), vec3f(0.14, 0.045, 0.12));
  let eye = length(p - vec3f(0.43, 0.52, 0.135)) - 0.045;
  var m = 0.0; if (beak < d) { m = 1.0; } if (eye < min(d, beak)) { m = 2.0; }
  return vec2f(min(d, min(beak, eye)), m);
}

struct Body { // positions in metres, sim space
  pos: vec4f,   // xyz, inverse mass
  q: vec4f,
  v: vec4f,     // linear velocity, shape id
  w: vec4f,     // angular velocity, material id
  he: vec4f,    // half extents, bounding radius
  dv: vec4f,    // last fluid+gravity velocity change (added-mass coupling), volume
  dw: vec4f,    // last angular change, density
  col: vec4f,   // albedo, roughness
};
// shapes: 0 sphere, 1 rounded box, 2 cylinder, 3 torus, 4 duck
fn bodyLocal(b: Body, lp: vec3f) -> f32 {
  let s = i32(b.v.w); let he = b.he.xyz;
  switch (s) {
    case 0: { return length(lp) - he.x; }
    case 1: { let r = 0.12 * min(he.x, min(he.y, he.z)); return sdBox(lp, he - r) - r; }
    case 2: { let r = 0.10 * min(he.x, he.y); return sdCyl(lp, he.x - r, he.y - r) - r; }
    case 3: { return sdTorus(lp, he.x - he.y, he.y); }
    default: { return sdDuck(lp / he.x).x * he.x; }
  }
}
fn bodySdf(b: Body, p: vec3f) -> f32 { return bodyLocal(b, qrot(qinv(b.q), p - b.pos.xyz)); }
fn bodyVel(b: Body, p: vec3f) -> vec3f { return b.v.xyz + cross(b.w.xyz, p - b.pos.xyz); }
fn bodyNormal(b: Body, p: vec3f) -> vec3f {
  let lp = qrot(qinv(b.q), p - b.pos.xyz); let e = vec2f(1.0, -1.0) * 0.004 * b.he.w;
  let n = e.xyy * bodyLocal(b, lp + e.xyy) + e.yyx * bodyLocal(b, lp + e.yyx)
        + e.yxy * bodyLocal(b, lp + e.yxy) + e.xxx * bodyLocal(b, lp + e.xxx);
  return qrot(b.q, normalize(n + vec3f(1e-9)));
}
// Unwrapping for the wetness maps: octahedral for solid shapes, angle by angle for rings.
const BM = 48u;
fn bodyUV(b: Body, lp: vec3f) -> vec2f {
  if (i32(b.v.w) == 3) { return fract(vec2f(atan2(lp.z, lp.x), atan2(lp.y, length(lp.xz) - (b.he.x - b.he.y))) / 6.2831853 + 0.5); }
  var d = lp / b.he.xyz; d /= max(abs(d.x) + abs(d.y) + abs(d.z), 1e-6); let f = (1.0 - abs(d.yx)) * select(vec2f(-1.0), vec2f(1.0), d.xy >= vec2f(0.0)); return select(f, d.xy, d.z >= 0.0) * 0.5 + 0.5;
}
fn bodyPoint(b: Body, uv: vec2f) -> vec3f { // the surface point, in body space, that maps to uv
  if (i32(b.v.w) == 3) { let a = (uv - 0.5) * 6.2831853; let R = b.he.x - b.he.y + b.he.y * cos(a.y); return vec3f(R * cos(a.x), b.he.y * sin(a.y), R * sin(a.x)); }
  let q = uv * 2.0 - 1.0; var d = vec3f(q, 1.0 - abs(q.x) - abs(q.y)); if (d.z < 0.0) { d = vec3f((1.0 - abs(q.yx)) * select(vec2f(-1.0), vec2f(1.0), q >= vec2f(0.0)), d.z); }
  let r = normalize(d * b.he.xyz); var p = r * b.he.w * 1.05; for (var i = 0; i < 14; i++) { p -= r * bodyLocal(b, p); } return p;
}
