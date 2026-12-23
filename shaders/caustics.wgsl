//#include scene.wgsl
//#kernel photons
//#use V:u bodies:u phiTex:t outIdx:r outBox:u phiO:t foamTex:t mistTex:t foamMap:t solidTex:t topTex:t bricksB:r:u32 smp:s photon:rw
// A lattice of sun rays is refracted through the water until it lands on something opaque.
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let n = V.pn; if (any(g.xy >= n)) { return; }
  let f = (vec2f(g.xy) + 0.5 + V.pjit.xy) / vec2f(n); let o = mix(V.prect.xy, V.prect.zw, f); let D = V.lext * 1.5;
  var ro = V.L.xyz * 0.5 + V.pu.xyz * o.x + V.pv.xyz * o.y + V.sun.xyz * D; var rd = -V.sun.xyz; var T = vec3f(1.0); var inside = false; var wet = 0.0; /* metres of water crossed */ var id = -1.0; let off = 0.12 * V.h; let tb = boxHit(ro, rd, vec3f(0.0), V.L.xyz); let viaTank = tb.x < tb.y;
  if (V.glass > 0.0) { let G = vec3f(V.L.x, V.rim, V.L.z); let b = boxHit(ro, rd, vec3f(0.0), G); if (b.x < b.y) { T *= select(1.0, 0.92, abs(boxN(ro + rd * b.x, vec3f(0.0), G).y) < 0.5); } }
  // After four surfaces the ray goes straight on. All rays wait for the last one, and hardly any has more ahead of it.
  bold = true; for (var i = 0; i < 5; i++) {
    let h = hitOpaque(ro, rd, 60.0); var w = WHit(h.t, vec3f(0.0), 0); if (i < 4) { w = hitWater(ro, rd, h.t, inside, 170); }
    var s = 0.0; if (inside && (i < 4 || ro.y < V.waterY)) { s = select(h.t, w.t, w.kind != 0); }
    else if (i == 4 && h.id != NONE) { // straight on (from inside a flying lump too: below it is air), but not undimmed: over the place where it lands may still be the pool, or the rest of it if the ray is in a bubble
      let q = ro + rd * h.t; if (all(q.xz > vec2f(0.0)) && all(q.xz < V.L.xz)) { s = max(max(select(V.waterY, textureLoad(topTex, vec2i(q.xz / V.h), 0).z, V.foamK > 0.0) - q.y, 0.0) / V.sunW.y - wet, 0.0); }
    }
    wet += s; T *= exp(-(V.absorb.rgb + V.scat.rgb * 0.5) * s);
    { T *= exp(-foamDepth(ro, rd, select(h.t, w.t, w.kind != 0), 2.5)); }
    if (w.kind == 0) { if (h.id != NONE) { ro += rd * h.t; id = f32(h.id); if (h.id == PLINTH && h.n.y > 0.5) { id = f32(FLOOR); } if (h.id == GROUND && !viaTank) { id = -1.0; } } break; }
    let p = ro + rd * w.t; var m = w.n; if (inside) { m = -m; } let c = -dot(rd, m); if (c < 0.01) { m = normalize(m - rd * (0.01 - c)); }
    let e = select(1.0 / IOR, IOR, inside); let F = fresnel(-dot(rd, m), e);
    if (F >= 0.999) { rd = reflect(rd, m); ro = p + m * off; continue; }
    if (w.kind == 1) { T *= 1.0 - 0.85 * foamCover(p, w.n); }
    T *= 1.0 - F; rd = refract(rd, m, e); ro = p - m * select(off, 0.0005, w.kind == 2); inside = !inside;
  }
  let j = (g.x + g.y * n.x) * 2u; photon[j] = vec4f(ro, id); photon[j + 1u] = vec4f(T, wet);
}
//#kernel pick
//#use V:u bodies:u phiTex:t outIdx:r outBox:u phiO:t foamTex:t mistTex:t foamMap:t solidTex:t bricksB:r:u32 smp:s pickOut:rw
@compute @workgroup_size(1) fn main() {
  let rd = normalize(V.pickDir.xyz); let ro = V.eye.xyz; let h = hitOpaque(ro, rd, 1e3); let w = hitWater(ro, rd, h.t, insideWater(ro), 300);
  pickOut[0] = vec4f(ro + rd * h.t, f32(h.id)); pickOut[1] = vec4f(ro + rd * w.t, f32(w.kind)); pickOut[2] = vec4f(rd, 0.0);
}
