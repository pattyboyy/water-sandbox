//#include scene.wgsl
//#include sea.wgsl
//#include wood.wgsl
//#include roomcore.wgsl
// Compiled once per venue, so that each only carries its own surroundings.
//#if FOREST
const IN_WOOD = true;
//#else
const IN_WOOD = false;
//#endif
//#if ROOM
const IN_ROOM = true;
//#else
const IN_ROOM = false;
//#endif
//#if BLACK
const IN_BLACK = true;
//#else
const IN_BLACK = false;
//#endif
//#if SEA
const AT_SEA = true;
//#else
const AT_SEA = false;
//#endif

fn dirUV(d: vec3f) -> vec2f { return vec2f(atan2(d.z, d.x) / (2.0 * PI) + 0.5, acos(clamp(d.y, -1.0, 1.0)) / PI); }
fn sky(d: vec3f, lod: f32) -> vec3f { return textureSampleLevel(skyTex, smpR, dirUV(d), lod).rgb; }
fn sunLobe(d: vec3f, k: f32) -> vec3f { return light[0].rgb * exp((dot(d, V.sun.xyz) - 1.0) * k) * k / (2.0 * PI); }
fn shIrr(n: vec3f) -> vec3f {
  return max(vec3f(0.0), light[1].rgb * 0.282095 + 0.488603 * (light[2].rgb * n.y + light[3].rgb * n.z + light[4].rgb * n.x)
    + 1.092548 * (light[5].rgb * n.x * n.y + light[6].rgb * n.y * n.z + light[8].rgb * n.x * n.z) + 0.315392 * light[7].rgb * (3.0 * n.z * n.z - 1.0) + 0.546274 * light[9].rgb * (n.x * n.x - n.y * n.y));
}
fn nz(uv: vec2f, lod: f32) -> vec4f { return textureSampleLevel(noiseTex, smpR, uv, lod); }

// ---- bedroom --------------------------------------------------------------------------------
const ROOM = 7; const RLO = vec3f(-5.6, -0.32, -6.6); const RHI = vec3f(10.7, 5.3, 9.1); // as in src/room.js
var<private> rPiece: i32;
fn hitAll(ro: vec3f, rd: vec3f, tmax: f32, inside: bool) -> Hit {
  var h = hitOpaque(ro, rd, tmax); if (IN_ROOM && !inside) { let r = roomHit(ro, rd, h.t, 1, false); if (r.i >= 0) { h = Hit(r.t, r.n, ROOM); rPiece = r.i; } } return h;
}
/// Surroundings seen from p. The map was made from the tank's centre, so in the room aim at the point on the wall.
fn skyP(p: vec3f, d: vec3f, lod: f32) -> vec3f {
  if (!IN_ROOM) { return sky(d, lod); } let m = max((RLO - p) / d, (RHI - p) / d); let t = max(min(m.x, min(m.y, m.z)), 0.1); return sky(normalize(p + d * t - vec3f(V.L.x * 0.5, 1.35, V.L.z * 0.5)), lod);
}
fn roomLit(p: vec3f, rd: vec3f, n: vec3f, fw: f32, spec: bool) -> vec3f {
  let k = u32(rPiece) * 6u; let q = rPrim[k + 2u]; let qi = qinv(q); let lp = qrot(qi, p - rPrim[k].xyz); let ln = qrot(qi, n); let m = roomMat(rPiece, lp, ln, p, rd, fw); let nw = qrot(q, m.n); let R = rLight(rPiece, lp, ln, m.n); let E = R.rgb + light[0].rgb * beam(p) * max(dot(nw, V.sun.xyz), 0.0) * R.a;
  var c = m.emit + m.alb / PI * E; if (spec && m.refl > 0.0) { let F = (m.f0 + (1.0 - m.f0) * pow(1.0 - clamp(-dot(rd, nw), 0.0, 1.0), 5.0) * (1.0 - m.rough * 0.8)) * m.refl; c = c * (1.0 - F) + F * skyP(p, reflect(rd, nw), 1.0 + m.rough * 6.0); } return c;
}

// ---- sunlight: photon maps inside and around the tank, plain visibility elsewhere ------------
/// Sunlight inside the water at x: what the floor below the ray gets, plus what the water between here and the floor takes away.
fn sunIn(x: vec3f) -> vec3f { let m = V.margin; let c = textureSampleLevel(cauFloor, smp, (clamp(x.xz - V.sunW.xz * (x.y / V.sunW.y), vec2f(0.0), V.L.xz) + m) / (V.L.xz + 2.0 * m), 0.0);
  return min(c.rgb * exp((V.absorb.rgb + V.scat.rgb * 0.5) * min(max(x.y, 0.0) / V.sunW.y, c.a / max(c.r + c.g + c.b, 1e-7))), vec3f(12.0)); }
/// Light from all around that is left at x: it comes in from above and, weaker, through the nearest pane.
fn skyIn(x: vec3f) -> vec3f { let k = V.absorb.rgb + V.scat.rgb * 0.5; let a = exp(-k * 1.2 * max(V.waterY - x.y, 0.0)); let w = min(min(x.x, V.L.x - x.x), min(x.z, V.L.z - x.z)); return a + (1.0 - a) * 0.55 * exp(-k * 1.2 * max(w, 0.0)); }
/// Sky light that gets past the foam floating above x. Foam sends most light back up, so the water and the floor below it are dim, and so are the gaps in it.
fn underFoam(x: vec3f) -> f32 {
  if (V.foamK <= 0.0) { return 1.0; } let r = clamp(0.6 * (V.waterY - x.y), 0.03, 0.22); let j = rnd() * 6.283; var c = 0.0;
  for (var i = 0; i < 4; i++) { let a = j + f32(i) * 2.39996; c += textureSampleLevel(foamMap, smp, (x.xz + vec2f(cos(a), sin(a)) * r * sqrt((f32(i) + 0.5) * 0.25)) / V.L.xz, 4.0).r; }
  return 1.0 - 0.85 * min(c * 0.25, 1.0);
}
/// Colour of foam on this water: muddy water leaves it tan.
fn foamTint() -> vec3f { return mix(vec3f(1.0), vec3f(0.93, 0.80, 0.60), V.scat.w); }
fn floorMap(xz: vec2f) -> vec3f { let m = V.margin; return textureSampleLevel(cauFloor, smp, (xz + m) / (V.L.xz + 2.0 * m), 0.0).rgb; }
/// Light map lookup for places that only few photons reach: spreads single photons out instead of showing them as specks.
fn calm(tex: texture_2d<f32>, uv: vec2f, e: vec3f) -> vec3f {
  let r = 10.0 / vec2f(textureDimensions(tex)); let j = rnd() * 6.283; var s = e; for (var i = 0; i < 16; i++) { let a = f32(i) * 2.39996 + j; s += textureSampleLevel(tex, smp, uv + vec2f(cos(a), sin(a)) * r * sqrt((f32(i) + 0.8) / 16.0), 0.0).rgb; } s /= 17.0; return mix(s, e, smoothstep(0.30, 0.90, max(s.r, max(s.g, s.b))));
}
/// Whether an object in the air sees the sun: 1 or 0, -1 where water is in the way and the light map has to answer. The map has cells of
/// 7 mm, too coarse for the rim of an object, where light only grazes it. Called in one place only, radiance(): compilers copy it to every
/// place that calls it, and the first start would take a third longer. sunIrr() reads the answer for that point.
var<private> seenP: vec3f; var<private> seenS: f32;
fn seesSun(p: vec3f, n: vec3f) {
  seenP = p; seenS = -1.0; let c = 2.0 / V.h; var up = 0.002; if (all(p > vec3f(0.0)) && all(p < V.L.xyz) && phiAt((p + n * 0.3 * V.h) * c) < 0.3) { up = 1.1 * V.h; if (phiAt((p + n * up) * c) < 0.3) { return; } } // a mere film does not count
  let d = normalize(V.sun.xyz + (vec3f(rnd(), rnd(), rnd()) - 0.5) * 0.012); let q = p + n * up; let o = hitOpaque(q, d, 8.0); if (o.id != NONE) { seenS = 0.0; } else if (hitWater(q, d, 8.0, false, 60).kind == 0) { seenS = 1.0; }
}
var<private> spread: f32 = 0.0; // how far apart neighbouring pixels land on the floor, seen through the edge of the pool on the glass (m)
fn sunIrr(p: vec3f, n: vec3f, id: i32) -> vec3f {
  let ndl = dot(n, V.sun.xyz); let L = V.L.xyz; let m = V.margin;
  if (id == FLOOR || (id == PLINTH && n.y > 0.5)) { var f = floorMap(p.xz); if (spread > 0.01) { for (var i = 1; i < 12; i++) { let a = f32(i) * 2.4; f += floorMap(p.xz + vec2f(cos(a), sin(a)) * sqrt(f32(i) / 12.0) * spread); } f /= 12.0; } if (IN_ROOM && id == PLINTH) { return min(f, vec3f(1.2)); } return f; }
  let q = p + n * 0.004;
  if (id == GROUND) {
    let c = L.xz * 0.5; let guv = (p.xz - c) / V.gext * 0.5 + 0.5; var e = vec3f(0.0);
    if (all(guv > vec2f(0.0)) && all(guv < vec2f(1.0))) { e = textureSampleLevel(cauGround, smp, guv, 0.0).rgb * smoothstep(0.5, 0.44, max(abs(guv.x - 0.5), abs(guv.y - 0.5))); }
    let b = boxHit(q, V.sun.xyz, vec3f(-m, V.gy, -m), vec3f(L.x + m, 0.0, L.z + m)); let t = boxHit(q, V.sun.xyz, vec3f(0.0), L);
    if (IN_ROOM) {
      let l = beam(q) * rLight(0, q - rPrim[0].xyz, vec3f(0.0, 1.0, 0.0), vec3f(0.0, 1.0, 0.0)).a; let lit = (b.x >= b.y || b.y <= 0.0) && (t.x >= t.y || t.y <= 0.0); e = calm(cauGround, guv, e); if (lit) { let w = boxHit(q, V.sun.xyz, vec3f(-0.05, V.gy, -0.05), L + 0.05); if (w.x < w.y && w.y > 0.0) { e = vec3f(0.0); } } // photon discs reach a little past the outline of the glass
      return l * (e + select(vec3f(0.0), vec3f(max(ndl, 0.0)), lit));
    }
    if (IN_WOOD) { e *= woodSun(q, 5.0); } if (b.x < b.y && b.y > 0.0) { return e; } if (t.x < t.y && t.y > 0.0) { return e; }
    return e + vec3f(max(ndl, 0.0) * select(1.0, woodSun(q, 2.5), IN_WOOD));
  }
  if (ndl <= 0.0) { return vec3f(0.0); }
  if (id == PLINTH || id == FRAME) { return vec3f(ndl); }
  if (id >= BODY && all(p == seenP)) { let s = seenS; if (s == 0.0) { return vec3f(0.0); } if (s > 0.0) { var l = 1.0; if (IN_ROOM) { l = beam(q) * rLight(0, q - rPrim[0].xyz, vec3f(0.0, 1.0, 0.0), vec3f(0.0, 1.0, 0.0)).a; } else if (IN_WOOD) { l = woodSun(q, 2.5); } return vec3f(ndl * l); } }
  let d = p - L * 0.5; let e = textureSampleLevel(cauLight, smp, vec2f(dot(d, V.su.xyz), dot(d, V.sv.xyz)) / V.lext * 0.5 + 0.5, 0.0);
  let depth = e.a / max(e.g, 1e-4); return e.rgb * ndl * smoothstep(0.22, 0.08, abs(depth - dot(d, V.sun.xyz)));
}

