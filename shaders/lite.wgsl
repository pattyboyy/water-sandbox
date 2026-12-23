//#include scene.wgsl
//#include light.wgsl
// The drawing shader for phones. render.wgsl draws everything down to the drops on the glass, but a phone needs minutes to compile it, if it ever
// finishes. This one follows a single ray: every step looks up the scene once, reflections see only the light around the tank, and materials are plain.
//#if BLACK
const IN_BLACK = true;
//#else
const IN_BLACK = false;
//#endif

var<private> grain: vec3f; // normal of the surface with its grain
/// Noise on the plane of the tank that the surface faces most, blended with the second one near the edge between them.
fn tri(p: vec3f, s: f32, w: vec3f, l: f32) -> vec4f {
  var c = vec4f(0.0); if (w.x > 0.02) { c += nz(p.zy * s, l) * w.x; } if (w.y > 0.02) { c += nz(p.xz * s + 0.37, l) * w.y; } if (w.z > 0.02) { c += nz(p.xy * s + 0.71, l) * w.z; } return c;
}
/// Stone as in rock.wgsl, without what is finer than a pixel of the phone: three kinds that run into each other, rust, dark and pale minerals, cracks. Wet stone is dark and strongly coloured.
fn stone(p: vec3f, n0: vec3f, fw: f32) -> vec4f {
  let q = pow(abs(n0), vec3f(4.0)); let w = q / (q.x + q.y + q.z); let lod = max(log2(fw * 1024.0) - 0.5, 0.0); let b = tri(p, 0.21, w, max(lod - 2.0, 0.0)); let c = tri(vec3f(0.81 * p.x - 0.59 * p.y, 0.59 * p.x + 0.81 * p.y, p.z + 0.5 * p.y), 2.6, w, lod + 1.7); let a = tri(p + (c.arg - 0.47) * 0.035, 0.8, w, lod); // the fine pattern is turned against the axes and shifts the coarse one: jagged edges, and no bars where the stone bends
 
  let kind = smoothstep(0.36, 0.60, b.a + 0.25 * (a.r - 0.5)); var alb = mix(vec3f(0.190, 0.187, 0.178), vec3f(0.400, 0.268, 0.142), kind);
  alb = mix(alb, vec3f(0.44, 0.375, 0.275), 0.7 * smoothstep(0.54, 0.78, a.r + 0.08 + 0.08 * sin(p.y * 34.0 + b.r * 22.0))); alb = mix(alb, vec3f(0.33, 0.135, 0.060), 0.55 * smoothstep(0.56, 0.72, b.r + 0.3 * (c.r - 0.49)) * kind);
  alb = mix(alb, alb * vec3f(0.30, 0.31, 0.34), 0.70 * smoothstep(0.39, 0.26, c.g + 0.55 * (a.r - 0.49) + 0.35 * (b.g - 0.44))); alb = mix(alb, alb * 0.6 + vec3f(0.235, 0.215, 0.185), 0.65 * smoothstep(0.50, 0.63, c.g + 0.45 * (a.g - 0.44)));
  alb *= (0.50 + 0.95 * a.g * mix(1.0, 2.0 * c.r, 0.6)) * (1.0 - 0.72 * smoothstep(0.25, 0.95, 1.0 - a.b) * smoothstep(0.50, 0.66, a.a + 0.5 * (c.r - 0.49))) * V.solidTint.rgb;
  let e = exp2(lod) / 1024.0; var u = p.xz * 0.8 + 0.37; var ax = vec3f(1.0, 0.0, 0.0); var ay = vec3f(0.0, 0.0, 1.0); let m = max(w.x, max(w.y, w.z)); // slope of the grain, on the plane it faces most
  if (w.x == m) { u = p.zy * 0.8; ax = vec3f(0.0, 0.0, 1.0); ay = vec3f(0.0, 1.0, 0.0); } else if (w.z == m) { u = p.xy * 0.8 + 0.71; ay = vec3f(0.0, 1.0, 0.0); }
  let h = vec2f(1.0, 0.4); let h0 = dot(nz(u, lod).rg, h); grain = normalize(n0 - (ax * (dot(nz(u + vec2f(e, 0.0), lod).rg, h) - h0) + ay * (dot(nz(u + vec2f(0.0, e), lod).rg, h) - h0)) * 3.5 * m * exp2(-0.5 * lod));
  if (any(p.xz < vec2f(0.002)) || any(p.xz > V.L.xz - 0.002)) { return vec4f(alb, 0.0); } // sectioned faces stay dry
  let off = (b.rga - 0.5) * vec3f(0.16, 0.22, 0.16); let d = textureSampleLevel(dampTex, smp, (p + n0 * V.h * 0.4 + off - n0 * dot(off, n0)) / V.L.xyz, 0.0).y; // the cells of the simulation must not show in the edge of the wet part
  let wet = smoothstep(0.2, 0.55, d + 0.9 * (a.g - 0.45) * d * (1.0 - d)); let t = 1.3 * pow(alb, vec3f(1.6)); return vec4f(mix(alb, 0.5 * t / (1.0 - 0.5 * t), wet), wet);
}
fn plain(h: Hit, p: vec3f, fw: f32) -> vec4f { // colour, and how much the surface mirrors
  grain = h.n;
  let lod = max(log2(fw * 1024.0), 0.0); let a = nz(select(select(p.xy, p.zy, abs(h.n.x) > 0.5), p.xz, abs(h.n.y) > 0.5) * select(0.23, 0.55, h.id == SOLID), max(lod - 1.0, 0.0));
  if (h.id == FLOOR) { let s = V.tile; let c = floor(p.xz / s); let v = f32(hash(u32(i32(c.x) + 512) + hash(u32(i32(c.y) + 512))) >> 8u) / 16777216.0;
    return vec4f(mix(V.floorB.rgb * 0.42, mix(V.floorA.rgb, V.floorB.rgb, smoothstep(0.25, 0.75, v)) * (0.93 + 0.14 * a.r), grid(p.xz, s, s * 0.022, max(fw, 0.0008))), 0.0); }
  if (h.id == GROUND) { return vec4f(vec3f(0.47, 0.455, 0.43) * (0.72 + 0.42 * a.r) * mix(0.35, 1.0, grid(p.xz, 1.8, 0.008, clamp(fw, 0.002, 0.2))), 0.2); }
  if (h.id == PLINTH) { return vec4f(vec3f(0.060, 0.062, 0.068) * (0.5 + a.r + 0.4 * a.g), 0.8); }
  if (h.id == FRAME) { return vec4f(0.10, 0.26, 0.21, 1.0); }
  if (h.id == SOLID) { if (V.metal > 0.5) { return vec4f(vec3f(0.24, 0.243, 0.25), 6.0); } let m = stone(p, h.n, fw); return vec4f(m.rgb, 0.15 + 0.5 * m.w); }
  let b = bodies[h.id - BODY]; let lp = qrot(qinv(b.q), p - b.pos.xyz); let k = i32(b.w.w + 0.5); var c = b.col.rgb;
  if (i32(b.v.w) == 4) { let d = sdDuck(lp / b.he.x).y; if (d > 1.5) { c = vec3f(0.012); } else if (d > 0.5) { c = vec3f(0.85, 0.21, 0.02); } }
  if (k == 1) { let v = lp.y * 4.6 + lp.z * 5.8; let l = max(lod - 0.5, 0.0); // timber, soaked by the water it floats in
    let d = 1.1 * pow(vec3f(0.52, 0.32, 0.16) * (0.72 + 0.34 * nz(vec2f(lp.x * 0.32, v), l).g + 0.22 * nz(vec2f(lp.x * 1.1, v * 2.7), l + 1.5).r), vec3f(1.35)); return vec4f(0.42 * d / (1.0 - 0.5 * d), 0.7); }
  if (k == 2) { return vec4f(c * 0.12, 14.0); }
  if (k == 3) { let s = i32(floor(atan2(lp.z, lp.x) / (2.0 * PI) * 6.0 + 6.0)) % 6; let cols = array<vec3f, 6>(vec3f(0.80, 0.05, 0.04), vec3f(0.85), vec3f(0.02, 0.18, 0.62), vec3f(0.85), vec3f(0.9, 0.55, 0.02), vec3f(0.85)); c = select(cols[s], vec3f(0.85), abs(lp.y) > 0.955 * b.he.x); }
  return vec4f(c, 1.0);
}
/// Sunlight on a surface, from the photon maps.
fn sunOn(p: vec3f, n: vec3f, id: i32) -> vec3f {
  let ndl = max(dot(n, V.sun.xyz), 0.0); let L = V.L.xyz; if (id == FLOOR || (id == PLINTH && n.y > 0.5)) { return floorMap(p.xz); } if (id == PLINTH || id == FRAME) { return vec3f(ndl); }
  if (id == GROUND) { let uv = (p.xz - L.xz * 0.5) / V.gext * 0.5 + 0.5; let e = textureSampleLevel(cauGround, smp, uv, 0.0).rgb * smoothstep(0.5, 0.44, max(abs(uv.x - 0.5), abs(uv.y - 0.5))); let m = V.margin;
    let b = boxHit(p, V.sun.xyz, vec3f(-m, V.gy, -m), vec3f(L.x + m, 0.0, L.z + m)); let t = boxHit(p, V.sun.xyz, vec3f(0.0), L); return e + select(vec3f(ndl), vec3f(0.0), (b.x < b.y && b.y > 0.0) || (t.x < t.y && t.y > 0.0)); }
  let d = p - L * 0.5; let e = textureSampleLevel(cauLight, smp, vec2f(dot(d, V.su.xyz), dot(d, V.sv.xyz)) / V.lext * 0.5 + 0.5, 0.0); return e.rgb * ndl * smoothstep(0.22, 0.08, abs(e.a / max(e.g, 1e-4) - dot(d, V.sun.xyz)));
}
fn shade(h: Hit, p: vec3f, rd: vec3f, inside: bool, fw: f32) -> vec3f {
  let m = plain(h, p, fw); var A = shIrr(grain); let c = V.L.xz * 0.5; let thing = h.id >= BODY || h.id == SOLID;
  if (h.id == GROUND) { A *= 1.0 - 0.55 * exp(-3.2 * length(max(abs(p.xz - c) - c - V.margin, vec2f(0.0)))); }
  if (V.hasSolid > 0u && h.id != GROUND) { A *= clamp(0.45 + 0.55 * solidAt(clamp(p + h.n * 0.1, vec3f(0.0), V.L.xyz)) / 0.1, 0.4, 1.0); } // corners are darker
  if (inside) { A *= exp(-V.absorb.rgb * clamp(V.waterY - p.y, 0.0, 1.0)) * 0.8 * underFoam(p); } if (IN_BLACK && thing) { A += poolGlow(p, h.n) * select(1.0, 0.3, inside); }
  let f0 = 0.04 * m.w; let F = (min(f0, 0.8) + (1.0 - min(f0, 0.8)) * pow(1.0 - clamp(-dot(rd, h.n), 0.0, 1.0), 5.0) * min(m.w, 1.0)) * select(1.0, 0.1, inside);
  let E = sunOn(p, grain, h.id) * light[0].rgb; var C = m.rgb / PI * (E + A) * (1.0 - F) + F * sky(reflect(rd, h.n), select(2.5, 0.5, m.w > 5.0));
  if (h.id == SOLID && !inside && m.w < 5.0) { C += E * (m.w - 0.15) * 0.12 * pow(max(dot(grain, normalize(V.sun.xyz - rd)), 0.0), 50.0); } return C; // the gleam of the sun on wet stone
}
/// The thin edges of the tank, the same as shade() gives for them: a call of shade() here would double the work of compiling it.
fn edge(n: vec3f, p: vec3f, rd: vec3f) -> vec3f {
  var A = shIrr(n); if (V.hasSolid > 0u) { A *= clamp(0.45 + 0.55 * solidAt(clamp(p + n * 0.1, vec3f(0.0), V.L.xyz)) / 0.1, 0.4, 1.0); } let F = 0.04 + 0.96 * pow(1.0 - clamp(-dot(rd, n), 0.0, 1.0), 5.0);
  return vec3f(0.10, 0.26, 0.21) / PI * (max(dot(n, V.sun.xyz), 0.0) * light[0].rgb + A) * (1.0 - F) + F * sky(reflect(rd, n), 2.5);
}
/// Where in its first step a ray starts. Pixels side by side and frames that follow each other get evenly spread values, so the blending over time has far less noise to hide than with chance (Jimenez 2014).
var<private> spread: f32;
fn next() -> f32 { spread = fract(spread + 0.618034); return spread; }
/// Foam and bubbles, the haze of the finest drops, and between them the water with its shafts of sun: foamMarch and medium in render.wgsl with fewer looks at the light.
fn cloudy(ro: vec3f, rd: vec3f, tmax: f32, inside: bool, first: bool, T: ptr<function, vec3f>) -> vec3f {
  let b = boxHit(ro, rd, vec3f(0.0), V.L.xyz); let sc = 2.0 / V.h; var t = max(b.x, 0.0) * sc; let t0 = t; let te = min(b.y, tmax) * sc; if (t >= te) { return vec3f(0.0); }
  var tr = 1.0; let stp = select(3.0, 2.2, first); t += next() * stp; let L = V.sun.xyz;
  var Q = vec4f(0.0); // In the water: the light gathered. In the air it has the same colour everywhere, so only shares are added up: of sun and sky on foam, of sky and sun on drops
  var lit = vec3f(0.0); var known = false; // the light on the foam, or the shares of sun and sky, worked out at every second step
  for (var i = 0; i < 90 && t < te; i++) {
    let q = ro * sc + rd * t; let bc = clamp(vec3i(q) >> vec3u(3u), vec3i(0), BN - 1); let bw = bricksB[u32(bc.x + BN.x * (bc.y + BN.y * bc.z))]; let df = i32((bw >> 8u) & 15u); let dm = select(i32((bw >> select(12u, 16u, first)) & 15u), 15, inside); /* the direct view sees the haze only where there are very many drops */ let d = min(df, dm);
    if (d > 0) { let inv = 1.0 / rd; let m = max((vec3f(bc - (d - 1)) * 8.0 - q) * inv, (vec3f(bc + d) * 8.0 - q) * inv); t += max(min(m.x, min(m.y, m.z)), 0.0) + next() * stp; known = false; continue; }
    if (dm == 0) { // drops are sprites in the direct view, over a thin haze. Behind other water they are a cloud
      let m = mistAt(q) * select(0.35, 0.07 * smoothstep(0.0, 14.0, FN.y - q.y), first);
      if (m > 6e-4) { let a = tr * (1.0 - exp(-m * stp)); Q.z += a; Q.w += a * exp(-mistAt(q + L * 12.0) * 27.0); tr -= a; }
    }
    if (df > 0) { t += stp; continue; } var r = foamAt(q);
    if (r > 0.02) {
      let nn = nz(q.xz * 0.013 + q.y * 0.0071, 1.0).rg; r = max(r - 0.55 * (nn.g + nn.r * 0.6 - 0.42) * smoothstep(3.0, 0.2, r), 0.0); if (inside) { r *= mix(0.25 + 1.5 * smoothstep(0.3, 0.75, nn.g), 1.0, smoothstep(0.3, 1.5, r)); } // in wisps, not in one veil
      if (r < 0.01) { t += stp; continue; } let k = V.foamK * V.h * 0.5; let a = tr * (1.0 - exp(-r * k * stp)); known = !known;
      if (known) { let sd = (foamAt(q + L * 2.0) * 3.5 + foamAt(q + L * 8.0) * 9.5) * k * 0.55; lit = vec3f(exp(-sd) * 0.75 + 0.25 * exp(-sd * 0.25), 0.72, 0.0); if (inside) { let x = q / sc; let sk = skyIn(x); lit = foamSun(rd) * lit.x * (sunIn(x) * 0.75 + 0.2 * sk) + upIrr() * 0.43 * sk; } }
      if (inside) { let sg = V.absorb.rgb + V.scat.rgb; Q += vec4f(a * lit * exp(-sg * (t - t0) / sc - 1.2 * sqrt(V.absorb.rgb / (sg + 0.15 * r * k * sc))), 0.0); } else { Q += vec4f(a * lit, 0.0); } // the water tints light that wanders between the bubbles
      tr -= a; if (tr < 0.03) { break; }
    }
    t += stp;
  }
  let sun = light[0].rgb; let mu = dot(rd, L); var S = Q.xyz; if (!inside) { S = foamSun(rd) * Q.x + upIrr() * Q.y; } S *= 0.94 / PI * foamTint(); if (!inside) { S += (upIrr() / PI * 0.45 + sun * L.y * 0.05) * Q.z + sun * (0.0406 / pow(1.49 - 1.4 * mu, 1.5) + 0.07) * Q.w; }
  let sg = V.absorb.rgb + V.scat.rgb;
  if (inside) { let len = min(tmax, 5.0 / min(sg.x, min(sg.y, sg.z))); let st = exp(-sg * len / 3.0); var w = vec3f(1.0); let j = next();
    for (var i = 0; i < 3; i++) { let x = ro + rd * len * (f32(i) + j) / 3.0; S += w * (sun * sunIn(x) * (0.055 + 0.25 * pow(max(mu, 0.0), 6.0)) + upIrr() * 0.134 * skyIn(x)) * V.scat.rgb * (1.0 - st) / sg; w *= st; } }
  let R = *T * S; *T *= tr; if (inside) { *T *= exp(-sg * tmax); } return R;
}
/// Sunlight that foam throws towards the eye: whiter than the sun, and brighter when it is seen against it.
fn foamSun(rd: vec3f) -> vec3f { let s = light[0].rgb; return mix(s, vec3f(dot(s, vec3f(0.2126, 0.7152, 0.0722))), 0.55) * (0.62 + 0.9 * pow(max(dot(rd, V.sun.xyz), 0.0), 5.0)); }
/// Does the ray come near an object or stone? Only then is it worth following what the water mirrors.
fn meets(p: vec3f, r: vec3f) -> bool {
  var m = false; for (var k = 0u; k < V.nBodies; k++) { let d = bodies[k].pos.xyz - p; let a = dot(d, r); let R = bodies[k].he.w; m = m || (a > -R && dot(d, d) - a * a < R * R); }
  var t = 0.03; for (var i = 0; i < 14 && V.hasSolid > 0u && !m; i++) { let d = solidAt(p + r * t); m = d < 0.02; t += max(d, 0.03); } return m;
}

