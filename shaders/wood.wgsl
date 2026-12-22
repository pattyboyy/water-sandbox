// Showing the rainforest: three painted layers at their own distances, the clearing's floor, and lit mist in between.
const WR = array<f32, 3>(9.0, 12.2, 20.0); const WE = 1.3; const W0 = -0.22; const W1 = 1.35;
fn wloc(p: vec3f) -> vec3f { return p - vec3f(V.L.x * 0.5, 0.0, V.L.z * 0.5); }
fn wdec(e: vec3f) -> vec3f { let q = min(e * e, vec3f(0.995)); return q / (1.0 - q); }
/// How much of the sun gets through the canopy to p.
fn woodSun(p: vec3f, soft: f32) -> f32 {
  let l = wloc(p); let u = (vec2f(dot(l, V.su.xyz), -dot(l, V.sv.xyz)) / 26.0 * 0.5 + 0.5) * 4096.0; if (any(u < vec2f(20.0)) || any(u > vec2f(4070.0))) { return 0.0; } let z = 0.5 - dot(l, V.sun.xyz) / 160.0 - 0.0007;
  if (soft <= 0.0) { return step(z, textureLoad(fShadow, vec2i(u), 0)); }
  var s = 0.0; let j = rnd() * 6.283; for (var k = 0; k < 8; k++) { let a = f32(k) * 2.4 + j; s += step(z, textureLoad(fShadow, vec2i(u + vec2f(cos(a), sin(a)) * sqrt(f32(k) + 0.5) * soft), 0)); } return s / 8.0;
}
fn woodLayer(k: i32, o: vec3f, rd: vec3f, dist: f32) -> vec4f {
  let R = WR[k]; let a = dot(rd.xz, rd.xz); let b = dot(o.xz, rd.xz); let t = (-b + sqrt(max(b * b - a * (dot(o.xz, o.xz) - R * R), 0.0))) / max(a, 1e-6); var p = o + rd * t; var tn = (p.y - WE) / R;
  if (p.y < V.gy) { p = o + rd * ((V.gy - o.y) / rd.y); tn = (V.gy - WE) / length(p.xz); } // meets the ground first: use the ground painted there
  let uv = vec2f(atan2(p.z, p.x) / (2.0 * PI) + 0.5, clamp((W1 - tn) / (W1 - W0), 0.0005, 0.9995)); let lod = max(log2((dist + t) * V.pix * 8192.0 / (2.0 * PI * R)), 0.0);
  var c: vec4f; if (k == 0) { c = textureSampleLevel(fL0, smpR, uv, lod); } else if (k == 1) { c = textureSampleLevel(fL1, smpR, uv, lod); } else { c = textureSampleLevel(fL2, smpR, uv, lod); }
  let up = smoothstep(W1 - 0.25, W1 - 0.03, tn); return vec4f(wdec(c.rgb), c.a) * (1.0 - up);
}
fn wood(ro: vec3f, rd: vec3f, dist: f32) -> vec3f {
  let o = wloc(ro); let a = woodLayer(0, o, rd, dist); let b = woodLayer(1, o, rd, dist); let c = woodLayer(2, o, rd, dist); return a.rgb + (1.0 - a.a) * (b.rgb + (1.0 - b.a) * (c.rgb + (1.0 - c.a) * sky(rd, 0.0)));
}
/// Sun shafts in the clearing itself.
fn shafts(ro: vec3f, rd: vec3f, tm: f32) -> vec3f {
  let o = wloc(ro); let a = dot(rd.xz, rd.xz); let b = dot(o.xz, rd.xz); let te = min(tm, (-b + sqrt(max(b * b - a * (dot(o.xz, o.xz) - 81.0), 0.0))) / max(a, 1e-6)); let n = 14; let dt = te / f32(n); let j = rnd(); var s = 0.0;
  for (var i = 0; i < n; i++) { let p = ro + rd * ((f32(i) + j) * dt); if (all(p > vec3f(0.0)) && all(p < V.L.xyz)) { continue; } s += woodSun(p, 0.0); }
  let mu = dot(rd, V.sun.xyz); return light[0].rgb * vec3f(0.95, 1.0, 0.8) * (s * dt * 0.0045 * 0.64 / pow(1.36 - 1.2 * mu, 1.5) / (4.0 * PI));
}
/// Forest floor: leaf litter and moss, with a ring of old flagstones round the plinth.
fn floorWood(p: vec3f, n0: vec3f, fw: f32) -> Mat {
  var m = Mat(vec3f(0.05), n0, 0.6, 0.035, 0.0, vec3f(0.0)); let l = max(log2(fw * 512.0), 0.0); let ln = max(log2(fw * 1024.0) - 2.0, 0.0); let q = wloc(p); let big = nz(p.xz * 0.061 + 0.37, max(ln - 2.0, 0.0)); let a = nz(p.xz * 0.33, ln);
  let uv = p.xz / 4.0; let e = vec2f(0.004, 0.0); let c = textureSampleLevel(litter, smpR, uv, l); let g = vec2f(textureSampleLevel(litter, smpR, uv + e, l).a, textureSampleLevel(litter, smpR, uv + e.yx, l).a) - c.a;
  let moss = smoothstep(0.40, 0.60, big.r + 0.35 * (a.r - 0.5) - 0.25 * (c.a - 0.4)); var alb = mix(mix(vec3f(dot(c.rgb, vec3f(0.33))), c.rgb, 0.75) * 0.8, vec3f(0.024, 0.044, 0.012) * (0.3 + 1.5 * a.g), moss * 0.9); alb *= 1.0 - 0.45 * smoothstep(5.5, 9.0, length(q.xz)); var nl = normalize(n0 - vec3f(g.x, 0.0, g.y) * 0.9 * (1.0 - 0.7 * moss)); var rough = mix(0.38, 0.8, moss); var refl = mix(0.22, 0.04, moss);
  let d = length(max(abs(q.xz) - V.L.xz * 0.5 - V.margin, vec2f(0.0))); let s = nz(p.xz * 0.13 + 0.11, max(ln - 1.0, 0.0)); let slab = smoothstep(0.10, -0.02, d - 1.5 + 1.1 * (big.a - 0.5) + 0.25 * (a.r - 0.5)); let joint = smoothstep(0.9, 0.3, s.b + 0.5 * (a.r - 0.5));
  if (slab > 0.0) { // worn, wet stone with moss creeping in from the joints
    let b = nz(p.xz * 0.7, ln); var st = vec3f(0.115, 0.112, 0.102) * (0.55 + 0.6 * a.r + 0.35 * (b.g - 0.45)); let creep = clamp(smoothstep(0.60, 0.72, a.r * 0.55 + big.r * 0.5 + 0.10 * d + 0.12 * (b.g - 0.45)) + joint, 0.0, 1.0); st = mix(st, mix(vec3f(0.026, 0.044, 0.013), vec3f(0.020, 0.017, 0.011), joint * (1.0 - a.g)) * (0.35 + 1.4 * b.g), creep * 0.92);
    let film = smoothstep(0.46, 0.60, b.r * 0.35 + a.a * 0.75) * (1.0 - creep); alb = mix(alb, st * mix(1.0, 0.6, film), slab); nl = normalize(mix(nl, normalize(n0 - vec3f(b.r - a.r, 0.0, b.g - a.g) * 0.10 * (1.0 - film)), slab)); rough = mix(rough, mix(0.30, 0.03, film), slab); refl = mix(refl, mix(0.55 * (1.0 - creep), 1.0, film), slab);
  }
  let sp = spilled(p.xz); let wet = smoothstep(0.1, 0.5, sp.x + 0.25 * (a.g - 0.45) * smoothstep(0.0, 0.1, sp.x)); let damp = smoothstep(0.1, 0.7, sp.y); // water from the tank
  m.alb = alb * mix(1.0, 0.6, max(damp, wet)); m.rough = mix(mix(rough, rough * 0.6, damp), 0.02, wet); m.refl = mix(max(refl, 0.5 * damp), 1.0, wet); m.f0 = mix(0.035, 0.02, wet); m.n = normalize(mix(nl, n0, wet)); return m;
}