/// Spilled water on the ground: x film depth in mm, y dampness.
fn spilled(xz: vec2f) -> vec2f { let uv = (xz + 2.6) / (V.L.xz + 5.2); if (any(uv < vec2f(0.0)) || any(uv > vec2f(1.0))) { return vec2f(0.0); } return textureSampleLevel(wetTex, smp, uv, 0.0).rg; }
// ---- materials ------------------------------------------------------------------------------
/// nr: the surface that mirrors, where a film of water lies over a rough one. Length 0 stands for n.
struct Mat { alb: vec3f, n: vec3f, rough: f32, f0: f32, refl: f32, nr: vec3f };
fn grid(p: vec2f, s: f32, w: f32, fw: f32) -> f32 { // antialiased grout lines
  let q = abs(fract(p / s) - 0.5) * s; let d = 0.5 * s - max(q.x, q.y); return smoothstep(w - fw, w + fw, d) ;
}
fn bump(n: vec3f, uv: vec2f, s: f32, amp: f32, lod: f32, ax: vec3f, ay: vec3f) -> vec3f {
  let e = 1.0 / 1024.0; let c = nz(uv * s, lod); let dx = nz(uv * s + vec2f(e, 0.0), lod) - c; let dy = nz(uv * s + vec2f(0.0, e), lod) - c;
  return normalize(n - (ax * (dx.r + dx.g * 0.4) + ay * (dy.r + dy.g * 0.4)) * amp);
}
fn floorRoom(p: vec3f, n0: vec3f, fw: f32) -> Mat { // floorboards, darker and glossier where water from the tank has run
  let r = planks(p, fw); let a = nz(p.xz * 0.33, max(log2(fw * 1024.0) - 1.0, 0.0)); let sp = spilled(p.xz); let wet = smoothstep(0.1, 0.5, sp.x + 0.25 * (a.g - 0.45) * smoothstep(0.0, 0.1, sp.x)); let damp = smoothstep(0.1, 0.7, sp.y + 0.35 * (a.g - 0.5) * smoothstep(0.0, 0.3, sp.y));
  return Mat(r.alb * mix(1.0, 0.55, max(damp, wet)), normalize(mix(r.n, n0, 0.95 * wet)), mix(mix(r.rough, 0.24, damp), 0.02, wet), mix(0.04, 0.022, wet), mix(r.refl, 1.0, wet), vec3f(0.0));
}
fn stand(p: vec3f, n: vec3f, fw: f32) -> Mat {
  var g = p.xz; if (abs(n.x) > 0.5) { g = p.zy; } else if (abs(n.z) > 0.5) { g = p.xy; } let l = max(log2(fw * 1024.0), 0.0); let x = nz(vec2f(g.x * 0.05, g.y * 0.8 + 0.3), max(l - 1.0, 0.0)); let y = nz(vec2f(g.x * 0.3, g.y * 3.0), l);
  let ring = 0.5 + 0.5 * sin((x.r * 3.0 + g.y * 1.6) * 12.0); var m = Mat(vec3f(0.125, 0.062, 0.030) * (0.65 + 0.4 * ring * smoothstep(5.0, 1.0, l) + 0.5 * (y.g - 0.3)), n, 0.35, 0.04, 0.6, vec3f(0.0)); if (n.y > 0.5) { let f = smoothstep(0.02, 0.25, spilled(p.xz).x); m.alb *= 1.0 - 0.4 * f; m.rough = mix(m.rough, 0.02, f); m.refl = mix(m.refl, 1.0, f); } return m;
}
//#include rock.wgsl
fn material(h: Hit, p: vec3f, rd: vec3f, fw: f32, lite: i32) -> Mat {
  var m = Mat(vec3f(0.5), h.n, 0.6, 0.04, 0.0, vec3f(0.0)); let lod = max(log2(fw * 1024.0) , 0.0);
  // Streams, on stone or on an object: looked up in one place, as the compiler would copy it for every call.
  soaked = 0.0; var tr = vec4f(0.0); var lp = p; var bd = vec2f(0.0);
  if (h.id >= BODY) { let b = bodies[h.id - BODY]; lp = qrot(qinv(b.q), p - b.pos.xyz); let uv = clamp(bodyUV(b, lp), vec2f(0.5 / f32(BM)), vec2f(1.0 - 0.5 / f32(BM))); bd = textureSampleLevel(bodyDamp, smp, vec2f((uv.x + f32(h.id - BODY)) / 24.0, uv.y), 0.0).xy; }
  if (lite == 0 && V.glass > 0.0 && fw < 0.012) { var on = -1; if (h.id >= BODY) { let k = bodies[h.id - BODY].w.w; if (bd.y > 0.02) { on = i32(h.id - BODY) + 1; } } else if (h.id == SOLID && V.metal < 0.5 && textureSampleLevel(dampTex, smp, (p + h.n * V.h * 0.4) / V.L.xyz, 0.0).y > 0.004) { on = 0; }
    if (on >= 0) { tr = tracks(lp, u32(on)); } }
  switch (h.id) {
    case 1: { if (IN_BLACK) { return Mat(vec3f(0.0), h.n, 1.0, 0.0, 0.0, vec3f(0.0)); } if (IN_WOOD) { return floorWood(p, h.n, fw); } if (IN_ROOM) { return floorRoom(p, h.n, fw); } // terrace: large concrete slabs with thin puddles
      let l = max(lod - 2.0, 0.0); let a = nz(p.xz * 0.23, l); let b = nz(p.xz * 0.061 + 0.37, max(l - 2.0, 0.0)); let slab = 1.8; let id = floor(p.xz / slab);
      let v = f32(hash(u32(i32(id.x) + 512) + hash(u32(i32(id.y) + 512))) >> 8u) / 16777216.0;
      let g = grid(p.xz, slab, 0.008, clamp(fw, 0.002, 0.2)); var c = vec3f(0.47, 0.455, 0.43) * (0.72 + 0.42 * a.r + 0.22 * (a.g - 0.45) + 0.16 * (v - 0.5));
      c *= 1.0 - 0.25 * smoothstep(0.5, 0.75, b.a); c *= mix(0.35, 1.0, g);
      let sp = spilled(p.xz); let damp = smoothstep(0.1, 0.7, sp.y + 0.35 * (a.g - 0.5) * smoothstep(0.0, 0.3, sp.y));
      let wet = max(smoothstep(0.44, 0.58, b.r * 0.62 + b.a * 0.45 + 0.05 * (a.r - 0.5)) * g, smoothstep(0.1, 0.5, sp.x + 0.25 * (a.g - 0.45) * smoothstep(0.0, 0.1, sp.x)));
      m.alb = mix(c * mix(1.0, 0.55, damp), c * 0.46, wet); m.rough = mix(mix(0.42, 0.24, damp), 0.015, wet); m.f0 = mix(0.03, 0.02, wet); m.refl = mix(mix(0.32, 0.6, damp), 1.0, wet);
      m.n = bump(h.n, p.xz, 0.23, mix(3.0, 0.0, wet) / (1.0 + fw * 60.0), l, vec3f(1, 0, 0), vec3f(0, 0, 1));
    }
    case 2: { // tank floor: glazed ceramic tiles
      let s = V.tile; let id = floor(p.xz / s); let v = f32(hash(u32(i32(id.x) + 512) + hash(u32(i32(id.y) + 512))) >> 8u) / 16777216.0;
      let g = grid(p.xz, s, s * 0.022, max(fw, 0.0008)); let a = nz(p.xz * 0.6, max(lod - 1.0, 0.0));
      let base = mix(V.floorA.rgb, V.floorB.rgb, smoothstep(0.25, 0.75, v)) * (0.93 + 0.14 * a.r); m.alb = mix(V.floorB.rgb * 0.42, base, g); m.rough = 0.12; m.refl = 0.0;
      let fl = (fract(p.xz / s) - 0.5) * (vec2f(v, fract(v * 7.3)) - 0.5) * 0.02; m.n = normalize(h.n + vec3f(fl.x, 0.0, fl.y));
    }
    case 3: { // plinth: honed dark stone, or a wooden stand in the bedroom
      if (IN_ROOM) { return stand(p, h.n, fw); }
      var uv = p.xz; var ax = vec3f(1, 0, 0); var ay = vec3f(0, 0, 1);
      if (abs(h.n.x) > 0.5) { uv = p.zy; ax = vec3f(0, 0, 1); ay = vec3f(0, 1, 0); } else if (abs(h.n.z) > 0.5) { uv = p.xy; ay = vec3f(0, 1, 0); }
      let a = nz(uv * 0.5, max(lod - 1.0, 0.0)); let vein = smoothstep(0.03, 0.0, abs(nz(uv * 0.31 + 0.2, max(lod - 1.0, 0.0)).r - 0.5)) * 0.5;
      m.alb = vec3f(0.060, 0.062, 0.068) * (0.5 + a.r + 0.4 * a.g) + vein * vec3f(0.10, 0.095, 0.085) * a.a; m.rough = 0.16; m.refl = 0.85; m.f0 = 0.045;
      m.n = bump(h.n, uv, 0.5, 0.25, lod, ax, ay);
      if (h.n.y > 0.5) { let f = smoothstep(0.02, 0.25, spilled(p.xz).x); m.alb *= 1.0 - 0.35 * f; m.rough = mix(m.rough, 0.02, f); m.refl = mix(m.refl, 1.0, f); }
    }
    case 4: {
      if (V.metal < 0.5) { return stone(p, h.n, fw, lite, tr); }
      let a = nz(p.zy * 0.8 + p.xx * 0.5, lod); let d = textureSampleLevel(dampTex, smp, (p + h.n * V.h * 0.4) / V.L.xyz, 0.0).x; let film = smoothstep(0.15, 0.8, d + 0.5 * (a.r - 0.5) * smoothstep(0.0, 0.2, d)); // pipes and nozzles: satin steel
      m.alb = vec3f(0.24, 0.243, 0.25) * (0.9 + 0.2 * a.r); m.f0 = 0.45; m.refl = 1.0; m.rough = mix(0.3 + 0.1 * (a.r - 0.5), 0.08, film);
    }
    case 5: { m.alb = vec3f(0.10, 0.26, 0.21); m.rough = 0.05; m.refl = 1.0; m.f0 = 0.05; }
    default: {
      let b = bodies[h.id - BODY]; m.alb = b.col.rgb; m.rough = b.col.a; m.refl = 0.7; let k = i32(b.w.w + 0.5); let d = bd;
      // The water comes first: seen through it the pattern of the object is displaced. g = slope of its surface, deep = its depth (m), on = how much of this spot it covers.
      let qi = qinv(b.q); let nl = qrot(qi, h.n); var g = vec3f(0.0); var on = 0.0; var rim = 0.0; deep = 0.0;
      if (lite == 0 && V.glass > 0.0) { let up = qrot(qi, vec3f(0.0, 1.0, 0.0)); let c = coat(lp, nl, up, d.x, k == 1); g = c.xyz; on = c.w; deep = 3e-4 * c.w; slick = 0.35 * c.w;
        if (tr.w > 0.0) { let s = trickle(lp, nl, tr); if (s.w > 0.0) { g = mix(g, s.xyz * select(1.0, 0.6, k == 1), s.w); on = max(on, s.w); slick = max(slick, s.w); rim = s.w * smoothstep(0.35, 0.9, length(s.xyz)); } }
        if (fw < 0.012) { let o = dewAt(u32(h.id - BODY), lp, nl, up); if (o.w > 0.0) { let j = smoothstep(-3e-4, 3e-4, tallD - select(0.0, deep, tr.w > 0.0)); /* it grows out of its stream without a crease */ g = mix(g, o.xyz * select(1.0, 0.5, k == 1), j); on = max(on, j); deep = max(deep, tallD); slick = max(slick, j); rim = mix(rim, smoothstep(0.7, 1.0, o.w), j); } }
        if (deep > 4e-4) { let v = qrot(qi, rd); let r = refract(v, normalize(nl - g), 1.0 / IOR); lp += (r / max(-dot(r, nl), 0.3) - v / max(-dot(v, nl), 0.3)) * deep; } }
      if (i32(b.v.w) == 4) { let d = sdDuck(lp / b.he.x).y; if (d > 1.5) { m.alb = vec3f(0.012); m.rough = 0.05; } else if (d > 0.5) { m.alb = vec3f(0.85, 0.21, 0.02); } }
      if (k == 1) { // timber
        // Growth rings around a pith beside the board: pale early wood that darkens into a thin, sharp band of late wood. Fibres and pores run along x.
        let u = lp / 0.5; let wv = nz(vec2f(u.x * 0.12, u.y * 0.35 + u.z * 0.21), lod); let r = length(u.yz * vec2f(1.0, 0.55) + 0.35 + 0.05 * (wv.r - 0.5)) + 0.012 * nz(vec2f(u.x * 0.2, u.z * 0.3), lod).r; let ring = r * 88.0 + 5.0 * nz(vec2f(r * 1.3, 0.37), 2.0).g; let y = fract(ring); let aa = clamp(fw * 260.0, 0.08, 0.5); // 4 to 8 mm a year, good and bad years
        let late = mix(smoothstep(0.45, 0.90, y) * smoothstep(1.0, 1.0 - aa, y), 0.30, smoothstep(0.25, 0.7, fw * 176.0)) * mix(0.65, 1.15, nz(vec2f(floor(ring) * 0.137, 0.71), 0.0).r); let across = u.y * 2.3 + u.z * 2.9; let f1 = nz(vec2f(u.x * 0.16, across), lod); let f2 = nz(vec2f(u.x * 0.55, across * 2.7), lod + 1.5);
        let pore = smoothstep(0.62, 0.74, f2.g) * smoothstep(3.0, 1.0, lod); m.alb = mix(vec3f(0.60, 0.385, 0.20), vec3f(0.33, 0.165, 0.07), 0.75 * late) * (0.72 + 0.34 * f1.g + 0.22 * f2.r) * mix(0.88, 1.08, wv.g) * (1.0 - 0.45 * pore); m.rough = 0.5; m.refl = 0.25;
        if (abs(nl.x) < 0.7 && fw < 0.006) { let v = across * 3.1 + 0.30 * (nz(vec2f(u.x * 0.23, across * 0.05), lod).r - 0.5); let id = floor(v); let z = nz(vec2f(id * 0.1731 + 0.13, id * 0.0917), 0.0); // drying cracks: thin splits along the fibres, pointed at both ends
          let along = abs(u.x - 1.3 * (z.r - 0.5)) / (0.05 + 0.32 * z.g); let wide = 0.0011 * z.b * (1.0 - along * along) * step(0.42, z.a) * 3.1 * 5.0; let off = abs(v - id - 0.5); let soft = fw * 3.1 * 5.0 * 0.6; m.alb *= 1.0 - 0.85 * select(0.0, clamp((wide - off) / soft + 0.5, 0.0, 1.0) * min(wide / soft, 1.0), wide > 0.0); }
        let wet = smoothstep(0.2, 0.6, d.y + 0.8 * (nz(lp.xz * 1.7 + lp.y, lod).g - 0.45) * d.y * (1.0 - d.y)); let film = smoothstep(0.15, 0.6, d.x); // timber soaks and darkens, also under a stream that runs by
        let soak1 = max(wet, smoothstep(0.1, 0.7, soaked)); let deepA = 1.1 * pow(m.alb, vec3f(1.35)); m.alb = mix(m.alb, 0.42 * deepA / (1.0 - 0.5 * deepA), soak1); m.rough = mix(mix(0.45, 0.24, soak1), 0.07, film); m.refl = max(m.refl, max(0.7 * soak1, film)); m.f0 = mix(0.04, 0.025, film); slick = max(slick, 0.25 * soak1 + 0.45 * film);
        if (on < 1.0) { let e = 0.0011; let fib = vec3f(0.0, 2.3, 2.9) - nl * dot(vec3f(0.0, 2.3, 2.9), nl); let t = nz(vec2f(u.x * 0.55, (across + e * 6.0) * 2.7), lod + 1.0).g - f2.g; g = mix(g + fib * t * 0.10 * soak1 * smoothstep(4.0, 1.0, lod), g, on); }
      } else if (k == 2) { m.f0 = 0.72; m.alb *= 0.12; m.refl = 1.0; } // metal
      else if (k == 3) { let a = atan2(lp.z, lp.x) / (2.0 * PI) * 6.0; let s = i32(floor(a + 6.0)) % 6; // beach ball
        let cols = array<vec3f, 6>(vec3f(0.80, 0.05, 0.04), vec3f(0.85), vec3f(0.02, 0.18, 0.62), vec3f(0.85), vec3f(0.9, 0.55, 0.02), vec3f(0.85)); m.alb = cols[s]; if (abs(lp.y) > 0.955 * b.he.x) { m.alb = vec3f(0.85); } }
      if (lite == 0) { m.nr = select(h.n, qrot(b.q, normalize(nl - g)), k == 1); // water on top: a second, smooth surface. It is a lens, too: it gathers the light on its far side and leaves the near edge dark
        if (on > 0.0) { m.nr = qrot(b.q, normalize(nl - g)); m.n = qrot(b.q, normalize(nl + g * select(0.8, 0.4, k == 1))); m.alb *= 1.0 + smoothstep(4e-4, 1.6e-3, deep) * (0.45 - 1.0 * smoothstep(0.15, 0.8, length(g))); m.rough = mix(m.rough, 0.03, on); m.refl = mix(m.refl, 1.0, on); if (k != 2) { m.f0 = mix(m.f0, 0.022, on); } m.alb *= mix(1.0, 0.5, rim); } }
    }
  }
  return m;
}
fn ao(p: vec3f, n: vec3f) -> f32 {
  var a = 1.0;
  for (var k = 0u; k < V.nBodies; k++) { let d = bodies[k].pos.xyz - p; let l2 = dot(d, d); let r = bodies[k].he.w * 0.85; if (l2 > r * r * 16.0) { continue; }
    let l = sqrt(l2); a *= 1.0 - 0.9 * max(dot(n, d / l), 0.0) * min(r * r / l2, 1.0); }
  let cut = any(p.xz < vec2f(0.002)) || any(p.xz > V.L.xz - 0.002); // sectioned rock against the pane
  if (!cut && V.hasSolid > 0u && all(p > vec3f(-0.05)) && all(p < V.L.xyz + 0.05)) { for (var i = 1; i <= 4; i++) { let d = f32(i) * 0.05; a *= clamp(0.45 + 0.55 * solidAt(clamp(p + n * d, vec3f(0.0), V.L.xyz)) / d, 0.3, 1.0); } }
  return a;
}
/// How much water lies above p (m): up to 18 cm are measured, more counts as the depth of the pool.
var<private> over: f32; // the same for the point shaded last
fn waterOver(p: vec3f, n: vec3f) -> f32 {
  let d = normalize(n + vec3f(0.0, 0.9, 0.0)); let c = 2.0 / V.h; let a = smoothstep(vec4f(0.6), vec4f(-0.6), vec4f(phiAt((p + d * 0.015) * c), phiAt((p + d * 0.045) * c), phiAt((p + d * 0.09) * c), phiAt((p + d * 0.18) * c)));
  return a.x * (0.02 + a.y * (0.03 + a.z * (0.06 + a.w * max(V.waterY - 0.11, 0.0))));
}
/// Light the pool throws back up at what hangs over it: sun and sky that reach the tank floor or are scattered on the way, coloured by the water.
/// The bright venues have it in their surroundings already; on black it is all that lights the shaded side.
fn poolGlow(p: vec3f, n: vec3f) -> vec3f {
  let k = V.absorb.rgb + 0.5 * V.scat.rgb; let a = exp(-2.2 * k * V.waterY); var back = 0.3 * (V.floorA.rgb + V.floorB.rgb) * a + 0.35 * V.scat.rgb / k * (1.0 - a); // 0.6 of it gets out through the surface
  back = mix(back, vec3f(dot(back, vec3f(0.2126, 0.7152, 0.0722))), 0.5) + 0.012; // foam, spray and glitter throw back white
  let y = max(p.y - V.waterY, 0.0); return back * light[0].rgb * max(V.sun.y, 0.0) * 0.5 * (1.0 - n.y) * mix(0.45, 1.0, smoothstep(0.0, 0.3, y)) / (1.0 + 0.8 * y * y); // close to the water the object shades it
}
fn diffuse(m: Mat, h: Hit, p: vec3f, inside: bool) -> vec3f {
  var E = sunIrr(p, m.n, h.id) * light[0].rgb; var A = shIrr(m.n) * ao(p, h.n);
  if (IN_ROOM && h.id == GROUND) { A = rLight(0, p - rPrim[0].xyz, vec3f(0.0, 1.0, 0.0), m.n).rgb; }
  else if (h.id == GROUND) { // contact shadow of the plinth in the sky light
    let c = V.L.xz * 0.5; let d = length(max(abs(p.xz - c) - c - V.margin, vec2f(0.0))); A *= 1.0 - 0.55 * exp(-d * 3.2); }
  if (inside) { over = V.waterY; if (h.id >= BODY || h.id == SOLID) { over = waterOver(p, h.n); } A *= exp(-V.absorb.rgb * over) * mix(1.0, 0.8, min(over * 10.0, 1.0)) * underFoam(p) * exp(-0.6 * foamDepth(p, vec3f(0.0, 1.0, 0.0), V.L.y, 4.0)); }
  if (IN_BLACK && (h.id >= BODY || h.id == SOLID)) { A += poolGlow(p, m.n) * select(1.0, smoothstep(-0.08, 0.08, p.y - V.waterY), inside); } // also behind the thin water that runs over it
  return m.alb / PI * (E + A);
}
fn haze(c: vec3f, rd: vec3f, t: f32) -> vec3f { let f = 1.0 - exp(-max(t - 12.0, 0.0) / 260.0); if (f < 0.002 || IN_WOOD || IN_ROOM || IN_BLACK) { return c; } return mix(c, sky(normalize(vec3f(rd.x, 0.012, rd.z)), 2.0), f); }

