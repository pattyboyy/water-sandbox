// Stone, dry and wet. Wet stone is dark and strongly coloured, since light that enters the water film is thrown back
// into the stone again and again before it gets out. The film itself is a second, smooth surface on top of the rough
// one: a full sheet where much water runs, single winding streams while it drains, only a dull gleam once it is damp.
/// Noise on the three planes of the tank, blended by how the surface faces them.
fn tri(p: vec3f, s: f32, w: vec3f, l: f32) -> vec4f {
  var c = vec4f(0.0); if (w.x > 0.02) { c += nz(p.zy * s, l) * w.x; } if (w.y > 0.02) { c += nz(p.xz * s + 0.37, l) * w.y; } if (w.z > 0.02) { c += nz(p.xy * s + 0.71, l) * w.z; } return c;
}
/// Running water on a steep face: u across, y up. Slope of its waves (x across, y up) and how much of it is water (z).
fn stream(u0: f32, y: f32, amt: f32, l: f32) -> vec3f {
  let m = nz(vec2f(u0 * 0.45, y * 0.55), max(l - 1.5, 0.0)); let u = u0 + (m.r - 0.5) * 0.11; let t = V.time;
  let bed = 0.5 + 0.34 * swell(vec2f(u * 13.0, y * 6.0)).x + 0.17 * swell(vec2f(u * 34.0, y * 17.0)).x; // where the stone gathers the water: stays put
  let c = smoothstep(0.0, 0.34, amt * 0.75 - (0.70 - bed)); if (c <= 0.0) { return vec3f(0.0); } // it ends thin: no rim
  // Broad waves travelling down the film; single streams are simulated (cling.wgsl).
  let a = swell(vec2f(u * 26.0, (y + 0.30 * t) * 17.0)).yz * vec2f(26.0, 17.0); var g = 0.35 * a; if (l < 2.6) { g += 0.25 * swell(vec2f(u * 41.0 + 5.3, (y + 0.22 * t) * 34.0)).yz * vec2f(41.0, 34.0); }
  return vec3f(0.9 * c * g, c);
}
/// The same on flatter stone, where it creeps downhill along d in short overlapping strokes.
fn creep(q: vec2f, d: vec2f, amt: f32, l: f32) -> vec2f {
  let ph = fract(V.time * 0.9 + vec2f(0.0, 0.5)); let k = d * 0.16;
  let a = nz((q - k * ph.x) * 1.5, l).r; let b = nz((q - k * ph.y) * 1.5 + 0.43, l).r; let run = mix(a, b, abs(1.0 - 2.0 * ph.x)) - 0.5;
  let bed = nz(q * 0.9 + 0.13, max(l - 1.0, 0.0)).r; let c = smoothstep(0.0, 0.16, amt * 0.62 - (0.70 - bed)); return vec2f(c * (0.6 + 0.9 * run), c);
}
/// Slope of the running film along the surface with normal n0, as a vector lying in it. Only ridges the picture can hold:
/// finer ones flash for a single frame and are lost in the temporal filter, so they widen the glint instead (V.sheen).
fn filmTilt(p: vec3f, n0: vec3f, amt: f32, fw: f32, on: ptr<function, f32>) -> vec3f {
  let q = pow(abs(n0), vec3f(4.0)); let w = q / (q.x + q.y + q.z); let l = max(log2(fw * 1024.0) - 0.5, V.fine); let d = n0.xz / max(length(n0.xz), 0.05); var g = vec3f(0.0); var f = 0.0;
  if (w.x > 0.02) { let s = stream(p.z, p.y, amt, l) * w.x; g += vec3f(0.0, s.y, s.x); f += s.z; } if (w.z > 0.02) { let s = stream(p.x + 0.31, p.y, amt, l) * w.z; g += vec3f(s.x, s.y, 0.0); f += s.z; }
  if (w.y > 0.02) { let e = max(0.003, fw); let s = creep(p.xz, d, amt, l); f += s.y * w.y; if (s.y > 0.0) { g += vec3f(creep(p.xz + vec2f(e, 0.0), d, amt, l).x - s.x, 0.0, creep(p.xz + vec2f(0.0, e), d, amt, l).x - s.x) * (w.y / e); } }
  *on = f; return (g - n0 * dot(g, n0)) * V.film;
}
/// Water a few centimetres deep that runs over stone is never smooth: it carries the same ridges and waves as the film.
var<private> lamps: f32 = 1.0; // how much of the soft lights (strips) shows: level water mirrors the dark above it, on the stone as in the pool
var<private> glint: f32 = 2500.0; // sharpness of the sun's mirror image on the water that was hit last
fn shallow(p: vec3f, n: vec3f, fw: f32) -> vec3f {
  glint = 2500.0; lamps = 1.0;
  if (V.hasSolid == 0u || V.metal > 0.5) { return n; } let run = smoothstep(0.004, 0.05, 1.0 - n.y); if (run <= 0.0) { return n; }
  let k = run * smoothstep(0.055, 0.015, solidAt(p)); if (k < 0.02) { return n; } var on = 0.0; lamps = smoothstep(0.03, 0.22, 1.0 - n.y); glint = mix(2500.0, 0.25 / (V.sheen * V.sheen), k * lamps); /* water that rests on a ledge is a clear mirror; only where it races down is it rough */ return normalize(n - filmTilt(p, n, 1.0, fw, &on) * k);
}
/// Water that runs or has run at p (cling.wgsl), on stone (on = 0) or on object on - 1, there in its own frame: slope (xyz) and depth (w, m) of the tracks.
var<private> trA: vec4i; var<private> trB: vec4i; /* where the eight blocks around it are kept, -1 = not at all */ var<private> deep: f32; /* m of water */ var<private> soaked: f32; // how dark the stone is under and beside a track
fn trackAt(b: vec3i, on: u32) -> i32 {
  let k = trackKey(b, on); let q = (vec4u(hash(k)) + vec4u(0u, 1u, 2u, 3u)) & vec4u(TBN - 1u); let e = vec4u(gBin[TKEY + q.x], gBin[TKEY + q.y], gBin[TKEY + q.z], gBin[TKEY + q.w]) == vec4u(k); return select(-1, i32(select(select(select(q.w, q.z, e.z), q.y, e.y), q.x, e.x)), any(e));
}
fn trackVal(c: vec3i, b0: vec3i) -> f32 {
  let b = trackCell(c); let o = b - b0; let q = select(trA, trB, o.z > 0); let e = select(q.xy, q.zw, o.y > 0); let s = select(e.x, e.y, o.x > 0); if (s < 0) { return 0.0; } return f32(gBin[TVAL + u32(s) * 64u + trackIn(c, b)]) * TU;
}
fn spline(d: vec2f) -> vec4f { let a = 1.5 - abs(d); let n = a > vec2f(1.0); return vec4f(select(0.5 * a * a, 0.75 - d * d, n), select(-sign(d) * a, -2.0 * d, n)); } // quadratic B-spline at a distance of d cells: value, slope
fn tracks(p: vec3f, on: u32) -> vec4f {
  soaked = 0.0; let u = p / TV; let c = floor(u); let b0 = trackCell(vec3i(c) - 1); let two = trackCell(vec3i(c) + 1) != b0; // the 27 cells around p lie in one to eight blocks. Where no water has run there are none
  trA = vec4i(trackAt(b0, on), trackAt(b0 + vec3i(1, 0, 0), on), trackAt(b0 + vec3i(0, 1, 0), on), trackAt(b0 + vec3i(1, 1, 0), on)); trB = vec4i(trackAt(b0 + vec3i(0, 0, 1), on), trackAt(b0 + vec3i(1, 0, 1), on), trackAt(b0 + vec3i(0, 1, 1), on), trackAt(b0 + vec3i(1, 1, 1), on));
  let ok = (two.xxxx | vec4<bool>(true, false, true, false)) & (two.yyyy | vec4<bool>(true, true, false, false)); trA = select(vec4i(-1), trA, ok); trB = select(vec4i(-1), trB, ok & two.zzzz);
  if (all(max(trA, trB) < vec4i(0))) { return vec4f(0.0); } var h = 0.0; var g = vec3f(0.0); let f = u - c - 0.5; // quadratic B-splines: value and slope are smooth across cells
  for (var z = 0; z < 3; z++) { for (var y = 0; y < 3; y++) { let v = spline(f.yz - vec2f(f32(y - 1), f32(z - 1))); let wy = v.x; let wz = v.y; let dy = v.z; let dz = v.w;
    let o = vec3i(c) + vec3i(-1, y - 1, z - 1); let t = vec3f(trackVal(o, b0), trackVal(o + vec3i(1, 0, 0), b0), trackVal(o + vec3i(2, 0, 0), b0)); let wx = vec3f(0.5 * (0.5 - f.x) * (0.5 - f.x), 0.75 - f.x * f.x, 0.5 * (0.5 + f.x) * (0.5 + f.x)); let dx = vec3f(f.x - 0.5, -2.0 * f.x, f.x + 0.5); let a = dot(t, wx); h += a * wy * wz; soaked += dot(min(t * 1e5, vec3f(1.0)), wx) * wy * wz; g += vec3f(dot(t, dx) * wy * wz, a * dy * wz, a * wy * dz); } }
  return vec4f(g / TV, h);
}
/// Streams on stone: slope of their surface (xyz) and whether there is water at p (w). The tracks tr give the bed that is always filled, the drops the swellings that run down it.
fn brook(p: vec3f, n: vec3f, tr: vec4f) -> vec4f {
  if (soaked <= 0.0) { return vec4f(0.0); } var g = tr.xyz; var h = tr.w; let c0 = vec3i(floor(p / DCELL - 0.5)); // drops run in tracks only
  for (var a = 0; a < 8; a++) { let s = dewSlot(STONE, c0 + vec3i(a & 1, (a >> 1) & 1, a >> 2)); let m = min(gBin[s], 15u);
    for (var i = 1u; i <= m; i++) { let j = gBin[s + i]; let o = gDrop[DEW0 + 2u * j]; if (o.w <= 0.0) { continue; } let x = p - o.xyz; let R = min(1.1 * o.w + 0.001, 0.0080); if (dot(x, x) > 4.0 * R * R) { continue; } let v = gDrop[DEW0 + 2u * j + 1u]; if (u32(v.w) != STONE) { continue; }
      let sp = length(v.xyz); let e = v.xyz / max(sp, 1e-5); let long = min(1.2 + sp * 7.0, 0.0138 / R); // no farther than the cells that are searched
      let y = x - e * dot(x, e) * (1.0 - 1.0 / long); let q = 1.0 - dot(y, y) / (R * R); if (q <= 0.0) { continue; } // drawn out along its way
      h += 0.26 * o.w * q * q; g -= 1.04 * o.w * q / (R * R) * (y - e * dot(y, e) * (1.0 - 1.0 / long)); } }
  deep = h; let on = smoothstep(2e-5, 3e-4, h); return vec4f((g - n * dot(g, n)) * on, on);
}
/// Share of light a wet surface sends back: some of it is caught between film and stone (Lekner and Dorf 1988).
fn wetAlb(a: vec3f) -> vec3f { let s = 1.3 * pow(a, vec3f(1.6)); return 0.5 * s / (1.0 - 0.5 * s); }
/// lite 1: under water, no film to draw. 2: seen in a mirror, where only its colour counts.
var<private> pooled: f32 = 0.0; // how much of the pixel is the surface of a puddle, and how deep the water is there (m)
var<private> poolD: f32 = 0.0; /* 1 at its raised edge */ var<private> poolE: f32 = 0.0; var<private> lookD: vec3f; // the ray that looks at the stone
/// Slope that falling drops leave on a puddle: rings that spread at 16 cm/s and fade, from new places all the time.
fn rings(x: vec2f, much: f32) -> vec2f {
  let G = 0.07; let c0 = vec2i(floor(x / G)); var g = vec2f(0.0);
  for (var k = 0; k < 9; k++) { let c = c0 + vec2i(k % 3 - 1, k / 3 - 1); let t = V.time / 0.9 + hsh(c.x, c.y * 7 + 3); let n = i32(floor(t)); let age = (t - f32(n)) * 0.9; if (hsh(c.x * 31 + n, c.y * 17 - n) + 0.5 > much) { continue; }
    let d = x - (vec2f(c) + 0.5 + 0.9 * vec2f(hsh(c.x + 91 * n, c.y), hsh(c.y - 57 * n, c.x))) * G; let r = length(d); let w = r - 0.16 * age; let e = w / 0.007; g += d / max(r, 1e-4) * exp(-e * e - age * 3.0) * sin(w * 620.0) * 0.30 * smoothstep(0.0, 0.004, r); }
  return g;
}
/// Depth of the puddle over the stone at p (m, below 0 = above its edge), slope of the depth (yz), how restless it is.
fn puddleAt(p: vec3f, n0: vec3f) -> vec4f {
  if (n0.y < 0.10 || textureSampleLevel(pudTex, smp, p.xz / V.L.xz, 0.0).z <= 0.0) { return vec4f(-1.0, 0.0, 0.0, 0.0); } let x = p.xz / V.L.xz * vec2f(textureDimensions(pudTex)); let c = floor(x); let f = x - c; let w = array<vec2f, 3>(0.5 * (1.0 - f) * (1.0 - f), 0.75 - (f - 0.5) * (f - 0.5), 0.5 * f * f);
  var in_ = 0.0; var lv = 0.0; var rest = 0.0; var hgt = p.y; for (var k = 0; k < 9; k++) { let t = textureLoad(pudTex, vec2i(c) + vec2i(k % 3 - 1, k / 3 - 1), 0); if (t.z + t.w <= 0.0) { continue; } in_ += w[k % 3].x * w[k / 3].y; if (k == 4 || lv == 0.0) { lv = t.z + t.w; rest = t.y; } if (k == 4) { hgt = lv - t.x; } }
  if (in_ <= 0.0 || abs(hgt - p.y) > 0.06 || abs(lv - p.y) > 0.5) { return vec4f(-1.0, 0.0, 0.0, 0.0); } var d = lv - p.y; // one level for the whole hollow, so the depth is exact against the stone that is drawn
  if (in_ < 0.999) { d = min(d, (in_ - 0.74) * select(0.006, 0.003 / (1.0 - in_), in_ > 0.74)); } // where it runs over it ends in a smooth line
  return vec4f(d, n0.xz / n0.y, rest);
}
/// Calm simulated water in a hollow, met at p in front of the stone at s, is left to the puddle: two surfaces a few millimetres apart would hide its edge.
fn inPuddle(p: vec3f, s: vec3f) -> bool {
  let size = vec2f(textureDimensions(pudTex)); let a = textureLoad(pudTex, vec2i(s.xz / V.L.xz * size), 0); let b = textureLoad(pudTex, vec2i(p.xz / V.L.xz * size), 0); let l = a.z + a.w;
  return l > 0.0 && abs(l - a.x - s.y) < 0.06 && s.y < l && p.y < l + 0.006 && (b.z == 0.0 || abs(b.z + b.w - l) < 0.001);
}
/// Slope of the surface of a puddle: level, with ripples while something falls in, and climbing at its edge.
fn puddleTilt(x: vec2f, pu: vec4f, fw: f32) -> vec2f {
  let sl = max(length(pu.yz), 1e-3); let lam = max(0.0027, 0.9 * fw); let near = exp(-max(pu.x, 0.0) / sl / lam); let t = V.time; poolE = near;
  var g = pu.yz / sl * 1.1 * near * (0.0027 / lam); let fine = smoothstep(0.0035, 0.0015, fw); if (fine > 0.0 && pu.w > 0.02) { g += rings(x, 0.7 * pu.w) * fine; } // what is finer than a pixel is left out
  return g + smoothstep(0.008, 0.003, fw) * (0.002 + 0.03 * pu.w) * (swell(x * 55.0 + vec2f(2.1, 1.3) * t).yz + swell(x.yx * 83.0 - vec2f(1.7, 2.3) * t).zy);
}
/// Simulated water that lies in a hollow has the same level as the puddle around it: normal n of the water at p, levelled.
fn levelled(p: vec3f, n: vec3f, fw: f32) -> vec3f {
  if (V.hasSolid == 0u || V.metal > 0.5 || n.y < 0.2 || fw > 0.02) { return n; } let a = textureSampleLevel(pudTex, smp, p.xz / V.L.xz, 0.0); if (a.x <= 0.0) { return n; }
  let e = textureLoad(pudTex, vec2i(p.xz / V.L.xz * vec2f(textureDimensions(pudTex))), 0); let k = smoothstep(0.012, 0.003, p.y - e.z - e.w) * smoothstep(0.0, 0.006, a.x); if (k <= 0.0) { return n; } let g = puddleTilt(p.xz, vec4f(a.x, 0.1, 0.0, a.y), fw); return normalize(mix(n, normalize(vec3f(g.x, 1.0, g.y)), k));
}
fn stone(p0: vec3f, n0: vec3f, fw: f32, lite: i32, tr: vec4f) -> Mat {
  var p = p0; var pu = vec4f(-1.0, 0.0, 0.0, 0.0); if (lite == 0) { pu = puddleAt(p, n0); if (pu.x > 0.0) { let r = refract(lookD, vec3f(0.0, 1.0, 0.0), 0.75); p += vec3f(r.x / -min(r.y, -0.2) - lookD.x / -min(lookD.y, -0.2), 0.0, r.z / -min(r.y, -0.2) - lookD.z / -min(lookD.y, -0.2)) * pu.x; } } // the bottom looks raised
  let q = pow(abs(n0), vec3f(4.0)); let w = q / (q.x + q.y + q.z); let lod = max(log2(fw * 1024.0) - 0.5, 0.0);
  let b = tri(p, 0.21, w, max(lod - 2.0, 0.0)); let far = lite > 1 || lod > 3.5; var cc = vec4f(0.49, 0.44, 1.0, 0.47); if (!far) { cc = tri(p, 2.6, w, lod + 1.7); let q2 = vec3f(0.81 * p.x - 0.59 * p.y, 0.59 * p.x + 0.81 * p.y, p.z + 0.5 * p.y); cc.g = 0.44 + 0.72 * (cc.g + tri(q2, 4.3, w, lod + 2.4).g - 0.88); /* two turned layers: no grid to be seen */ if (fw < 0.0016) { cc.g += 0.55 * smoothstep(0.0016, 0.0007, fw) * (tri(q2.zxy, 13.0, w, lod + 3.6).g - 0.44); } /* close up the edges of the specks need detail of their own */ } let c = cc.r; // the finest grain is below a pixel from afar
  let a = tri(p + (cc.arg - 0.47) * 0.035, 0.8, w, lod); // shifted a little, so that cracks and stains have jagged edges
  // Three kinds of stone run into each other; pale mineral veins cross them.
  let strata = 0.5 + 0.5 * sin(p.y * 34.0 + b.r * 22.0); let kind = smoothstep(0.36, 0.60, b.a + 0.25 * (a.r - 0.5));
  var alb = mix(vec3f(0.190, 0.187, 0.178), vec3f(0.400, 0.268, 0.142), kind); alb = mix(alb, vec3f(0.44, 0.375, 0.275), 0.7 * smoothstep(0.54, 0.78, a.r + 0.16 * strata)); alb = mix(alb, vec3f(0.33, 0.135, 0.060), 0.55 * smoothstep(0.56, 0.72, b.r + 0.3 * (c - 0.49)) * kind); // rust
  alb = mix(alb, alb * vec3f(0.30, 0.31, 0.34), 0.70 * smoothstep(0.39, 0.26, cc.g + 0.55 * (a.r - 0.49) + 0.35 * (b.g - 0.44))); alb = mix(alb, alb * 0.6 + vec3f(0.235, 0.215, 0.185), 0.65 * smoothstep(0.50, 0.63, cc.g + 0.45 * (a.g - 0.44))); // dark and pale minerals, in clusters
  alb *= (0.50 + 0.95 * a.g * mix(1.0, 2.0 * c, 0.6)) * (1.0 - 0.72 * smoothstep(0.25, 0.95, 1.0 - a.b) * smoothstep(0.50, 0.66, a.a + 0.5 * (c - 0.49))); /* cracks come and go */ let vq = dot(p, vec3f(1.9, 2.6, -1.3)) + 1.1 * (b.r - 0.49) + 0.10 * (a.r - 0.49); /* veins fill old cracks: long, nearly straight, in one direction */ let vein = smoothstep(0.011 + fw * 3.4, 0.003, abs(vq - floor(vq) - 0.5) + 0.016 * (0.5 - a.g)) * smoothstep(0.46, 0.58, b.a + 0.3 * (a.a - 0.47)) * smoothstep(0.02, 0.004, fw); alb = mix(alb, vec3f(0.60, 0.565, 0.50) * (0.75 + 0.5 * a.g), 0.75 * vein); alb *= V.solidTint.rgb;
  var n = n0; for (var k = 0; k < select(2, 1, far); k++) { let s = select(0.8, 2.6, k == 1); let g = select(3.5, 2.6, k == 1); let l = select(lod, lod + 1.7, k == 1);
    if (w.y > 0.02) { n = bump(n, p.xz + select(vec2f(0.0), vec2f(0.37), k == 1), s, g * w.y, l, vec3f(1, 0, 0), vec3f(0, 0, 1)); } if (w.x > 0.02) { n = bump(n, p.zy, s, g * w.x, l, vec3f(0, 0, 1), vec3f(0, 1, 0)); } if (w.z > 0.02) { n = bump(n, p.xy, s, g * w.z, l, vec3f(1, 0, 0), vec3f(0, 1, 0)); } }
  var m = Mat(alb, n, 0.6, 0.04, 0.0, n);
  if (any(p.xz < vec2f(0.002)) || any(p.xz > V.L.xz - 0.002)) { return m; } // sectioned faces stay dry
  var off = vec3f((b.r - 0.5) * 0.16, (b.g - 0.5) * 0.22 + (a.g - 0.5) * 0.02, (b.a - 0.5) * 0.16); off -= n0 * dot(off, n0); // the cells of the simulation must not show in the edge of the wet part
  let d = textureSampleLevel(dampTex, smp, (p + n0 * V.h * 0.4 + off) / V.L.xyz, 0.0).xy; let flow = textureSampleLevel(dampTex, smp, (p + n0 * V.h * 0.4 + (off - vec3f(0.0, (a.g - 0.5) * 0.02, 0.0))) / V.L.xyz, 0.0).x; // running water does not follow the grain
  var bk = vec4f(0.0); if (soaked > 0.0) { bk = brook(p, n0, tr); }
  var wet = max(smoothstep(0.2, 0.55, d.y + 0.9 * (a.g - 0.45) * d.y * (1.0 - d.y)), smoothstep(0.12, 0.62, soaked + 0.9 * (a.g - 0.45) * soaked * (1.0 - soaked))); wet = max(wet, smoothstep(-0.005, -0.001, pu.x + 0.004 * (a.g - 0.45))); m.alb = mix(alb, wetAlb(alb), wet); if (wet <= 0.0 || lite > 0) { return m; }
  m.rough = mix(0.6, 0.30, wet); m.refl = 0.55 * wet; m.f0 = 0.03; m.nr = normalize(mix(n, n0, 0.35 * wet));
  if (pu.x > 0.0) { // a puddle: level and smooth, it climbs a little at its edge, and drops that fall in make rings
    let sl = max(length(pu.yz), 1e-3); let cov = clamp(pu.x / (sl * max(fw, 0.0006)), 0.0, 1.0); let g = puddleTilt(p0.xz, pu, fw);
    let k = V.absorb.rgb + V.scat.rgb; let a1 = exp(-2.2 * k * pu.x); let wa = m.alb * a1 + 0.35 * V.scat.rgb / k * (1.0 - a1);
    pooled = cov; poolD = pu.x; m.alb = mix(m.alb, wa, cov); m.nr = normalize(mix(m.nr, normalize(vec3f(g.x, 1.0, g.y)), cov)); m.refl = mix(m.refl, 1.0, cov); m.f0 = mix(m.f0, 0.02, cov); m.rough = mix(m.rough, 0.03, cov); if (cov >= 1.0) { return m; }
  }
  let amt = clamp(flow, 0.0, 1.0) * (1.0 - pooled); if (amt < 0.03 && bk.w <= 0.0) { return m; }
  var on = 0.0; let tilt = filmTilt(p, n0, amt, fw, &on);
  if (on > 0.01) { // the film follows the coarse shape of the stone and evens out the grain; ripples too small to resolve widen the glint
    m.nr = normalize(mix(m.nr, normalize(mix(n, n0, 0.93) - tilt), on)); m.refl = mix(m.refl, 1.0, on); m.f0 = mix(m.f0, 0.02, on); m.rough = mix(m.rough, 0.22, on);
  }
  if (bk.w > 0.0) { // a stream is a lens: it gathers the light in the middle and leaves its edges dark
    m.alb = mix(m.alb, wetAlb(alb) * (1.0 + 0.6 * smoothstep(4e-4, 1.6e-3, deep) - 0.95 * smoothstep(0.08, 0.60, length(bk.xyz))), bk.w); m.n = normalize(mix(m.n, normalize(n0 + bk.xyz * 0.35), 0.7 * bk.w)); m.nr = normalize(mix(m.nr, normalize(mix(n, n0, 0.9) - bk.xyz), bk.w)); m.refl = mix(m.refl, 1.0, bk.w); m.f0 = mix(m.f0, 0.02, bk.w); m.rough = mix(m.rough, 0.10, bk.w); }
  return m;
}
