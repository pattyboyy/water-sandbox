const GROUND = 1; const FLOOR = 2; const PLINTH = 3;
//#kernel splat
//#use V:u LM:u photon:r
// Every lattice cell becomes a parallelogram whose brightness is emitted area / landed area, in the map of whatever it lands on (LM: half size in metres, size of a texel, place in the picture).
struct VO { @builtin(position) pos: vec4f, @location(0) @interpolate(flat) e: vec4f };
fn layerOf(id: f32) -> i32 { if (id < 0.0) { return -1; } let k = i32(id); if (k == FLOOR) { return 0; } if (k == GROUND) { return 1; } if (k == PLINTH) { return -1; } return 2; }
fn mapUV(p: vec3f, id: i32) -> vec2f { let d = p - V.L.xyz * 0.5; if (id == 2) { return vec2f(dot(d, V.su.xyz), dot(d, V.sv.xyz)); } return d.xz; }
@vertex fn vs(@builtin(vertex_index) vi: u32, @builtin(instance_index) inst: u32) -> VO {
  var o: VO; o.pos = vec4f(9.0, 9.0, 0.0, 1.0); o.e = vec4f(0.0); let n = V.pn.x; let q = inst * 64u + (vi >> 2u); let c = vec2f(vec2u((vi + 1u) >> 1u, vi >> 1u) & vec2u(1u)) * 2.0 - 1.0;
  if (q >= (n - 1u) * (V.pn.y - 1u)) { return o; } let i = q % (n - 1u); let j = q / (n - 1u); let k = i + j * n; let a = photon[k * 2u]; let id = layerOf(a.w); if (id < 0 || (id == 1 && V.black > 0.5)) { return o; } let M = LM.ext[id]; let B = LM.box[id];
  let b = photon[(k + 1u) * 2u]; let d = photon[(k + n) * 2u]; let e = photon[(k + n + 1u) * 2u]; let squash = select(1.0, V.pv.w, id == 2); /* the lattice lies level (renderer.js) */ let cell = (V.prect.zw - V.prect.xy) / vec2f(V.pn); let pa = mapUV(a.xyz, id); var ce = pa;
  var lone = true; var e1 = vec2f(cell.x * 0.5, 0.0); var e2 = vec2f(0.0, cell.y * 0.5 * squash); let sent = cell.x * cell.y * V.pv.w; var T = photon[k * 2u + 1u].rgb;
  if (b.w == a.w && d.w == a.w && e.w == a.w) {
    let pb = mapUV(b.xyz, id); let pd = mapUV(d.xyz, id); let pe = mapUV(e.xyz, id); let f1 = (pb + pe - pa - pd) * 0.25; let f2 = (pd + pe - pa - pb) * 0.25; let lim = max(cell.x, cell.y) * 5.0;
    if (length(f1) < lim && length(f2) < lim) { e1 = f1; e2 = f2; ce = (pa + pb + pd + pe) * 0.25; lone = false; }
  }
  if (any(abs(ce) > M.xy)) { return o; }
  // Cells side by side leave no gaps, however small they are. Single and focused ones are kept at least about a texel wide, so that no light gets lost between the texels.
  if (lone || 8.0 * abs(e1.x * e2.y - e1.y * e2.x) < sent) {
    let mw = M.z * 0.55; if (length(e1) < length(e2)) { let t = e1; e1 = e2; e2 = t; } let l1 = length(e1); if (l1 < mw) { e1 = vec2f(mw, 0.0); e2 = vec2f(0.0, mw); }
    else { let u = e1 / l1; let pr = vec2f(-u.y, u.x); let th = dot(e2, pr); if (abs(th) < mw) { e2 = pr * mw * select(-1.0, 1.0, th >= 0.0) + u * dot(e2, u) * 0.0; } }
  }
  let area = 4.0 * abs(e1.x * e2.y - e1.y * e2.x); let I = sent / max(area, 1e-9); let p = (B.xy + ((ce + e1 * c.x + e2 * c.y) / M.xy * 0.5 + 0.5) * B.zw) * M.w * 2.0 - 1.0;
  o.pos = vec4f(p.x, -p.y, 0.5, 1.0); let E = min(T * I, vec3f(80.0)); o.e = vec4f(E, select(E.g * dot(a.xyz - V.L.xyz * 0.5, V.sun.xyz), (E.r + E.g + E.b) * photon[k * 2u + 1u].w, id == 0)); return o; // alpha: depth, or on the floor how much water the light came through
}
@fragment fn fs(i: VO) -> @location(0) vec4f { return i.e; }