fn ripple(p: vec3f, n: vec3f, lod: f32) -> vec3f { // sub-grid capillary detail
  if (V.ripple <= 0.0) { return n; } let e = 1.0 / 1024.0; let t = V.time;
  let a = p.xz * 0.42 + vec2f(t * 0.021, t * 0.013); let b = p.zx * 0.71 - vec2f(t * 0.017, -t * 0.025);
  let g = vec2f(nz(a + vec2f(e, 0.0), lod).r - nz(a - vec2f(e, 0.0), lod).r, nz(a + vec2f(0.0, e), lod).r - nz(a - vec2f(0.0, e), lod).r)
        + vec2f(nz(b + vec2f(0.0, e), lod).r - nz(b - vec2f(0.0, e), lod).r, nz(b + vec2f(e, 0.0), lod).r - nz(b - vec2f(e, 0.0), lod).r);
  return normalize(n - vec3f(g.x, 0.0, g.y) * V.ripple * abs(n.y));
}
/// Water climbs a little up whatever it wets and ends there in a curve (meniscus) that falls off within the capillary length, 2.7 mm. The surface of the
/// simulation is far too coarse for it, so only its slope is drawn: the fine line of light or dark round everything that stands in water.
fn climb(p: vec3f, n: vec3f, fw: f32) -> vec3f {
  let lam = max(0.0027, 0.9 * fw); let reach = 4.0 * lam; if (fw > 0.012) { return n; } var s = reach; var g = vec3f(0.0); var up = 0.0; // up: how steeply it starts, from the angle of contact
  let c = p.xz - 0.5 * V.L.xz; let q = abs(abs(c) - 0.5 * V.L.xz); if (p.y < V.L.y) { if (q.x < s) { s = q.x; g = vec3f(sign(abs(c.x) - 0.5 * V.L.x) * sign(c.x), 0.0, 0.0); up = 1.3; } if (q.y < s) { s = q.y; g = vec3f(0.0, 0.0, sign(abs(c.y) - 0.5 * V.L.z) * sign(c.y)); up = 1.3; } }
  if (V.hasSolid > 0u && all(p > vec3f(0.0)) && all(p < V.L.xyz)) { let d = solidAt(p); if (d < s) { s = d; let e = 0.35 * V.h; g = normalize(vec3f(solidAt(p + vec3f(e, 0.0, 0.0)) - d, solidAt(p + vec3f(0.0, e, 0.0)) - d, solidAt(p + vec3f(0.0, 0.0, e)) - d) + vec3f(1e-7)); up = 1.7; } }
  var hit = -1; for (var k = 0u; k < V.nBodies; k++) { let d = p - bodies[k].pos.xyz; let r = bodies[k].he.w + reach; if (dot(d, d) > r * r) { continue; } let t = bodySdf(bodies[k], p); if (t < s) { s = t; hit = i32(k); } }
  if (hit >= 0) { g = bodyNormal(bodies[hit], p); up = select(0.8, 1.7, abs(bodies[hit].w.w - 1.0) < 0.5); } // plastic and steel hold water back, soaked wood does not
  if (up <= 0.0) { return n; } let across = g - n * dot(g, n); let meet = smoothstep(0.25, 0.65, length(across)); if (meet <= 0.0) { return n; } // a film lying along the surface has no edge here
  let near = meet * exp(-max(s, 0.0) / lam); let turn = up * near * (0.06 + 0.5 * min(fw / 0.0027, 1.0)); // how far the slope turns within a pixel: a mirror image is spread by that much
  let k = smoothstep(0.08, 0.35, near); glint = min(glint, mix(2500.0, 0.25 / max(turn * turn, 1e-4), k)); lamps = max(lamps, k);
  return normalize(n + across * up * (0.0027 / lam) * near);
}
/// In-scattering and extinction along a segment inside the water. Sun shafts reuse the floor
/// photon map, projected back along the refracted sun direction.
fn medium(ro: vec3f, rd: vec3f, t: f32, T: ptr<function, vec3f>) -> vec3f {
  let sg = V.absorb.rgb + V.scat.rgb; var S = vec3f(0.0); let n = 7; let dt = min(t, 5.0 / min(sg.x, min(sg.y, sg.z))) / f32(n); let mu = dot(rd, V.sun.xyz); let g = 0.72; // murky water: only the first stretch counts
  let ph = mix(1.0, (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5), 0.65) / (4.0 * PI); let amb = shIrr(vec3f(0.0, 1.0, 0.0)) / PI * 0.42; let j = rnd();
  let st = exp(-sg * dt); let ga = V.scat.rgb * (1.0 - st) / sg; var tr = vec3f(1.0);
  for (var i = 0; i < n; i++) {
    let x = ro + rd * ((f32(i) + j) * dt);
    S += tr * (light[0].rgb * sunIn(x) * ph + amb * skyIn(x) * underFoam(x)) * ga; tr *= st;
  }
  let r = *T * S; *T *= exp(-sg * t); return r;
}
/// Whitewater as a dense, bright scattering volume: air-side spray and foam, water-side bubbles.
fn foamMarch(ro: vec3f, rd: vec3f, tmax: f32, inside: bool, first: bool, T: ptr<function, vec3f>) -> vec3f {
  let b = boxHit(ro, rd, vec3f(0.0), V.L.xyz); let sc = 2.0 / V.h; var t = max(b.x, 0.0) * sc; let te = min(b.y, tmax) * sc; if (t >= te) { return vec3f(0.0); }
  let o = ro * sc; let inv = 1.0 / rd; var S = vec3f(0.0); var tr = 1.0; let amb = shIrr(vec3f(0.0, 1.0, 0.0)) * 0.72; let stp = select(2.6, 0.9, first); t += rnd() * stp; let k = V.foamK * V.h * 0.5 * select(1.0, 0.95, inside); let L = V.sun.xyz; let sunC = mix(light[0].rgb, vec3f(dot(light[0].rgb, vec3f(0.2126, 0.7152, 0.0722))), 0.55);
  let mu = dot(rd, L); let ph = 0.62 + 0.9 * pow(max(mu, 0.0), 5.0); let sg = V.absorb.rgb + V.scat.rgb; let t0 = max(b.x, 0.0) * sc;
  for (var i = 0; i < 190 && t < te; i++) {
    let q = o + rd * t; let bc = clamp(vec3i(q) >> vec3u(3u), vec3i(0), BN - 1); let d = i32((bricksB[u32(bc.x + BN.x * (bc.y + BN.y * bc.z))] >> 16u) & 255u);
    if (d > 1) { let m = max((vec3f(bc - (d - 2)) * 8.0 - q) * inv, (vec3f(bc + d - 1) * 8.0 - q) * inv); t += max(min(m.x, min(m.y, m.z)), 0.0) + 0.05; continue; }
    if (!inside) { // drops are sprites in the direct view, over a thin haze of the finest ones. Behind other water they are a cloud with as much cover as the sprites have
      let m = mistAt(q) * select(0.10 + 0.65 * smoothstep(0.35, 0.8, nz(vec2f(q.x + q.z, q.y * 0.35) * 0.021, 0.0).g), 0.07 * smoothstep(0.0, 14.0, FN.y - q.y), first); if (m > 2e-4) {
        let ts = (mistAt(q + L * 4.0) * 6.0 + mistAt(q + L * 12.0) * 10.0 + mistAt(q + L * 28.0) * 18.0) * 0.8; let a = 1.0 - exp(-m * stp); let sun = light[0].rgb; let up = amb / 0.72;
        S += tr * a * (up / PI * 0.45 + sun * V.sun.y * 0.05 + sun * exp(-ts) * (0.0406 / pow(1.49 - 1.4 * mu, 1.5) + 0.07)); tr *= 1.0 - a; }
    }
    var r = foamAt(q);
    if (r > 0.02) {
      let nn = nz(q.xz * 0.013 + q.y * 0.0071, 1.0); r = max(r - 0.55 * (nn.g + nn.r * 0.6 - 0.42) * smoothstep(3.0, 0.2, r), 0.0); if (inside) { let m2 = nz(q.xz * 0.031 - q.y * 0.017, 0.0); r *= mix(0.25 + 1.5 * smoothstep(0.3, 0.75, m2.g * 0.6 + nn.g * 0.4), 1.0, smoothstep(0.3, 1.5, r)); }
      let a = 1.0 - exp(-r * k * stp); let sd = (foamAt(q + L * 1.5) * 2.0 + foamAt(q + L * 4.5) * 4.0 + foamAt(q + L * 10.0) * 7.0) * k * 0.55;
      var E = sunC * (exp(-sd) * 0.75 + 0.25 * exp(-sd * 0.25)) * ph; var A = amb;
      if (inside) { let x = q / sc; let sk = skyIn(x) * underFoam(x); E *= sunIn(x) * 0.75 + 0.2 * sk; A *= 0.6 * sk; let w = exp(-sg * (t - t0) / sc); let far = exp(-1.2 * sqrt(V.absorb.rgb / (V.absorb.rgb + V.scat.rgb + 0.15 * r * k * sc))); /* light wanders between the bubbles before it gets out, the farther the fewer they are, and the water tints it (diffuse reflectance) */ S += w * tr * a * 0.94 / PI * (E + A) * far * foamTint(); }
      else { S += tr * a * 0.94 / PI * foamTint() * (E + A); }
      tr *= 1.0 - a; if (tr < 0.02) { break; }
    }
    t += stp;
  }
  let R = *T * S; *T *= tr; return R;
}
fn wallGlass(ro: vec3f, rd: vec3f, tm: f32, T: ptr<function, vec3f>) -> vec3f { // thin panes, open top
  if (V.glass <= 0.0) { return vec3f(0.0); } let L = vec3f(V.L.x, V.rim, V.L.z); let b = boxHit(ro, rd, vec3f(0.0), L); var S = vec3f(0.0); if (b.x >= b.y) { return S; }
  for (var k = 0; k < 2; k++) {
    let t = select(b.y, b.x, k == 0); if (t < 1e-4 || t > tm + 1e-4) { continue; } let n = boxN(ro + rd * t, vec3f(0.0), L); if (abs(n.y) > 0.5) { continue; }
    let f = fresnel(abs(dot(rd, n)), 1.0 / 1.5); let F = 2.0 * f / (1.0 + f); let r = reflect(rd, n);
    S += *T * F * (skyP(ro + rd * t, r, 0.0) + sunLobe(r, 6000.0)); *T *= (1.0 - F) * vec3f(0.975, 0.99, 0.985);
  }
  return S;
}
fn hitRim(ro: vec3f, rd: vec3f, tm: f32) -> Hit { // polished pane edges
  var h = Hit(tm, vec3f(0.0, 1.0, 0.0), NONE); if (V.glass <= 0.0) { return h; } let L = vec3f(V.L.x, V.rim, V.L.z); let w = 0.007; let e = boxHit(ro, rd, vec3f(-w), L + w); if (e.x > e.y || e.y < 0.0) { return h; }
  for (var k = 0; k < 8; k++) {
    var lo: vec3f; var hi: vec3f; let a = f32(k & 1); let b = f32((k >> 1) & 1);
    if (k < 4) { let c = vec2f(a * L.x, b * L.z); lo = vec3f(c.x - w, 0.0, c.y - w); hi = vec3f(c.x + w, L.y, c.y + w); }
    else if (k < 6) { lo = vec3f(0.0, L.y - w, a * L.z - w); hi = vec3f(L.x, L.y + w, a * L.z + w); } else { lo = vec3f(a * L.x - w, L.y - w, 0.0); hi = vec3f(a * L.x + w, L.y + w, L.z); }
    let q = boxHit(ro, rd, lo, hi); if (q.x < q.y && q.x > 1e-4 && q.x < h.t) { h = Hit(q.x, boxN(ro + rd * q.x, lo, hi), FRAME); }
  }
  return h;
}
/// Cheap secondary ray in air: opaque scene, a one-bounce water approximation, sky.
fn reflAir(ro: vec3f, rd: vec3f, fw: f32, vol: bool) -> vec3f {
  let h = hitAll(ro, rd, 1e4, false); let w = hitWater(ro, rd, h.t, false, 90); var T = vec3f(1.0); var S = vec3f(0.0); if (vol) { S = foamMarch(ro, rd, select(h.t, w.t, w.kind != 0), false, false, &T); } return S + T * reflAir1(ro, rd, fw, h, w);
}
fn reflAir1(ro: vec3f, rd: vec3f, fw: f32, h: Hit, w: WHit) -> vec3f {
  if (w.kind == 1) { let F = fresnel(max(-dot(rd, w.n), 0.0), 1.0 / IOR); let r = reflect(rd, w.n); let deep = (V.scat.rgb / (V.absorb.rgb + V.scat.rgb + 0.3)) * shIrr(vec3f(0, 1, 0)) / PI + 0.3 * sky(vec3f(rd.x, abs(rd.y) * 0.5 + 0.2, rd.z), 3.0);
    return mix(deep, sky(vec3f(r.x, abs(r.y), r.z), 1.0) + sunLobe(r, 1500.0), F); }
  if (h.id == NONE && AT_SEA && rd.y < -0.002) { return seaFar(ro, rd); }
  if (h.id == NONE) { if (glint > 2400.0) { return sky(rd, 0.0) + sunLobe(rd, glint); } return sky(rd, 3.0) + sunLobe(rd, glint) + strips(ro, rd) * smoothstep(2400.0, 2000.0, glint) * lamps; }
  let p = ro + rd * h.t; if (h.id == ROOM) { return roomLit(p, rd, h.n, fw + h.t * V.pix, false); } let m = material(h, p, rd, fw + h.t * V.pix, 2); return haze(diffuse(m, h, p, false), rd, h.t);
}

