//#include parcel.wgsl
//#include sdf.wgsl
// Airborne water. Large droplets are ray-traced as tiny glass spheres (the sky appears upside down in them);
// drops near pixel size fall back to their average brightness. Both are stretched along their motion.
fn hash(x: u32) -> u32 { let s = x * 747796405u + 2891336453u; let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
var<private> seed: u32;
fn rnd() -> f32 { seed = hash(seed); return f32(seed >> 8u) / 16777216.0; }
/// Water thrown out together stays together: without drag, the velocity a drop would have had at time zero never changes in flight.
/// Noise over that velocity (0 to 1, mean about 0.5) picks out the same threads and clumps of drops for as long as they fly.
fn thrown(v: vec3f, g: vec3f, t: f32) -> f32 {
  let w = v - g * t; var r = 0.0; for (var o = 0; o < 2; o++) { let q = w * select(2.4, 6.5, o == 1); let i = vec3i(floor(q)); let f = fract(q); let u = f * f * (3.0 - 2.0 * f); var s = 0.0;
    for (var k = 0u; k < 8u; k++) { let c = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = i + vec3i(c); let x = mix(1.0 - u, u, vec3f(c)); s += x.x * x.y * x.z * f32(hash(bitcast<u32>(n.x) + hash(bitcast<u32>(n.y) + hash(bitcast<u32>(n.z) + u32(o) * 77u))) >> 8u) / 16777216.0; }
    r += s * select(0.6, 0.4, o == 1); } return r; }
/// How much of the water in this part of the splash is in big drops: 0.3 in the fine mist between the threads, 2.2 in them.
fn lump(v: vec3f) -> f32 { let n = smoothstep(0.32, 0.72, thrown(v, P.gravity.xyz, P.time)); return mix(0.3, 2.2, n * n); }
/// Drops belong to the threads and rims of the water around them: two steps uphill in its density (mean shift) put them there.
/// Lone drops stay where they are. q in cells.
fn onto(q0: vec3f, k: f32) -> vec3f {
  var q = q0; let n = vec3f(f32(NX), f32(NY), f32(NZ)); if (any(q < vec3f(0.0)) || any(q > n)) { return q; }
  for (var i = 0; i < 2; i++) { let s = textureSampleLevel(cohT, smp, q / n, 0.0); let w = s.w / P.w0; if (w < 0.02) { break; } q += s.xyz / s.w * 0.5 * k * smoothstep(0.02, 0.2, w) * (1.0 - smoothstep(0.9, 1.3, w)); } return q; }
struct VO { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) @interpolate(flat) c: vec4f, @location(2) @interpolate(flat) d: vec4f, @location(3) @interpolate(flat) ax: vec4f, @location(4) @interpolate(flat) v: vec4f };
/// One triangle around the drop: half as many corners as two. A drop is a line of `t` times its radius to either side, as thick as the drop, with round ends;
/// this is (within 1 %) the smallest triangle that holds it. x and y in radii. The rest is cut off in fs.
fn corner(vi: u32, t: f32) -> vec2f {
  let k = 1.7320508 + t; let j = vi % 3u; if (j == 2u) { return vec2f(0.0, (2.0 * t * k + k * k + 1.0) / (k * k - 1.0)); } return vec2f(select(-1.0, 1.0, j == 1u) * (t + k), -1.0);
}
//#if HALF
const LUMPS = 2u; const CHIP = 1.224; const LUMP = 0.492; const SHOWN = 16u; const FINE = 3u; /* as in grid.wgsl */ // phones: 16 drops for a parcel, two of them large, and 3 for a piece of spray. That is as many per litre as on the smallest size for computers, for parcels that hold 2.4 times as much
//#else
const LUMPS = 1u; const LUMP = 0.62; const SHOWN = 8u; const FINE = 1u;
//#endif
/// Light reaching a drop inside a cloud of drops: x sun visibility, y sky visibility, z local crowding.
fn thick(q: vec3f) -> f32 { // extinction per cell, inside the tank
  if (any(q < vec3f(0.0)) || q.x > f32(NX) || q.y > f32(NY) || q.z > f32(NZ)) { return 0.0; } return textureSampleLevel(mistTex, smp, q / vec3f(f32(NX), f32(NY), f32(NZ)), 0.0).x * 0.0122; }
