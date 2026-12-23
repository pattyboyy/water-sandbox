// Ray tracing core shared by the camera and the photon (caustics) pass. Coordinates: metres,
// tank interior spans [0, V.L]; the plinth top is y = 0 and the ground plane y = V.gy.
//#include sdf.wgsl
//#include raybase.wgsl
const FN = vec3f(f32(NX), f32(NY), f32(NZ)) * 2.0;
const BN = vec3i(NX / 4, NY / 4, NZ / 4);
const IOR = 1.333;
const NONE = 0; const GROUND = 1; const FLOOR = 2; const PLINTH = 3; const SOLID = 4; const FRAME = 5; const BODY = 10;
struct Hit { t: f32, n: vec3f, id: i32 };

fn solidAt(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / V.L.xyz, 0.0).x * V.h; }
fn solidN(p: vec3f) -> vec3f { let e = vec2f(V.h * 0.5, 0.0);
  return normalize(vec3f(solidAt(p + e.xyy) - solidAt(p - e.xyy), solidAt(p + e.yxy) - solidAt(p - e.yxy), solidAt(p + e.yyx) - solidAt(p - e.yyx)) + vec3f(0.0, 1e-7, 0.0)); }

fn hitBody(b: Body, ro: vec3f, rd: vec3f, tmax: f32) -> f32 {
  let oc = ro - b.pos.xyz; let B = dot(oc, rd); let R = b.he.w * 1.02; let D = B * B - dot(oc, oc) + R * R;
  if (D < 0.0) { return -1.0; } let q = sqrt(D); if (-B + q < 0.0 || -B - q > tmax) { return -1.0; }
  if (i32(b.v.w) == 0) { let r = b.he.x; let d = B * B - dot(oc, oc) + r * r; if (d < 0.0) { return -1.0; } let t = -B - sqrt(d); return select(-1.0, t, t > 1e-4 && t < tmax); }
  let qi = qinv(b.q); let o = qrot(qi, oc); let d = qrot(qi, rd); var t = max(-B - q, 1e-4); let te = min(-B + q, tmax);
  for (var i = 0; i < 56; i++) { let s = bodyLocal(b, o + d * t); if (s < 0.0006 * b.he.w) { return t; } t += s * 0.95; if (t > te) { break; } }
  return -1.0;
}
fn hitOpaque(ro: vec3f, rd: vec3f, tmax: f32) -> Hit {
  var h = Hit(tmax, vec3f(0.0, 1.0, 0.0), NONE); let L = V.L.xyz; let m = V.margin;
  if (rd.y < 0.0 && V.sea == 0.0) { let t = (V.gy - ro.y) / rd.y; if (t > 1e-4 && t < h.t && (V.wood == 0.0 || length(ro.xz + rd.xz * t - L.xz * 0.5) < 9.0)) { h = Hit(t, vec3f(0.0, 1.0, 0.0), GROUND); } }
  { // plinth: its top doubles as the tank floor
    let lo = vec3f(-m, V.gy, -m); let hi = vec3f(L.x + m, 0.0, L.z + m); let b = boxHit(ro, rd, lo, hi);
    if (b.x < b.y && b.x > 1e-4 && b.x < h.t) { let p = ro + rd * b.x; let n = boxN(p, lo, hi); h = Hit(b.x, n, select(PLINTH, FLOOR, n.y > 0.5 && all(p.xz > vec2f(0.0)) && all(p.xz < L.xz))); }
  }
  for (var k = 0u; k < V.nBodies; k++) { let t = hitBody(bodies[k], ro, rd, h.t); if (t > 0.0) { h.t = t; h.id = BODY + i32(k); } }
  if (h.id >= BODY) { h.n = bodyNormal(bodies[h.id - BODY], ro + rd * h.t); }
  if (V.hasSolid > 0u) {
    let b = boxHit(ro, rd, vec3f(0.0), L); let c = boxHit(ro, rd, V.solLo.xyz, V.solHi.xyz); let t0 = max(b.x, 0.0) + 1e-4; var t = max(t0, c.x); let te = min(min(b.y, c.y), h.t); // only in the box that holds all of it (fluid.js, writePrims)
    if (b.x < b.y) { for (var i = 0; i < 110 && t < te; i++) { let s = solidAt(ro + rd * t); if (s < 0.0012 + 0.0004 * t) { var n = solidN(ro + rd * t); if (i == 0 && b.x > 0.0 && t == t0) { n = boxN(ro + rd * t, vec3f(0.0), L); } h = Hit(t, n, SOLID); break; } t += max(s * 0.8, 0.002); } }
  }
  return h;
}

