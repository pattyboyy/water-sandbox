//#include scene.wgsl
//#include light.wgsl
// The drawing shader for phones. render.wgsl draws everything down to the drops on the glass, but a phone needs minutes to compile it, if it ever
// finishes. This one follows a single ray: every step looks up the scene once, reflections see only the light around the tank, and materials are plain.
//#if BLACK
const IN_BLACK = true;
//#else
const IN_BLACK = false;
//#endif

fn plain(h: Hit, p: vec3f, fw: f32) -> vec4f { // colour, and how much the surface mirrors
  let lod = max(log2(fw * 1024.0), 0.0); let a = nz(select(select(p.xy, p.zy, abs(h.n.x) > 0.5), p.xz, abs(h.n.y) > 0.5) * select(0.23, 0.55, h.id == SOLID), max(lod - 1.0, 0.0));
  if (h.id == FLOOR) { let s = V.tile; let c = floor(p.xz / s); let v = f32(hash(u32(i32(c.x) + 512) + hash(u32(i32(c.y) + 512))) >> 8u) / 16777216.0;
    return vec4f(mix(V.floorB.rgb * 0.42, mix(V.floorA.rgb, V.floorB.rgb, smoothstep(0.25, 0.75, v)) * (0.93 + 0.14 * a.r), grid(p.xz, s, s * 0.022, max(fw, 0.0008))), 0.0); }
  if (h.id == GROUND) { return vec4f(vec3f(0.47, 0.455, 0.43) * (0.72 + 0.42 * a.r) * mix(0.35, 1.0, grid(p.xz, 1.8, 0.008, clamp(fw, 0.002, 0.2))), 0.2); }
  if (h.id == PLINTH) { return vec4f(vec3f(0.060, 0.062, 0.068) * (0.5 + a.r + 0.4 * a.g), 0.8); }
  if (h.id == FRAME) { return vec4f(0.10, 0.26, 0.21, 1.0); }
  if (h.id == SOLID) {
    let wet = smoothstep(0.15, 0.7, textureSampleLevel(dampTex, smp, (p + h.n * V.h * 0.4) / V.L.xyz, 0.0).x); if (V.metal > 0.5) { return vec4f(vec3f(0.24, 0.243, 0.25), 6.0); }
    return vec4f(mix(vec3f(0.27, 0.22, 0.165), vec3f(0.46, 0.41, 0.34), a.r) * (0.55 + 0.8 * a.g) * mix(1.0, 0.5, wet), 0.15 + 0.85 * wet);
  }
  let b = bodies[h.id - BODY]; let lp = qrot(qinv(b.q), p - b.pos.xyz); let k = i32(b.w.w + 0.5); var c = b.col.rgb;
  if (i32(b.v.w) == 4) { let d = sdDuck(lp / b.he.x).y; if (d > 1.5) { c = vec3f(0.012); } else if (d > 0.5) { c = vec3f(0.85, 0.21, 0.02); } }
  if (k == 1) { let g = nz(vec2f(lp.x * 0.25, lp.y * 4.6 + lp.z * 5.8), lod); c = mix(vec3f(0.60, 0.385, 0.20), vec3f(0.33, 0.165, 0.07), smoothstep(0.35, 0.75, g.r)) * 0.75; return vec4f(c, 0.4); }
  if (k == 2) { return vec4f(c * 0.12, 14.0); }
  if (k == 3) { let s = i32(floor(atan2(lp.z, lp.x) / (2.0 * PI) * 6.0 + 6.0)) % 6; let cols = array<vec3f, 6>(vec3f(0.80, 0.05, 0.04), vec3f(0.85), vec3f(0.02, 0.18, 0.62), vec3f(0.85), vec3f(0.9, 0.55, 0.02), vec3f(0.85)); c = select(cols[s], vec3f(0.85), abs(lp.y) > 0.955 * b.he.x); }
  return vec4f(c, 1.0);
}
/// Sunlight on a surface, from the photon maps.
fn sunOn(p: vec3f, n: vec3f, id: i32) -> vec3f {
  let ndl = max(dot(n, V.sun.xyz), 0.0); let L = V.L.xyz; if (id == FLOOR || (id == PLINTH && n.y > 0.5)) { return floorMap(p.xz); } if (id == PLINTH || id == FRAME) { return vec3f(ndl); }
  if (id == GROUND) { let uv = (p.xz - L.xz * 0.5) / V.gext * 0.5 + 0.5; let e = textureSampleLevel(cauGround, smp, uv, 0.0).rgb * smoothstep(0.5, 0.44, max(abs(uv.x - 0.5), abs(uv.y - 0.5))); let m = V.margin;
    let b = boxHit(p, V.sun.xyz, vec3f(-m, V.gy, -m), vec3f(L.x + m, L.y, L.z + m)); return e + select(vec3f(ndl), vec3f(0.0), b.x < b.y && b.y > 0.0); }
  let d = p - L * 0.5; let e = textureSampleLevel(cauLight, smp, vec2f(dot(d, V.su.xyz), dot(d, V.sv.xyz)) / V.lext * 0.5 + 0.5, 0.0); return e.rgb * ndl * smoothstep(0.22, 0.08, abs(e.a / max(e.g, 1e-4) - dot(d, V.sun.xyz)));
}
fn shade(h: Hit, p: vec3f, rd: vec3f, inside: bool, fw: f32) -> vec3f {
  let m = plain(h, p, fw); var A = shIrr(h.n); let c = V.L.xz * 0.5; let thing = h.id >= BODY || h.id == SOLID;
  if (h.id == GROUND) { A *= 1.0 - 0.55 * exp(-3.2 * length(max(abs(p.xz - c) - c - V.margin, vec2f(0.0)))); }
  if (V.hasSolid > 0u && h.id != GROUND) { A *= clamp(0.45 + 0.55 * solidAt(clamp(p + h.n * 0.1, vec3f(0.0), V.L.xyz)) / 0.1, 0.4, 1.0); } // corners are darker
  if (inside) { A *= exp(-V.absorb.rgb * clamp(V.waterY - p.y, 0.0, 1.0)) * 0.8 * underFoam(p); } if (IN_BLACK && thing) { A += poolGlow(p, h.n) * select(1.0, 0.3, inside); }
  let f0 = 0.04 * m.w; let F = (min(f0, 0.8) + (1.0 - min(f0, 0.8)) * pow(1.0 - clamp(-dot(rd, h.n), 0.0, 1.0), 5.0) * min(m.w, 1.0)) * select(1.0, 0.1, inside);
  return m.rgb / PI * (sunOn(p, h.n, h.id) * light[0].rgb + A) * (1.0 - F) + F * sky(reflect(rd, h.n), select(2.5, 0.5, m.w > 5.0));
}
/// Foam, spray and bubbles as one bright cloud, and between them the water with its shafts of sun.
fn cloudy(ro: vec3f, rd: vec3f, tmax: f32, inside: bool, T: ptr<function, vec3f>) -> vec3f {
  let b = boxHit(ro, rd, vec3f(0.0), V.L.xyz); let sc = 2.0 / V.h; var t = max(b.x, 0.0) * sc; let t0 = t; let te = min(b.y, tmax) * sc; if (t >= te) { return vec3f(0.0); }
  let o = ro * sc; let inv = 1.0 / rd; var S = vec3f(0.0); var tr = 1.0; let amb = shIrr(vec3f(0.0, 1.0, 0.0)); let stp = 2.2; t += rnd() * stp; let k = V.foamK * V.h * 0.5; let mu = max(dot(rd, V.sun.xyz), 0.0); let ph = 0.62 + 0.9 * pow(mu, 5.0); let sg = V.absorb.rgb + V.scat.rgb;
  for (var i = 0; i < 90 && t < te; i++) {
    let q = o + rd * t; let bc = clamp(vec3i(q) >> vec3u(3u), vec3i(0), BN - 1); let d = i32((bricksB[u32(bc.x + BN.x * (bc.y + BN.y * bc.z))] >> 16u) & 255u);
    if (d > 1) { let m = max((vec3f(bc - (d - 2)) * 8.0 - q) * inv, (vec3f(bc + d - 1) * 8.0 - q) * inv); t += max(min(m.x, min(m.y, m.z)), 0.0) + 0.05; continue; }
    let r = foamAt(q) * k + select(mistAt(q) * 0.3, 0.0, inside);
    if (r > 1e-3) { let a = 1.0 - exp(-r * stp); let sd = foamAt(q + V.sun.xyz * 4.0) * 9.0 * k; let w = select(vec3f(1.0), exp(-sg * (t - t0) / sc), inside); S += w * tr * a * 0.94 / PI * foamTint() * (light[0].rgb * (exp(-sd) * 0.75 + 0.25 * exp(-sd * 0.25)) * ph * select(1.0, 0.7, inside) + amb * select(0.72, 0.4, inside)); tr *= 1.0 - a; if (tr < 0.03) { break; } }
    t += stp;
  }
  if (inside) { let len = min(tmax, 5.0 / min(sg.x, min(sg.y, sg.z))); let st = exp(-sg * len / 3.0); var w = vec3f(1.0); let j = rnd();
    for (var i = 0; i < 3; i++) { let x = ro + rd * len * (f32(i) + j) / 3.0; S += w * (light[0].rgb * sunIn(x) * (0.055 + 0.25 * pow(mu, 6.0)) + amb * 0.134 * skyIn(x)) * V.scat.rgb * (1.0 - st) / sg; w *= st; } }
  let R = *T * S; *T *= tr; if (inside) { *T *= exp(-sg * tmax); } return R;
}

