//#include grid.wgsl
//#include pane.wgsl
// Secondary particles after Ihmsen et al. 2012: spray (ballistic), foam (rides the surface) and
// bubbles (buoyant). wpos = position + life in seconds, wvel = velocity + random size.
const FN = vec3i(NX * 2, NY * 2, NZ * 2);
//#kernel spawn
//#use P:u CT:r idle:r:u32 pos:r vel:r aff:r phiTex:t smp:s wpos:rw wvel:rw WH:a
fn ph(q: vec3f) -> f32 { return textureSampleLevel(phiTex, smp, vec3f(q.x, select(q.y, min(q.y, Nf.y - 4.0), P.open > 0u), q.z) / Nf, 0.0).x; }
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) w: vec3u) {
  let i = g.x; if ((idle[w.x] & 1u) != 0u || i >= CT[0]) { return; }
  let v = speed(vel[i]); let sp2 = dot(v.xyz, v.xyz); let ek = smoothstep(P.foamE.x, P.foamE.y, 0.5 * sp2); if (ek <= 0.0 || gone(pos[i])) { return; } let p = place(pos[i]);
  let q = aff[i]; let a = unpack2x16float(q.x); let b = unpack2x16float(q.y); let c = unpack2x16float(q.z); let d = unpack2x16float(q.w);
  let shear = sqrt(dot(a, a) + dot(b, b) + dot(c, c) + dot(d, d) + v.w * v.w) / P.h; // velocity gradient, 1/s
  let ita = smoothstep(P.foamE.z, P.foamE.w, shear); let fold = smoothstep(6.0, 40.0, shear); let fall = smoothstep(1.6, 3.6, -v.y); let rate = 0.5 * P.frameDt * P.foamRate.z; /* not dt: this runs once per frame, however many steps the frame has */
  // The dice first: most parcels would set out nothing even if all that is still to be looked up were at its highest.
  seed = hash(i * 31u + P.frame * 2654435761u); let dice = rnd(); if (ek * (P.foamRate.x * ita + P.foamRate.y + P.foamRate.w * fold + P.fallAir * fall) * rate * 1.0001 + dice < 1.0) { return; }
  let f = ph(p); if (f < -3.0) { return; }
  let e = 0.75; let gx = vec3f(ph(p + vec3f(e, 0, 0)), ph(p + vec3f(0, e, 0)), ph(p + vec3f(0, 0, e))); let gm = vec3f(ph(p - vec3f(e, 0, 0)), ph(p - vec3f(0, e, 0)), ph(p - vec3f(0, 0, e)));
  let n = normalize(gx - gm + vec3f(1e-6)); let lap = dot(gx + gm - 2.0 * f, vec3f(1.0));
  let crest = smoothstep(0.35, 1.6, lap) * select(0.0, 1.0, dot(normalize(v.xyz + vec3f(1e-6)), n) > 0.6) * step(-1.2, f);
  // Falling or overturning water drags air down along the crease where its surface meets the slower water: a sharp inward fold.
  let crease = smoothstep(0.3, 1.3, -lap) * fold * step(-2.0, f);
  // Falling water tears itself up on the way down and turns white in streaks.
  let falling = fall * step(-1.6, f) * smoothstep(0.38, 0.68, thrown(v.xyz, P.gravity.xyz, P.time));
  let want = ek * (P.foamRate.x * ita + P.foamRate.y * crest + P.foamRate.w * crease + P.fallAir * falling) * rate; var cnt = u32(want + dice); if (cnt == 0u) { return; } cnt = min(cnt, 5u);
  let o = atomicAdd(&WH[0], cnt); atomicAdd(&WH[16u + part(p)], u32(f32(cnt) * (1.0 - falling) + rnd())); /* for sound.js: air taken under water */ let dir = v.xyz / max(sqrt(sp2), 1e-4); let t1 = normalize(cross(dir, vec3f(0.31, 0.77, 0.55)) + vec3f(1e-6)); let t2 = cross(dir, t1);
  for (var k = 0u; k < cnt; k++) {
    let j = (o + k) % u32(MAXW); let r = 0.55 * sqrt(rnd()); let th = 2.0 * PI * rnd(); let lat = t1 * cos(th) * r + t2 * sin(th) * r;
    wpos[j] = vec4f(clamp(p + lat + dir * rnd() * sqrt(sp2) * 0.5 * P.frameDt / P.h, vec3f(0.05), Nf - 0.05), P.foamLife * (0.35 + 1.1 * rnd()) * (0.5 + 0.5 * max(ita, crease)) * mix(1.0, 0.4, falling)); // torn falling water closes up again soon after it lands
    wvel[j] = vec4f(v.xyz + lat * 0.8 + (rnd3() - 0.5) * 0.22 * sqrt(sp2), rnd());
  }
}
//#kernel move
//#use P:u wpos:rw wvel:rw velT:t phiTex:t solidTex:t mistTex:t smp:s WH:a flyIdx:rw gDrop:rw GN:a foamA:a foamHot:rw
// One component from a picture of the grid, blended by the texture unit. There is nothing beyond the last face, except above the glass.
fn look(t: texture_3d<f32>, p: vec3f, a: u32) -> f32 {
  var q = p; q[a] += 0.5; let s = textureSampleLevel(t, smp, q / Nf, 0.0);
  return s[a] * select(1.0, 1.0 - clamp(p[a] - f32(N[a] - 1), 0.0, 1.0), a == 1u || p.y - 0.5 < P.rim);
}
fn velAt(p: vec3f) -> vec3f { return vec3f(look(velT, p, 0u), look(velT, p, 1u), look(velT, p, 2u)); }
/// Its white in the cells around it, for resolve.
fn ph(q: vec3f) -> f32 { return textureSampleLevel(phiTex, smp, vec3f(q.x, select(q.y, min(q.y, Nf.y - 4.0), P.open > 0u), q.z) / Nf, 0.0).x; }
fn whiten(q: vec4f, size: f32) {
  let r = mix(0.55, 1.35, size); var m = 256.0 * r * r * smoothstep(0.0, 0.7, q.w);
  let f = ph(q.xyz); if (f <= 0.55 && f > -0.9) { // surface foam lives in the foam map; only steep faces keep it as a volume
    let e = vec2f(0.75, 0.0); let n = normalize(vec3f(ph(q.xyz + e.xyy) - ph(q.xyz - e.xyy), ph(q.xyz + e.yxy) - ph(q.xyz - e.yxy), ph(q.xyz + e.yyx) - ph(q.xyz - e.yyx)) + vec3f(0.0, 1e-6, 0.0)); m *= mix(1.0, 0.12, smoothstep(0.25, 0.6, n.y)); }
  if (f > 0.55) { m *= mix(0.06, 1.0, 1.0 - exp(-textureSampleLevel(mistTex, smp, q.xyz / Nf, 0.0).x * 0.22)); } // spray is white fog only in a crowd; a lone parcel is just its drops
  let x = q.xyz * 2.0 - 0.5; let b = floor(x); let t = x - b; let lo = vec3u(max(vec3i(b), vec3i(0))) >> vec3u(3u, 3u, 2u); let hi = min(vec3i(b) + 1, FN - 1) >> vec3u(3u, 3u, 2u);
  for (var z = i32(lo.z); z <= hi.z; z++) { for (var y = i32(lo.y); y <= hi.y; y++) { for (var x = i32(lo.x); x <= hi.x; x++) { let h = x + FN.x / 8 * (y + FN.y / 8 * z); let was = foamHot[h]; if ((was & 1u) == 0u) { foamHot[h] = was | 1u; } } } } // blocks with foam. Not atomically: all write the same
  for (var k = 0u; k < 8u; k++) { let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let n = vec3i(b) + vec3i(o); if (any(n < vec3i(0)) || any(n >= FN)) { continue; }
    let w = mix(1.0 - t, t, vec3f(o)); let a = u32(w.x * w.y * w.z * m); if (a > 0u) { atomicAdd(&foamA[u32(n.x + FN.x * (n.y + FN.y * n.z))], a); } }
}
/// Moves one of them. 1: it flies, 2: foam on the surface.
fn moved(i: u32) -> u32 {
  var q = wpos[i]; if (q.w <= 0.0) { return 0u; } var kind = 0u;
  var p = q.xyz; var v = wvel[i]; let dt = P.frameDt; let away = any(p.xz < vec2f(0.0)) || any(p.xz > Nf.xz) || p.y > Nf.y; let ps = vec3f(p.x, select(p.y, min(p.y, Nf.y - 4.0), P.open > 0u), p.z); /* water is handed over near the open top, so the last cells look like those below */ var f = textureSampleLevel(phiTex, smp, ps / Nf, 0.0).x; if (away) { f = 1.0; }
  if (f > 0.55) { // spray: ballistic, light air drag that grows for small drops
    v = vec4f((v.xyz + P.gravity.xyz * dt) * exp(-dt * mix(0.9, 0.15, v.w)), v.w); p += v.xyz * dt / P.h; q.w -= dt * 0.55;
    kind = 1u;
  } else {
    let u = velAt(ps); let e = vec2f(0.75, 0.0); let hit = distance(v.xyz, u); if (hit > 1.0) { atomicAdd(&WH[24u + part(p)], u32(min(hit * hit, 60.0) * 4.0)); } // for sound.js: a flying drop lands
    if (f > -0.9) { // foam: advected with the surface and held on it
      let n = normalize(vec3f(textureSampleLevel(phiTex, smp, (ps + e.xyy) / Nf, 0.0).x - textureSampleLevel(phiTex, smp, (ps - e.xyy) / Nf, 0.0).x, textureSampleLevel(phiTex, smp, (ps + e.yxy) / Nf, 0.0).x - textureSampleLevel(phiTex, smp, (ps - e.yxy) / Nf, 0.0).x,
      textureSampleLevel(phiTex, smp, (ps + e.yyx) / Nf, 0.0).x - textureSampleLevel(phiTex, smp, (ps - e.yyx) / Nf, 0.0).x) + vec3f(0.0, 1e-6, 0.0));
      v = vec4f(u, v.w); p += u * dt / P.h; p -= n * clamp(f + 0.25, -0.5, 0.5) * 0.35; q.w -= dt * (0.75 + 0.75 * v.w); /* lone bubbles on fresh water last a second or two */
      if (n.y > 0.2) { kind = 2u; }
    } else { // bubble: drag towards the flow plus buoyant rise, small ones rise slower
      let rise = -P.gravity.xyz * mix(0.012, 0.045, v.w); v = vec4f(mix(v.xyz, u + rise, 1.0 - exp(-dt * 14.0)), v.w); p += v.xyz * dt / P.h; q.w -= dt * 0.95;
    }
  }
  if (!away && P.hasSolid > 0u && textureSampleLevel(solidTex, smp, p / Nf, 0.0).x < 0.0) { p = q.xyz; v = vec4f(v.xyz * -0.15, v.w); q.w -= dt; }
  if (!away && p.y < 0.06 && v.y < 0.0) { v = vec4f(v.x * 0.6, -v.y * 0.12, v.z * 0.6, v.w); q.w -= dt * 2.0; }
  let side = any(p.xz < vec2f(0.05)) || any(p.xz > Nf.xz - 0.05);
  if (side && !away && f > 0.55 && p.y < P.rim && P.beads > 0.0) { // spray hits the glass: most of a drop sticks, the rest spatters around it or, at speed, smears out in the direction of flight
    seed = hash(i * 13u + hash(P.frame)); let L = Nf * P.h; let s = paneS(p * P.h, L); let r = 0.0011 + 0.0026 * v.w * v.w; let along = vec2f(dot(v.xyz, paneT(s, L)), v.y);
    let n = splats(length(along)); for (var k = 0; k < n; k++) { let j = atomicAdd(&GN[0], 1u) % u32(MAXG); if (gDrop[j].z > 0.0) { continue; } gDrop[j] = splat(vec2f(s, p.y * P.h), along, r, k); }
    wpos[i] = vec4f(p, 0.0); return kind;
  }
  if (P.open == 0u || (!away && p.y < P.rim)) { p = clamp(p, vec3f(0.05), Nf - 0.05); } // held by the glass
  else if (away && ((!side && p.y < P.rim) || p.y < P.gy / P.h)) { q.w = 0.0; } // against the outside of the glass, or on the ground
  wpos[i] = vec4f(p, q.w); wvel[i] = v; if (q.w > 0.0) { whiten(vec4f(p, q.w), v.w); } return kind;
}
// The lists share flyIdx: what flies from the front, foam from the back. Places are handed out once per group.
var<workgroup> in: array<atomic<u32>, 16>; var<workgroup> to: array<u32, 2>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32) {
  var kind = 0u; if (g.x < u32(MAXW)) { kind = moved(g.x); } let w = l >> 5u; let o = select(0u, 8u, kind == 2u);
  if (kind > 0u) { atomicOr(&in[o + w], 1u << (l & 31u)); } workgroupBarrier();
  if (l == 0u) { var n = 0u; var m = 0u; for (var k = 0u; k < 8u; k++) { n += countOneBits(atomicLoad(&in[k])); m += countOneBits(atomicLoad(&in[k + 8u])); } if (n > 0u) { to[0] = atomicAdd(&WH[4], 3u * FINE * n) / (3u * FINE); } if (m > 0u) { to[1] = atomicAdd(&WH[9], m); } } workgroupBarrier();
  if (kind == 0u) { return; } var n = to[kind - 1u] + countOneBits(atomicLoad(&in[o + w]) & ((1u << (l & 31u)) - 1u)); for (var k = 0u; k < w; k++) { n += countOneBits(atomicLoad(&in[o + k])); }
  flyIdx[select(n, u32(MAXW) - 1u - n, kind == 2u)] = g.x;
}
//#kernel resolve
//#use foamA:rw:u32 foamB:a foamHot:rw out:w
// Only blocks with foam (bit 0, from splat) and those that had some a frame ago (bit 1), so that it goes away again. The sums are zero again afterwards.
var<workgroup> near: atomic<u32>; var<workgroup> hot: u32;
/// The blocks from which a look at the foam can reach this cell: its own and, at an edge, the one behind it. One bit for each of 3 x 3 x 3.
fn reach(c: vec3i) -> u32 {
  let e = c & vec3i(7); let m = vec3u(2u) | select(vec3u(0u), vec3u(1u), e == vec3i(0)) | select(vec3u(0u), vec3u(4u), e == vec3i(7));
  return m.x * ((m.y & 1u) | ((m.y & 2u) << 2u) | ((m.y & 4u) << 4u)) * ((m.z & 1u) | ((m.z & 2u) << 8u) | ((m.z & 4u) << 16u));
}
@compute @workgroup_size(8, 8, 4) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let w = vec3i(wid); let h = w.x + FN.x / 8 * (w.y + FN.y / 8 * w.z); if (l == 0u) { hot = foamHot[h]; } let f = workgroupUniformLoad(&hot); if (f == 0u) { return; }
  let c = vec3i(g); if (all(c < FN)) { let j = u32(c.x + FN.x * (c.y + FN.y * c.z)); let v = foamA[j]; textureStore(out, g, vec4f(f32(v) / 256.0, 0.0, 0.0, 0.0)); if (v != 0u) { foamA[j] = 0u; } if (v > 3u) { atomicOr(&near, reach(c)); } }
  workgroupBarrier(); if (l == 0u) { foamHot[h] = select(0u, 2u, (f & 1u) != 0u); }
  if (l < 27u && ((atomicLoad(&near) >> l) & 1u) != 0u) { let b = w / vec3i(1, 1, 2) + vec3i(vec3u(l % 3u, (l / 3u) % 3u, l / 9u)) - 1; let B = FN / 8; if (all(b >= vec3i(0)) && all(b < B)) { atomicOr(&foamB[u32(b.x + B.x * (b.y + B.y * b.z))], 1u); } }
}

