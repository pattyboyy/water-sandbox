//#include grid.wgsl
// Surface of the water outside the tank: the same steps as surface.wgsl, on the bricks chosen by outlist.wgsl.
const QN = vec3i(QX, QY, QZ); const QOi = vec3i(QF, QG, QF) * 8; const FN = vec3i(NX, NY, NZ) * 2;
/// Index of a fine cell (counted from the corner of the brick grid) in the pool, -1 where there is no brick.
fn at(g: vec3i) -> i32 {
  let b = g >> vec3u(3u); if (any(b < vec3i(0)) || any(b >= QN)) { return -1; } let s = outIdx[u32(b.x + QX * (b.y + QY * b.z))] & 0xffffu; if (s == 0u) { return -1; }
  let l = g & vec3i(7); return i32(s - 1u) * 512 + l.x + 8 * (l.y + 8 * l.z);
}
fn cellOf(w: u32, lid: vec3u) -> vec3i { let n = i32(outList[w >> 1u]); return vec3i(n % QX, (n / QX) % QY, n / (QX * QY)) * 8 + vec3i(lid) + vec3i(0, 0, i32(w & 1u) * 4); }
/// Cells behind the glass or in the plinth. Water running down the outside is mirrored there, so its film closes against the wall.
fn wall(g: vec3i) -> bool { let q = g - QOi; return all(q.xz >= vec2i(0)) && all(q.xz < FN.xz) && f32(q.y) < min(P.rim * 2.0, f32(FN.y - 8)); }
fn mirror(g: vec3i, c: vec3i) -> vec4i { // reflected cell and the axis: 0 x, 2 z, from the side on which c lies
  let q = c - QOi; if (q.x < 0) { return vec4i(2 * QOi.x - 1 - g.x, g.y, g.z, 0); } if (q.x >= FN.x) { return vec4i(2 * (QOi.x + FN.x) - 1 - g.x, g.y, g.z, 0); }
  if (q.z < 0) { return vec4i(g.x, g.y, 2 * QOi.z - 1 - g.z, 2); } if (q.z >= FN.z) { return vec4i(g.x, g.y, 2 * (QOi.z + FN.z) - 1 - g.z, 2); } return vec4i(g, -1);
}
fn unpk(v: vec2u) -> vec4f { return vec4f(unpack2x16float(v.x), unpack2x16float(v.y)); }
fn pk(v: vec4f) -> vec2u { return vec2u(pack2x16float(v.xy), pack2x16float(v.zw)); }
//#kernel clear
//#use P:u outIdx:r:u32 outList:r:u32 binQ:rw:u32
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let j = u32(at(cellOf(wid.x, lid))) * 2u; if (P.h < 0.0) { return; } binQ[j] = 0u; binQ[j + 1u] = 0u;
}
//#kernel bin
//#use P:u outIdx:r:u32 outList:r:u32 OH:r QA:r outP:r edgeP:r binQ:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; var q: vec3f; if (QA[4] == 0u) { return; }
  let nO = min(OH[5], u32(MAXO)); if (i < nO) { let p = outP[i * 2u]; if (p.w <= 0.0 || outP[i * 2u + 1u].w < 0.5) { return; } q = p.xyz * 2.0 / P.h; }
  else { let e = i - nO; if (e >= min(QA[0], u32(MAXE))) { return; } q = edgeP[e].xyz; }
  let f = floor(q); let j = at(vec3i(f) + QOi); if (j < 0) { return; } let o = vec3u(clamp((q - f) * 64.0, vec3f(0.0), vec3f(63.0)));
  atomicAdd(&binQ[j * 2], 0x1000000u | (o.y << 12u) | o.x); atomicAdd(&binQ[j * 2 + 1], o.z);
}
//#kernel gather
//#use P:u outIdx:r:u32 outList:r:u32 binQ:r:u32 fldO:rw
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = cellOf(wid.x, lid); let me = u32(at(c)); var W = 0.0; var M = vec3f(0.0); if (wall(c)) { fldO[me] = vec2u(0u); return; }
  for (var k = 0; k < 27; k++) {
    let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; var n = c + o; var ax = -1; if (wall(n)) { let m = mirror(n, c); n = m.xyz; ax = m.w; }
    let j = at(n); if (j < 0) { continue; } let a = binQ[j * 2]; if (a == 0u) { continue; }
    let cnt = f32(a >> 24u); var q = (vec3f(vec3u(a & 0xfffu, (a >> 12u) & 0xfffu, binQ[j * 2 + 1])) / 64.0 + 0.5 / 64.0 * cnt) / cnt; if (ax >= 0) { q[ax] = 1.0 - q[ax]; }
    let r = vec3f(o) + q - 0.5; let d2 = dot(r, r) / 2.25; if (d2 >= 1.0) { continue; }
    let w = (1.0 - d2) * (1.0 - d2) * (1.0 - d2) * cnt; W += w; M += w * r;
  }
  fldO[me] = pk(vec4f(M, W));
}
//#kernel blur
//#use P:u outIdx:r:u32 outList:r:u32 axis:u fldI:r fldO:rw
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = cellOf(wid.x, lid); let me = u32(at(c)); let e = axis.d.xyz; let ef = vec3f(e); var s = unpk(fldI[me]) * 2.0;
  for (var k = -1; k <= 1; k += 2) {
    var n = c + e * k; var fl = vec3f(1.0); if (wall(n) && !wall(c)) { let m = mirror(n, c); n = m.xyz; if (m.w >= 0) { fl[m.w] = -1.0; } }
    let j = at(n); if (j < 0) { continue; } let q = unpk(fldI[j]); s += vec4f(q.xyz * fl + ef * f32(k) * q.w, q.w);
  }
  fldO[me] = pk(s * 0.25);
}
//#kernel phi
//#use P:u outIdx:r:u32 outList:r:u32 binQ:r:u32 fldI:r phiQo:rw
fn fld(c: vec3i) -> vec4f { let j = at(c); if (j < 0) { return vec4f(0.0); } return unpk(fldI[j]); }
fn mw(c: vec3i) -> f32 { return fld(c).w; }
/// Water running down the glass is far thinner than a cell, so there the surface is a height above the wall: the
/// thickness of the layer, counted from the particles next to the glass and smoothed along it. x thickness, y distance.
fn film(c: vec3i) -> vec2f {
  let q = c - QOi; if (q.y < 0 || f32(q.y) >= P.rim * 2.0) { return vec2f(0.0, 9.0); } var a = 0; var e = 9; var sg = 1; let zi = q.z >= 0 && q.z < FN.z; let xi = q.x >= 0 && q.x < FN.x;
  if (zi && q.x < 0) { e = -1 - q.x; sg = -1; } else if (zi && q.x >= FN.x) { e = q.x - FN.x; } else if (xi && q.z < 0) { a = 2; e = -1 - q.z; sg = -1; } else if (xi && q.z >= FN.z) { a = 2; e = q.z - FN.z; }
  if (e > 2) { return vec2f(0.0, 9.0); } var S = 0.0; var W = 0.0;
  for (var v = -4; v <= 4; v++) { for (var u = -3; u <= 3; u++) {
    let w = exp(-f32(u * u) * 0.16 - f32(v * v) * 0.09); W += w; var g = c; g[2 - a] += u; g.y += v; if (g.y < QOi.y) { g.y = 2 * QOi.y - 1 - g.y; }
    for (var k = 0; k < 3; k++) { var h = g; h[a] += sg * (k - e); let j = at(h); if (j >= 0) { S += w * f32(binQ[j * 2] >> 24u) * select(1.0, 0.4, k == 2); } }
  } }
  return vec2f(max(S / W * 1.15 - 0.07, 0.0), f32(e) + 0.5);
}
fn sheet(c: vec3i, s: vec4f, d0: f32) -> f32 { // see surface.wgsl
  let X = vec3i(1, 0, 0); let Y = vec3i(0, 1, 0); let Z = vec3i(0, 0, 1); let W = s.w;
  let xp = mw(c + X); let xm = mw(c - X); let yp = mw(c + Y); let ym = mw(c - Y); let zp = mw(c + Z); let zm = mw(c - Z);
  let g = vec3f(xp - xm, yp - ym, zp - zm) * 0.5 / W;
  let xy = (mw(c + X + Y) + mw(c - X - Y) - mw(c + X - Y) - mw(c - X + Y)) * 0.25 / W; let xz = (mw(c + X + Z) + mw(c - X - Z) - mw(c + X - Z) - mw(c - X + Z)) * 0.25 / W; let yz = (mw(c + Y + Z) + mw(c - Y - Z) - mw(c + Y - Z) - mw(c - Y + Z)) * 0.25 / W;
  let dg = vec3f(xp + xm, yp + ym, zp + zm) / W - 2.0;
  let A = mat3x3f(vec3f(g.x * g.x - dg.x, g.x * g.y - xy, g.x * g.z - xz), vec3f(g.x * g.y - xy, g.y * g.y - dg.y, g.y * g.z - yz), vec3f(g.x * g.z - xz, g.y * g.z - yz, g.z * g.z - dg.z));
  var B = A + mat3x3f(vec3f(0.3, 0.0, 0.0), vec3f(0.0, 0.3, 0.0), vec3f(0.0, 0.0, 0.3)); for (var k = 0; k < 4; k++) { B = B * B; B = B * (1.0 / max(abs(B[0].x) + abs(B[1].y) + abs(B[2].z), 1e-9)); }
  var n = B[0]; if (dot(B[1], B[1]) > dot(n, n)) { n = B[1]; } if (dot(B[2], B[2]) > dot(n, n)) { n = B[2]; } let nl = dot(n, n); if (!(nl > 1e-12)) { return d0; } n *= inverseSqrt(nl);
  let kn = dot(n, A * n); if (kn < 0.15) { return d0; } let q = vec3f(c) + 0.5;
  var hi = W; for (var k = 0; k < 4; k++) { hi = max(hi, mw(vec3i(floor(q + n * array<f32, 4>(1.6, -1.6, 3.2, -3.2)[k])))); } hi /= P.w0; let thin = 1.0 - smoothstep(0.42, 0.66, hi); if (thin <= 0.0) { return d0; }
  let t = normalize(cross(n, select(vec3f(1.0, 0.0, 0.0), vec3f(0.0, 1.0, 0.0), abs(n.x) > 0.7))); let b = cross(n, t); var m = s; var gs = 1.0;
  for (var k = 0; k < 12; k++) {
    let a = f32(k) * 1.0471976 + select(0.0, 0.5235988, k > 5); let e = t * cos(a) + b * sin(a); let flat_ = clamp(1.0 - 1.6 * dot(e, A * e) / kn, 0.0, 1.0); if (flat_ <= 0.0) { continue; }
    let x = vec3i(floor(q + e * select(1.8, 3.4, k > 5))); let f = fld(x); let w = flat_ * select(0.8, 0.45, k > 5); m += w * vec4f(f.xyz + vec3f(x - c) * f.w, f.w); gs += w;
  }
  let w = m.w / gs; let l = m.xyz / m.w; let ln = dot(l, n); let lt = l - n * ln; let bulk = smoothstep(0.24, 0.58, w);
  let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, w)) * bulk - 1.2 * (1.0 - bulk);
  return mix(d0, min(sqrt(ln * ln + 0.12 * dot(lt, lt)) - r, 2.5), thin * min((gs - 1.0) * 0.5, 1.0));
}
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = cellOf(wid.x, lid); let me = u32(at(c)); let s = unpk(fldI[me]); var d = 2.5;
  if (s.w > 1e-3 && !wall(c)) {
    let bulk = smoothstep(0.5, 1.1, s.w); let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, s.w)) * bulk - 1.2 * (1.0 - bulk);
    d = min(length(s.xyz / s.w) - r, 2.5); d = min(d, (0.62 - s.w / P.w0) * 2.6); if (s.w > 0.02 && s.w < 0.75 * P.w0) { d = sheet(c, s, d); }
  }
  if (!wall(c)) { let f = film(c); if (f.y < 3.0) { d = mix(min(f.y - f.x, 2.5), d, smoothstep(1.6, 3.0, f.x)); } }
  phiQo[me] = d;
}
//#kernel smooth
//#use P:u outIdx:r:u32 outList:r:u32 phiQi:r phiQo:rw
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = cellOf(wid.x, lid); let me = u32(at(c)); let p = phiQi[me]; let q0 = c - QOi; if (p > 2.4 || p < -1.6 || wall(c) || (f32(q0.y) < P.rim * 2.0 && all(q0.xz > vec2i(-4)) && all(q0.xz < FN.xz + 3))) { phiQo[me] = p; return; } var s = 0.0; var lo = 9.0;
  for (var k = 0; k < 27; k++) { let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; var n = c + o; if (wall(n)) { n = mirror(n, c).xyz; } let j = at(n); var q = 2.5; if (j >= 0) { q = phiQi[j]; }
    s += q * f32((2 - abs(o.x)) * (2 - abs(o.y)) * (2 - abs(o.z))); lo = min(lo, q); }
  phiQo[me] = mix(p, s / 64.0, smoothstep(-0.35, -0.85, lo));
}
//#kernel atlas
//#use P:u outIdx:r:u32 outList:r:u32 phiQi:r out:w
// Bricks go into a 3D texture with a border of one cell, so that rays can use the texture filter.
@compute @workgroup_size(5, 5, 10) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let k = wid.x >> 2u; let l = vec3i(lid) + vec3i(i32(wid.x & 1u) * 5, i32((wid.x >> 1u) & 1u) * 5, 0); let n = i32(outList[k]); let b = vec3i(n % QX, (n / QX) % QY, n / (QX * QY)) * 8;
  var g = b + l - 1; var deep = 0.0; if (wall(g)) { let o = outward(g); deep = f32(max(abs(o.x - g.x), abs(o.z - g.z))); g = o; } // behind the glass the distance simply runs on, so a film can be thinner than a cell
  let j = at(g); var d = 2.5; if (j >= 0) { d = phiQi[j]; } d -= deep; if (P.h < 0.0) { d = 0.0; }
  textureStore(out, vec3u(k & 15u, (k >> 4u) & 15u, k >> 8u) * 10u + vec3u(l), vec4f(d, 0.0, 0.0, 0.0));
}
/// Mirrors a cell behind the glass to the nearest side.
fn outward(g: vec3i) -> vec3i {
  let q = g - QOi; let d = vec4i(q.x, FN.x - 1 - q.x, q.z, FN.z - 1 - q.z); let m = min(min(d.x, d.y), min(d.z, d.w));
  if (m == d.x) { return vec3i(g.x - 2 * q.x - 1, g.yz); } if (m == d.y) { return vec3i(g.x + 2 * d.y + 1, g.yz); } if (m == d.z) { return vec3i(g.xy, g.z - 2 * q.z - 1); } return vec3i(g.xy, g.z + 2 * d.w + 1);
}
//#kernel hide
//#use P:u outIdx:r:u32 outList:r:u32 OH:r outP:r fldI:r phiQi:r outA:rw
// How much of each particle is still to be drawn as drops: those inside the surface are not.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= min(OH[5], u32(MAXO))) { return; } let j = at(vec3i(floor(outP[i * 2u].xyz * 2.0 / P.h)) + QOi); var a = 1.0;
  if (j >= 0) { a = smoothstep(0.15, 0.7, phiQi[j]) * (1.0 - smoothstep(1.0, 1.8, unpk(fldI[j]).w)); } let q = outP[i * 2u].xyz / P.h; let e = max(max(-q.x, q.x - Nf.x), max(-q.z, q.z - Nf.z)); if (j >= 0 && e >= 0.0 && e < 0.7 && q.y > 0.0 && q.y < P.rim) { a = smoothstep(0.36, 0.47, phiQi[j]); } if (outList[0] == 0xffffffffu) { a = 0.0; } outA[i] = a;
}