//#include beads.wgsl
/// How many surfaces the path went through.
var<private> turns: i32;
var<private> lip = false; // the path went through the edge of the pool on the glass, a lens 3 mm wide that holds the whole room
/// Second water surface along the view ray (24 bits, 0 = none): tells the temporal filter how fast the water behind the first one moves.
/// 2 to 255 stand for a drop on the glass that runs down at (value - 2) / 200 m/s.
var<private> behind: f32;
const INAIR = 0.045; // foam sits in clumps, so its mean density is far below that around a particle
fn inFlight(p: vec3f) -> f32 { // bubble density of water outside the grid, in the units of foamAt
  let e = p.y / V.h - V.L.y / V.h; let y = select(smoothstep(-4.0, 1.0, e), 1.0, any(p.xz < vec2f(0.0)) || any(p.xz > V.L.xz)); if (y <= 0.0) { return 0.0; }
  return -INAIR * log(1.0 - min(textureSampleLevel(cloudTex, smp, (p - vec3f(-1.28, -0.32, -1.28)) / vec3f(V.L.x + 2.56, 5.12, V.L.z + 2.56), 0.0).y, 0.93)) * y;
}
/// Light scattered by the bubbles inside water in flight, as foamMarch does it inside the grid.
fn bubbles(ro: vec3f, rd: vec3f, seg: f32, T: ptr<function, vec3f>) -> vec3f {
  let e = ro + rd * seg; let top = V.L.y - 4.0 * V.h; if (max(ro.y, e.y) < top && all(min(ro.xz, e.xz) > vec2f(0.0)) && all(max(ro.xz, e.xz) < V.L.xz)) { return vec3f(0.0); }
  let L = V.sun.xyz; let sunC = mix(light[0].rgb, vec3f(dot(light[0].rgb, vec3f(0.2126, 0.7152, 0.0722))), 0.55); let amb = shIrr(vec3f(0.0, 1.0, 0.0)) * 0.72; let ph = 0.62 + 0.9 * pow(max(dot(rd, L), 0.0), 5.0); let sg = V.absorb.rgb + V.scat.rgb;
  var S = vec3f(0.0); var tr = 1.0; let dt = seg / 6.0; let j = rnd();
  for (var i = 0; i < 6; i++) { let t = (f32(i) + j) * dt; let p = ro + rd * t; let r = inFlight(p); if (r < 0.01) { continue; } let nn = nz(p.xz * 0.9 + p.y * 0.55, 1.0); let a = 1.0 - exp(-r * (0.1 + 1.8 * smoothstep(0.25, 0.75, nn.g)) * V.foamK * dt);
    let sd = (inFlight(p + L * 0.05) * 0.08 + inFlight(p + L * 0.16) * 0.14) * V.foamK * 0.55; S += exp(-sg * t) * tr * a * 0.94 / PI * (sunC * (exp(-sd) * 0.75 + 0.25 * exp(-sd * 0.25)) * ph + amb * 0.6); tr *= 1.0 - a; }
  let R = *T * S; *T *= tr; return R;
}
/// White water in flight: outside the grid there is no bubble volume, so the air it took along shows as a broken white cover.
fn airy(p: vec3f, fw: f32) -> f32 {
  let y = smoothstep(-5.0, -1.0, p.y / V.h - V.L.y / V.h); if (y <= 0.0 && all(p.xz > vec2f(0.0)) && all(p.xz < V.L.xz)) { return 0.0; }
  let c = textureSampleLevel(cloudTex, smp, (p - vec3f(-1.28, -0.32, -1.28)) / vec3f(V.L.x + 2.56, 5.12, V.L.z + 2.56), 0.0).xy; let l = max(log2(fw * 2000.0), 0.0); let m = nz(p.xy * 1.9 + p.z * 0.7, l).g * 0.6 + nz(p.zy * 4.3 + p.x, l).r * 0.4;
  return clamp(c.y * 1.9 - m * 1.8, 0.0, 0.8) * y;
}
/// The path while the loop follows a reflection: where it goes on, what it has gathered, and how much the reflection counts.
struct Path { ro: vec3f, dist: f32, rd: vec3f, inside: bool, T: vec3f, last: bool, C: vec3f, W: vec3f }
fn radiance(ro0: vec3f, rd0: vec3f, first: ptr<function, f32>) -> vec3f {
  var ro = ro0; var rd = rd0; var T = vec3f(1.0); var C = vec3f(0.0); var inside = insideWater(ro); var dist = 0.0; *first = -1.0; let off = 0.12 * V.h;
  var open = true; var soft = 0.0; var clear = true; var skin = false; var rdA = rd; // skin: the ray is in a film so thin and even that what lies below mirrors as it would in air, seen along rdA
  // Reflections off the water take one extra turn of the same loop (side 1 in the air, 2 below the surface), then the path goes on from P.
  // With functions of their own the compiler copied scene, water, materials and light three times, and the first start took twice as long.
  var side = 0; var vol = false; var back = false; var P: Path; var b = 0;
  loop {
    turns = b; let looking = clear; var bead = Bead(-1.0, vec3f(0.0), vec3f(0.0), false); if (!inside && b < 3 && side == 0) { bead = hitBead(ro, rd, 1e4); } // the wet pane first: what lies behind it is traced along the bent path only
    var h = hitAll(ro, rd, select(select(1e4, 50.0, side == 2), bead.t, bead.t > 0.0), inside); if (!inside && b < 3 && side == 0) { let r = hitRim(ro, rd, h.t); if (r.id != NONE) { h = r; } }
    var w: WHit; if (side != 2) { w = hitWater(ro, rd, h.t, inside, select(select(130, 260, clear), 90, side == 1)); } if (w.kind == 1 && !inside && h.id == SOLID && V.metal < 0.5 && inPuddle(ro + rd * w.t, ro + rd * h.t)) { w.kind = 0; } var seg = select(h.t, w.t, w.kind != 0);
    if (side == 2) { let e = max(boxHit(ro, rd, vec3f(0.0), V.L.xyz).y, 0.0); if (h.id == NONE || h.t > e + 0.002) { h.id = NONE; seg = e; } }
    var ts = -1.0; if (AT_SEA && !inside && side == 0) { ts = hitSea(ro, rd, seg, dist, select(24, 56, clear)); if (ts >= 0.0) { seg = ts; } }
    if (bead.t > seg + 1e-4) { bead.t = -1.0; } var p = ro + rd * seg; var fw = (dist + seg) * V.pix;
    if (!inside && side == 0) { C += wallGlass(ro, rd, seg, &T); }
    if (select(b < 4, vol, side != 0)) { C += foamMarch(ro, rd, seg, inside, clear, &T); }
    if (inside && b < 4 && side == 0) { C += bubbles(ro, rd, seg, &T); }
    if (inside) { C += medium(ro, rd, seg, &T); }
    if (clear && IN_WOOD) { C += T * shafts(ro, rd, seg); }
    if (*first < 0.0 && !(bead.t > 0.0 && !dropB && dot(bead.m, bead.n) > 0.97)) { if (bead.t > 0.0 && dropB) { behind = 2.0 + round(min(runB, 0.6) * 200.0); } *first = select(dist + seg, 1e4, w.kind == 0 && h.id == NONE && ts < 0.0 && bead.t < 0.0); }
    dist += seg;
    if (bead.t > 0.0) { if (rise > 0.0) { lip = true; } rd = throughBead(p, rd, bead, &T, &C); ro = p + rd * 0.003; if (sunk) { ro = p + bead.n * 0.004 - vec3f(0.0, rise + 0.002, 0.0); inside = true; clear = false; spread = min(200.0 * fw, 0.25); dist += spread / V.pix; } if (bead.deep) { inside = true; clear = false; } /* from a drop outside straight into the water behind the glass */ if (max(T.x, max(T.y, T.z)) < 0.01) { open = false; break; } continue; }
    clear = false; // from here on the path has met more than wet glass
    if (ts >= 0.0) { C += T * haze(seaShade(p, rd, dist, b < 3), rd, dist); open = false; break; }
    if (side == 1 && w.kind == 2) { seg = h.t; p = ro + rd * seg; fw = P.dist * V.pix + seg * V.pix; }
    if (side != 0 && (w.kind == 1 || h.id == NONE)) { var s: vec3f;
      if (w.kind == 1) { let F = fresnel(max(-dot(rd, w.n), 0.0), 1.0 / IOR); let r = reflect(rd, w.n); let deep = (V.scat.rgb / (V.absorb.rgb + V.scat.rgb + 0.3)) * shIrr(vec3f(0, 1, 0)) / PI + 0.3 * sky(vec3f(rd.x, abs(rd.y) * 0.5 + 0.2, rd.z), 3.0);
        s = mix(deep, sky(vec3f(r.x, abs(r.y), r.z), 1.0) + sunLobe(r, 1500.0), F); }
      else if (side == 2) { s = sky(rd, 3.0) * 0.8; }
      else if (AT_SEA && rd.y < -0.002) { s = seaFar(ro, rd); }
      else if (glint > 2400.0) { s = sky(rd, 0.0) + sunLobe(rd, glint); } else { s = sky(rd, 3.0) + sunLobe(rd, glint) + strips(ro, rd) * smoothstep(2400.0, 2000.0, glint) * lamps; }
      C += T * s; back = true; continue;
    }
    if (w.kind == 0 || side != 0) {
      if (side == 0 && IN_BLACK && ((h.id == NONE && looking) || h.id == GROUND)) { open = false; break; } // nothing but black around the tank
      if (h.id == NONE) { var s: vec3f; if (IN_WOOD) { s = wood(ro, rd, dist - seg); } else { s = sky(rd, 0.0); } if (looking) { s += select(1.0, woodSun(ro, 0.0), IN_WOOD) * light[0].rgb * 900.0 * smoothstep(0.999945, 0.99997, dot(rd, V.sun.xyz)); } else { s += sunLobe(rd, select(3000.0, 14000.0, IN_WOOD)); } C += T * s; open = false; break; }
      if (h.id == ROOM && soft > 0.1 && side == 0) { C += T * skyP(ro, rd, min(2.0 + 10.0 * soft, 6.0)); open = false; break; } // blurred by the varnish: a few rays would only catch the lamps now and then
      if (h.id == ROOM) { C += T * roomLit(p, rd, h.n, select(fw, fw / max(sqrt(abs(dot(rd, h.n))), 0.3), side == 0), side == 0); if (side != 0) { back = true; continue; } open = false; break; }
      slick = 0.0; pooled = 0.0; lookD = rd; if (h.id >= BODY && side == 0) { seesSun(p, h.n); } let m = material(h, p, rd, select(fw, fw / max(abs(dot(rd, h.n)), 0.12), side == 0), select(select(0, 1, inside), 2, side != 0)); let dn = diffuse(m, h, p, inside);
      if (side != 0) { C += T * select(haze(dn, rd, seg), dn, side == 2); back = true; continue; }
       let deepIn = inside && !skin; if (skin) { rd = rdA; } let nr = select(m.nr, m.n, inside || dot(m.nr, m.nr) < 0.5); let nv = clamp(-dot(rd, nr), 0.0, 1.0);
      var bare = 1.0; if (skin && (h.id == SOLID || (h.id >= BODY && abs(bodies[max(h.id - BODY, 0)].w.w - 1.0) < 0.5))) { bare = 0.08; } // stone and timber have no varnish: under a film only the water mirrors, and that is counted already
      let f0 = select(m.f0, m.f0 * 0.12, inside && m.f0 < 0.1); let F = (f0 + (1.0 - f0) * pow(1.0 - nv, 5.0) * (1.0 - m.rough * 0.7)) * m.refl * bare;
      if (h.id == GROUND) { C += T * (haze(dn * (1.0 - F), rd, dist)); T *= exp(-max(dist - 12.0, 0.0) / 260.0); } else { C += T * dn * (1.0 - F); }
      if (h.id >= BODY || h.id == SOLID) { let hv = normalize(V.sun.xyz - rd); let a2 = max(m.rough * m.rough, 0.002); let nh = max(dot(nr, hv), 0.0); let q = nh * nh * (a2 * a2 - 1.0) + 1.0;
        C += T * sunIrr(p, nr, h.id) * light[0].rgb * min(a2 * a2 / (PI * q * q), 60.0) * 0.25 * bare * (f0 + (1.0 - f0) * pow(1.0 - max(dot(hv, V.sun.xyz), 0.0), 5.0)); }
      if (max(T.x, max(T.y, T.z)) * F < 0.012 || b > 4) { open = false; break; }
      T *= F; soft = max(soft, m.rough); let jt = (vec3f(rnd(), rnd(), rnd()) - 0.5) * m.rough * m.rough * 1.2; rd = normalize(reflect(rd, nr) + jt); if (dot(rd, h.n) < 0.0) { rd = reflect(rd, h.n); } ro = p + h.n * 0.002;
      if (pooled > 0.0 && !inside && pooled > rnd()) { ro = p + vec3f(0.0, poolD + 0.002, 0.0); C += T * strips(ro, rd) * smoothstep(0.1, 0.5, poolE); soft = 0.0; continue; } // a puddle mirrors what is really there
      if (h.id >= BODY || h.id == SOLID || inside) { C += T * select(sky(rd, 2.0), sky(rd, 4.0) * mix(1.0, 0.4, min(over * 10.0, 1.0)), deepIn); if (h.id == SOLID && !inside && V.metal < 0.5) { C += T * strips(ro, rd) * mix(0.12, 1.0, smoothstep(0.96, 0.70, nr.y)); } else if (slick > 0.0 && !inside) { C += T * strips(ro, rd) * slick * min(1.0, 0.08 / max(F, 1e-3)); } open = false; break; }
      continue;
    }
    if (b > 0 && b < 4 && w.kind == 1 && behind == 0.0) { let q = vec3u(clamp(p / V.L.xyz, vec3f(0.0), vec3f(1.0)) * 254.0 + 1.0); behind = f32(q.x | (q.y << 8u) | (q.z << 16u)); }
    var n = w.n; if (w.kind == 1) { n = ripple(p, n, max(log2(fw * 500.0), 0.0)); if (b < 3) { n = levelled(p, shallow(p, n, fw), fw); if (!inside && h.id >= BODY) { let thin = smoothstep(0.022, 0.008, (seg - h.t) * dot(rd, h.n)); if (thin > 0.0) { n = normalize(n - runny(p, h.n, bodies[h.id - BODY]) * thin); } } n = climb(p, n, fw); } } if (inside) { n = -n; }
    let c0 = dot(rd, n); if (c0 > -0.02) { n = normalize(n - rd * (c0 + 0.02)); }
    let eta = select(1.0 / IOR, IOR, inside); let F = fresnel(-dot(rd, n), eta); let r = reflect(rd, n);
    if (F >= 0.999) { rd = r; ro = p + n * off; continue; }
    foamLod = clamp(log2(fw / max(sqrt(abs(dot(rd, w.n))), 0.3) * f32(textureDimensions(foamMap).x) / V.L.x), 0.0, 4.0);
    var fc = select(0.0, foamCover(p, w.n), w.kind == 1 && b < 5); if (w.kind == 1 && b < 5) { fc = max(fc, airy(p, fw)); }
    if (fc > 0.01) { // lacy foam: a thin, bright, rough layer on the interface
      let L = V.L.xz; let e = max(0.0025, fw); let gx = frothH(p.xz + vec2f(e, 0.0), foamLod) - frothH(p.xz - vec2f(e, 0.0), foamLod); let gz = frothH(p.xz + vec2f(0.0, e), foamLod) - frothH(p.xz - vec2f(0.0, e), foamLod); let pit = clamp(1.0 + (frothH(p.xz, foamLod) - frothH(p.xz, max(foamLod, 3.5))) * 95.0, 0.38, 1.12);
      let nf = normalize(w.n - vec3f(gx, 0.0, gz) * 0.42 / e); let s = hitOpaque(p + w.n * 0.01, V.sun.xyz, 8.0); let sun = light[0].rgb * select(0.0, 1.0, s.id == NONE);
      let E = select(sun * max(dot(nf, V.sun.xyz), 0.0) + shIrr(nf), (sun * max(V.sun.y, 0.0) + shIrr(vec3f(0.0, 1.0, 0.0))) * 0.45, inside) * pit; C += T * fc * 0.9 / PI * foamTint() * mix(E, vec3f(dot(E, vec3f(0.2126, 0.7152, 0.0722))), select(0.6, 0.9, IN_ROOM)); T *= 1.0 - fc; // eyes take most of the light's colour out of something white, indoors even more
    }
    let mt = max(T.x, max(T.y, T.z));
    if (w.kind == 1) { if (!inside) { if (mt * F > 0.004) { side = 1; vol = mt * F > 0.03; } } else if (mt * F > 0.03 && b < 3) { side = 2; vol = false; } P.W = T * F; }
    T *= 1.0 - F; let rd1 = rd; rd = refract(rd, n, eta); ro = p - n * select(off, 0.0005, w.kind == 2);
    if (!inside && (h.id >= BODY || h.id == SOLID)) { let gap = (seg - h.t) * dot(rd1, h.n); let s = -dot(rd, h.n); if (gap < 2.5 * off && s > 0.05) { ro = p + rd * max(gap - 0.0012, 0.0) / s; skin = true; rdA = rd1; } } // a film thinner than that step: go on right above the surface it lies on
    inside = !inside; if (mt < 0.01 && side == 0) { break; }
    if (side != 0) { P.ro = ro; P.dist = dist; P.rd = rd; P.inside = inside; P.T = T; P.last = mt < 0.01; P.C = C; ro = p + n * off; rd = r; inside = side == 2; T = vec3f(1.0); C = vec3f(0.0); }
    continuing {
      if (back) { ro = P.ro; dist = P.dist; rd = P.rd; inside = P.inside; T = P.T; C = P.C + P.W * C; back = false; side = 0; b = select(b + 1, 10, P.last); } else if (side == 0) { b++; }
      break if (b >= 10);
    }
  }
  if (open) { // still caught between two faces of a sheet: light from where it was heading, or a dim floor below
    let up = shIrr(vec3f(0.0, 1.0, 0.0)); C += T * mix((light[0].rgb * V.sun.y + up) * 0.05, sky(vec3f(rd.x, abs(rd.y) + 0.02, rd.z), 3.0), smoothstep(-0.3, 0.4, rd.y)); }
  return C;
}

