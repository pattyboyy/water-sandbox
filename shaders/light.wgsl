// Light and small helpers that both drawing shaders use: render.wgsl and, on phones, lite.wgsl.
fn dirUV(d: vec3f) -> vec2f { return vec2f(atan2(d.z, d.x) / (2.0 * PI) + 0.5, acos(clamp(d.y, -1.0, 1.0)) / PI); }
fn sky(d: vec3f, lod: f32) -> vec3f { return textureSampleLevel(skyTex, smpR, dirUV(d), max(lod + f32(firstLeadingBit(textureDimensions(skyTex).x)) - 12.0, 0.0)).rgb; } // lod counts from a picture 4096 wide; phones have smaller ones
fn sunLobe(d: vec3f, k: f32) -> vec3f { return light[0].rgb * exp((dot(d, V.sun.xyz) - 1.0) * k) * k / (2.0 * PI); }
fn shIrr(n: vec3f) -> vec3f {
  return max(vec3f(0.0), light[1].rgb * 0.282095 + 0.488603 * (light[2].rgb * n.y + light[3].rgb * n.z + light[4].rgb * n.x)
    + 1.092548 * (light[5].rgb * n.x * n.y + light[6].rgb * n.y * n.z + light[8].rgb * n.x * n.z) + 0.315392 * light[7].rgb * (3.0 * n.z * n.z - 1.0) + 0.546274 * light[9].rgb * (n.x * n.x - n.y * n.y));
}
fn upIrr() -> vec3f { return light[10].rgb; } // shIrr() of straight up
fn nz(uv: vec2f, lod: f32) -> vec4f { return textureSampleLevel(noiseTex, smpR, uv, lod); }
/// Sunlight inside the water at x: what the floor below the ray gets, plus what the water between here and the floor takes away.
fn sunIn(x: vec3f) -> vec3f { let m = V.margin; let c = textureSampleLevel(cauFloor, smp, (clamp(x.xz - V.sunW.xz * (x.y / V.sunW.y), vec2f(0.0), V.L.xz) + m) / (V.L.xz + 2.0 * m), 0.0);
  return min(c.rgb * exp((V.absorb.rgb + V.scat.rgb * 0.5) * min(max(x.y, 0.0) / V.sunW.y, c.a / max(c.r + c.g + c.b, 1e-7))), vec3f(12.0)); }