struct WHit { t: f32, n: vec3f, kind: i32 }; // kind: 0 none, 1 free surface, 2 flat contact with the glass
fn phiAt(q: vec3f) -> f32 { return textureSampleLevel(phiTex, smp, q / FN, 0.0).x; } // q in fine cells
fn phiN(q: vec3f) -> vec3f {
  let e = 1.0; let x = vec3f(e, 0.0, 0.0); let y = vec3f(0.0, e, 0.0); let z = vec3f(0.0, 0.0, e);
  return normalize(vec3f(phiAt(q + x) - phiAt(q - x), phiAt(q + y) - phiAt(q - y), phiAt(q + z) - phiAt(q - z)) + vec3f(0.0, 1e-6, 0.0));
}
// Water outside the tank: bricks of 8x8x8 fine cells, made by outer.wgsl. g counts fine cells from the corner of the brick grid.
const QO = vec3f(f32(QF), f32(QG), f32(QF)) * 8.0;
/// Entry of block b: its place in the pool + 1, and in the upper half the distance to the next block with a surface in it (0: here).
fn entryO(b: vec3i) -> u32 { let k = clamp(b, vec3i(0), vec3i(QX, QY, QZ) - 1); return select(0x10000u, outIdx[u32(k.x + QX * (k.y + QY * k.z))], all(k == b)); }
fn phiIn(f: vec3f, e: u32) -> f32 { // f: place inside the block, 0 to 8
  let k = max(e & 0xffffu, 1u) - 1u; let v = textureSampleLevel(phiO, smp, (vec3f(vec3u(k & 15u, (k >> 4u) & 15u, k >> 8u)) * 10.0 + 1.0 + f) / vec3f(160.0, 160.0, f32(MAXQ / 256 * 10)), 0.0).x; return select(v, 2.5, (e & 0xffffu) == 0u); }