//#kernel trace
//#use V:u bodies:r phiTex:t outIdx:r outBox:r phiO:t foamTex:t mistTex:t foamMap:t solidTex:t bricksB:r:u32 gDrop:r gBin:r smp:s smpR:s skyTex:t light:r noiseTex:t wetTex:t dampTex:t pudTex:t paneTex:t bodyDamp:t cauFloor:t cauGround:t cauLight:t cloudTex:t SE:u seaD0:t seaD1:t seaD2:t seaN0:t seaN1:t seaN2:t fL0:t fL1:t fL2:t fShadow:t litter:t rPrim:r rGrp:r rLM:t rLD:t out:w outT:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2u(V.res.xy); if (any(g.xy >= sz)) { return; } seed = hash(g.x + hash(g.y + hash(V.frame)));
  let uv = ((vec2f(g.xy) + 0.5 + V.jit.xy) * V.res.zw * 2.0 - 1.0) * vec2f(1.0, -1.0);
  var rd = normalize(V.fwd.xyz + V.right.xyz * uv.x + V.up.xyz * uv.y); var ro = V.eye.xyz; let axis = normalize(V.fwd.xyz);
  if (V.lens > 0.0) { let fp = ro + rd * V.focus / dot(rd, axis); let a = rnd() * 2.0 * PI; let q = sqrt(rnd()) * V.lens; ro += (normalize(V.right.xyz) * cos(a) + normalize(V.up.xyz) * sin(a)) * q; rd = normalize(fp - ro); }
  var t = 0.0; var c = radiance(ro, rd, &t); if (any(c != c)) { c = vec3f(0.0); }
  let deep = turns >= 4 || lip; // through several layers of water, or through its narrow edge on the glass, the picture is finer than a pixel: the temporal filter gets to know by a minus sign
  textureStore(out, g.xy, vec4f(min(c, vec3f(6000.0)), 1.0)); textureStore(outT, g.xy, vec4f(t, select(behind, -max(behind, 1.0), deep), 0.0, 0.0));
}