//#kernel trace
//#use V:u bodies:u phiTex:t outIdx:r outBox:r phiO:t foamTex:t mistTex:t foamMap:t solidTex:t bricksB:r:u32 smp:s smpR:s skyTex:t light:r noiseTex:t dampTex:t cauFloor:t cauGround:t cauLight:t out:w outT:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2u(V.res.xy); if (any(g.xy >= sz)) { return; } seed = hash(g.x + hash(g.y + hash(V.frame)));
  let uv = ((vec2f(g.xy) + 0.5 + V.jit.xy) * V.res.zw * 2.0 - 1.0) * vec2f(1.0, -1.0); var rd = normalize(V.fwd.xyz + V.right.xyz * uv.x + V.up.xyz * uv.y); var ro = V.eye.xyz;
  var T = vec3f(1.0); var C = vec3f(0.0); var inside = insideWater(ro); var dist = 0.0; var first = 1e4; var wet = false; let off = 0.12 * V.h; let G = vec3f(V.L.x, V.rim, V.L.z);
  for (var b = 0; b < 7; b++) {
    var h = hitOpaque(ro, rd, select(1e4, 50.0, inside)); var bar = h; if (b == 0 && !inside) { bar = hitRim(ro, rd, h.t, 1.1 * length(V.up.xyz) * V.res.w); if (bar.id != NONE && rimA > 0.98) { h = bar; bar.id = NONE; } } else { bar.id = NONE; }
    let w = hitWater(ro, rd, h.t, inside, select(110, 220, b == 0)); let seg = select(h.t, w.t, w.kind != 0); let p = ro + rd * seg; let fw = (dist + seg) * V.pix;
    if (bar.id != NONE && bar.t < seg) { C += T * rimA * shade(bar, ro + rd * bar.t, rd, false, bar.t * V.pix); T *= 1.0 - rimA; }
    if (V.glass > 0.0 && !inside && b < 3) { let e = boxHit(ro, rd, vec3f(0.0), G); if (e.x < e.y) { for (var k = 0; k < 2; k++) { let t = select(e.y, e.x, k == 0); if (t < 1e-4 || t > seg + 1e-4) { continue; } let n = boxN(ro + rd * t, vec3f(0.0), G); if (abs(n.y) > 0.5) { continue; }
      let f = fresnel(abs(dot(rd, n)), 1.0 / 1.5); let F = 2.0 * f / (1.0 + f); C += T * F * sky(reflect(rd, n), 0.0); T *= (1.0 - F) * vec3f(0.975, 0.99, 0.985); } } }
    if (b < 4) { C += cloudy(ro, rd, seg, inside, &T); }
    if (b == 0 && (w.kind != 0 || h.id != NONE)) { first = seg; } dist += seg;
    if (w.kind == 0) {
      if (h.id == NONE || (IN_BLACK && h.id == GROUND)) { if (!IN_BLACK || wet) { C += T * (sky(rd, 0.0) + sunLobe(rd, 3000.0)); } }
      else { C += T * shade(h, p, rd, inside, fw); }
      T = vec3f(0.0); break;
    }
    wet = true; var n = w.n; if (w.kind == 1) { n = ripple(p, n, max(log2(fw * 500.0), 0.0)); } if (inside) { n = -n; } let c0 = dot(rd, n); if (c0 > -0.02) { n = normalize(n - rd * (c0 + 0.02)); }
    let eta = select(1.0 / IOR, IOR, inside); let F = fresnel(-dot(rd, n), eta); let r = reflect(rd, n); if (F >= 0.999) { rd = r; ro = p + n * off; continue; }
    if (w.kind == 1) { foamLod = clamp(log2(fw / max(sqrt(abs(dot(rd, w.n))), 0.3) * f32(textureDimensions(foamMap).x) / V.L.x), 0.0, 4.0); let fc = foamCover(p, w.n);
      if (fc > 0.01) { let up = max(V.sun.y, 0.0) * light[0].rgb + shIrr(vec3f(0.0, 1.0, 0.0)); let E = up * select(0.9, 0.45, inside); C += T * fc * 0.9 / PI * foamTint() * mix(E, vec3f(dot(E, vec3f(0.2126, 0.7152, 0.0722))), 0.6); T *= 1.0 - fc; } }
    if (!inside) { C += T * F * (sky(r, 0.0) + sunLobe(r, 2500.0)); }
    T *= 1.0 - F; rd = refract(rd, n, eta); ro = p - n * select(off, 0.0005, w.kind == 2); inside = !inside; if (max(T.x, max(T.y, T.z)) < 0.01) { break; }
  }
  C += T * mix((light[0].rgb * V.sun.y + shIrr(vec3f(0.0, 1.0, 0.0))) * 0.05, sky(vec3f(rd.x, abs(rd.y) + 0.02, rd.z), 3.0), smoothstep(-0.3, 0.4, rd.y)); // still between two faces of a sheet
  if (any(C != C)) { C = vec3f(0.0); } textureStore(out, g.xy, vec4f(min(C, vec3f(6000.0)), 1.0)); textureStore(outT, g.xy, vec4f(first, 0.0, 0.0, 0.0));
}