//#kernel lace
//#use P:u wpos:r wvel:r flyIdx:r
// What the foam particles lay down in this frame, seen from above, each a dab of 5 to 12 mm. foam.wgsl carries it along and lets
// it pop. Output: r = layers of bubbles added, g = height of the surface, b = part that is fresh froth, both times r.
struct VO { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) @interpolate(flat) c: vec4f };
@vertex fn vs(@builtin(vertex_index) vi: u32, @builtin(instance_index) ii: u32) -> VO {
  let i = flyIdx[u32(MAXW) - 1u - ii]; let q = wpos[i]; let v = wvel[i]; var o: VO; let c = array<vec2f, 6>(vec2f(-1, -1), vec2f(1, -1), vec2f(1, 1), vec2f(-1, -1), vec2f(1, 1), vec2f(-1, 1))[vi % 6u];
  let k = P.h / 0.0267; let young = smoothstep(0.8, 2.4, q.w); let r = mix(0.0035, 0.012, v.w * v.w) * max(k, 1.0); let p = q.xz + c * r / P.h;
  let puff = 2.5 * step(fract(q.w * 1.7 + v.w * 61.0), 0.4); // bubbles come up in clumps, not as a steady smear
  let m = P.foamLay * puff * P.frameDt * k * k * mix(0.3, 1.0, young) * smoothstep(0.0, 0.5, q.w) * mix(0.25, 1.75, v.w) * 3.0 / (PI * r * r);
  o.pos = vec4f(p.x / Nf.x * 2.0 - 1.0, 1.0 - p.y / Nf.z * 2.0, 0.5, 1.0); o.uv = c; o.c = vec4f(m, q.y * P.h, young, 0.0); return o;
}
@fragment fn fs(i: VO) -> @location(0) vec4f { let w = max(1.0 - dot(i.uv, i.uv), 0.0); return i.c.x * w * w * vec4f(1.0, i.c.yzw); }
