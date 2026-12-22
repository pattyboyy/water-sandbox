// Open sea: a JONSWAP wind-wave spectrum with Mitsuyasu directional spreading and gravity-capillary dispersion,
// turned into height, choppy displacement and slopes by FFT. Three patches of different size share the wavenumbers
// between them, so that metre-long swell and centimetre ripples both resolve and the tiling does not show.
const SN = 256u; const PI = 3.14159265;
fn hash(x: u32) -> u32 { let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
//#kernel evolve
//#use SE:u sea:rw
fn gauss(i: u32, j: u32, c: u32) -> vec2f {
  let a = hash(i + SN * (j + SN * c) + 91u); let b = hash(a + 17u); let u = (f32(a >> 8u) + 1.0) / 16777217.0; let v = f32(b >> 8u) / 16777216.0 * 2.0 * PI;
  return sqrt(-2.0 * log(u)) * vec2f(cos(v), sin(v));
}
fn omega(k: f32) -> f32 { return sqrt(9.81 * k * (1.0 + k * k / 136900.0)); }
/// Expected amplitude of the wave with wavenumber k, as the spread of each Gaussian component.
fn amp(k: vec2f, dk: f32) -> f32 {
  let l = length(k); let w = omega(l); let wp = SE.B.z; let dw = 9.81 * (1.0 + 3.0 * l * l / 136900.0) / (2.0 * w);
  let sg = select(0.09, 0.07, w <= wp); let r = exp(-(w - wp) * (w - wp) / (2.0 * sg * sg * wp * wp));
  let S = SE.C.x * 96.236 / pow(w, 5.0) * exp(-1.25 * pow(wp / w, 4.0)) * pow(SE.B.w, r);
  let s = max(9.77 * pow(w / wp, select(-2.5, 5.0, w <= wp)), 0.5); let c = clamp(dot(k / l, SE.C.yz), -1.0, 1.0); // cos of the angle to the wind
  let D = 0.28209 * sqrt(s) * (1.0 + 0.125 / s) * pow(max(0.5 + 0.5 * c, 1e-6), s);
  return 0.5 * sqrt(S * D * dw / l) * dk;
}
fn im(a: vec2f) -> vec2f { return vec2f(-a.y, a.x); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let at = (g.x + SN * (g.y + SN * g.z)) * 2u; let n = vec2f(vec2i(g.xy)) - f32(SN) * vec2f(g.xy >= vec2u(SN / 2u)); let dk = 2.0 * PI / SE.A[g.z]; let k = n * dk; let l = length(k);
  let lo = select(0.0, SE.B[max(g.z, 1u) - 1u], g.z > 0u); let hi = select(1e9, SE.B[g.z], g.z < 2u);
  if (l < max(lo, 1e-5) || l >= hi || any(g.xy == vec2u(SN / 2u))) { sea[at] = vec4f(0.0); sea[at + 1u] = vec4f(0.0); return; }
  let m = (vec2u(SN) - g.xy) % SN; let a = amp(k, dk) * gauss(g.x, g.y, g.z); let b = amp(-k, dk) * gauss(m.x, m.y, g.z);
  let ph = fract(omega(l) * SE.C.w / (2.0 * PI)) * 2.0 * PI; let e = vec2f(cos(ph), -sin(ph));
  let h = vec2f(a.x * e.x - a.y * e.y, a.x * e.y + a.y * e.x) + vec2f(b.x * e.x - b.y * e.y, -(b.x * e.y + b.y * e.x));
  let ih = im(h); let u = k / l; // pairs of real fields travel together as the two parts of one complex field
  sea[at] = vec4f(ih * u.x + im(ih * u.y), h - im(h * k.x * u.y)); sea[at + 1u] = vec4f(ih * k.x + im(ih * k.y), -h * k.x * u.x - im(h * k.y * u.y));
}
//#kernel fft
//#use sea:rw
var<workgroup> X: array<array<vec4f, 2>, 512>;
fn cm(v: vec4f, w: vec2f) -> vec4f { return vec4f(v.x * w.x - v.y * w.y, v.x * w.y + v.y * w.x, v.z * w.x - v.w * w.y, v.z * w.y + v.w * w.x); }
fn at(wid: vec3u, e: u32) -> u32 {
  //#if COL
  return (wid.x + SN * (e + SN * wid.y)) * 2u;
  //#else
  return (e + SN * (wid.x + SN * wid.y)) * 2u;
  //#endif
}
@compute @workgroup_size(128) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) { // Stockham, inverse, one line per workgroup
  let j = lid.x; for (var q = 0u; q < 2u; q++) { let e = j + q * 128u; let p = at(wid, e); X[e] = array<vec4f, 2>(sea[p], sea[p + 1u]); }
  var src = 0u; var ns = 1u;
  for (var s = 0u; s < 8u; s++) {
    workgroupBarrier(); let dst = 256u - src; let r = j % ns; let an = PI * f32(r) / f32(ns); let w = vec2f(cos(an), sin(an));
    let a = X[src + j]; let b = X[src + j + 128u]; let b0 = cm(b[0], w); let b1 = cm(b[1], w); let o = dst + (j / ns) * ns * 2u + r;
    X[o] = array<vec4f, 2>(a[0] + b0, a[1] + b1); X[o + ns] = array<vec4f, 2>(a[0] - b0, a[1] - b1); src = dst; ns *= 2u;
  }
  workgroupBarrier(); for (var q = 0u; q < 2u; q++) { let e = j + q * 128u; let p = at(wid, e); let v = X[src + e]; sea[p] = v[0]; sea[p + 1u] = v[1]; }
}
//#kernel resolve
//#use SE:u CI:u sea:r seaF:rw outD:w outN:w
// outD: displacement x, height, displacement z, foam. outN: slopes and their squares, so that mipmaps keep the
// roughness of waves too small to see.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = u32(CI.c); let i = g.x + SN * (g.y + SN * c); let a = sea[i * 2u]; let b = sea[i * 2u + 1u]; let l = SE.A.w;
  let jx = 1.0 + l * b.z; let jz = 1.0 + l * b.w; let J = jx * jz - l * l * a.w * a.w; // where the surface folds over, waves break
  var f = seaF[i] * exp(-SE.D.x / 3.5); if (c < 2u) { f = max(f, clamp((SE.E[c * 2u] - J) * SE.E[c * 2u + 1u], 0.0, 1.0)); } seaF[i] = f;
  let s = clamp(vec2f(b.x / max(jx, 0.35), b.y / max(jz, 0.35)), vec2f(-3.0), vec2f(3.0));
  textureStore(outD, g.xy, vec4f(a.x * l, a.z, a.y * l, f)); textureStore(outN, g.xy, vec4f(s, s * s));
}