//#kernel trace
//#use V:u bodies:u phiTex:t outIdx:r outBox:u phiO:t foamTex:t mistTex:t foamMap:t solidTex:t bricksB:r:u32 smp:s smpR:s skyTex:t light:u noiseTex:t dampTex:t cauFloor:t cauGround:t cauLight:t out:w outT:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2u(V.res.xy); if (any(g.xy >= sz)) { return; } seed = hash(g.x + hash(g.y + hash(V.frame))); spread = fract(52.9829189 * fract(dot(vec2f(g.xy), vec2f(0.06711056, 0.00583715))) + 0.618034 * f32(V.frame & 1023u));
  let uv = ((vec2f(g.xy) + 0.5 + V.jit.xy) * V.res.zw * 2.0 - 1.0) * vec2f(1.0, -1.0); var rd = normalize(V.fwd.xyz + V.right.xyz * uv.x + V.up.xyz * uv.y); var ro = V.eye.xyz;
  var T = vec3f(1.0); var C = vec3f(0.0); var inside = insideWater(ro); var dist = 0.0; var first = 1e4; var wet = false; let G = vec3f(V.L.x, V.rim, V.L.z);
  var mir = 0; var mT = vec3f(0.0); var mo = vec3f(0.0); var md = vec3f(0.0); // mir 1: a mirrored ray waits. 2: the same loop follows it for one step
  for (var b = 0; b < 8; b++) {
    if (b == 7 || max(T.x, max(T.y, T.z)) < 0.01) { if (mir != 1) { break; } mir = 2; T = mT; ro = mo; rd = md; inside = false; }
    var h = hitOpaque(ro, rd, select(1e4, 50.0, inside)); var bar = h; if (b == 0 && !inside) { bar = hitRim(ro, rd, h.t, 1.1 * length(V.up.xyz) * V.res.w); if (bar.id != NONE && rimA > 0.98) { h = bar; bar.id = NONE; } } else { bar.id = NONE; }
    bold = b > 0; let w = hitWater(ro, rd, h.t, inside, select(select(110, 220, b == 0), 20, mir == 2)); let seg = select(h.t, w.t, w.kind != 0);
    if (bar.id != NONE && bar.t < seg) { C += T * rimA * edge(bar.n, ro + rd * bar.t, rd); T *= 1.0 - rimA; }
    if (V.glass > 0.0 && !inside && b < 3 && mir < 2) { let e = boxHit(ro, rd, vec3f(0.0), G); if (e.x < e.y) { for (var k = 0; k < 2; k++) { let t = select(e.y, e.x, k == 0); if (t < 1e-4 || t > seg + 1e-4) { continue; } let n = boxN(ro + rd * t, vec3f(0.0), G); if (abs(n.y) > 0.5) { continue; }
      let f = fresnel(abs(dot(rd, n)), 1.0 / 1.5); let F = 2.0 * f / (1.0 + f); C += T * F * sky(reflect(rd, n), 0.0); T *= (1.0 - F) * vec3f(0.975, 0.99, 0.985); } } }
    if (b < 4 && mir < 2) { C += cloudy(ro, rd, seg, inside, b == 0, &T); }
    if (b == 0 && (w.kind != 0 || h.id != NONE)) { first = seg; } dist += seg; let p = ro + rd * seg; let fw = dist * V.pix;
    if (w.kind == 0) {
      if (h.id == NONE || (IN_BLACK && h.id == GROUND)) { if (!IN_BLACK || wet) { C += T * (sky(rd, 0.0) + sunLobe(rd, 3000.0)); } }
      else { C += T * shade(h, p, rd, inside, fw); }
      T = vec3f(0.0); continue;
    }
    if (mir == 2) { T *= 0.3; rd = vec3f(rd.x, abs(rd.y) * 0.5 + 0.4, rd.z); break; } // other water in the mirror: only a dim sky, added below
    wet = true; var n = w.n; if (w.kind == 1) { n = ripple(p, n, max(log2(fw * 500.0), 0.0)); } if (inside) { n = -n; } let c0 = dot(rd, n); if (c0 > -0.02) { n = normalize(n - rd * (c0 + 0.02)); }
    let eta = select(1.0 / IOR, IOR, inside); let F = fresnel(-dot(rd, n), eta); let r = reflect(rd, n); if (F >= 0.999) { rd = r; ro = p + n * 0.12 * V.h; continue; }
    if (w.kind == 1) { foamLod = clamp(log2(fw / max(sqrt(abs(dot(rd, w.n))), 0.3) * f32(textureDimensions(foamMap).x) / V.L.x), 0.0, 4.0); let fc = foamCover(p, w.n);
      if (fc > 0.01) { let up = max(V.sun.y, 0.0) * light[0].rgb + upIrr(); let E = up * select(0.9, 0.45, inside); C += T * fc * 0.9 / PI * foamTint() * mix(E, vec3f(dot(E, vec3f(0.2126, 0.7152, 0.0722))), 0.6); T *= 1.0 - fc; } }
    if (!inside) { let Tm = T * F; if (mir == 0 && w.kind == 1 && max(Tm.x, max(Tm.y, Tm.z)) > 0.025 && meets(p, r)) { mir = 1; mT = Tm; mo = p + n * 0.12 * V.h; md = r; } else { C += Tm * (sky(r, 0.0) + sunLobe(r, 2500.0)); } }
    T *= 1.0 - F; rd = refract(rd, n, eta); ro = p - n * select(0.12 * V.h, 0.0005, w.kind == 2); inside = !inside;
  }
  C += T * mix((light[0].rgb * V.sun.y + upIrr()) * 0.05, sky(vec3f(rd.x, abs(rd.y) + 0.02, rd.z), 3.0), smoothstep(-0.3, 0.4, rd.y)); // still between two faces of a sheet
  if (any(C != C)) { C = vec3f(0.0); } textureStore(out, g.xy, vec4f(min(C, vec3f(6000.0)), 1.0)); textureStore(outT, g.xy, vec4f(first, 0.0, 0.0, 0.0));
}