/// Light from all around that is left at x: it comes in from above and, weaker, through the nearest pane.
fn skyIn(x: vec3f) -> vec3f { let k = V.absorb.rgb + V.scat.rgb * 0.5; let a = exp(-k * 1.2 * max(V.waterY - x.y, 0.0)); let w = min(min(x.x, V.L.x - x.x), min(x.z, V.L.z - x.z)); return a + (1.0 - a) * 0.55 * exp(-k * 1.2 * max(w, 0.0)); }
/// Sky light that gets past the foam floating above x. Foam sends most light back up, so the water and the floor below it are dim, and so are the gaps in it.
fn underFoam(x: vec3f) -> f32 {
  if (V.foamK <= 0.0) { return 1.0; } let r = clamp(0.6 * (V.waterY - x.y), 0.03, 0.22);
//#if !HALF
  // The mean over a disc of radius r. A blended look at a smaller copy with texels of size a spreads as far as a disc of radius a.
  let a = V.L.x / f32(textureDimensions(foamMap).x); return 1.0 - 0.85 * min(textureSampleLevel(foamMap, smp, x.xz / V.L.xz, 0.5 * log2(256.0 + r * r / (a * a))).r, 1.0);
//#else
  let j = rnd() * 6.283; var c = 0.0;
  for (var i = 0; i < 4; i++) { let a = j + f32(i) * 2.39996; c += textureSampleLevel(foamMap, smp, (x.xz + vec2f(cos(a), sin(a)) * r * sqrt((f32(i) + 0.5) * 0.25)) / V.L.xz, 4.0).r; }
  return 1.0 - 0.85 * min(c * 0.25, 1.0);
//#endif
}
/// Colour of foam on this water: muddy water leaves it tan.
fn foamTint() -> vec3f { return mix(vec3f(1.0), vec3f(0.93, 0.80, 0.60), V.scat.w); }
fn floorMap(xz: vec2f) -> vec3f { let m = V.margin; return textureSampleLevel(cauFloor, smp, (xz + m) / (V.L.xz + 2.0 * m), 0.0).rgb; }
fn grid(p: vec2f, s: f32, w: f32, fw: f32) -> f32 { // antialiased grout lines
  let q = abs(fract(p / s) - 0.5) * s; let d = 0.5 * s - max(q.x, q.y); return smoothstep(w - fw, w + fw, d) ;
}
/// Light the pool throws back up at what hangs over it: sun and sky that reach the tank floor or are scattered on the way, coloured by the water.
/// The bright venues have it in their surroundings already; on black it is all that lights the shaded side.
fn poolGlow(p: vec3f, n: vec3f) -> vec3f {
  let k = V.absorb.rgb + 0.5 * V.scat.rgb; let a = exp(-2.2 * k * V.waterY); var back = 0.3 * (V.floorA.rgb + V.floorB.rgb) * a + 0.35 * V.scat.rgb / k * (1.0 - a); // 0.6 of it gets out through the surface
  back = mix(back, vec3f(dot(back, vec3f(0.2126, 0.7152, 0.0722))), 0.5) + 0.012; // foam, spray and glitter throw back white
  let y = max(p.y - V.waterY, 0.0); return back * light[0].rgb * max(V.sun.y, 0.0) * 0.5 * (1.0 - n.y) * mix(0.45, 1.0, smoothstep(0.0, 0.3, y)) / (1.0 + 0.8 * y * y); // close to the water the object shades it
}
fn ripple(p: vec3f, n: vec3f, lod: f32) -> vec3f { // sub-grid capillary detail
  if (V.ripple <= 0.0) { return n; } let e = 1.0 / 1024.0; let t = V.time;
  let a = p.xz * 0.42 + vec2f(t * 0.021, t * 0.013); let b = p.zx * 0.71 - vec2f(t * 0.017, -t * 0.025);
  let g = vec2f(nz(a + vec2f(e, 0.0), lod).r - nz(a - vec2f(e, 0.0), lod).r, nz(a + vec2f(0.0, e), lod).r - nz(a - vec2f(0.0, e), lod).r)
        + vec2f(nz(b + vec2f(0.0, e), lod).r - nz(b - vec2f(0.0, e), lod).r, nz(b + vec2f(e, 0.0), lod).r - nz(b - vec2f(e, 0.0), lod).r);
  return normalize(n - vec3f(g.x, 0.0, g.y) * V.ripple * abs(n.y));
}
var<private> rimA: f32; // how much of the pixel the bar last hit covers
/// Polished pane edges. From afar a bar is thinner than a traced pixel and most rays miss it, which draws a dashed line: make it a little wider than one and that much fainter.
fn hitRim(ro: vec3f, rd: vec3f, tm: f32, px: f32 /* half a traced pixel at a distance of 1 m, or 0 for bars as they are */) -> Hit {
  var h = Hit(tm, vec3f(0.0, 1.0, 0.0), NONE); if (V.glass <= 0.0) { return h; } let L = vec3f(V.L.x, V.rim, V.L.z); var w = max(0.007, px * (length(ro - L * 0.5) + length(L) * 0.5)); let e = boxHit(ro, rd, vec3f(-w), L + w); if (e.x > e.y || e.y < 0.0) { return h; }
  { // Most rays pass far from all of them: distance to the four upright bars and the four at the top, all at once.
    let x = vec4f(0.0, L.x, 0.0, L.x) - ro.x; let z = vec4f(0.0, 0.0, L.z, L.z) - ro.z; let y = L.y - ro.y; let u = vec4f(z.xz, x.xy); let c = vec4f(rd.zz, rd.xx); let q = vec4f(vec2f(dot(rd.yz, rd.yz)), vec2f(dot(rd.xy, rd.xy))); let q0 = vec4f(dot(rd.xz, rd.xz));
    let wa = max(vec4f(0.007), px * clamp((x * rd.x + z * rd.z) / max(q0, vec4f(1e-4)), vec4f(0.0), vec4f(60.0))); let wb = max(vec4f(0.007), px * clamp((y * rd.y + u * c) / max(q, vec4f(1e-4)), vec4f(0.0), vec4f(60.0)));
    if (!any((abs(x * rd.z - z * rd.x) <= 1.42 * wa * sqrt(q0)) | (abs(u * rd.y - y * c) <= 1.42 * wb * sqrt(q)))) { return h; } }
  for (var k = 0; k < 8; k++) {
    var lo: vec3f; var hi: vec3f; let a = f32(k & 1); let b = f32((k >> 1) & 1);
    var c0 = vec3f(a * L.x, 0.0, b * L.z); var ax = vec3f(0.0, 1.0, 0.0); if (k > 5) { c0 = vec3f(a * L.x, L.y, 0.0); ax = vec3f(0.0, 0.0, 1.0); } else if (k > 3) { c0 = vec3f(0.0, L.y, a * L.z); ax = vec3f(1.0, 0.0, 0.0); }
    let across = rd - ax * dot(rd, ax); w = max(0.007, px * clamp(dot(c0 - ro, across) / max(dot(across, across), 1e-4), 0.0, 60.0));
    if (k < 4) { let c = vec2f(a * L.x, b * L.z); lo = vec3f(c.x - w, 0.0, c.y - w); hi = vec3f(c.x + w, L.y, c.y + w); }
    else if (k < 6) { lo = vec3f(0.0, L.y - w, a * L.z - w); hi = vec3f(L.x, L.y + w, a * L.z + w); } else { lo = vec3f(a * L.x - w, L.y - w, 0.0); hi = vec3f(a * L.x + w, L.y + w, L.z); }
    let q = boxHit(ro, rd, lo, hi); if (q.x < q.y && q.x > 1e-4 && q.x < h.t) { h = Hit(q.x, boxN(ro + rd * q.x, lo, hi), FRAME); rimA = 0.007 / w; }
  }
  return h;
}
/// Black venue: three tall soft lights beside the tank, as photographers use for wet things on black. Only wet stone and
/// the water running over it mirror them, so nothing of them shows in the glass or on the pool.
fn strips(p: vec3f, d: vec3f) -> vec3f {
  if (!IN_BLACK) { return vec3f(0.0); } let h = normalize(d.xz + vec2f(1e-5)); let c = array<vec3f, 3>(vec3f(0.94, 0.34, 1.0), vec3f(-0.87, 0.50, 0.6), vec3f(-0.09, -1.0, 0.8)); var s = 0.0;
  for (var i = 0; i < 3; i++) { let a = 1.0 - dot(h, c[i].xy); s += c[i].z * exp(-a * 22.0); }
  s *= smoothstep(-0.25, 0.10, d.y) * smoothstep(0.95, 0.60, d.y) * length(d.xz); if (s < 0.01) { return vec3f(0.0); }
  for (var i = 1; i <= 3; i++) { let r = f32(i) * f32(i) * 0.07; s *= smoothstep(-0.02, 0.05 * f32(i), solidAt(clamp(p + d * r, vec3f(0.0), V.L.xyz))); } // other stone in the way
  return vec3f(1.0, 0.985, 0.95) * s * V.strip;
}
