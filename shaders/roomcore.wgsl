// The bedroom: boxes, cylinders, lamp shades and soft furnishings, built by src/room.js and traced exactly.
// rPrim holds six vec4f per piece: centre + type (tens digit: shape of soft pieces), half size + corner radius,
// rotation, colour + material, then where its six faces live in the light map. rGrp holds bounding boxes.
// Group 0 (bare floor and tank stand) is only used for baking; the live view has its own versions of both.
struct RHit { t: f32, n: vec3f, i: i32 };
struct RMat { alb: vec3f, n: vec3f, rough: f32, f0: f32, refl: f32, emit: vec3f };
fn rnz(uv: vec2f, lod: f32) -> vec4f { return textureSampleLevel(noiseTex, smpR, uv, lod); }
fn rh1(x: f32) -> f32 { return f32(hash(u32(i32(floor(x)) + 4096)) >> 8u) / 16777216.0; }

fn softD(p: vec3f, h: vec3f, r: f32, pat: i32) -> f32 {
  if (pat == 1) { // pillow: full in the middle, pinched to a seam at the edges
    let u = abs(p) / h; let w = rnz(p.xz * 0.19 + h.xz, 1.0); let a = pow(u.x, 3.4) + pow(u.z, 3.4); let f = sqrt(a * a * 0.45 + a * 0.55 + u.y * u.y);
    return (f - 1.0) * h.y * 0.85 + (w.r - 0.5) * 0.05 * h.y;
  }
  if (pat == 3) { // curtain: folds that open towards the floor
    let k = 0.55 + 0.45 * (0.5 - 0.5 * p.y / h.y); let x = p.x + 0.05 * sin(p.y * 1.1 + p.x * 3.0); let s = h.z * 0.75 * k * (sin(x * 17.0) + 0.35 * sin(x * 31.0 + 1.0)) * 0.74;
    let q = abs(p) - h; return max(max(q.x, q.y), (abs(p.z - s) - 0.022) * 0.42);
  }
  let q = abs(p) - h + r; var d = length(max(q, vec3f(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0) - r;
  if (pat == 2) { // duvet and cushions: puffy, with long creases
    let a = rnz(p.xz * 0.11 + 0.13 * p.y + h.xz, 1.0); let b = rnz(vec2f(p.x + p.y * 0.8, p.z - p.y * 0.6) * 0.27 + 0.4, 1.0); d -= (a.r - 0.5) * 0.16 * min(h.y * 2.6, 1.0) + abs(b.r - 0.5) * -0.10 * min(h.y * 2.6, 1.0) + 0.012; d *= 0.8;
  } else if (pat == 4) { // knitted throw
    let a = rnz(p.xz * 0.16 + 0.7, 1.0); d -= (a.r - 0.5) * 0.09 + 0.010 * abs(sin(p.x * 21.0)); d *= 0.8;
  }
  return d;
}
/// Ray in the piece's own frame. Returns the normal and distance, t < 0 for a miss.
fn rLocal(k: u32, o: vec3f, d: vec3f, tmax: f32) -> vec4f {
  let ty = i32(rPrim[k].w); let H = rPrim[k + 1u]; let h = H.xyz; let miss = vec4f(0.0, 0.0, 0.0, -1.0);
  switch (ty % 10) {
    case 0: {
      let b = boxHit(o, d, -h, h); if (b.x >= b.y || b.x < 1e-4 || b.x > tmax) { return miss; } let p = o + d * b.x; let n = boxN(p, -h, h); if (H.w <= 0.0) { return vec4f(n, b.x); }
      let e = max(abs(p) - h + H.w, vec3f(0.0)); return vec4f(normalize(e * sign(p) + n * 1e-4), b.x);
    }
    case 1: { // upright cylinder
      let A = dot(d.xz, d.xz); let B = dot(o.xz, d.xz); let D = B * B - A * (dot(o.xz, o.xz) - h.x * h.x); if (D < 0.0) { return miss; }
      let t = (-B - sqrt(D)) / max(A, 1e-9); let y = o.y + d.y * t; if (t > 1e-4 && t < tmax && abs(y) <= h.y) { return vec4f((o.x + d.x * t) / h.x, 0.0, (o.z + d.z * t) / h.x, t); }
      let tc = (-sign(d.y) * h.y - o.y) / d.y; let c = o.xz + d.xz * tc; if (tc > 1e-4 && tc < tmax && dot(c, c) <= h.x * h.x) { return vec4f(0.0, -sign(d.y), 0.0, tc); } return miss;
    }
    case 2: { // lamp shade: thin cone open at both ends, radius h.x below and h.z above
      let k1 = (h.z - h.x) / (2.0 * h.y); let r0 = 0.5 * (h.x + h.z) + k1 * o.y; let dr = k1 * d.y; let A = dot(d.xz, d.xz) - dr * dr; let B = dot(o.xz, d.xz) - r0 * dr; let D = B * B - A * (dot(o.xz, o.xz) - r0 * r0); if (D < 0.0) { return miss; } let q = sqrt(D);
      for (var i = 0; i < 2; i++) { let t = select(-B + q, -B - q, i == 0) / A; if (t > 1e-4 && t < tmax && abs(o.y + d.y * t) <= h.y) { let c = o.xz + d.xz * t; var n = normalize(vec3f(c.x, -k1 * length(c), c.y)); if (dot(n, d) > 0.0) { n = -n; } return vec4f(n, t); } } return miss;
    }
    case 3: { // ellipsoid
      let a = o / h; let e = d / h; let A = dot(e, e); let B = dot(a, e); let D = B * B - A * (dot(a, a) - 1.0); if (D < 0.0) { return miss; } let t = (-B - sqrt(D)) / A; if (t < 1e-4 || t > tmax) { return miss; } return vec4f(normalize((a + e * t) / h), t);
    }
    default: {
      let pat = ty / 10; let g = h + vec3f(select(0.09, 0.02, pat == 3)); let b = boxHit(o, d, -g, g); if (b.x >= b.y || b.y < 0.0 || b.x > tmax) { return miss; } var t = max(b.x, 2e-3); let te = min(b.y, tmax); var hit = false;
      for (var i = 0; i < 48 && t < te; i++) { let s = softD(o + d * t, h, H.w, pat); if (s < 0.0015) { hit = true; break; } t += max(s, 0.004); } if (!hit) { return miss; }
      let p = o + d * t; var n = vec3f(0.0); for (var j = 0; j < 4; j++) { let e = 0.012 * (2.0 * vec3f(f32(((j + 3) >> 1) & 1), f32((j >> 1) & 1), f32(j & 1)) - 1.0); n += e * softD(p + e, h, H.w, pat); } return vec4f(normalize(n + vec3f(0.0, 1e-9, 0.0)), t);
    }
  }
}
fn roomHit(ro: vec3f, rd: vec3f, tmax: f32, g0: i32, any: bool) -> RHit {
  var h = RHit(tmax, vec3f(0.0), -1); let iv = 1.0 / rd;
  for (var g = g0; g < i32(V.room); g++) {
    let A = rGrp[g * 2]; let B = rGrp[g * 2 + 1]; let a = (A.xyz - ro) * iv; let b = (B.xyz - ro) * iv; let mn = min(a, b); let mx = max(a, b); let t0 = max(mn.x, max(mn.y, mn.z)); let t1 = min(mx.x, min(mx.y, mx.z)); if (t0 > t1 || t1 < 0.0 || t0 > h.t) { continue; }
    for (var i = i32(A.w); i < i32(B.w); i++) {
      let k = u32(i) * 6u; if (any && rPrim[k + 3u].w == 6.0) { continue; } let c = rPrim[k]; let H = rPrim[k + 1u].xyz; /* bulbs cast no shadow */ let oc = c.xyz - ro; let tc = dot(oc, rd); let R2 = dot(H, H) * 1.21 + 0.02; if (dot(oc, oc) - tc * tc > R2 || (tc < 0.0 && dot(oc, oc) > R2)) { continue; } // bounding sphere
      let q = qinv(rPrim[k + 2u]); let l = rLocal(k, qrot(q, -oc), qrot(q, rd), h.t); if (l.w > 0.0) { h = RHit(l.w, l.xyz, i); if (any) { return h; } }
    }
  }
  if (h.i >= 0) { h.n = qrot(rPrim[u32(h.i) * 6u + 2u], h.n); } return h;
}

// ---- light map: every piece is unwrapped onto the six faces of its box ------------------------
fn rAxis(n: vec3f) -> i32 { let a = abs(n); return select(select(2, 1, a.y > a.z), 0, a.x > a.y && a.x > a.z); }
fn rDim(h: f32, s: f32) -> f32 { return max(2.0, ceil(2.0 * h / s)); }
/// Light falling on point p (own frame) for the surface normal n, bent towards the detailed normal nd.
/// The fourth number says how much of the lamp over the tank can be seen from there.
fn rLight(i: i32, p: vec3f, n: vec3f, nd: vec3f) -> vec4f {
  let k = u32(i) * 6u; let h = rPrim[k + 1u].xyz; let a = rAxis(n); let f = a * 2 + select(0, 1, n[a] > 0.0); let e = bitcast<u32>(rPrim[k + 4u + u32(f / 4)][f % 4]); if (e == 0xffffffffu) { return vec4f(0.0); }
  let u = (a + 1) % 3; let v = (a + 2) % 3; let s = rPrim[k + 5u].z; let sz = vec2f(rDim(h[u], s), rDim(h[v], s)); let t = clamp(vec2f(p[u], p[v]) / vec2f(h[u], h[v]) * 0.5 + 0.5, vec2f(0.0), vec2f(1.0));
  let uv = (vec2f(f32(e & 0xffffu), f32(e >> 16u)) + 0.5 + t * (sz - 1.0)) / vec2f(textureDimensions(rLM)); let E = textureSampleLevel(rLM, smp, uv, 0.0); let q = rPrim[k + 2u]; let D = textureSampleLevel(rLD, smp, uv, 0.0).xyz;
  return vec4f(E.rgb, E.a) * vec4f(vec3f(clamp((0.35 + 0.65 * dot(qrot(q, nd), D)) / max(0.35 + 0.65 * dot(qrot(q, n), D), 0.2), 0.0, 2.2)), 1.0);
}
/// The lamp over the tank: a soft-edged beam along the light direction.
fn beam(p: vec3f) -> f32 { let l = p - V.L.xyz * 0.5; return smoothstep(5.0, 3.2, length(l - V.sun.xyz * dot(l, V.sun.xyz))); }

// ---- materials ------------------------------------------------------------------------------
fn dusk(d: vec3f) -> vec3f { // what the window looks out on: last light, treetops and a few lit houses
  let az = atan2(d.x, -d.z); let e = d.y / max(length(d.xz), 1e-4); var c = mix(vec3f(0.95, 0.46, 0.20), vec3f(0.30, 0.30, 0.42), smoothstep(-0.06, 0.10, e)); c = mix(c, vec3f(0.050, 0.095, 0.21), smoothstep(0.05, 0.42, e));
  let hill = -0.02 + 0.05 * rnz(vec2f(az * 0.13, 0.31), 2.0).r; c = mix(vec3f(0.055, 0.060, 0.085), c, smoothstep(hill, hill + 0.012, e)); let tree = -0.075 + 0.16 * rnz(vec2f(az * 0.35, 0.77), 1.0).r + 0.06 * (rnz(vec2f(az * 2.1, 0.13), 0.0).g - 0.5); c = mix(vec3f(0.012, 0.016, 0.018), c, smoothstep(tree - 0.004, tree + 0.012, e));
  let g = vec2f(az * 26.0, e * 40.0); let id = floor(g); let w = rh1(id.x * 17.0 + id.y * 131.0); if (e < -0.02 && w > 0.90) { let q = abs(fract(g) - 0.5); c += vec3f(1.8, 0.95, 0.35) * smoothstep(0.30, 0.18, max(q.x * 1.3, q.y)); }
  let sg = vec2f(az, e) * 34.0; let si = floor(sg); let sw = rh1(si.x * 57.0 + si.y * 311.0); if (e > 0.16 && sw > 0.93) { let q = fract(sg) - 0.5; c += vec3f(0.8, 0.85, 1.0) * smoothstep(0.09, 0.0, length(q)); } return c;
}
/// Floorboards along x. The live floor adds water on top of this.
fn planks(p: vec3f, fw: f32) -> RMat {
  let w = 0.36; let row = floor(p.z / w); let L = 4.2; let x = p.x / L + rh1(row * 3.0 + 11.0); let id = row * 7.0 + floor(x) * 131.0; let v = rh1(id); let v2 = rh1(id + 1777.0); let lod = max(log2(fw * 1024.0) - 0.5, 0.0);
  let a = rnz(vec2f(p.x * 0.055 + v * 3.7, p.z * 0.85 + v2 * 5.0), max(lod - 1.0, 0.0)); let b = rnz(vec2f(p.x * 0.30 + v2 * 2.0, p.z * 2.4 + v), lod); let ring = 0.5 + 0.5 * sin((a.r * 3.0 + p.z * 1.3 + v * 9.0) * 13.0);
  var c = mix(vec3f(0.150, 0.072, 0.032), vec3f(0.300, 0.165, 0.080), clamp(0.25 + 0.45 * ring * smoothstep(5.0, 1.0, lod) + 0.5 * (b.g - 0.35), 0.0, 1.0)) * (0.72 + 0.52 * v);
  let ez = (0.5 - abs(fract(p.z / w) - 0.5)) * w; let ex = (0.5 - abs(fract(x) - 0.5)) * L; let gw = 0.006 + fw; let gap = min(smoothstep(0.0, gw, ez), smoothstep(0.0, gw, ex)); let keep = 0.012 / gw; c *= mix(1.0, 0.18 + 0.82 * gap, min(keep, 1.0));
  let tilt = (fract(p.z / w) - 0.5) * 0.030 + (v2 - 0.5) * 0.012; let n = normalize(vec3f((b.r - 0.5) * 0.02 + (v - 0.5) * 0.008, 1.0, -tilt + (b.g - 0.45) * 0.03)); return RMat(c, n, 0.30 + 0.16 * (a.g - 0.3), 0.04, 0.75 * mix(0.4, 1.0, gap), vec3f(0.0));
}
/// p and n in the piece's own frame; the returned normal too. d is the ray direction in the room.
fn roomMat(i: i32, p: vec3f, n: vec3f, wp: vec3f, d: vec3f, fw: f32) -> RMat {
  let k = u32(i) * 6u; let h = rPrim[k + 1u].xyz; let C = rPrim[k + 3u]; let sd = rPrim[k + 5u].w; let a = rAxis(n); let u = (a + 1) % 3; let v = (a + 2) % 3; var uv = vec2f(p[u], p[v]); let lod = max(log2(fw * 1024.0), 0.0);
  var m = RMat(C.rgb, n, 0.7, 0.04, 0.0, vec3f(0.0)); var bu = 0.0; var bv = 0.0;
  switch (i32(C.w)) {
    case 0: { // painted plaster, boarded below the rail
      let b = rnz(uv * 0.35 + sd, max(lod - 1.0, 0.0)); m.alb *= 0.93 + 0.14 * b.r; bu = (b.r - 0.5) * 0.03; bv = (b.g - 0.45) * 0.03;
      if (a != 1 && wp.y < 1.75 && sd > 0.5) { let s = wp[select(0, 2, a == 0)]; let g = abs(fract(s / 0.42) - 0.5) * 0.42; m.alb = vec3f(0.36, 0.33, 0.28) * (0.95 + 0.1 * b.r) * mix(1.0, 0.35 + 0.65 * smoothstep(0.0, 0.012 + fw, 0.21 - g), min(0.03 / (0.012 + fw), 1.0)); m.rough = 0.45; }
    }
    case 1: { // wood, grain along the longest side
      let long_ = select(select(2, 1, h.y > h.z), 0, h.x > h.y && h.x > h.z); var g = uv; if (v == long_) { g = uv.yx; } let e = vec2f(p[u] / h[u], p[v] / h[v]); if (a == long_) { g = uv * 0.6; }
      let x = rnz(vec2f(g.x * 0.09 + sd, g.y * 0.8 + sd * 3.1), max(lod - 1.0, 0.0)); let y = rnz(vec2f(g.x * 0.4, g.y * 3.1 + sd), lod); let ring = 0.5 + 0.5 * sin((x.r * 3.2 + g.y * 1.7 + sd * 5.0) * 12.0); m.alb *= 0.72 + 0.34 * ring * smoothstep(5.0, 1.0, lod) + 0.42 * (y.g - 0.3); m.rough = 0.42; m.refl = 0.45; bu = (y.r - 0.5) * 0.03; bv = (y.g - 0.4) * 0.05;
    }
    case 2: { let q = planks(wp, fw); return q; }
    case 3: { // woven cloth
      let s = 95.0; let fade = clamp(1.0 - fw * 45.0, 0.0, 1.0); let w = sin(uv.x * s) * sin(uv.y * s); let b = rnz(uv * 0.5 + sd, lod); m.alb *= (0.88 + 0.24 * b.r) * (1.0 + 0.16 * w * fade); m.rough = 0.95; bu = cos(uv.x * s) * 0.10 * fade + (b.r - 0.5) * 0.10; bv = cos(uv.y * s) * 0.10 * fade + (b.g - 0.45) * 0.10;
      if (sd > 0.5) { let t = abs(fract(uv.x / 0.36) - 0.5) * 0.36; let t2 = abs(fract(uv.y / 0.36) - 0.5) * 0.36; if (sd > 1.5) { m.alb *= 1.0 - 0.35 * smoothstep(0.05 + fw, 0.05 - fw, t) - 0.35 * smoothstep(0.05 + fw, 0.05 - fw, t2); } else { m.alb = mix(m.alb, vec3f(0.55, 0.47, 0.36), smoothstep(0.045 + fw, 0.045 - fw, t)); } }
      m.alb += m.alb * 0.35 * pow(1.0 - abs(dot(d, n)), 3.0);
    }
    case 4: { // chunky knit
      let s = vec2f(uv.x / 0.085, uv.y / 0.075); let fade = clamp(1.2 - fw * 22.0, 0.0, 1.0); let q = fract(s) - 0.5; let sl = q.y - abs(q.x) * 0.9 + 0.2; let r = 1.0 - smoothstep(0.1, 0.5, abs(fract(sl) - 0.5)); m.alb *= 0.72 + 0.4 * mix(0.6, r, fade); m.rough = 1.0; bu = q.x * 0.9 * fade; bv = (r - 0.5) * 0.35 * fade;
    }
    case 5: { // lamp shade, lit from inside
      let y = p.y / h.y; let w = sin(uv.x * 80.0) * clamp(1.0 - fw * 40.0, 0.0, 1.0); m.emit = C.rgb * sd * (1.15 - 0.50 * y * y + 0.03 * w) * mix(1.0, 0.6, smoothstep(0.9, 0.97, abs(y))); m.alb = vec3f(0.4);
    }
    case 6: { m.emit = C.rgb * sd * select(1.0, 0.15 + 2.6 * exp(-3.0 * dot(p.xz, p.xz) / (0.29 * 0.29)), sd > 50.0); /* the tank lamp is brightest in the middle */ m.alb = vec3f(0.0); }
    case 7: { m.emit = dusk(d) * sd; m.alb = vec3f(0.0); m.refl = 1.0; m.rough = 0.02; }
    case 8: { // rug: bordered, with small diamonds
      let e = h.xz - abs(p.xz); let b = min(e.x, e.y); let q = p.xz / 0.52; let di = abs(fract(q.x) - 0.5) + abs(fract(q.y) - 0.5); let z = rnz(p.xz * 0.9, lod); let f = 6.0 * fw; var c = C.rgb; c = mix(c, vec3f(0.42, 0.34, 0.24), smoothstep(0.17 + f, 0.17 - f, abs(di - 0.38) + 0.06)); c = mix(c, vec3f(0.10, 0.045, 0.030), smoothstep(0.10 + f, 0.10 - f, di)); c = mix(c, vec3f(0.40, 0.33, 0.24), smoothstep(0.46 + fw, 0.46 - fw, b)); c = mix(c, C.rgb * 0.7, smoothstep(0.36 + fw, 0.36 - fw, b)); c = mix(c, vec3f(0.40, 0.33, 0.24), smoothstep(0.08 + fw, 0.08 - fw, b));
      m.alb = c * (0.7 + 0.6 * z.r); m.rough = 1.0; bu = (z.r - 0.5) * 0.35; bv = (z.g - 0.45) * 0.35;
    }
    case 9: { // book: cover, bands on the spine, paper at the top
      let y = p.y / h.y; if (a == 1) { m.alb = vec3f(0.52, 0.46, 0.35) * (0.8 + 0.2 * sin(p.z * 160.0) * clamp(1.0 - fw * 80.0, 0.0, 1.0)); } else { let b = smoothstep(0.05, 0.03, abs(abs(y) - 0.68)) + 0.7 * smoothstep(0.20, 0.18, abs(y - 0.15)) * step(0.5, fract(sd * 7.3)); m.alb = mix(m.alb, vec3f(0.50, 0.38, 0.17), 0.55 * min(b, 1.0) * step(0.35, fract(sd * 3.7))); } m.rough = 0.55; m.refl = 0.3;
    }
    case 10: { // framed print: layered hills under a low sun
      let q = vec2f(p.x / h.x, p.y / h.y); let e = max(abs(q.x) * h.x - h.x, abs(q.y) * h.y - h.y) + 0.09; if (a != 2) { return m; } if (e > 0.0) { m.alb = vec3f(0.62, 0.58, 0.50); } else { let t = fract(sd * 5.1); var c = mix(vec3f(0.62, 0.40, 0.24), vec3f(0.36, 0.42, 0.42), smoothstep(-0.2, 0.9, q.y)); c = mix(vec3f(0.80, 0.52, 0.22), c, smoothstep(0.15, 0.17, length((q - vec2f(t - 0.5, 0.25)) * vec2f(h.x, h.y))));
        for (var j = 0; j < 4; j++) { let f = f32(j); let y = 0.15 - 0.27 * f + 0.35 * (rnz(vec2f(q.x * 0.10 + sd + f * 0.37, 0.2 + f * 0.21), 2.0).r - 0.5); c = mix(c, mix(vec3f(0.36, 0.33, 0.28), vec3f(0.050, 0.085, 0.075), f / 3.0), smoothstep(y + 0.01, y - 0.01, q.y)); } m.alb = c; } m.rough = 0.3; m.refl = 0.5;
    }
    case 11: { m.rough = 0.12; m.refl = 1.0; m.f0 = 0.045; let b = rnz(uv * 0.8 + sd, lod); m.alb *= 0.9 + 0.2 * b.r; } // glazed ceramic
    case 12: { let e = abs(p.x) / h.x; m.alb *= 0.75 + 0.5 * smoothstep(0.0, 0.10, e); bu = sin(p.z * 22.0 + abs(p.x) * 30.0) * 0.10; m.rough = 0.4; m.refl = 0.5; } // leaf
    case 13: { m.f0 = 0.65; m.refl = 1.0; m.rough = 0.28; m.alb *= 0.25; } // brass
    default: { m.alb = vec3f(0.42, 0.60, 0.62); } // stands in for the lit tank while baking
  }
  if (bu != 0.0 || bv != 0.0) { var g = vec3f(0.0); g[u] = bu; g[v] = bv; m.n = normalize(n - g + n * dot(n, g)); } return m;
}