fn outPhi(q: vec3f) -> f32 { let g = q + QO; let b = floor(g / 8.0); return phiIn(g - b * 8.0, entryO(vec3i(b))); }
fn anyPhi(q: vec3f, tank: bool) -> f32 { if (tank) { return phiAt(q); } return outPhi(q); }
fn anyN(q: vec3f, tank: bool) -> vec3f { // all six looks go out at once: one after the other they would wait three times
  var a = q + 1.0; var b = q - 1.0; var u: vec3f; var v: vec3f;
  if (tank) { u = vec3f(phiAt(vec3f(a.x, q.yz)), phiAt(vec3f(q.x, a.y, q.z)), phiAt(vec3f(q.xy, a.z))); v = vec3f(phiAt(vec3f(b.x, q.yz)), phiAt(vec3f(q.x, b.y, q.z)), phiAt(vec3f(q.xy, b.z))); }
  else { let F = vec3f(FN.x, outBox[1].w * 2.0 / V.h, FN.z); let i = (q > vec3f(0.0)) & (q < F); let o = i.yxx & i.zzy; // stay on this side of the glass
    a = select(a, vec3f(-0.002), (a > vec3f(0.0)) & (a < F) & o); b = select(b, F + 0.002, (b > vec3f(0.0)) & (b < F) & o);
    let g = q + QO; let ga = a + QO; let gb = b + QO; let g0 = vec3f(ga.x, g.yz); let g1 = vec3f(g.x, ga.y, g.z); let g2 = vec3f(g.xy, ga.z); let g3 = vec3f(gb.x, g.yz); let g4 = vec3f(g.x, gb.y, g.z); let g5 = vec3f(g.xy, gb.z); let b0 = floor(g0 / 8.0); let b1 = floor(g1 / 8.0); let b2 = floor(g2 / 8.0); let b3 = floor(g3 / 8.0); let b4 = floor(g4 / 8.0); let b5 = floor(g5 / 8.0);
    let e0 = entryO(vec3i(b0)); let e1 = entryO(vec3i(b1)); let e2 = entryO(vec3i(b2)); let e3 = entryO(vec3i(b3)); let e4 = entryO(vec3i(b4)); let e5 = entryO(vec3i(b5)); u = vec3f(phiIn(g0 - b0 * 8.0, e0), phiIn(g1 - b1 * 8.0, e1), phiIn(g2 - b2 * 8.0, e2)); v = vec3f(phiIn(g3 - b3 * 8.0, e3), phiIn(g4 - b4 * 8.0, e4), phiIn(g5 - b5 * 8.0, e5)); }
  return normalize(vec3f(0.0, 1e-6, 0.0) + (u - v) / max(a - b, vec3f(0.05)));
}
var<private> bold = false; // hitWater: longer steps, for light and for whatever does not have to be sharp
/// March to the next water interface, in the tank and around it. Brick distances skip empty air and solid water.
fn hitWater(ro: vec3f, rd: vec3f, tmax: f32, inside: bool, maxit: i32) -> WHit {
  let L = vec3f(V.L.x, outBox[1].w, V.L.z); let b = boxHit(ro, rd, vec3f(0.0), L); let none = WHit(tmax, vec3f(0.0), 0); let tk = b.x < b.y && b.y > 0.0; var lo = 1e9; var hi = -1e9; if (tk) { lo = max(b.x, 0.0); hi = b.y; }
  if (outBox[0].w > 0.0) { let c = boxHit(ro, rd, outBox[0].xyz, outBox[1].xyz); if (c.x < c.y && c.y > 0.0) { lo = min(lo, max(c.x, 0.0)); hi = max(hi, c.y); } }
  // A ray that starts in the water must always find a way out, or it would gather light over an endless path.
  if (lo >= hi || lo > tmax) { if (inside && tmax > 1e-4) { return WHit(1e-4, rd, 2); } return none; }
  let sc = 2.0 / V.h; let o = ro * sc; let te = min(hi, tmax) * sc; var t = lo * sc; let bx = select(1e9, b.x * sc, tk); let by = select(-1e9, b.y * sc, tk); var tank = tk && b.x <= 0.0;
  let s = select(1.0, -1.0, inside); let inv = 1.0 / rd; var prev = t; var hit = false; let sh = select(0u, 4u, inside); if (tank) { t += 0.01; }
  var p = 0.0; var pv = 1e-4;
  for (var i = 0; i < maxit; i++) {
    if (t >= te) { break; } let now = t >= bx && t < by;
    if (now != tank) { // through the glass, or through the open top: a flat interface if there is water on one side only
      let tc = select(by, bx, now);
      tank = now; if (anyPhi(o + rd * (tc + 0.05), now) * s < 0.0) { let n = boxN(ro + rd * (tc / sc), vec3f(0.0), L); return WHit(tc / sc, select(n, -n, now == inside), 2); }
      t = max(t, tc) + 0.01; prev = t; pv = 1e-4; continue;
    }
    let q = o + rd * t; let stop = select(select(1e9, bx + select(0.002, -0.02, t < bx - 0.021), t < bx), by + 0.002, now); // last look before the glass always at the same distance: whether a film thinner than a step is seen must not depend on where the steps fall
    if (now) {
      let p0 = phiAt(q); /* together with the mark of the brick */ let bc = clamp(vec3i(q) >> vec3u(3u), vec3i(0), BN - 1); let d = i32((bricksB[u32(bc.x + BN.x * (bc.y + BN.y * bc.z))] >> sh) & 15u);
      if (d > 0) { // leave the cube of (d-1) neighbouring pure bricks
        let m = max((vec3f(bc - (d - 1)) * 8.0 - q) * inv, (vec3f(bc + d) * 8.0 - q) * inv); prev = t; pv = p0 * s; t = min(t + max(min(m.x, min(m.y, m.z)), 0.0) + 0.02, stop); continue;
      }
      p = p0 * s;
    } else {
      let g = q + QO; let c = floor(g / 8.0); let f = g - c * 8.0; let ob = entryO(vec3i(c)); if (!inside && ob > 0xffffu) { let r = f32((ob >> 16u) - 1u) * 8.0; let m = max((-r - f) * inv, (8.0 + r - f) * inv); prev = t; pv = 2.5; t = min(t + max(min(m.x, min(m.y, m.z)), 0.0) + 0.02, stop); continue; }
      p = phiIn(f, ob) * s;
    }
    if (p < 0.0) { hit = true; break; }
    prev = t; pv = p; t = min(t + select(clamp(p * 0.62, 0.3, 1.6), clamp(p * 0.9, 0.6, 2.5), bold), stop);
  }
  if (hit) {
    // Where the straight line between the two sides crosses zero, twice; the side that stays counts half (Illinois), so that both close in.
    var a = prev; var c = t; var fa = max(pv, 1e-4); var fc = min(p, -1e-4);
    for (var i = 0; i < 2; i++) { let m = mix(a, c, clamp(fa / (fa - fc), 0.02, 0.98)); let f = anyPhi(o + rd * m, tank) * s; if (f < 0.0) { c = m; fc = f; fa *= 0.5; } else { a = m; fa = max(f, 1e-6); fc *= 0.5; } }
    let tt = mix(a, c, clamp(fa / (fa - fc), 0.0, 1.0)); return WHit(tt / sc, anyN(o + rd * tt, tank), 1);
  }
  if (inside && hi < tmax) { if (hi == b.y) { return WHit(hi, boxN(ro + rd * hi, vec3f(0.0), L), 2); } return WHit(hi, rd, 2); }
  return none;
}
fn insideWater(p: vec3f) -> bool { return all(p > vec3f(0.0)) && all(p < V.L.xyz) && phiAt(p * 2.0 / V.h) < 0.0; }
fn fresnel(ci: f32, e: f32) -> f32 { // e = n1/n2, exact dielectric
  let s2 = e * e * (1.0 - ci * ci); if (s2 >= 1.0) { return 1.0; } let ct = sqrt(1.0 - s2);
  let rs = (e * ci - ct) / (e * ci + ct); let rp = (ci - e * ct) / (ci + e * ct); return 0.5 * (rs * rs + rp * rp);
}

