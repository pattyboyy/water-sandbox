// Rainforest clearing around the tank. Every plant is generated in the vertex shader, shadowed from the real sun
// direction and painted once into three cylindrical panoramas at different distances (plus one looking up), so the
// forest keeps its depth when the camera moves but costs next to nothing per frame.
// Coordinates: metres from the tank centre, y as in the tank. FP: the picture being painted, FK: the plants being drawn.
const PI = 3.14159265; const EY = 1.3; const GY = -0.32; const T0 = -0.22; const T1 = 1.35; const TILES = 4.0; const Y = vec3f(0.0, 1.0, 0.0);
fn hash(x: u32) -> u32 { let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
//#kernel draw
//#use FP:u FK:u light:r noiseTex:t smpR:s litter:t fShadow:t
struct VO { @builtin(position) pos: vec4f, @location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f, @location(3) @interpolate(flat) col: vec3f, @location(4) @interpolate(flat) m: vec4f };
struct Vtx { p: vec3f, n: vec3f, uv: vec2f, col: vec3f, m: vec4f, a: vec3f, ok: bool }; // m: material, occlusion, translucency, random
fn r1(i: u32, k: u32) -> f32 { return f32(hash(i + hash(k + u32(FK.seed) * 131u)) >> 8u) / 16777216.0; }
fn r3(i: u32, k: u32) -> vec3f { return vec3f(r1(i, k), r1(i, k + 1u), r1(i, k + 2u)); }
fn ball(i: u32, k: u32) -> vec3f { let z = r1(i, k) * 2.0 - 1.0; let a = r1(i, k + 1u) * 2.0 * PI; return vec3f(cos(a) * sqrt(1.0 - z * z), z, sin(a) * sqrt(1.0 - z * z)) * pow(r1(i, k + 2u), 0.4); }
/// The gap in the canopy that lets one beam of sunlight reach the tank.
fn beam(p: vec3f, w: f32) -> bool { let d = p - vec3f(0.0, 0.8, 0.0); let a = dot(d, FP.sun.xyz); return a > 2.0 && length(d - FP.sun.xyz * a) < w; }
fn wander(a: f32) -> f32 { return 0.5 + 0.22 * sin(a * 3.0 + 1.0) + 0.17 * sin(a * 7.0 + 4.0) + 0.11 * sin(a * 13.0); }
fn spot(id: u32) -> vec3f { var a = (f32(id) + r1(id, 1u)) / FK.groups * 2.0 * PI; if (FK.patchy > 0.5) { for (var k = 0u; k < 6u && wander(a) < 0.40 + 0.25 * r1(id, 110u + k); k++) { a = r1(id, 120u + k) * 2.0 * PI; } } let r = mix(FK.r0, FK.r1, r1(id, 2u)); return vec3f(cos(a) * r, GY, sin(a) * r); }
const QC = array<vec2f, 6>(vec2f(0, 0), vec2f(1, 0), vec2f(1, 1), vec2f(0, 0), vec2f(1, 1), vec2f(0, 1));
/// A leaf blade: grows from o along d, droops, folds along its midrib.
fn blade(vi: u32, segs: u32, o: vec3f, d: vec3f, len: f32, wid: f32, droop: f32, fold: f32, shape: f32) -> Vtx {
  let k = vi % 12u; let c = QC[k % 6u]; let s = c.x - select(0.0, 1.0, k < 6u); let t = min((f32(vi / 12u) + c.y) / f32(segs), 1.0);
  let w = wid * 0.5 * pow(max(sin(PI * pow(t, shape)), 0.0), 0.75) * step(t, 0.999); let T = normalize(d - Y * (2.0 * droop * t)); var side = cross(T, Y + d * 0.01); side = side / max(length(side), 1e-3); let N = cross(side, T);
  var v: Vtx; v.p = o + len * (d * t - Y * droop * t * t) + side * (s * w) + N * (abs(s) * w * fold); v.n = normalize(N - side * (sign(s) * fold * 0.8 * abs(s))); v.uv = vec2f(t, s); v.a = o; v.ok = true; return v;
}
fn green(i: u32, k: u32) -> vec3f { let h = r1(i, k); let v = 0.65 + 0.7 * r1(i, k + 1u); return mix(mix(vec3f(0.030, 0.085, 0.022), vec3f(0.060, 0.150, 0.030), h), vec3f(0.150, 0.190, 0.035), pow(r1(i, k + 2u), 7.0)) * v; }
fn tree(id: u32) -> vec4f { // height, trunk radius, lean
  let b = spot(id); var h = mix(13.0, 23.0, r1(id, 5u)); let S = FP.sun.xyz; let hs = normalize(S.xz); let along = dot(b.xz, hs); let off = abs(dot(b.xz, vec2f(-hs.y, hs.x)));
  if (along > 0.0 && off < 4.2) { h = clamp(along * S.y / length(S.xz) - 4.6, 2.5, h); } return vec4f(h, mix(0.13, 0.42, pow(r1(id, 6u), 1.6)), (r1(id, 7u) - 0.5) * 0.14, (r1(id, 8u) - 0.5) * 0.14);
}
fn tube(vi: u32, sides: u32) -> vec3f { let q = vi / 6u; let c = QC[vi % 6u]; return vec3f((f32(q % sides) + c.x) / f32(sides) * 2.0 * PI, f32(q / sides) + c.y, 0.0); }
fn plant(vi: u32, ii: u32) -> Vtx {
  var v: Vtx; v.ok = false; let per = u32(FK.per); let id = ii / per; let j = ii % per; let kind = u32(FK.kind); let S = FP.sun.xyz;
  switch (kind) {
    case 0u: { // trunk with buttress roots
      let t = tree(id); if (t.x < 9.0) { return v; } let b = spot(id); let q = tube(vi, 16u); let u = pow(q.y / 26.0, 1.7); let y = u * t.x; let lobes = pow(abs(cos(q.x * 2.5 + 6.0 * r1(id, 9u))), 2.5);
      let r = t.y * ((1.0 - 0.45 * u) * (1.0 - 0.85 * smoothstep(0.8, 1.0, u)) + 1.5 * exp(-y / 0.55) * lobes + 0.35 * exp(-y / 0.4) + 0.06 * sin(q.x * 3.0 + y * 1.3)); let d = vec3f(cos(q.x), 0.0, sin(q.x));
      v.p = b + d * r + vec3f(t.z * y + 0.12 * sin(y * 0.5 + f32(id)), y - 0.25, t.w * y); v.n = normalize(d + Y * 0.8 * exp(-y / 0.5)); v.uv = vec2f(q.x / (2.0 * PI) * max(round(t.y * 9.0), 1.0), y * 0.45); v.a = b; v.col = mix(vec3f(0.085, 0.072, 0.055), vec3f(0.15, 0.135, 0.11), r1(id, 10u)); v.m = vec4f(1.0, 1.0, 0.0, r1(id, 11u)); v.ok = true;
    }
    case 1u: { // crown of a tree: leaves gathered in clumps
      let t = tree(id); if (t.x < 9.0) { return v; } let b = spot(id); let cl = j / 150u; let c = id * 64u + cl; let top = b + vec3f(t.z * t.x, t.x, t.w * t.x); let sp = clamp(t.x * 0.22, 0.8, 4.4);
      let g = top + ball(c, 20u) * vec3f(sp, sp * 0.55, sp); let o = ball(ii, 23u) * vec3f(1.15, 0.7, 1.15) * mix(0.7, 1.2, r1(c, 26u)); let p = g + o; if (beam(p, 3.5 + 0.7 * r1(c, 27u))) { return v; }
      let d = normalize(o + Y * 0.25 + ball(ii, 28u) * 0.8); v = blade(vi, 2u, p, d, mix(0.22, 0.40, r1(ii, 31u)), mix(0.11, 0.19, r1(ii, 32u)), 0.35, 0.25, 0.75); v.col = green(c, 33u) * mix(0.8, 1.2, r1(ii, 34u)); v.m = vec4f(0.0, clamp(0.55 + 0.5 * o.y, 0.25, 1.0), 1.0, r1(ii, 35u));
    }
    case 2u: { // loose canopy: clumps of foliage high up, a ring round the opening
      let a = r1(id, 40u) * 2.0 * PI; let r = sqrt(mix(FK.r0 * FK.r0, FK.r1 * FK.r1, r1(id, 41u))); let g = vec3f(cos(a) * r, mix(FK.s0, FK.s1, r1(id, 42u)), sin(a) * r);
      let o = ball(ii, 23u) * vec3f(1.5, 0.6, 1.5); let p = g + o; if (beam(p, 3.5 + 0.7 * r1(id, 27u))) { return v; }
      let d = normalize(o + ball(ii, 28u) * 0.9); v = blade(vi, 2u, p, d, mix(0.20, 0.42, r1(ii, 31u)), mix(0.10, 0.19, r1(ii, 32u)), 0.4, 0.25, 0.75); v.col = green(id, 33u) * mix(0.8, 1.2, r1(ii, 34u)); v.m = vec4f(0.0, clamp(0.6 + 0.5 * o.y, 0.25, 1.0), 1.0, r1(ii, 35u));
    }
    case 3u: { // shrubs of four kinds
      let b = spot(id); let sc = mix(FK.s0, FK.s1, r1(id, 50u)); let kd = u32(r1(id, 51u) * 4.0); let a = r1(ii, 52u) * 2.0 * PI; let up = r1(ii, 53u); let H = vec3f(cos(a), 0.0, sin(a));
      let len = array<f32, 4>(0.34, 0.62, 0.25, 0.42)[kd] * mix(0.7, 1.2, r1(ii, 54u)) * sqrt(sc); let wid = len * array<f32, 4>(0.62, 0.24, 0.5, 0.40)[kd];
      let h = pow(up, 0.8) * sc; let rad = sc * 0.42 * sqrt(r1(ii, 55u)) * sin(PI * mix(0.25, 0.95, up)); let o = b + H * rad + Y * h + ball(ii, 56u) * 0.08; let d = normalize(H + Y * mix(0.1, 1.1, r1(ii, 59u)));
      v = blade(vi, 6u, o, d, len, wid, mix(0.45, 0.9, r1(ii, 60u)), 0.28, select(0.62, 0.8, kd == 1u)); v.a = b; v.col = green(id, 61u) * mix(0.85, 1.15, r1(ii, 64u)); v.m = vec4f(0.0, clamp(0.15 + 0.6 * up + 0.45 * rad / (sc * 0.42), 0.12, 1.0), 0.8, r1(ii, 65u));
    }
    case 4u: { // elephant ears: a few huge leaves on tall stalks
      let b = spot(id); let sc = mix(FK.s0, FK.s1, r1(id, 50u)); let a = (f32(j) + r1(ii, 52u)) / f32(per) * 4.0 * PI; let H = vec3f(cos(a), 0.0, sin(a)); let up = mix(0.35, 1.0, r1(ii, 53u)); let len = sc * mix(0.45, 0.75, r1(ii, 54u));
      let o = b + H * sc * 0.35 * r1(ii, 55u) + Y * up * sc; v = blade(vi, 6u, o, normalize(H + Y * 0.35), len, len * 0.78, mix(0.6, 1.1, r1(ii, 60u)), 0.16, 0.52); v.a = b; v.col = green(id, 61u) * 0.9; v.m = vec4f(0.0, mix(0.35, 1.0, up), 0.9, r1(ii, 65u));
    }
    case 5u: { // ferns, tree ferns and palms: fronds with leaflets on both sides
      let b = spot(id); let sc = mix(FK.s0, FK.s1, r1(id, 50u)); let th = FK.th * mix(0.6, 1.2, r1(id, 57u)); let fr = j / 56u; let l = j % 56u; let f = id * 32u + fr; let a = (f32(fr) + 0.7 * r1(f, 70u)) / (f32(per) / 56.0) * 2.0 * PI; let H = vec3f(cos(a), 0.0, sin(a));
      let e = mix(0.55, 1.25, r1(f, 71u)); let g = mix(0.75, 1.25, r1(f, 72u)) + e * 0.35; let L = sc * mix(0.75, 1.1, r1(f, 73u)); let o0 = b + Y * th; if (beam(o0 + Y, 3.2)) { return v; }
      let t = select((f32(l / 2u) + 0.7) / 25.0, f32(l - 50u) / 6.0, l >= 50u); let c = o0 + L * (H * t * 0.92 + Y * (e * t - g * t * t)); let T = normalize(H * 0.92 + Y * (e - 2.0 * g * t)); let side = normalize(cross(T, Y));
      if (l >= 50u) { v = blade(vi, 2u, c, T, L * 0.2, 0.012 * sqrt(sc), 0.0, 0.0, 0.7); v.col = vec3f(0.06, 0.07, 0.03); }
      else { let q = select(-1.0, 1.0, (l & 1u) == 0u); let len = L * 0.27 * pow(sin(PI * (t * 0.86 + 0.12)), 0.8); v = blade(vi, 2u, c, normalize(side * q + T * 0.45 - Y * 0.12), len, min(L * 0.040, len * 0.4), 0.28, 0.1, 0.6); v.col = green(id, 61u) * vec3f(1.05, 1.1, 0.9); }
      v.a = b; v.m = vec4f(0.0, mix(0.4, 1.0, t), 1.0, r1(ii, 65u));
    }
    case 6u: { // lianas
      let b = spot(id); let q = tube(vi, 5u); let u = q.y / 26.0; let top = mix(9.0, 15.0, r1(id, 80u)); let e = r3(id, 81u) - 0.5; let loopy = step(0.55, r1(id, 84u)); let rad = mix(0.012, 0.04, r1(id, 85u)); let d = vec3f(cos(q.x), 0.0, sin(q.x));
      let y = mix(top, mix(-0.4, top - 1.0 - 5.0 * e.x, loopy), u) - loopy * 9.0 * u * (1.0 - u); v.p = b + vec3f(e.x * 3.0 * u * loopy + 0.15 * sin(y * 0.9 + f32(id)), y - GY, e.z * 5.0 * u * loopy + 0.15 * cos(y * 0.7)) + d * rad; if (beam(v.p, 3.3)) { return v; }
      v.n = d; v.uv = vec2f(q.x * 0.3, y); v.a = b; v.col = vec3f(0.07, 0.06, 0.04); v.m = vec4f(1.0, 0.8, 0.0, r1(id, 86u)); v.ok = true;
    }
    case 7u: { // ground behind the clearing, one wedge per instance
      let q = vi / 6u; let c = QC[vi % 6u]; let a = (f32(ii) + c.x) / FK.groups * 2.0 * PI; let r = FK.r0 * pow(FK.r1 / FK.r0, (f32(q) + c.y) / 24.0); v.p = vec3f(cos(a) * r, GY, sin(a) * r); v.n = Y; v.uv = v.p.xz; let a0 = f32(ii) / FK.groups * 2.0 * PI; v.a = vec3f(cos(a0), 0.0, sin(a0)); v.m = vec4f(2.0, 1.0, 0.0, 0.0); v.ok = true;
    }
    default: { // litter tile, seen from above: fallen leaves and twigs. s0 is the tile size; four copies make it wrap
      let i = ii / 4u; let o = vec2f(r1(i, 90u), r1(i, 91u)) * FK.s0 - vec2f(f32(ii & 1u), f32((ii >> 1u) & 1u)) * FK.s0 * sign(vec2f(r1(i, 90u), r1(i, 91u)) - 0.5); let a = r1(i, 92u) * 2.0 * PI; let tw = r1(i, 93u) < 0.07; let H = normalize(vec3f(cos(a), (r1(i, 94u) - 0.5) * 0.5, sin(a)));
      let len = select(mix(0.05, 0.17, pow(r1(i, 95u), 1.5)), mix(0.15, 0.5, r1(i, 95u)), tw); v = blade(vi, 6u, vec3f(o.x, f32(i) / FK.groups * 0.05, o.y), H, len, select(len * mix(0.3, 0.6, r1(i, 96u)), 0.007, tw), (r1(i, 97u) - 0.3) * 0.5, mix(-0.3, 0.5, r1(i, 98u)), 0.75);
      let c = r1(i, 99u); v.col = mix(mix(vec3f(0.034, 0.024, 0.015), vec3f(0.095, 0.066, 0.036), r1(i, 100u)), mix(vec3f(0.15, 0.115, 0.045), vec3f(0.045, 0.080, 0.022), step(0.35, r1(i, 101u))), step(0.80, c)); if (tw) { v.col = vec3f(0.07, 0.055, 0.04); } v.m = vec4f(4.0, 1.0, 0.0, c);
    }
  }
  return v;
}
@vertex fn vs(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> VO {
  let v = plant(vi, ii); var o: VO; o.pos = vec4f(9.0, 9.0, 9.0, 1.0); o.p = v.p; o.n = v.n; o.uv = v.uv; o.col = v.col; o.m = v.m; if (!v.ok) { return o; }
  switch (u32(FP.mode)) {
    case 0u: { // cylinder: azimuth across, slope up. Each plant is unrolled around its own anchor, so none is torn at the seam
      let az = atan2(v.a.z, v.a.x) / (2.0 * PI) + 0.5; var u = az - (FP.tile + 0.5) / TILES; u -= round(u); var d = atan2(v.p.z, v.p.x) / (2.0 * PI) + 0.5 - az; d -= round(d); let r = length(v.p.xz);
      o.pos = vec4f((u + d) * TILES * 2.0, ((v.p.y - EY) / r - T0) / (T1 - T0) * 2.0 - 1.0, clamp(r / 80.0, 0.0, 1.0), 1.0);
    }
    case 1u: { let h = v.p.y - EY; if (h < 0.8) { return o; } o.pos = vec4f(v.p.x, v.p.z, clamp(h / 80.0, 0.0, 1.0) * h, h); } // straight up
    case 2u: { o.pos = vec4f(dot(v.p, FP.su.xyz) / FP.half, dot(v.p, FP.sv.xyz) / FP.half, 0.5 - dot(v.p, FP.sun.xyz) / 160.0, 1.0); } // from the sun
    default: { o.pos = vec4f(v.p.xz / FK.s0 * 2.0 - 1.0, 0.5 - v.p.y * 2.0, 1.0); } // litter tile from above
  }
  return o;
}
fn sunAt(p: vec3f) -> f32 {
  let u = (vec2f(dot(p, FP.su.xyz), -dot(p, FP.sv.xyz)) / FP.half * 0.5 + 0.5) * 4096.0; let z = 0.5 - dot(p, FP.sun.xyz) / 160.0 - 0.0007; if (any(u < vec2f(3.0)) || any(u > vec2f(4092.0))) { return 0.12; }
  var s = 0.0; for (var k = 0; k < 8; k++) { let a = f32(k) * 2.4; let o = vec2f(cos(a), sin(a)) * sqrt(f32(k) + 0.5) * 1.6; s += step(z, textureLoad(fShadow, vec2i(u + o), 0)); } return s / 8.0;
}
@fragment fn fs(i: VO) -> @location(0) vec4f {
  let V = normalize(vec3f(0.0, EY, 0.0) - i.p); var n = normalize(i.n); var alb = i.col; var gloss = 0.0; let mt = u32(i.m.x + 0.5); let r = length(i.p.xz); var ao = i.m.y;
  if (mt == 4u) { // litter tile: albedo and height
    let vein = 1.0 - 0.25 * smoothstep(0.1, 0.0, abs(i.uv.y)) + 0.10 * sin((i.uv.x * 9.0 - abs(i.uv.y) * 2.0) * 6.283); return vec4f(alb * vein * mix(0.45, 1.1, smoothstep(0.0, 0.05, i.p.y)) * (0.8 + 0.5 * i.m.w), i.p.y * 14.0 + 0.2); }
  if (mt == 0u) { // leaf
    if (dot(n, V) < 0.0) { n = -n; } let s = abs(i.uv.y); alb *= 1.0 + 0.5 * smoothstep(0.07, 0.0, s) - 0.12 * smoothstep(0.75, 1.0, sin((i.uv.x * 11.0 - s * 2.5) * 6.283)); alb = mix(alb, vec3f(0.13, 0.085, 0.03), 0.6 * smoothstep(0.93, 1.0, i.m.w) * smoothstep(0.4, 1.0, i.uv.x)); gloss = 1.0;
  } else if (mt == 1u) { // bark, streaked and mossy
    let a = textureSampleLevel(noiseTex, smpR, i.uv * vec2f(0.5, 0.12), 0.0); let b = textureSampleLevel(noiseTex, smpR, i.uv * vec2f(0.13, 0.09) + i.m.w, 0.0); alb *= 0.45 + 1.1 * a.r + 0.5 * (a.g - 0.45); let moss = smoothstep(0.42, 0.62, b.r + 0.25 * (a.r - 0.5) + 0.25 * exp(-max(i.p.y, 0.0) * 0.6)); alb = mix(alb, vec3f(0.035, 0.070, 0.016) * (0.6 + a.g), moss); alb = mix(alb, vec3f(0.24, 0.25, 0.21), 0.55 * smoothstep(0.60, 0.68, b.a) * (1.0 - moss));
    let t = normalize(cross(Y, n)); n = normalize(n + t * (a.r - 0.5) * 1.4 + Y * (a.g - 0.45) * 0.5); gloss = 0.35;
  } else { alb = textureSampleLevel(litter, smpR, i.uv / 4.0, 2.0).rgb * 0.9; alb = mix(alb, vec3f(0.035, 0.065, 0.015), smoothstep(0.45, 0.62, textureSampleLevel(noiseTex, smpR, i.uv * 0.05, 0.0).r)); }
  let S = FP.sun.xyz; let sun = light[0].rgb * sunAt(i.p + n * 0.02); let ndl = dot(n, S); let Es = max(light[1].rgb * 0.282095 + 0.488603 * light[2].rgb, vec3f(0.0));
  let open = 0.045 + 0.40 * smoothstep(5.0, 21.0, i.p.y) + 0.34 * exp(-max(r - 9.5, 0.0) / 4.5) * (0.5 + 0.5 * dot(n, normalize(vec3f(-i.p.x / r, 1.3, -i.p.z / r)))); let A = Es * vec3f(0.85, 1.0, 0.75) * open * ao;
  var c = alb / PI * (sun * max(ndl, 0.0) + A); c += i.m.z * vec3f(alb.r * 1.3, alb.g * 1.7, alb.b * 0.4) / PI * (sun * max(-ndl, 0.0) * 0.75 + A * 0.25); // light through the blade
  let R = reflect(-V, n); let F = 0.035 + 0.6 * pow(1.0 - max(dot(n, V), 0.0), 5.0); c += gloss * F * (Es / PI * open * ao * 1.1 * smoothstep(0.0, 0.9, R.y) + sun * 1.2 * pow(max(dot(R, S), 0.0), 40.0));
  let f = 1.0 - exp(-max(r - 8.0, 0.0) / 34.0); c = mix(c, dot(Es, vec3f(0.2126, 0.7152, 0.0722)) * vec3f(0.017, 0.028, 0.020), f); return vec4f(min(c, vec3f(6.0)), 1.0);
}
//#kernel pack
//#use FP:u light:r fTile:t fShadow:t skyTex:t smpR:s noiseTex:t layerOut:w
// Adds the lit mist between this layer and the one in front, then stores radiance squeezed into 8 bits.
fn enc(c: vec3f) -> vec3f { return sqrt(c / (c + 1.0)); }
fn sunAt(p: vec3f) -> f32 { let u = (vec2f(dot(p, FP.su.xyz), -dot(p, FP.sv.xyz)) / FP.half * 0.5 + 0.5) * 4096.0; if (any(u < vec2f(0.0)) || any(u > vec2f(4095.0))) { return 0.0; } return step(0.5 - dot(p, FP.sun.xyz) / 160.0, textureLoad(fShadow, vec2i(u), 0)); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = textureDimensions(fTile); if (any(g.xy >= sz)) { return; } var c = textureLoad(fTile, g.xy, 0); let W = f32(sz.x) * TILES; let az = ((f32(g.x) + 0.5 + FP.tile * f32(sz.x)) / W - 0.5) * 2.0 * PI; let tn = mix(T1, T0, (f32(g.y) + 0.5) / f32(sz.y));
  let H = vec3f(cos(az), tn, sin(az)); let D = normalize(H); let Es = max(light[1].rgb * 0.282095 + 0.488603 * light[2].rgb, vec3f(0.0));
  if (FP.last > 0.5) { // behind the last trees: misty greenery low down, sky higher up
    let uv = vec2f(atan2(D.z, D.x) / (2.0 * PI) + 0.5, acos(D.y) / PI); let k = textureSampleLevel(noiseTex, smpR, vec2f(az / (2.0 * PI) * 5.0, tn * 0.8), 2.0); let hi = smoothstep(0.75, 1.3, tn + (k.r - 0.5) * 0.9);
    let bg = mix(dot(Es, vec3f(0.2126, 0.7152, 0.0722)) * vec3f(0.017, 0.028, 0.020) * (0.7 + 0.6 * k.r), min(textureSampleLevel(skyTex, smpR, uv, 1.0).rgb, vec3f(6.0)), hi); c = vec4f(c.rgb + bg * (1.0 - c.a), 1.0);
  }
  if (FP.r1 > FP.r0) { // sun shafts
    var s = 0.0; let j = f32(hash(g.x + 9781u * g.y) >> 8u) / 16777216.0; let n = 48; let dr = (FP.r1 - FP.r0) / f32(n); for (var i = 0; i < n; i++) { let q = FP.r0 + (f32(i) + j) * dr; s += sunAt(vec3f(0.0, EY, 0.0) + H * q) * exp(-(q - 8.0) / 34.0); }
    let mu = dot(D, FP.sun.xyz); let ph = (1.0 - 0.36) / pow(1.36 - 1.2 * mu, 1.5) / (4.0 * PI); c += vec4f(light[0].rgb * vec3f(0.95, 1.0, 0.8) * s * dr * length(H) * ph * 0.007, 0.0);
  }
  let dth = (f32(hash(g.x * 7u + 13441u * g.y) >> 8u) / 16777216.0 - 0.5) / 255.0; textureStore(layerOut, vec2u(g.x + u32(FP.tile) * sz.x, g.y), vec4f(enc(max(c.rgb, vec3f(0.0))) + dth, c.a));
}
//#kernel mip
//#use src:t layerOut:w
fn dec(e: vec3f) -> vec3f { let q = min(e * e, vec3f(0.995)); return q / (1.0 - q); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2i(textureDimensions(layerOut)); let p = vec2i(g.xy); if (any(p >= sz)) { return; } let hi = vec2i(textureDimensions(src)) - 1; var c = vec3f(0.0); var a = 0.0;
  for (var k = 0; k < 4; k++) { let t = textureLoad(src, min(p * 2 + vec2i(k & 1, k >> 1), hi), 0); c += dec(t.rgb) * 0.25; a += t.a * 0.25; } textureStore(layerOut, p, vec4f(sqrt(c / (c + 1.0)), a));
}
//#kernel join
//#use FP:u light:r fL0:t fL1:t fL2:t fCap:t skyTex:t smpR:s litter:t out:w
// Everything as seen from the tank, as one sky map: it lights the scene and feeds reflections.
fn dec(e: vec3f) -> vec3f { let q = min(e * e, vec3f(0.995)); return q / (1.0 - q); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); if (any(vec2f(g.xy) >= sz)) { return; } let uv = (vec2f(g.xy) + 0.5) / sz; let th = uv.y * PI; let ph = (uv.x - 0.5) * 2.0 * PI; let d = vec3f(sin(th) * cos(ph), cos(th), sin(th) * sin(ph));
  let tn = d.y / max(length(d.xz), 1e-4); var c = vec3f(0.0);
  if (tn < T1) {
    let q = vec2f(uv.x, clamp((T1 - tn) / (T1 - T0), 0.0005, 0.9995)); let a = textureSampleLevel(fL0, smpR, q, 1.0); let b = textureSampleLevel(fL1, smpR, q, 1.0); let e = textureSampleLevel(fL2, smpR, q, 1.0); c = dec(a.rgb) + (1.0 - a.a) * (dec(b.rgb) + (1.0 - b.a) * dec(e.rgb));
    let r = EY / max(-tn, 1e-3); if (tn < 0.0 && r * 1.24 < 9.0) { let Es = max(light[1].rgb * 0.282095 + 0.488603 * light[2].rgb, vec3f(0.0)); c = textureSampleLevel(litter, smpR, d.xz / max(-d.y, 0.05) * 1.62 / 4.0, 4.0).rgb / PI * (Es * 0.35 + light[0].rgb * FP.sun.y * 0.25); }
  }
  let w = smoothstep(T1 - 0.2, T1 - 0.02, tn); if (w > 0.0) { let q = d.xz / d.y * 0.5 + 0.5; let a = textureSampleLevel(fCap, smpR, vec2f(q.x, 1.0 - q.y), 0.0); c = mix(c, a.rgb + (1.0 - a.a) * textureSampleLevel(skyTex, smpR, uv, 0.0).rgb, w); }
  textureStore(out, g.xy, vec4f(c, 1.0));
}
