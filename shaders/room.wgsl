// Light for the bedroom, path traced once into a light map: lamps, tank lamp, window, and all bounces between them.
//#include sdf.wgsl
//#include raybase.wgsl
//#include roomcore.wgsl
var<private> rOff: vec4f; var<private> rIx: f32;
/// Evenly spread sample number rIx: every texel walks the same sequence from its own random start.
fn seq(k: i32) -> vec2f { let i = rIx; if (k == 0) { return fract(rOff.xy + vec2f(fract(i * 0.7548776662), fract(i * 0.5698402910))); } return fract(rOff.zw + vec2f(fract(i * 0.8191725134), fract(i * 0.6710436067))); }
fn rOut(h: RHit, ro: vec3f, rd: vec3f, fw: f32, lamps: bool) -> vec3f { // light leaving the surface that was hit
  let p = ro + rd * h.t; let k = u32(h.i) * 6u; let q = qinv(rPrim[k + 2u]); let lp = qrot(q, p - rPrim[k].xyz); let ln = qrot(q, h.n); let m = roomMat(h.i, lp, ln, p, rd, fw); let mt = i32(rPrim[k + 3u].w); if (mt == 5 || mt == 6) { return select(vec3f(0.0), m.emit, lamps); }
  let R = rLight(h.i, lp, ln, m.n); var b = beam(p) * max(dot(h.n, V.sun.xyz), 0.0) * R.a; if (h.i == 0) { let s = boxHit(p + h.n * 0.01, V.sun.xyz, vec3f(-V.margin, V.gy, -V.margin), vec3f(V.L.x + V.margin, 0.0, V.L.z + V.margin)); if (s.x < s.y && s.y > 0.0) { b = 0.0; } }
  return m.emit + m.alb / PI * (R.rgb + light[0].rgb * b);
}
//#kernel gather
//#use V:u RK:u rPrim:r rGrp:r rLamp:r rOwn:r:u32 rAcc:rw rAccD:rw rLM:t rLD:t noiseTex:t smpR:s smp:s light:r
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g0: vec3u) {
  let g = vec2u(g0.x, g0.y + u32(RK.y0)); let W = u32(RK.w); if (g.x >= W || g.y >= u32(RK.h)) { return; } let ix = g.x + g.y * W; let own = rOwn[ix]; if (own == 0xffffffffu) { return; } seed = hash(ix + hash(u32(RK.iter) * 7919u + 3u));
  let i = i32(own >> 3u); let f = i32(own & 7u); let k = u32(i) * 6u; let c = rPrim[k].xyz; let h = rPrim[k + 1u].xyz; let q = rPrim[k + 2u]; let s = rPrim[k + 5u].z; let e = bitcast<u32>(rPrim[k + 4u + u32(f / 4)][f % 4]); let h0 = hash(ix * 4u + 17u); rOff = vec4f(vec4u(h0, hash(h0), hash(h0 + 7u), hash(h0 + 13u)) >> vec4u(8u)) / 16777216.0;
  let a = f / 2; let u = (a + 1) % 3; let v = (a + 2) % 3; let sg = select(-1.0, 1.0, (f & 1) == 1); let sz = vec2f(rDim(h[u], s), rDim(h[v], s)); let tc = clamp((vec2f(g) - vec2f(f32(e & 0xffffu), f32(e >> 16u)) + (vec2f(rnd(), rnd()) - 0.5) * 0.9) / (sz - 1.0), vec2f(0.0), vec2f(1.0)) * 2.0 - 1.0;
  var lp: vec3f; lp[u] = tc.x * max(h[u] - 0.012, h[u] * 0.8); lp[v] = tc.y * max(h[v] - 0.012, h[v] * 0.8); lp[a] = sg * h[a]; var ln = vec3f(0.0); ln[a] = sg;
  if (i32(rPrim[k].w) != 0) { let r = rLocal(k, lp + ln * 0.25, -ln, 0.25 + 2.0 * h[a]); if (r.w < 0.0) { return; } lp += ln * (0.25 - r.w); ln = r.xyz; }
  let n = qrot(q, ln); let p = c + qrot(q, lp) + n * 0.012; let t1 = normalize(cross(n, select(vec3f(0.0, 1.0, 0.0), vec3f(1.0, 0.0, 0.0), abs(n.y) > 0.7))); let t2 = cross(n, t1); var S = vec3f(0.0); var D = vec3f(0.0); let N = i32(RK.spp); let nl = u32(RK.lamps); let nt = u32(RK.tiny);
  var vis = 0.0;
  for (var j = 0; j < N; j++) {
    var rd: array<vec4f, 4>; var rl: array<vec3f, 4>; rIx = RK.iter * f32(N) + f32(j); // four rays: a bounce, the lamp over the tank, one of the other lamps, one of the little lights
    { let z = seq(0); let r = sqrt(z.x); let ph = z.y * 2.0 * PI; rd[0] = vec4f(t1 * (r * cos(ph)) + t2 * (r * sin(ph)) + n * sqrt(max(1.0 - r * r, 0.0)), 60.0); }
    { let d = normalize(V.sun.xyz + (vec3f(rnd(), rnd(), rnd()) - 0.5) * 0.10); rd[1] = vec4f(d, max((4.4 - p.y) / d.y, 0.0)); if (dot(n, V.sun.xyz) < 0.02) { rd[1].w = 0.0; } }
    if (nl > 0u) { // its bulb, seen through the open ends of the shade, or the glowing shade itself
      let m0 = u32(rIx) + (h0 >> 9u); let o = (m0 % nl) * 3u; let A = rLamp[o]; let B = rLamp[o + 1u]; let G = rLamp[o + 2u]; var x: vec3f; var w = 0.0; var col = B.rgb; rIx = floor(rIx / f32(2u * nl)); let z = seq(1);
      if ((m0 / nl) % 2u == 0u) { x = A.xyz + (vec3f(rnd(), rnd(), rnd()) - 0.5) * A.w; let l = x - p; w = 2.0 / max(dot(l, l), 0.02); }
      else { let y = z.x * 2.0 - 1.0; let ph = atan2(p.z - A.z, p.x - A.x) + (z.y - 0.5) * PI; let R = mix(G.x, G.z, y * 0.5 + 0.5) + 0.004; x = vec3f(A.x + R * cos(ph), G.w + y * G.y, A.z + R * sin(ph)); let l = x - p; let m = normalize(vec3f(cos(ph), (G.x - G.z) / (2.0 * G.y), sin(ph))); let l2 = max(dot(l, l), 0.02); w = 2.0 * max(-dot(m, l) / sqrt(l2), 0.0) / l2 * 2.0 * PI * R * G.y; col = B.rgb * B.w; }
      let l = x - p; let dl = length(l); let cs = dot(n, l) / dl; rl[2] = col * (w * max(cs, 0.0) * f32(nl)); rd[2] = vec4f(l / dl, select(0.0, dl - 0.012, cs * w > 0.0));
    }
    if (nt > 0u && (j & 1) == 0) { let o = nl * 3u + min(u32(rnd() * f32(nt)), nt - 1u) * 3u; let l = rLamp[o].xyz - p; let dl = length(l); let cs = dot(n, l) / dl; rl[3] = rLamp[o + 1u].rgb * (2.0 * max(cs, 0.0) * f32(nt) / max(dl * dl, 0.02)); rd[3] = vec4f(l / dl, select(0.0, dl - 0.06, cs > 0.0)); }
    for (var q = 0; q < 4; q++) {
      let d = rd[q].xyz; if (rd[q].w <= 0.0) { continue; } let hh = roomHit(p, d, rd[q].w, select(0, 1, q == 1 && i == 0), q > 0); var L = rl[q];
      if (q == 0) { if (hh.i < 0) { continue; } L = min(rOut(hh, p, d, 0.05, false), vec3f(40.0)) * PI; } else if (hh.i >= 0) { continue; } if (q == 1) { vis += 1.0; continue; }
      S += L; D += d * dot(L, vec3f(0.2126, 0.7152, 0.0722));
    }
  }
  let w = RK.iter + 1.0; let z = f32(N); rAcc[ix] += vec4f(S / z, 1.0 + vis / z) * w; rAccD[ix] += vec4f(D / z, dot(S / z, vec3f(0.2126, 0.7152, 0.0722))) * w; // later passes know more bounces, so they count for more
}
//#kernel join
//#use V:u rPrim:r rGrp:r rLM:t rLD:t noiseTex:t smpR:s smp:s light:r out:w
// The room as seen from the tank, for blurred reflections and the light that falls into the water.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); let uv = (vec2f(g.xy) + 0.5) / sz; let th = uv.y * PI; let ph = (uv.x - 0.5) * 2.0 * PI; let d = vec3f(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)); let o = vec3f(V.L.x * 0.5, 1.35, V.L.z * 0.5); seed = 1u; var c = vec3f(0.0);
  var h = roomHit(o, d, 60.0, 1, false); if (d.y < 0.0) { let t = (V.gy - o.y) / d.y; if (t < h.t) { h = RHit(t, vec3f(0.0, 1.0, 0.0), 0); } } if (h.i >= 0) { c = rOut(h, o, d, 0.004, true); } textureStore(out, g.xy, vec4f(min(c, vec3f(400.0)), 1.0));
}