/// Extinction by airborne droplets per fine cell at q (fine cells): each stands for h^3/8 of water split into four drops.
fn mistAt(q: vec3f) -> f32 { return textureSampleLevel(mistTex, smp, q / FN, 0.0).x * 0.0061; }
fn foamAt(q: vec3f) -> f32 { return textureSampleLevel(foamTex, smp, q / FN, 0.0).x; }
/// Optical depth of whitewater and droplet clouds along a segment (used for shadows cast by foam).
fn foamDepth(ro: vec3f, rd: vec3f, tmax: f32, stp: f32) -> f32 {
  let b = boxHit(ro, rd, vec3f(0.0), V.L.xyz); var t = max(b.x, 0.0) * 2.0 / V.h; let te = min(b.y, tmax) * 2.0 / V.h; if (t >= te) { return 0.0; }
  let o = ro * 2.0 / V.h; var ms = 0.0; let inv = 1.0 / rd; var s = 0.0;
  for (var i = 0; i < 90 && t < te; i++) {
    let q = o + rd * t; let bc = clamp(vec3i(q) >> vec3u(3u), vec3i(0), BN - 1); let bw = bricksB[u32(bc.x + BN.x * (bc.y + BN.y * bc.z))]; let df = i32((bw >> 8u) & 15u); let dm = i32((bw >> 12u) & 15u); let d = min(df, dm);
    if (d > 0) { let m = max((vec3f(bc - (d - 1)) * 8.0 - q) * inv, (vec3f(bc + d) * 8.0 - q) * inv); t += max(min(m.x, min(m.y, m.z)), 0.0) + 0.5 * stp; continue; }
    if (df == 0) { s += foamAt(q) * stp; } if (dm == 0) { ms += mistAt(q) * stp; } t += stp;
  } return s * V.foamK * V.h * 0.5 * 0.45 + ms * 0.8;
}

/// Coverage of lacy foam floating at a surface point with geometric normal n.
var<private> foamLod = 0.0; // which of the smaller copies of the foam map to read
fn frothH(p: vec2f, lod: f32) -> f32 { return textureSampleLevel(foamMap, smp, p / V.L.xz, lod).a; }
fn foamCover(p: vec3f, n: vec3f) -> f32 {
  if (V.foamK <= 0.0) { return 0.0; } let f = textureSampleLevel(foamMap, smp, p.xz / V.L.xz, foamLod); if (f.r < 0.01) { return 0.0; }
  return f.r * smoothstep(0.24, 0.10, abs(p.y - f.g)) * smoothstep(0.28, 0.62, abs(n.y)); // seen from above, a steep face gets only a few stretched texels; there the bubble volume shows the foam
}
