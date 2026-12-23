//#include rill.wgsl
// Drops on the glass, drawn as what they are: small lenses, flat on the pane and domed on the other side.
struct Bead { t: f32, m: vec3f, n: vec3f, deep: bool }; // distance (< 0: none), normal of the dome, normal of the pane on the side of the drop, water behind the glass
/// Height of a drop over the glass (in radii) at q (in radii from its middle). Large ones have an uneven edge, sliding ones a tail.
fn dome(q0: vec2f, sd: vec2f, odd: f32, tail: f32, sag: f32) -> f32 {
  var q = q0; q.y *= select(1.0, 1.0 / (1.0 + tail), q.y > 0.0); let l2 = dot(q, q); if (l2 > 1.7) { return 0.0; }
  let c2 = vec2f(q.x * q.x - q.y * q.y, 2.0 * q.x * q.y); let c3 = vec2f(q.x * c2.x - q.y * c2.y, q.x * c2.y + q.y * c2.x); let rim = 1.0 + odd * (dot(c2, sd) + dot(c3, sd.yx) * 0.8);
  let h = 1.0 - l2 / (rim * rim); return max(h, 0.0) * 0.47 * (1.0 - sag * q.y);
}
var<private> wideB: f32; var<private> runB: f32; // half width of the drop or stream that was found last, and how fast it runs down (m/s)
/// Slope of the drop on the pane at x (strip coordinates) and its height there (m, 0 = none).
fn beadAt(x: vec2f) -> vec3f {
  let c0 = vec2i(floor(x / GCELL - 0.5)); let cs = i32(floor(x.x / GCELL)); var h = 0.0; var d = vec4f(0.0); var id = 0u;
  for (var k = 0; k < 4; k++) { let c = c0 + vec2i(k & 1, k >> 1); if (c.y < 0 || c.y >= DROPY) { continue; } let b = u32(onSide(cs, c.x - cs, DROPX / 2) + c.y * DROPX) * 8u; let n = min(gBin[b], 7u);
    for (var m = 1u; m <= n; m++) { let j = gBin[b + m]; let o = gDrop[j]; if (o.z <= 0.0) { continue; } let q = (x - o.xy) / o.z; if (dot(q, q) > 4.0) { continue; }
      let sd = (unpack4x8snorm(j * 2654435761u)).xy; let e = o.z * dome(q, sd, smoothstep(0.001, 0.005, o.z) * 0.42, min(o.w * 3.0, 0.9), 0.28); if (e > h) { h = e; d = o; id = j; } } }
  if (h <= 0.0) { return vec3f(0.0); } wideB = d.z; runB = d.w; let sd = (unpack4x8snorm(id * 2654435761u)).xy; let odd = smoothstep(0.001, 0.005, d.z) * 0.42; let tail = min(d.w * 3.0, 0.9); let q = (x - d.xy) / d.z; let e = 0.02; let c = h / d.z;
  return vec3f((dome(q + vec2f(e, 0.0), sd, odd, tail, 0.28) - c) / e, (dome(q + vec2f(0.0, e), sd, odd, tail, 0.28) - c) / e, h);
}
var<private> wideR: f32;
/// The same for the streams (rill.wgsl). Without new water they thin out and break up into rows of beads (Plateau-Rayleigh).
fn rillAt(x: vec2f) -> vec3f {
  let u = i32(floor(x.y / RD)) + 1; if (u >= RNY || u < 1) { return vec3f(0.0); } let s = f32(u) - x.y / RD; let c = i32(floor(x.x / RD)); var r = vec3f(0.0);
  for (var k = -2; k <= 2; k++) { let i = rillSlot(vec2i(onSide(c, k, RNX / 2), u)); let b = gBin[i + 1u]; if (b == 0u) { continue; } let w = rillWay(gBin[i]); if (s > w.z) { continue; } let age = rillAge(b, V.time); let R0 = rillWide(b, age);
    let q = s / w.z; let mid = (f32(c + k) + mix(w.x, w.y, q * q * (3.0 - 2.0 * q))) * RD; let dx = x.x - mid; if (abs(dx) > 1.2 * R0) { continue; }
    let apart = smoothstep(0.0, 1.0, (age - mix(0.2, 3.0, smoothstep(0.0009, 0.0022, R0))) / 3.0); let n = swell(vec2f(mid * 40.0, x.y * 170.0)); let pulse = swell(vec2f(mid * 9.0, x.y * 30.0 + V.time * 9.0));
    let f = 1.0 + 0.5 * pulse.x * (1.0 - apart) - apart * (0.5 + 1.9 * n.x); if (f < 0.02) { continue; } let R = R0 * min(sqrt(f), 1.2); let o = dx / R; let h = 0.31 * R * (1.0 - o * o); if (h <= r.z) { continue; }
    let turn = (w.y - w.x) * 6.0 * q * (1.0 - q) / w.z; let grow = R0 * 0.5 / sqrt(f) * (15.0 * pulse.z * (1.0 - apart) - apart * 323.0 * n.z);
    wideR = R; r = vec3f(-0.62 * o, clamp(-0.62 * o * turn + 0.31 * (1.0 + o * o) * grow, -0.8, 0.8), h); }
  return r;
}
/// Smooth noise around 0 with its exact slope (yz). The noise texture has 8 bits: its slope jumps, and what is seen through the film would fall into squares.
fn hsh(x: i32, y: i32) -> f32 { var h = (u32(x) * 0x8da6b343u) ^ (u32(y) * 0xd8163841u); h = (h ^ (h >> 13u)) * 0x5bd1e995u; h = (h ^ (h >> 15u)) * 0x2c1b3c6du; return f32(h >> 8u) / 16777215.0 - 0.5; }
fn swell(p: vec2f) -> vec3f {
  let c = vec2i(floor(p)); let f = fract(p); let w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0); let d = 30.0 * f * f * (f - 1.0) * (f - 1.0);
  let k00 = hsh(c.x, c.y); let k10 = hsh(c.x + 1, c.y); let k01 = hsh(c.x, c.y + 1); let k11 = hsh(c.x + 1, c.y + 1); let m = k00 - k10 - k01 + k11;
  return vec3f(k00 + (k10 - k00) * w.x + (k01 - k00) * w.y + m * w.x * w.y, d.x * (k10 - k00 + m * w.y), d.y * (k01 - k00 + m * w.x));
}
/// Slope of the film that receding water leaves on the pane (Landau-Levich): first a whole sheet, almost flat, which thins and tears from the top.
fn sheetTilt(x: vec2f) -> vec2f {
  let R = 1.0 / vec2f(2.0 * paneW(V.L.xyz), V.L.y); let a0 = textureSampleLevel(paneTex, smp, x * R, 0.0).x; if (a0 < 0.05) { return vec2f(0.0); }
  let j = swell(x * vec2f(9.0, 4.0)); let amt = min(a0, textureSampleLevel(paneTex, smp, (x + vec2f(j.x * 0.06, 0.05 + 0.08 * j.x)) * R, 0.0).x); if (amt < 0.06) { return vec2f(0.0); } // the cells of the simulation must not show in its edge
  var g = vec2f(0.0); let b1 = swell(x * vec2f(6.0, 0.9)); let q = vec2f(21.0, 2.6); let b2 = swell(x * q + vec2f(b1.x * 1.5, b1.x)); let k = 0.5 + 0.8 * b1.x + 0.45 * b2.x - (0.95 - 1.1 * amt);
  if (k > 0.0) {
    let e = 0.8 * b1.yz * vec2f(6.0, 0.9) + 0.45 * b2.yz * q; let n = max(length(e), 1.0); let d = clamp(k / n / 0.004, 0.0, 1.0); g = e / n * 0.20 * 4.0 * d * (1.0 - d); // its edge meets the glass at a small angle
    let y = x.y + V.time * 0.35; g += 0.030 * amt * amt * (swell(vec2f(x.x * 13.0 + y * 3.0, y * 7.0)).yz + 0.6 * swell(vec2f(x.x * 31.0 - y * 6.0, y * 13.0 + 5.0)).yz);
  }
  return g;
}
var<private> rise: f32; // > 0: hitBead() found the edge of the pool climbing up the glass, this far above the level (m)
var<private> crisp: f32 = 1200.0; // how sharp the sun is mirrored in what hitBead() found
var<private> sunk: bool; // throughBead(): the path went down into the pool
/// Water climbs up clean glass until surface tension and weight balance: height y and tilt s of the surface obey (y / 2.7 mm)^2 = 2 (1 - cos s), up to 2.9 mm where it
/// meets the glass at 25 degrees. o: normal of the pane, outwards. Returns the height over the level, 0 = above the edge.
fn edgeUp(p: vec3f, o: vec3f, fw: f32) -> f32 {
  let top = 0.0029 * smoothstep(0.0036, 0.0020, fw); if (top <= 0.0) { return 0.0; } let q = p - o * 0.001; let d = 0.25 * V.h;
  let a = textureSampleLevel(phiTex, smp, q / V.L.xyz, 0.0).x; let b = textureSampleLevel(phiTex, smp, (q - vec3f(0.0, d, 0.0)) / V.L.xyz, 0.0).x; if (a <= 0.0 || a - b <= 1e-5) { return 0.0; }
  let y = a * d / (a - b); return select(0.0, max(y, 1e-5), y < top);
}
var<private> dropB: bool; // what hitBead() found last is a drop or a stream, not just a film
/// The first drop, stream or film that a ray in the air meets on the glass: on the way in what is on the outside comes first, on the way out what is inside.
fn hitBead(ro: vec3f, rd: vec3f, tm: f32) -> Bead {
  var r = Bead(-1.0, vec3f(0.0), vec3f(0.0), false); if (V.glass <= 0.0) { return r; } let L = vec3f(V.L.x, V.rim, V.L.z); let b = boxHit(ro, rd, vec3f(0.0), L); if (b.x >= b.y) { return r; } let W = paneW(V.L.xyz); rise = 0.0; crisp = 1200.0;
  for (var k = 0; k < 4; k++) { let t = select(b.y, b.x, k < 2); if (t < 1e-4 || t > tm + 1e-3) { continue; } let p = ro + rd * t; let o = boxN(p, vec3f(0.0), L); if (abs(o.y) > 0.5) { continue; }
    let out = k == 0 || k == 3; let s = paneS(p, V.L.xyz); let x = vec2f(s + select(0.0, W, out), p.y); if (textureSampleLevel(paneTex, smp, x / vec2f(2.0 * W, V.L.y), 0.0).y <= 0.0) { continue; } // dry
    let deep = textureSampleLevel(phiTex, smp, (p - o * 0.5 * V.h) / V.L.xyz, 0.0).x < 0.0; if (select(deep, outPhi((p + o * 0.3 * V.h) * 2.0 / V.h) < 0.0, out)) { continue; } // water stands on it
    if (!out) { let y = edgeUp(p, o, t * V.pix); if (y > 0.0) { rise = y; dropB = false; let c = 1.0 - 0.5 * y * y / (0.0027 * 0.0027); let u = 0.5 * t * V.pix / 0.0027; crisp = clamp(0.25 / (u * u), 6.0, 1200.0); return Bead(t, normalize(vec3f(0.0, c, 0.0) - o * sqrt(max(1.0 - c * c, 0.0))), -o, false); } }
    var g = beadAt(x); let f = rillAt(x); if (f.z > 0.0) { let k = smoothstep(-1.5e-4, 1.5e-4, f.z - g.z); wideB = select(wideR, mix(wideB, wideR, k), g.z > 0.0); if (k > 0.5) { runB = 0.0; } g = vec3f(mix(g.xy, f.xy, k), max(f.z, g.z)); } dropB = g.z > 0.0;
    if (g.z > 0.0) { g = vec3f(g.xy * clamp(g.z / (max(length(g.xy), 0.1) * min(0.8 * t * V.pix, 0.3 * wideB)), 0.0, 1.0), 1.0); } /* the edge fades in over a pixel, or it would show steps before moving water */
    if (g.z <= 0.0) { let w = sheetTilt(x); g = vec3f(w, f32(dot(w, w) > 1e-6)); } let n = select(-o, o, out); if (g.z > 0.0) { return Bead(t, normalize(n - paneT(s, V.L.xyz) * g.x - vec3f(0.0, g.y, 0.0)), n, deep && k == 0); } }
  return r;
}
/// Light that a drop mirrors: the surroundings, the sun and, in the black venue, the side lights.
/// Only curved water shows the side lights (b = how far it leans off the pane): a flat sheet mirrors no more than the dry glass does.
fn gleam(p: vec3f, d: vec3f, F: f32, b: Bead) -> vec3f { return skyP(p, d, 1.0) + sunLobe(d, crisp) + strips(p, d) * min(1.0, 0.05 / max(F, 1e-3)) * smoothstep(0.002, 0.02, 1.0 - dot(b.m, b.n)); }
/// Bends the path through a drop. What it mirrors is added to the light.
fn throughBead(p: vec3f, rd: vec3f, b: Bead, T: ptr<function, vec3f>) -> vec3f {
  sunk = false;
  if (dot(rd, b.n) > 0.0) { // in through the pane, out through the dome
    let w = refract(rd, -b.n, 1.0 / IOR); let c = dot(w, b.m);
    if (rise > 0.0) { if (c <= 0.02) { sunk = true; return normalize(vec3f(w.x, min(w.y, -0.08), w.z)); } if (fresnel(c, IOR) > 0.5) { let r = reflect(w, -b.m); if (r.y < 0.0) { sunk = true; return r; } } } // the climbing edge of the pool: down into it, or thrown down by total reflection
    let F = select(fresnel(c, IOR), 1.0, c <= 0.02); let r = reflect(w, -b.m); add(*T * F * gleam(p - b.n * 0.01, normalize(r - b.n * 0.05), F, b)); *T *= 1.0 - F;
    let o = refract(w, -b.m, IOR); if (dot(o, o) < 0.5) { return normalize(w - b.m * c + b.n * 0.05); } return o;
  }
  var m = b.m; let c0 = dot(rd, m); if (c0 > -0.03) { m = normalize(m - rd * (c0 + 0.03)); } let F = fresnel(-dot(rd, m), 1.0 / IOR); add(*T * F * gleam(p + b.n * 0.01, reflect(rd, m), F, b)); *T *= 1.0 - F;
  let w = refract(rd, m, 1.0 / IOR); if (b.deep) { return w; } let c = -dot(w, b.n); let G = select(fresnel(c, IOR), 1.0, c <= 0.02); add(*T * G * gleam(p + b.n * 0.01, reflect(w, b.n), G, b)); *T *= 1.0 - G; let o = refract(w, b.n, IOR); if (dot(o, o) < 0.5) { return rd; } return o;
}
// ---- on floating objects: an opaque surface under the drops, so they show as glints, a dark edge and a bright far side ----
var<private> tallD: f32; // height of the water at the spot that dewAt() found last (m)
var<private> slick: f32; // the surface that was hit last carries water that mirrors the side lights
/// Drop at lp on object k: slope of its surface (xyz, in the frame of the object) and how far out it was hit (w; 0 = none).
struct Dew { q: vec2f, sd: vec2f, odd: f32, tail: f32, e: vec3f }; // where in the drop (in radii), its shape, and the way it points
fn dewShape(j: u32, o: vec4f, v: vec4f, x: vec3f, n: vec3f, e2: vec3f) -> Dew {
  let t = clamp(min(length(v.xyz) * 3.0, 0.0118 / o.w - 1.0), 0.0, 0.9); /* no farther than the cells that are searched */ let y2 = normalize(e2 * 0.02 - (v.xyz - n * dot(v.xyz, n))); // the tail points back along its way
  return Dew(vec2f(dot(x, cross(y2, n)), dot(x, y2)) / o.w, unpack4x8snorm(j * 2654435761u).xy, smoothstep(0.002, 0.006, o.w) * 0.20, t, y2);
}
fn dewAt(k: u32, lp: vec3f, n: vec3f, up: vec3f) -> vec4f {
  let c0 = vec3i(floor(lp / DCELL - 0.5)); let hill = up - n * dot(up, n); let steep = length(hill); let e2 = normalize(hill + n.zxy * 1e-3); var h = 0.0; var id = 0u;
  for (var a = 0; a < 8; a++) { let s = dewSlot(k, c0 + vec3i(a & 1, (a >> 1) & 1, a >> 2)); let m = min(gBin[s], 15u);
    for (var i = 1u; i <= m; i++) { let j = gBin[s + i]; let o = gDrop[DEW0 + 2u * j]; if (o.w <= 0.0) { continue; } let x = lp - o.xyz; if (dot(x, x) > 5.5 * o.w * o.w) { continue; } let v = gDrop[DEW0 + 2u * j + 1u]; if (u32(v.w) != k) { continue; }
      let d = dewShape(j, o, v, x, n, e2); let z = o.w * dome(d.q, d.sd, d.odd, d.tail, 0.28 * steep); if (z > h) { h = z; id = j; } } }
  if (h <= 0.0) { return vec4f(0.0); } tallD = h; let o = gDrop[DEW0 + 2u * id]; let d = dewShape(id, o, gDrop[DEW0 + 2u * id + 1u], lp - o.xyz, n, e2); let e = 0.02; let c = h / o.w;
  return vec4f((cross(d.e, n) * (dome(d.q + vec2f(e, 0.0), d.sd, d.odd, d.tail, 0.28 * steep) - c) + d.e * (dome(d.q + vec2f(0.0, e), d.sd, d.odd, d.tail, 0.28 * steep) - c)) / e, 1.0 - c / 0.47);
}
/// swell() on the three planes of an object, blended by where the surface faces: value and slope.
fn swell3(p: vec3f, w: vec3f) -> vec4f {
  var r = vec4f(0.0); if (w.x > 0.02) { let s = swell(p.zy + 3.7) * w.x; r += vec4f(s.x, 0.0, s.z, s.y); } if (w.y > 0.02) { let s = swell(p.xz + 9.1) * w.y; r += vec4f(s.x, s.y, 0.0, s.z); } if (w.z > 0.02) { let s = swell(p.xy + 17.3) * w.z; r += vec4f(s.x, s.yz, 0.0); } return r;
}
/// Film of water on an object: slope (xyz) and whether there is any (w). It runs down in ridges and tears into fingers with a thick edge.
/// On what it wets, such as timber, it ends thin instead: no edge.
fn coat(p: vec3f, n: vec3f, up: vec3f, amt: f32, wets: bool) -> vec4f {
  if (amt < 0.05) { return vec4f(0.0); } let a = pow(abs(n), vec3f(4.0)); let w = a / (a.x + a.y + a.z); let y = dot(p, up); let q = p - up * y * 0.72; // everything is drawn out downhill
  let b1 = swell3(q * 14.0, w); let b2 = swell3(q * 37.0 + 2.1, w); let k = 0.5 + 0.8 * b1.x + 0.45 * b2.x - (1.25 - 1.5 * amt); if (k <= 0.0) { return vec4f(0.0); }
  var e = 0.8 * 14.0 * b1.yzw + 0.45 * 37.0 * b2.yzw; e -= up * dot(e, up) * 0.72; let l = max(length(e), 1.0); let d = select(clamp(k / l / 0.006, 0.0, 1.0), smoothstep(0.0, 0.7, k), wets); var g = e / l * select(1.5, 0.0, wets) * d * (1.0 - d);
  let ph = fract(V.time * 0.8 + vec2f(0.0, 0.5)); let r0 = swell3((q + up * 0.10 * ph.x) * 33.0, w).yzw; let r1 = swell3((q + up * 0.10 * ph.y) * 33.0 + 5.3, w).yzw; var r = mix(r0, r1, abs(1.0 - 2.0 * ph.x)); r -= up * dot(r, up) * 0.72; g += r * select(0.30 * amt * amt, 0.26 * amt, wets); // waves that run down it
  return vec4f(g - n * dot(g, n), select(smoothstep(0.0, 0.35, d), smoothstep(0.0, 1.1, k), wets));
}
/// Stream on an object, from its track tr: slope and cover. Only the crest of the track is drawn, for on plastic water draws together into a narrow
/// ridge that meets the surface at a steep angle. As it runs dry it breaks up into beads.
fn trickle(p: vec3f, n: vec3f, tr: vec4f) -> vec4f {
  let a = pow(abs(n), vec3f(4.0)); let w = a / (a.x + a.y + a.z); let apart = 1.0 - smoothstep(3.5e-4, 7.5e-4, tr.w); let m = swell3(p * 130.0, w); let s = 1.0 + 2.2 * apart * m.x; let h = tr.w * s - 2.8e-4; if (h <= 0.0) { return vec4f(0.0); }
  var g = 2.2 * (tr.xyz * s + tr.w * 2.2 * apart * 130.0 * m.yzw); g -= n * dot(g, n); let l = length(g); g *= min(1.0, 1.1 / max(l, 1e-4)); deep = max(deep, 2.2 * h); return vec4f(g, smoothstep(0.0, 5e-5, h));
}
/// Slope of the waves on a sheet of water that runs down object b at p, whose surface faces along n (all in the frame of the tank).
fn runny(p: vec3f, n: vec3f, b: Body) -> vec3f {
  let qi = qinv(b.q); let up = qrot(qi, vec3f(0.0, 1.0, 0.0)); let nl = qrot(qi, n); let steep = length(up - nl * dot(up, nl)); let lp = qrot(qi, p - b.pos.xyz); let a = pow(abs(nl), vec3f(4.0)); let w = a / (a.x + a.y + a.z); let q = lp - up * dot(lp, up) * 0.72;
  let ph = fract(V.time * 0.8 + vec2f(0.0, 0.5)); let r0 = swell3((q + up * 0.12 * ph.x) * 27.0, w).yzw; let r1 = swell3((q + up * 0.12 * ph.y) * 27.0 + 5.3, w).yzw; var g = mix(r0, r1, abs(1.0 - 2.0 * ph.x)); g -= up * dot(g, up) * 0.72; return qrot(b.q, (g - nl * dot(g, nl)) * 0.34 * steep);
}