fn thickO(q: vec3f) -> f32 { // and of water that left it
  let e = vec3f(f32(NX) * P.h + 2.56, 5.12, f32(NZ) * P.h + 2.56); let n = textureSampleLevel(cloudTex, smp, (q * P.h - vec3f(-1.28, -0.32, -1.28)) / e, 0.0).x; return n * 0.097 * P.h * P.h * P.h * 393216.0 / (e.x * e.y * e.z); }
fn cloud(q: vec3f) -> vec3f {
  let L = V.sun.xyz; let U = vec3f(0.0, 1.0, 0.0); let ts = thick(q + L * 2.0) * 3.0 + thick(q + L * 6.0) * 5.0 + thick(q + L * 14.0) * 9.0 + thickO(q + L * 5.0) * 8.0 + thickO(q + L * 14.0) * 12.0 + thickO(q + L * 32.0) * 22.0;
  let tu = thick(q + U * 3.0) * 5.0 + thick(q + U * 10.0) * 9.0 + thickO(q + U * 8.0) * 12.0; return vec3f(exp(-ts * 0.8), 0.25 + 0.75 * exp(-tu * 0.7), 1.0 - exp(-(thick(q) + thickO(q)) * 14.0));
}
/// One of the drops shown for a free particle, which stands for h^3 / 8 of water: offset in cells and radius in metres.
/// Where water flies in threads and clumps nearly all of it stays in one lump with specks around it. Between them it has been shattered:
/// a few specks are drawn, and the rest is too fine to see one by one. Air tears apart whatever is too large for its speed (Weber number 12).
fn piece(id: f32, k: u32, v: vec3f) -> vec4f {
  let u = u32(id * 16777215.0); var size = 0.0; if (k < LUMPS) { seed = hash(u * 8u + 5u); let kind = rnd(); let whole = smoothstep(0.42, 0.78, 0.62 * smoothstep(0.3, 0.7, thrown(v, P.gravity.xyz, P.time)) + 0.38 * kind); size = P.h * LUMP * pow(mix(0.05, 0.95, whole), 1.0 / 3.0); }
  seed = hash(u * 8u + k + 77u); let a = rnd(); var d = mix(0.0009, 0.006, a * a * a)
//#if HALF
    * CHIP;
//#else
    * sqrt(P.h / 0.0267);
//#endif
  if (k < LUMPS) { d = size; }
  d = min(d, 0.72 / max(dot(v, v), 1.0)); let th = rnd() * 6.2831853; let z = rnd() * 2.0 - 1.0; let far = select(mix(0.2, 1.3, rnd()), 0.35 * rnd(), k == 0u);
  let o = vec3f(sqrt(1.0 - z * z) * vec2f(cos(th), sin(th)), z) * far + v / max(length(v), 0.1) * (rnd() - 0.5) * select(1.6, 0.0, k == 0u); return vec4f(o, d * 0.5);
}
/// The picture behind a drop: where a ray that leaves it at w along d meets the scene T metres on, read from the last frame.
fn scene(w: vec3f, d: vec3f, T: f32, lod: f32, miss: vec3f) -> vec3f {
  let r = w + d * T - V.eye.xyz; let fz = dot(r, V.fwd.xyz); if (fz < 0.05) { return miss; }
  let uv = vec2f(dot(r, V.right.xyz) / dot(V.right.xyz, V.right.xyz), dot(r, V.up.xyz) / dot(V.up.xyz, V.up.xyz)) / fz * vec2f(0.5, -0.5) + 0.5; let e = smoothstep(vec2f(-0.02), vec2f(0.06), min(uv, 1.0 - uv));
  return mix(miss, min(textureSampleLevel(bloomD, smp, clamp(uv, vec2f(0.0), vec2f(1.0)), lod).rgb, vec3f(60.0)), e.x * e.y);
}
/// Billboard for a drop of radius rad (metres) at w moving with velocity v. Everything but place and uv is the same all over the triangle and taken from its first corner (flat): the others leave it out.
fn drop(w: vec3f, v: vec3f, rad: f32, alpha: f32, glass: f32, vi: u32) -> VO {
  var o: VO; o.pos = vec4f(9.0, 9.0, 0.0, 1.0); let r = w - V.eye.xyz; let fz = dot(r, V.fwd.xyz); if (fz < 0.05) { return o; }
  let rr = dot(V.right.xyz, V.right.xyz); let uu = dot(V.up.xyz, V.up.xyz); let c0 = vec2f(dot(r, V.right.xyz) / rr, dot(r, V.up.xyz) / uu) / fz;
  let r1 = r - v * 0.0022; /* shutter time in seconds */ let z1 = max(dot(r1, V.fwd.xyz), 0.05); let c1 = vec2f(dot(r1, V.right.xyz) / rr, dot(r1, V.up.xyz) / uu) / z1;
  let px = V.ores.zw * 2.0; let rp = rad / fz / vec2f(sqrt(rr), sqrt(uu)); let rs = max(rp, px * 0.62); let cov = rp.y / rs.y;
  let dp = (c1 - c0) / px; let l = length(dp); let ax = select(vec2f(1.0, 0.0), dp / max(l, 1e-4), l > 0.3); let ay = vec2f(-ax.y, ax.x); let s = rs / px; let len = s.y + l * 0.5 + 0.5;
  let c = corner(vi, len / s.y - 1.0) * s.y * (1.0 + 0.06 * smoothstep(1.2, 3.0, s.y)); /* large ones wobble, see fs */ let pp = (c0 + c1) * 0.5 + (ax * c.x + ay * c.y) * px; o.pos = vec4f(pp, 0.5, 1.0); o.uv = c / vec2f(len, s.y);
  if (vi % 3u != 0u) { return o; } let li = cloud(w / P.h);
  // average radiance of a drop: transmitted surroundings, forward-peaked sunlight, and the white of multiple scattering
  let mu = dot(normalize(r), V.sun.xyz); let hg = 0.51 / pow(1.49 - 1.4 * mu, 1.5) / 12.566; let up = max(vec3f(0.0), light[1].rgb * 0.282 + light[2].rgb * 0.4886); let sunl = light[0].rgb;
  let back = scene(w, vec3f(0.0), 0.0, 3.0, vec3f(0.0)) * 0.6; let E = up * 0.22 * li.y + max((sunl * V.sun.y + up) * 0.07 * li.y, back) + sunl * li.x * (hg + 0.085) + (sunl * mix(li.x, 0.35, 0.3) * 0.2 + up * 0.2 * li.y) * li.z; /* measured against photos of spray: lumps are full of small bubbles and as white as foam */
  let g = rnd(); let gl = mix(mix(0.4, 1.0, g) + 1.5 * pow(g, 9.0) + 0.25 * sin(P.time * mix(60.0, 170.0, rnd()) + g * 40.0), 0.95, 0.85 * li.z); // drops wobble and catch the light in turn; deep in a crowd they all glow alike
  o.c = vec4f(E * gl * mix(vec3f(1.0), vec3f(0.80, 0.66, 0.47), V.scat.w) /* drops of muddy water are tan */, min(cov * cov * 1.6, 1.0) * alpha); o.d = vec4f(length(r), s.y, glass + 4.0 * floor(g * 60.0), 0.35 + 0.65 * li.x); o.ax = vec4f(ax, ay); o.v = vec4f(normalize(r), l); return o;
}
fn env(d: vec3f, lod: f32) -> vec3f {
  if (d.y > 0.0) { return textureSampleLevel(skyTex, smpR, vec2f(atan2(d.z, d.x) / 6.2831853 + 0.5, acos(clamp(d.y, -1.0, 1.0)) / 3.14159265), max(lod + f32(firstLeadingBit(textureDimensions(skyTex).x)) - 12.0, 0.0)).rgb + light[0].rgb * exp((dot(d, V.sun.xyz) - 1.0) * 900.0) * 143.0; }
  let up = max(vec3f(0.0), light[1].rgb * 0.282095 + 0.488603 * light[2].rgb); return (light[0].rgb * V.sun.y + up) * mix(vec3f(0.115, 0.125, 0.122), vec3f(0.03, 0.05, 0.06), max(V.sea, V.wood)) * (1.0 - 0.85 * V.black) * mix(1.0, 0.55, -d.y);
}
/// Share of the pixel that is not hidden behind the traced scene, which has fewer pixels and a sub-pixel offset.
fn seen(p: vec2f, d: f32) -> f32 {
  let q = p * V.ores.zw * V.res.xy - V.jit.xy - 0.5; let b = floor(q); let f = q - b; let m = vec2i(V.res.xy) - 1; var s = 0.0;
  for (var k = 0; k < 4; k++) { let o = vec2i(k & 1, k >> 1); let w = mix(1.0 - f, f, vec2f(o)); s += w.x * w.y * step(d, textureLoad(tDepth, clamp(vec2i(b) + o, vec2i(0), m), 0).x); }
  return s;
}
@fragment fn fs(i: VO) -> @location(0) vec4f {
  // drops of more than a few millimetres are never round: they wobble between flat and long, with a lobe or two
  let id = floor(i.d.z / 4.0); let glass = i.d.z - 4.0 * id; let bigd = smoothstep(1.2, 3.0, i.d.y); var uv = i.uv;
  if (bigd > 0.0) { let th = atan2(uv.y, uv.x); let ph = id * 2.399 + P.time * (9.0 + id * 0.6); uv /= 1.0 - bigd * (0.17 + 0.17 * sin(2.0 * th + ph) * sin(ph * 0.7) + 0.06 * sin(3.0 * th + id)); }
  let r2 = dot(uv, uv); if (abs(uv.y) >= 1.0 || any(abs(i.uv) > vec2f(1.0))) { discard; return vec4f(0.0); } // more than half of all pixels end here, and some cards would go on in spite of the discard
  let big = smoothstep(1.7, 3.8, i.d.y); 
  // Motion blur: the share of the shutter time for which the moving ball covers this pixel.
  let R = i.d.y; let L = i.v.w; let x = uv.x * (R + L * 0.5 + 0.5); let y = uv.y * R; let w = sqrt(max(R * R - y * y, 0.0));
  let lap = max(min(x + L * 0.5 + 0.5, w) - max(x - L * 0.5 - 0.5, -w), 0.0) / (L + 1.0); var a = i.c.a * min(lap, 1.0) * mix(smoothstep(1.0, 0.2, abs(uv.y)), 1.0, big); if (a < 0.004) { discard; return vec4f(0.0); }
  a *= seen(i.pos.xy, i.d.x); if (a < 0.004) { discard; return vec4f(0.0); } var c = i.c.rgb;
  if (big > 0.0) {
    let q = i.ax.xy * uv.x + i.ax.zw * uv.y; let n = normalize(normalize(V.right.xyz) * q.x + normalize(V.up.xyz) * q.y - i.v.xyz * sqrt(max(1.0 - r2, 0.0)));
    let ci = max(-dot(i.v.xyz, n), 0.0); let F = 0.02 + 0.98 * pow(1.0 - ci, 5.0); let d1 = refract(i.v.xyz, n, 1.0 / 1.333); let n2 = normalize(n - 2.0 * dot(n, d1) * d1); var d2 = refract(d1, -n2, 1.333); if (dot(d2, d2) < 0.5) { d2 = d1; }
    // a drop is a small strong lens: it shows what is behind it, upside down and wide
    let w0 = V.eye.xyz + i.v.xyz * i.d.x; let bd = textureLoad(tDepth, clamp(vec2i(i.pos.xy * V.ores.zw * V.res.xy), vec2i(0), vec2i(V.res.xy) - 1), 0).x; let T = clamp(bd - i.d.x, 0.03, 2.5);
    let lod = clamp(log2(T * 1.2 / i.d.x * V.ores.y * 0.5 / length(V.up.xyz) / R) - 1.0, 0.0, 5.0); let sky = env(d2, 3.0) * i.d.w; let through = mix(scene(w0, d2, T, lod, sky), sky, smoothstep(0.0, 0.3, d2.y));
    c = mix(c, min(through * (1.0 - F) + env(reflect(i.v.xyz, n), 3.0) * F * i.d.w, vec3f(600.0)), big * glass);
  }
  return vec4f(c * a, a);
}
//#kernel draw
//#use V:u P:u wpos:r wvel:r flyIdx:r tDepth:t light:u skyTex:t smpR:s mistTex:t cloudTex:t bloomD:t cohT:t smp:s
@vertex fn vs(@builtin(vertex_index) vi: u32) -> VO {
  let i = flyIdx[vi / (3u * FINE)]; let q = wpos[i]; let v = wvel[i]; seed = hash(i); if (q.w <= 0.0) { var o: VO; o.pos = vec4f(9.0, 9.0, 0.0, 1.0); return o; }
  var p = q.xyz; var u = v.w;
//#if HALF
  let k = vi / 3u % FINE; if (k > 0u) { seed = hash(i * 4u + k); let z = rnd() * 2.0 - 1.0; let th = rnd() * 6.2831853; p += vec3f(sqrt(1.0 - z * z) * vec2f(cos(th), sin(th)), z) * mix(0.2, 1.2, rnd()) + v.xyz / max(length(v.xyz), 0.1) * (rnd() - 0.5) * 1.6; u = rnd();
    let e = vec2f(f32(NX), f32(NZ)) - 0.05; if (q.y < P.rim && all(q.xz > vec2f(0.0)) && all(q.xz < e + 0.05)) { p = vec3f(clamp(p.x, 0.05, e.x), p.y, clamp(p.z, 0.05, e.y)); } } // held by the glass
//#endif
  return drop(onto(p, 0.8) * P.h, v.xyz, mix(0.0009, 0.0042, u * u * u) * lump(v.xyz), 0.85 * smoothstep(0.0, 0.3, q.w), 0.75, vi);
}
//#kernel drops
//#use V:u P:u pos:r vel:r dropIdx:r tDepth:t light:u skyTex:t smpR:s mistTex:t cloudTex:t bloomD:t cohT:t smp:s
// Simulation particles that broke away from the bulk: each stands for h^3/8 of water, shown as eight droplets (phones: 16).
@vertex fn vs(@builtin(vertex_index) vi: u32) -> VO {
  let e = dropIdx[vi / (3u * SHOWN)]; let i = e & 0xffffffu; let p = vec4f(place(pos[i]), f32(pos[i].y >> 26u) / 64.0); let v = speed(vel[i]).xyz;
  let c = piece(p.w, vi / 3u % SHOWN, v); return drop(onto(p.xyz + c.xyz, 0.9) * P.h, v, c.w, f32(e >> 24u) / 255.0, 1.0, vi);
}
//#kernel spill
//#use V:u P:u outP:r outSee:r tDepth:t light:u skyTex:t smpR:s mistTex:t cloudTex:t bloomD:t cohT:t smp:s
// The same droplets once they have left the tank; splashes off the ground are single small drops.
@vertex fn vs(@builtin(vertex_index) vi: u32) -> VO {
  let e = outSee[vi / (3u * SHOWN)]; let i = e & 0xfffffu; let q = outP[i * 2u]; let v = outP[i * 2u + 1u]; let k = vi / 3u % SHOWN; if (q.w <= 0.0 /* glass.spat took it since */ || (v.w < 0.5 && k > 0u)) { var o: VO; o.pos = vec4f(9.0, 9.0, 0.0, 1.0); return o; }
  let fresh = clamp(v.w - 1.0, 0.0, 1.0); let c = piece(fract(q.w), k, v.xyz);
  var d = drop(onto(q.xyz / P.h + c.xyz, 0.9) * P.h, v.xyz, c.w * select(1.0 + fresh * 1.5, 0.35 + v.w, v.w < 0.5), f32(e >> 20u) / 4095.0, 1.0, vi); if (vi % 3u != 0u) { return d; }
  // water that has just crossed the rim is still clear and takes the colour of the water below it
  let up = max(vec3f(0.0), light[1].rgb * 0.282 + light[2].rgb * 0.4886); let body = (light[0].rgb * V.sun.y + up) * (0.09 * exp(-V.absorb.rgb * 1.6) + V.scat.rgb * 0.6);
  let f = smoothstep(0.0, 0.85, fresh); d.c = vec4f(mix(d.c.rgb, body, f * 0.85), d.c.a * mix(1.0, 0.45, f)); return d;
}
