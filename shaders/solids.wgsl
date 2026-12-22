//#include grid.wgsl
//#include sdf.wgsl
struct Prim { a: vec4f, b: vec4f, q: vec4f, c: vec4f }; // centre+type, size+blend, rotation, material/op/noise amp/noise freq

fn h3(p: vec3f) -> f32 { let q = vec3u(vec3i(p) + 4096); return f32(hash(q.x + hash(q.y + hash(q.z))) >> 8u) / 16777216.0; }
fn vnoise(p: vec3f) -> f32 {
  let i = floor(p); let f = p - i; let u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(mix(h3(i), h3(i + vec3f(1, 0, 0)), u.x), mix(h3(i + vec3f(0, 1, 0)), h3(i + vec3f(1, 1, 0)), u.x), u.y),
    mix(mix(h3(i + vec3f(0, 0, 1)), h3(i + vec3f(1, 0, 1)), u.x), mix(h3(i + vec3f(0, 1, 1)), h3(i + vec3f(1, 1, 1)), u.x), u.y), u.z) * 2.0 - 1.0;
}
fn ridged(p0: vec3f) -> f32 {
  var p = p0; var a = 0.5; var s = 0.0;
  for (var i = 0; i < 5; i++) { s += a * (1.0 - 2.0 * abs(vnoise(p))); a *= 0.5; p = p.yzx * 2.03 + 1.7; } return s;
}
fn primSdf(q: Prim, m: vec3f) -> f32 {
  let p = qrot(qinv(q.q), m - q.a.xyz); var d: f32;
  switch (i32(q.a.w)) {
    case 0: { d = length(p) - q.b.x; }
    case 1: { let r = 0.06 * min(q.b.x, min(q.b.y, q.b.z)); d = sdBox(p, q.b.xyz - r) - r; }
    case 2: { d = sdCyl(p, q.b.x, q.b.y); }
    case 3: { d = sdTorus(p, q.b.x, q.b.y); }
    case 4: { d = sdEllipsoid(p, q.b.xyz); }
    case 5: { d = p.y; }                                    // half space
    case 6: { d = max(abs(length(p.xz) - q.b.x) - q.b.z, abs(p.y) - q.b.y); } // tube
    default: { d = p.y; }
  }
  if (q.c.z > 0.0) { d -= ridged(m * q.c.w) * q.c.z; }
  return d;
}

//#kernel bake
//#use P:u prims:r:Prim out:w
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let F = vec3f(textureDimensions(out)); if (any(vec3f(g) >= F)) { return; }
  let m = (vec3f(g) + 0.5) / F * Nf * P.h; var d = 1e3;
  for (var i = 0u; i < P.nPrims; i++) {
    let q = prims[i]; let s = primSdf(q, m); let k = q.b.w;
    if (q.c.y == 0.0) { d = smin(d, s, k); } else if (q.c.y == 1.0) { d = -smin(-d, s, k); } else { d = max(d, s); }
  }
  textureStore(out, g, vec4f(clamp(d / P.h, -30.0, 30.0), 0.0, 0.0, 0.0));
}

//#kernel fractions
//#use P:u solidTex:t smp:s solidF:rw restRho:rw
fn phi(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / Nf, 0.0).x; }
@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec3i(g); if (!inb(c)) { return; } let i = idx(c); var fr = vec3f(1.0);
  for (var a = 0; a < 3; a++) {
    if (c[a] == 0) { fr[a] = 0.0; continue; }
    if (P.hasSolid == 0u) { continue; }
    var s = 0.0; let b1 = (a + 1) % 3; let b2 = (a + 2) % 3;
    for (var k = 0; k < 4; k++) { var q = vec3f(c); q[b1] += 0.25 + 0.5 * f32(k & 1); q[b2] += 0.25 + 0.5 * f32(k >> 1); s += clamp(0.5 + phi(q) * 2.0, 0.0, 1.0); }
    fr[a] = s * 0.25; if (fr[a] < 0.06) { fr[a] = 0.0; }
  }
  solidF[i] = pack4x8unorm(vec4f(fr, 0.0)) & 0xffffffu;
  var rho = 0.0;
  for (var k = 0; k < 64; k++) { // rest density seen by the trilinear kernel, minus the part behind walls
    let o = vec3f(vec3i(k & 3, (k >> 2) & 3, k >> 4)) * 0.5 - 0.75; let q = vec3f(c) + 0.5 + o;
    if (any(q < vec3f(0.0)) || any(q > Nf)) { continue; }
    let w = (1.0 - abs(o)) * 0.5; var open = 1.0; if (P.hasSolid != 0u) { open = clamp(0.5 + phi(q) * 2.0, 0.0, 1.0); }
    rho += w.x * w.y * w.z * open;
  }
  restRho[i] = max(rho, 0.15) * 8.0;
}
