// Atmosphere (Rayleigh + Mie + ozone single scattering with a multiple-scattering estimate),
// ray-marched volumetric clouds and a distant ridge line, baked to a lat-long HDR map.
const PI = 3.14159265; const RE = 6360e3; const RA = 6460e3;
const BR = vec3f(5.802e-6, 13.558e-6, 33.1e-6); const BM = 3.996e-6; const BO = vec3f(0.650e-6, 1.881e-6, 0.085e-6);
fn hash(x: u32) -> u32 { let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
fn h3(p: vec3f) -> f32 { let q = vec3u(vec3i(p) + 65536); return f32(hash(q.x + hash(q.y + hash(q.z))) >> 8u) / 16777216.0; }
fn vnoise(p: vec3f) -> f32 {
  let i = floor(p); let f = p - i; let u = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(h3(i), h3(i + vec3f(1, 0, 0)), u.x), mix(h3(i + vec3f(0, 1, 0)), h3(i + vec3f(1, 1, 0)), u.x), u.y),
    mix(mix(h3(i + vec3f(0, 0, 1)), h3(i + vec3f(1, 0, 1)), u.x), mix(h3(i + vec3f(0, 1, 1)), h3(i + vec3f(1, 1, 1)), u.x), u.y), u.z);
}
fn fbm(p0: vec3f, n: i32) -> f32 { var p = p0; var a = 0.5; var s = 0.0; for (var i = 0; i < n; i++) { s += a * vnoise(p); p = p * 2.03 + vec3f(3.1, 1.7, 5.3); a *= 0.5; } return s; }
fn sph(ro: vec3f, rd: vec3f, r: f32) -> vec2f { let b = dot(ro, rd); let d = b * b - dot(ro, ro) + r * r; if (d < 0.0) { return vec2f(-1.0); } let q = sqrt(d); return vec2f(-b - q, -b + q); }
fn dens(h: f32) -> vec3f { return vec3f(exp(-h / 8000.0), exp(-h / 1200.0) * K.turb, max(0.0, 1.0 - abs(h - 25000.0) / 15000.0)); }
fn ext(d: vec3f) -> vec3f { return BR * d.x + BM * 1.11 * d.y + BO * d.z; }
fn transmit(p: vec3f, l: vec3f) -> vec3f {
  let g = sph(p, l, RE - 200.0); if (g.x > 0.0) { return vec3f(0.0); }
  let t = sph(p, l, RA).y; var s = vec3f(0.0); let n = 16; let dt = t / f32(n);
  for (var i = 0; i < n; i++) { s += dens(length(p + l * (f32(i) + 0.5) * dt) - RE) * dt; } return exp(-ext(s));
}
fn atmosphere(rd: vec3f, tmax: f32) -> array<vec3f, 2> {
  let ro = vec3f(0.0, RE + 60.0, 0.0); let L = K.sun.xyz; let mu = dot(rd, L);
  var t = sph(ro, rd, RA).y; let g = sph(ro, rd, RE); if (g.x > 0.0) { t = g.x; } t = min(t, tmax);
  let pr = 3.0 / (16.0 * PI) * (1.0 + mu * mu); let gg = 0.78; let pm = (1.0 - gg * gg) / (4.0 * PI * pow(1.0 + gg * gg - 2.0 * gg * mu, 1.5));
  var T = vec3f(1.0); var S = vec3f(0.0); let n = 40; var prev = 0.0;
  for (var i = 0; i < n; i++) {
    let u = (f32(i) + 1.0) / f32(n); let te = t * u * u; let dt = te - prev; let p = ro + rd * (prev + dt * 0.5); prev = te;
    let d = dens(max(0.0, length(p) - RE)); let e = ext(d); let st = exp(-e * dt); let tl = transmit(p, L);
    let sc = BR * d.x + BM * d.y; let up = normalize(p);
    let ms = vec3f(0.80, 0.90, 1.26) * 1.05 * smoothstep(-0.12, 0.35, dot(up, L)) * mix(transmit(p, normalize(L + up * 0.6)), vec3f(1.0), 0.35); // multiple scattering
    let src = (BR * d.x * pr + BM * d.y * pm) * tl + sc * ms / (4.0 * PI);
    S += T * (src - src * st) / max(e, vec3f(1e-12)); T *= st;
  }
  return array<vec3f, 2>(S * K.sunI, T);
}
fn cloudD(p: vec3f, hi: bool) -> f32 {
  let h = (length(p) - RE - 1500.0) / 1700.0; if (h < 0.0 || h > 1.0) { return 0.0; }
  let q = p * vec3f(1.0, 1.0, 1.0) / 2600.0 + vec3f(K.seed * 13.7, 0.0, K.seed * 7.1);
  let cover = smoothstep(0.25, 0.75, vnoise(q * 0.27 + 9.0)) * 0.35 + K.cloud;
  var d = fbm(q, 4) - (1.0 - cover) * 0.62 - 0.22 * abs(h * 2.0 - 0.7);
  if (d < 0.0) { return 0.0; }
  if (hi) { d -= fbm(q * 9.0, 3) * 0.09; }
  return clamp(d * 3.2, 0.0, 1.0) * smoothstep(0.0, 0.12, h);
}
//#kernel sky
//#use K:u out:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let px = vec2u(g.x, g.y + u32(K.row)); let sz = vec2f(textureDimensions(out)); if (any(vec2f(px) >= sz)) { return; }
  let uv = (vec2f(px) + 0.5) / sz; let th = uv.y * PI; let ph = (uv.x - 0.5) * 2.0 * PI;
  var rd = vec3f(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)); let below = rd.y < 0.0;
  let L = K.sun.xyz; let ro = vec3f(0.0, RE + 60.0, 0.0); let r0 = rd;
  if (below) { rd.y = 0.0006; rd = normalize(rd); }
  let at = atmosphere(rd, 1e9); var col = at[0];
  let sunG = transmit(ro, L) * K.sunI;
  // clouds
  if (!below && rd.y > 0.012) {
    let a = sph(ro, rd, RE + 1500.0).y; let b = sph(ro, rd, RE + 3200.0).y; let n = 72; let dt = min(b - a, 24000.0) / f32(n);
    var T = 1.0; var S = vec3f(0.0); let jit = f32(hash(px.x + px.y * 8192u) >> 8u) / 16777216.0; var dist = 0.0; var ws = 0.0;
    let mu = dot(rd, L); let g1 = 0.8; let g2 = -0.25;
    let phase = mix((1.0 - g2 * g2) / pow(1.0 + g2 * g2 - 2.0 * g2 * mu, 1.5), (1.0 - g1 * g1) / pow(1.0 + g1 * g1 - 2.0 * g1 * mu, 1.5), 0.55) / (4.0 * PI);
    let amb = atmosphere(vec3f(0.0, 1.0, 0.0), 1e9)[0] * 1.4 + sunG * 0.02; let sunC = transmit(vec3f(0.0, RE + 2400.0, 0.0), L) * K.sunI;
    for (var i = 0; i < n; i++) {
      let t = a + (f32(i) + jit) * dt; let p = ro + rd * t; let d = cloudD(p, true); if (d <= 0.0) { continue; }
      var od = 0.0; for (var k = 1; k <= 6; k++) { od += cloudD(p + L * 55.0 * f32(k * k) * 0.5, false) * 55.0 * f32(k); }
      let sg = 0.011; let e = sg * d * dt; let powder = 1.0 - exp(-od * sg * 2.0 - 0.35);
      let li = sunC * (exp(-od * sg) * phase + 0.22 * exp(-od * sg * 0.22) / (4.0 * PI) * 2.0) * powder * 1.6 + amb * (0.25 + 0.6 * (length(p) - RE - 1500.0) / 1700.0) * 0.55;
      let st = exp(-e); S += T * li * (1.0 - st); dist += T * (1.0 - st) * t; ws += T * (1.0 - st); T *= st; if (T < 0.01) { break; }
    }
    if (ws > 1e-3) { // aerial perspective in front of the cloud
      let ap = exp(-dist / ws * vec3f(1.0, 1.35, 2.0) * 2.4e-5 * K.turb); col = mix(col, col * T + S * ap + col * (1.0 - ap) * (1.0 - T), smoothstep(0.012, 0.07, rd.y));
    }
  }
  // distant ridges, three layers with haze
  let az = vec3f(normalize(r0.xz), 0.0).xyz; let el = r0.y / max(length(r0.xz), 1e-4);
  for (var k = 0; k < 3; k++) {
    let fk = f32(k); let q = vec3f(az.xy * (5.0 + fk * 3.2) + 31.0 * fk, 0.7 * fk);
    let hgt = (fbm(q, 5) - 0.32) * (0.105 - 0.027 * fk) + 0.004; let e = smoothstep(hgt + 0.0012, hgt - 0.0012, el);
    if (e > 0.0) {
      let haze = mix(0.93, 0.52, fk * 0.5); let nn = fbm(vec3f(az.xy * 90.0, el * 260.0), 3);
      let base = (sunG * max(L.y, 0.03) * 0.022 + at[0] * 0.05) * (0.5 + nn) * vec3f(0.75, 0.95, 0.7); col = mix(col, mix(base, at[0] * 0.96, haze), e);
    }
  }
  if (below) { // hazy plain seen by refracted / reflected rays that never meet real geometry
    let f = exp(r0.y * 60.0); col = mix((sunG * max(L.y, 0.02) * 0.09 + atmosphere(vec3f(0.0, 1.0, 0.0), 1e9)[0] * 0.8) * vec3f(0.55, 0.52, 0.47), col, f);
  }
  textureStore(out, px, vec4f(max(col, vec3f(0.0)), 1.0));
}
//#kernel studio
//#use K:u out:w
// Black venue: a large soft light above the tank and a faint glow around it, seen only by the water, the glass and the objects.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); if (any(vec2f(g.xy) >= sz)) { return; }
  let uv = (vec2f(g.xy) + 0.5) / sz; let th = uv.y * PI; let ph = (uv.x - 0.5) * 2.0 * PI; let d = vec3f(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)); var c = 0.0;
  if (d.y > 0.0) { let q = abs(d.xz) / max(d.y, 1e-3); let e = smoothstep(vec2f(1.30, 0.74), vec2f(0.80, 0.30), q); let r = q / vec2f(1.05, 0.52); c = 1.7 * e.x * e.y * (0.35 + 1.96 * exp(-2.2 * dot(r, r))) /* brightest in the middle, or its mirror image on the waves looks like chips of paint */ + 0.34 * pow(smoothstep(0.0, 1.0, d.y), 1.4); }
  textureStore(out, g.xy, vec4f(vec3f(0.995, 1.0, 1.0) * c * K.lamp.w, 1.0));
}
//#kernel irradiance
//#use K:u skyTex:t smp:s light:rw
// light[0] sun irradiance at ground, light[1..9] order-2 SH of the sky irradiance, light[10] sky irradiance on level ground
@compute @workgroup_size(1) fn main() {
  var sh = array<vec3f, 9>(); var W = 0.0;
  for (var y = 0; y < 32; y++) { for (var x = 0; x < 64; x++) {
    let uv = (vec2f(f32(x), f32(y)) + 0.5) / vec2f(64.0, 32.0); let th = uv.y * PI; let ph = (uv.x - 0.5) * 2.0 * PI;
    let d = vec3f(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)); let w = sin(th); W += w;
    let c = min(textureSampleLevel(skyTex, smp, uv, f32(firstLeadingBit(textureDimensions(skyTex).x)) - 6.0).rgb, vec3f(200.0)) * w;
    sh[0] += c * 0.282095; sh[1] += c * 0.488603 * d.y; sh[2] += c * 0.488603 * d.z; sh[3] += c * 0.488603 * d.x;
    sh[4] += c * 1.092548 * d.x * d.y; sh[5] += c * 1.092548 * d.y * d.z; sh[6] += c * 0.315392 * (3.0 * d.z * d.z - 1.0);
    sh[7] += c * 1.092548 * d.x * d.z; sh[8] += c * 0.546274 * (d.x * d.x - d.y * d.y);
  } }
  let s0 = transmit(vec3f(0.0, RE + 60.0, 0.0), K.sun.xyz) * K.sunI; light[0] = vec4f(mix(s0, vec3f(0.97, 1.0, 0.93) * dot(s0, vec3f(0.2126, 0.7152, 0.0722)), K.neutral), 0.0); if (K.lamp.w > 0.0) { light[0] = vec4f(K.lamp.rgb, 0.0); } // among green leaves a warm sun turns white water pink
  let A = array<f32, 9>(PI, 2.0944, 2.0944, 2.0944, 0.7854, 0.7854, 0.7854, 0.7854, 0.7854);
  for (var i = 0; i < 9; i++) { light[i + 1] = vec4f(sh[i] * 4.0 * PI / W * A[i], 0.0); }
  light[10] = vec4f(max(vec3f(0.0), light[1].rgb * 0.282095 + 0.488603 * light[2].rgb - 0.315392 * light[7].rgb - 0.546274 * light[9].rgb), 0.0); // shIrr() of straight up
}
//#kernel mip
//#use K:u src:t out:w smp:s
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); if (any(vec2f(g.xy) >= sz)) { return; }
  textureStore(out, g.xy, textureSampleLevel(src, smp, (vec2f(g.xy) + 0.5) / sz, 0.0));
}
//#kernel noise
//#use K:u out:w
// Tiling material noise: r fbm, g fine grain, b cellular cracks, a large blotches.
fn hp(p: vec2i, per: i32, s: u32) -> f32 { let q = vec2u(((p % per) + per) % per); return f32(hash(q.x + hash(q.y + hash(s))) >> 8u) / 16777216.0; }
fn vn(p: vec2f, per: i32, s: u32) -> f32 { let i = vec2i(floor(p)); let f = fract(p); let u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hp(i, per, s), hp(i + vec2i(1, 0), per, s), u.x), mix(hp(i + vec2i(0, 1), per, s), hp(i + vec2i(1, 1), per, s), u.x), u.y); }
fn tf(uv: vec2f, p0: i32, n: i32, s: u32) -> f32 { var a = 0.5; var r = 0.0; var p = p0; for (var i = 0; i < n; i++) { r += a * vn(uv * f32(p), p, s + u32(i)); p *= 2; a *= 0.5; } return r; }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let uv = (vec2f(g.xy) + 0.5) / vec2f(textureDimensions(out)); let w = uv + (vec2f(tf(uv, 6, 4, 40u), tf(uv, 6, 4, 60u)) - 0.5) * 0.12;
  let c = w * 9.0; let i = vec2i(floor(c)); var d1 = 9.0; var d2 = 9.0;
  for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { let q = i + vec2i(x, y); let o = vec2f(hp(q, 9, 5u), hp(q, 9, 6u)); let d = distance(c, vec2f(q) + o);
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; } } }
  textureStore(out, g.xy, vec4f(tf(uv, 8, 6, 1u), tf(uv, 128, 3, 9u), smoothstep(0.0, 0.05, d2 - d1), tf(uv, 3, 4, 21u)));
}
