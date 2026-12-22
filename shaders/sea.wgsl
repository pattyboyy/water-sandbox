// Drawing the open sea: SE.A patch sizes, SE.D.y highest crest. Everything here works in metres.
fn seaLod(c: i32, fw: f32) -> f32 { return max(log2(fw * 256.0 / SE.A[c]), 0.0); }
fn seaD(q: vec2f, fw: f32, n: i32) -> vec4f { // displacement (x, height, z) and foam
  var d = textureSampleLevel(seaD0, smpR, q / SE.A.x, seaLod(0, fw)); if (n > 1 && fw < SE.A.y) { d += textureSampleLevel(seaD1, smpR, q / SE.A.y, seaLod(1, fw)); }
  if (n > 2 && fw < SE.A.z) { d += textureSampleLevel(seaD2, smpR, q / SE.A.z, seaLod(2, fw)) * vec4f(1.0, 1.0, 1.0, 0.0); } return d;
}
/// Smooth (cubic B-spline) lookup from four bilinear ones: close up, plain bilinear slopes show their texels as facets.
fn cubic(t: texture_2d<f32>, uv: vec2f) -> vec4f {
  let x = uv * 256.0 - 0.5; let i = floor(x); let f = x - i; let f2 = f * f; let f3 = f2 * f; let w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0; let w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0; let w3 = f3 / 6.0; let w2 = 1.0 - w0 - w1 - w3;
  let a = w0 + w1; let b = w2 + w3; let u = (i - 0.5 + w1 / a) / 256.0; let v = (i + 1.5 + w3 / b) / 256.0;
  return (textureSampleLevel(t, smpR, u, 0.0) * a.x + textureSampleLevel(t, smpR, vec2f(v.x, u.y), 0.0) * b.x) * a.y + (textureSampleLevel(t, smpR, vec2f(u.x, v.y), 0.0) * a.x + textureSampleLevel(t, smpR, v, 0.0) * b.x) * b.y;
}
fn seaS(q: vec2f, fw: f32) -> vec4f { // mean slope and the variance hidden below the pixel
  let a = textureSampleLevel(seaN0, smpR, q / SE.A.x, seaLod(0, fw)); var b = textureSampleLevel(seaN1, smpR, q / SE.A.y, seaLod(1, fw)); var c = textureSampleLevel(seaN2, smpR, q / SE.A.z, seaLod(2, fw));
  if (fw < 0.06) { b = mix(cubic(seaN1, q / SE.A.y), b, smoothstep(0.03, 0.06, fw)); } if (fw < 0.014) { c = mix(cubic(seaN2, q / SE.A.z), c, smoothstep(0.007, 0.014, fw)); }
  return vec4f(a.xy + b.xy + c.xy, max(a.zw - a.xy * a.xy, vec2f(0.0)) + max(b.zw - b.xy * b.xy, vec2f(0.0)) + max(c.zw - c.xy * c.xy, vec2f(0.0)) + 2e-4);
}
/// Undo the horizontal displacement: which rest position ends up at xz.
fn seaRest(xz: vec2f, fw: f32, n: i32) -> vec2f { var q = xz; for (var i = 0; i < 3; i++) { q = xz - seaD(q, fw, n).xz; } return q; }
fn hitSea(ro: vec3f, rd: vec3f, tmax: f32, dist: f32, steps: i32) -> f32 { // distance, or -1
  let y0 = V.seaY; let A = SE.D.y; var t = 0.0; if (ro.y > y0 + A) { if (rd.y > -1e-5) { return -1.0; } t = (y0 + A - ro.y) / rd.y; } else if (rd.y > 0.35) { return -1.0; }
  if (t >= tmax) { return -1.0; } var pt = t; var pe = 1.0; var hit = false;
  if (t + dist > 220.0) { let f = (y0 - ro.y) / rd.y; return select(-1.0, f, f < tmax); }
  for (var i = 0; i < steps; i++) {
    let p = ro + rd * t; let fw = (dist + t) * V.pix * 2.0; let q = seaRest(p.xz, fw, 2); let e = p.y - y0 - seaD(q, fw, 2).y;
    if (e < 0.0) { hit = true; break; } pt = t; pe = e; t += max(e / (0.55 - min(rd.y, 0.0)), 0.012 + 0.003 * (t + dist)); if (t >= tmax || (rd.y > 0.0 && p.y > y0 + A)) { return -1.0; }
  }
  if (!hit) { return select(t, -1.0, pe > 0.3); }
  var a = pt; var b = t; for (var i = 0; i < 4; i++) { let m = 0.5 * (a + b); let p = ro + rd * m; let fw = (dist + m) * V.pix; if (p.y - y0 - seaD(seaRest(p.xz, fw, 3), fw, 3).y < 0.0) { b = m; } else { a = m; } } return b;
}
fn seaSky(r0: vec3f, s2: f32) -> vec3f { var r = r0; r.y = abs(r.y) + 0.004; return sky(normalize(r), clamp(log2(sqrt(s2) * 900.0), 0.0, 7.0)); }
/// Light leaving the sea towards the eye. dist: path length so far; near: whether to reflect the tank as well.
fn seaShade(p: vec3f, rd: vec3f, dist: f32, near: bool) -> vec3f {
  let fw = dist * V.pix * clamp(0.4 / max(-rd.y, 0.02), 1.0, 6.0); let q = seaRest(p.xz, fw, 3); let s = seaS(q, fw); let D = seaD(q, fw, 3); let s2 = 0.5 * (s.z + s.w); let sg = sqrt(s2);
  var n = normalize(vec3f(-s.x, 1.0, -s.y)); let c0 = dot(n, rd); if (c0 > -0.04) { n = normalize(n - rd * (c0 + 0.04)); } let c = clamp(-dot(n, rd), 0.0, 1.0);
  let F = 0.02 + 0.98 * pow(1.0 - c, 5.0 * exp(-2.69 * sg)) / (1.0 + 22.7 * pow(sg, 1.5)); // mean Fresnel over the hidden slopes, after Bruneton et al. 2010
  let r = reflect(rd, n); let L = V.L.xyz; let m = V.margin; let S = V.sun.xyz; let lo = vec3f(-m, V.gy, -m); let hi = vec3f(L.x + m, 0.0, L.z + m);
  var R = seaSky(r, s2); if (near && dist < 60.0) { let b = boxHit(p, r, lo, vec3f(hi.x, L.y, hi.z)); if (b.x < b.y && b.x > 0.0 && b.x < 40.0) {
    // Ripples below the pixel blur the outline of the plinth: fade towards the sky near its silhouette.
    let e = boxHit(p, r, lo, hi); let w = select(1.0, smoothstep(0.0, 1.0, (e.y - e.x) / (e.x * 5.0 * sg + 0.05)), e.x < e.y && e.x > 0.0); R = mix(R, reflAir(p + vec3f(0.0, 0.01, 0.0), r, fw, false), w); } }
  var sun = light[0].rgb; { let b = boxHit(p, S, lo, hi); if (b.x < b.y && b.y > 0.0) { sun *= 0.0; } }
  let hv = normalize(S - rd); let z = -hv.xz / max(hv.y, 0.05) - s.xy; let v = s.zw + 6e-5; let pd = exp(-0.5 * (z.x * z.x / v.x + z.y * z.y / v.y)) / (2.0 * PI * sqrt(v.x * v.y));
  let fh = 0.02 + 0.98 * pow(1.0 - max(dot(hv, S), 0.0), 5.0); let glint = min(sun * fh * pd / (4.0 * pow(max(hv.y, 0.05), 4.0) * max(c, 0.06)), vec3f(400.0));
  let E = sun * max(S.y, 0.0) + shIrr(vec3f(0.0, 1.0, 0.0)); var B = vec3f(0.0040, 0.026, 0.038) * E / PI; // light scattered back out of deep water
  let crest = clamp(D.y / SE.D.y + 0.25, 0.0, 1.0); B += sun * vec3f(0.005, 0.027, 0.034) * crest * crest * (0.18 + 2.2 * pow(max(dot(normalize(vec2f(rd.x, rd.z)), normalize(S.xz)), 0.0), 3.0)) * (0.35 + length(s.xy)); // and through thin crests
  if (near && dist < 60.0) { let w = refract(rd, n, 1.0 / IOR); let b = boxHit(p, w, lo, hi); if (b.x < b.y && b.x > 0.0) { let tr = exp(-vec3f(0.75, 0.30, 0.26) * b.x * 1.6); B = mix(B, vec3f(0.05, 0.055, 0.06) * shIrr(vec3f(0.0, 1.0, 0.0)) / PI + vec3f(0.01) * sun * max(dot(boxN(p + w * b.x, lo, hi), S), 0.0), tr); } }
  // breaking crests, and the rim of foam where the sea meets the plinth
  let dx = max(max(lo.x - p.x, p.x - hi.x), max(lo.z - p.z, p.z - hi.z)); var f = D.w; if (near) { let e = nz(p.xz * 0.9 + V.time * vec2f(0.013, 0.009), 0.0); f = max(f, 0.62 * smoothstep(0.05 + 0.34 * e.r * e.r, 0.0, dx) * smoothstep(-0.2, 0.7, D.y / SE.D.y + 0.5 * e.g)); }
  var C = R * F + glint + B * (1.0 - F); if (f < 0.01) { return C; }
  // Fresh foam is a bubbly mass with ragged edges; as it ages it opens into a net of bubble lines drawn out along the wind.
  let W = SE.C.yz; let u = vec2f(dot(q, W) * 0.55, dot(q, vec2f(-W.y, W.x))); let l = max(log2(fw * 1024.0), 0.0); let a = nz(u * 0.42, max(l - 1.25, 0.0)); let b2 = nz(u * 1.37 + 0.3, l + 0.45); let b3 = nz(u * 4.1 + 0.7, l + 2.0);
  let net = 1.0 - min(a.b, 0.35 + 0.65 * b2.b); let mass = 0.5 * a.r + 0.32 * b2.r + 0.18 * b3.g; let core = smoothstep(0.98 - 0.62 * f, 1.22 - 0.62 * f, mass + 0.42); let lace = smoothstep(0.05, 0.6, f) * max(net, 0.35 * smoothstep(0.45, 0.62, b2.r));
  f = clamp(max(core * (0.72 + 0.4 * b3.g), 0.6 * lace), 0.0, 0.94); let nf = normalize(vec3f(-s.x + (b2.r - 0.5) * 0.9, 1.0, -s.y + (b3.r - 0.5) * 0.9));
  return mix(C, 0.74 * (sun * max(dot(nf, S), 0.0) + shIrr(nf)) / PI * (0.72 + 0.5 * mass), f);
}
/// Cheap version for secondary rays: a flat plane with the right slopes.
fn seaFar(ro: vec3f, rd: vec3f) -> vec3f {
  let t = (V.seaY - ro.y) / min(rd.y, -1e-4); let p = ro + rd * t; let s = seaS(p.xz, max(t * V.pix * 6.0, 0.05)); var n = normalize(vec3f(-s.x, 1.0, -s.y)); let c0 = dot(n, rd); if (c0 > -0.04) { n = normalize(n - rd * (c0 + 0.04)); }
  let sg = sqrt(0.5 * (s.z + s.w)); let F = 0.02 + 0.98 * pow(1.0 - clamp(-dot(n, rd), 0.0, 1.0), 5.0 * exp(-2.69 * sg)) / (1.0 + 22.7 * pow(sg, 1.5));
  let E = light[0].rgb * max(V.sun.y, 0.0) + shIrr(vec3f(0.0, 1.0, 0.0)); return haze(mix(vec3f(0.0040, 0.026, 0.038) * E / PI, seaSky(reflect(rd, n), sg * sg), F), rd, t);
}
