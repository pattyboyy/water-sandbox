//#include grid.wgsl
// Surface of the water outside the tank: the same steps as surface.wgsl, on the blocks of 8x8x8 fine cells chosen by outlist.wgsl.
// A group works on one whole block. It looks up the 26 blocks around it once and copies what it needs of them: one look per cell and
// neighbour instead, through the table of blocks each time, takes five times as long.
const QN = vec3i(QX, QY, QZ); const QOi = vec3i(QF, QG, QF) * 8; const FN = vec3i(NX, NY, NZ) * 2;
fn unpk(v: vec2u) -> vec4f { return vec4f(unpack2x16float(v.x), unpack2x16float(v.y)); }
fn pk(v: vec4f) -> vec2u { return vec2u(pack2x16float(v.xy), pack2x16float(v.zw)); }
/// Cells behind the glass or in the plinth. Water running down the outside is mirrored there, so its film closes against the wall. Cells count from the corner of the tank.
fn wall(q: vec3i) -> bool { return all(q.xz >= vec2i(0)) && all(q.xz < FN.xz) && f32(q.y) < min(P.rim * 2.0, f32(FN.y - 8)); }
fn mirror(q: vec3i, c: vec3i) -> vec4i { // reflected cell and the axis: 0 x, 2 z, from the side on which c lies
  if (c.x < 0) { return vec4i(-1 - q.x, q.yz, 0); } if (c.x >= FN.x) { return vec4i(2 * FN.x - 1 - q.x, q.yz, 0); }
  if (c.z < 0) { return vec4i(q.xy, -1 - q.z, 2); } if (c.z >= FN.z) { return vec4i(q.xy, 2 * FN.z - 1 - q.z, 2); } return vec4i(q, -1);
}
var<workgroup> slots: array<u32, 27>; // this block and those around it: place in the pool + 1, 0 where there is none
var<private> B: vec3i; // first cell of the block
var<private> near = false; // walls within reach
fn cell(k: u32, n: u32) -> vec3i { return vec3i(vec3u(k % n, (k / n) % n, k / (n * n))); }
fn block(w: u32, l: u32, reach: i32) -> vec3i { // returns B, which a compiler takes for the same in the whole group only this way. To be followed by a barrier
  let n = i32(outList[w]); let b = vec3i(n % QX, (n / QX) % QY, n / (QX * QY)); B = b * 8 - QOi; near = all(B.xz + 7 + reach >= vec2i(0)) && all(B.xz - reach < FN.xz) && f32(B.y - reach) < P.rim * 2.0;
  if (l < 27u) { let q = b + cell(l, 3u) - 1; var s = 0u; if (all(q >= vec3i(0)) && all(q < QN)) { s = outIdx[u32(q.x + QX * (q.y + QY * q.z))] & 0xffffu; } slots[l] = s; }
  return b * 8 - QOi;
}
fn there(c: vec3i) -> bool { let b = (c + 8) >> vec3u(3u); return slots[b.x + 3 * (b.y + 3 * b.z)] != 0u; }
/// Place in the pool of a cell counted from the corner of this block, -1 where there is no block.
fn pool(c: vec3i) -> i32 { let b = (c + 8) >> vec3u(3u); let l = c & vec3i(7); return (i32(slots[b.x + 3 * (b.y + 3 * b.z)]) - 1) * 512 + l.x + 8 * (l.y + 8 * l.z); }
/// Index of a fine cell (counted from the corner of the grid of blocks) in the pool, -1 where there is no block.
fn slotAt(g: vec3i) -> i32 {
  let b = g >> vec3u(3u); if (any(b < vec3i(0)) || any(b >= QN)) { return -1; } let s = outIdx[u32(b.x + QX * (b.y + QY * b.z))] & 0xffffu; if (s == 0u) { return -1; }
  let l = g & vec3i(7); return i32(s - 1u) * 512 + l.x + 8 * (l.y + 8 * l.z);
}
//#kernel bin
//#use P:u outIdx:r:u32 outList:r:u32 OH:r QA:rw outP:r edgeP:r binQ:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; var q: vec3f; if (i == 0u) { QA[4] = min(QA[1], u32(MAXQ)); QA[5] = 1u; QA[6] = 1u; } if (QA[1] == 0u) { return; } // one group for every block from here on
  let nO = min(OH[5], u32(MAXO)); if (i < nO) { let p = outP[i * 2u]; if (p.w <= 0.0 || outP[i * 2u + 1u].w < 0.5) { return; } q = p.xyz * 2.0 / P.h; }
  else { let e = i - nO; if (e >= min(QA[0], u32(MAXE))) { return; } q = edgeP[e].xyz; }
  let f = floor(q); let j = slotAt(vec3i(f) + QOi); if (j < 0) { return; } let o = vec3u(clamp((q - f) * 64.0, vec3f(0.0), vec3f(63.0)));
  atomicAdd(&binQ[j * 2], 0x1000000u | (o.y << 12u) | o.x); atomicAdd(&binQ[j * 2 + 1], o.z);
}
//#kernel field
//#use P:u outIdx:r:u32 outList:r:u32 binQ:r:vec4u fldO:rw
// Collects the particles around every cell and evens the result out along the three axes, all on a copy of the block and the two cells around it.
var<workgroup> mem: array<vec2u, 1864>; // 0: the field, 10 x 10 x 10 cells. 1000: the bins, 12 x 12 x 12 cells of 4 bytes: middle of the particles in each and how many; later the field again
var<workgroup> rows: array<u32, 144>; // which cells hold any, one bit each
fn i10(c: vec3i) -> i32 { return c.x + 1 + 10 * (c.y + 1 + 10 * (c.z + 1)); }
var<private> mx = 0; var<private> mz = 0; // blocks beside the glass, clear of its edges: 1 where the glass is on the far side, -1 on the near one
var<private> edge = false; // blocks at the edges of the glass: there every cell finds out by itself what it sees mirrored
/// Two cells next to each other. Beside the glass the mirror image of the block takes the place of what lies behind it.
struct Two { a: vec2u, b: vec2u };
fn grab(r: u32, x: i32) -> Two {
  var c = vec3i(x, vec2i(vec2u(r % 12u, r / 12u)) - 2); let fx = (mx > 0 && c.x > 7) || (mx < 0 && c.x < 0); let fz = (mz > 0 && c.z > 7) || (mz < 0 && c.z < 0);
  if (fx) { c.x = select(0, 6, mx > 0); } if (fz) { c.z = select(-1, 15, mz > 0) - c.z; } let j = pool(c); let e = select(vec4u(0u), binQ[u32(max(j, 0)) >> 1u], j >= 0);
  if (fx) { return Two(turned(e.zw, 0), turned(e.xy, 0)); } if (fz) { return Two(turned(e.xy, 2), turned(e.zw, 2)); } return Two(e.xy, e.zw);
}
fn turned(e: vec2u, a: i32) -> vec2u { let n = e.x >> 24u; if (a == 0) { return vec2u((e.x & 0xfffff000u) | (63u * n - (e.x & 0xfffu)), e.y); } return vec2u(e.x, 63u * n - e.y); }
/// Middle of the particles in a cell and how many they are, in 8 bits each. In steps of 1/256 that is exact for one, two or four of them.
fn middle(e: vec2u) -> u32 { if (e.x == 0u) { return 0u; } let n = e.x >> 24u; let m = vec3u((vec3f(vec3u(e.x & 0xfffu, (e.x >> 12u) & 0xfffu, e.y)) * 4.0 + 2.5 * f32(n)) / f32(n)); return m.x | (m.y << 8u) | (m.z << 16u) | (n << 24u); }
fn put(k: u32, e: Two) -> u32 { mem[1000u + k] = vec2u(middle(e.a), middle(e.b)); return select(0u, 1u, e.a.x != 0u) | select(0u, 2u, e.b.x != 0u); }
fn sum(k: u32) -> vec2u {
  let c = cell(k, 10u) - 1; let q0 = B + c; if (!there(c) || (near && wall(q0))) { return vec2u(0u); } var W = 0.0; var M = vec3f(0.0); let i = vec3u(c + 1); var m = 0u;
  for (var z = 0u; z < 3u; z++) { for (var y = 0u; y < 3u; y++) { m |= ((rows[i.y + y + 12u * (i.z + z)] >> i.x) & 7u) << (3u * y + 9u * z); } }
  if (edge && !(all(q0.xz >= vec2i(0)) && all(q0.xz < FN.xz)) && all(q0.xz >= vec2i(-1)) && all(q0.xz <= FN.xz) && f32(q0.y - 1) < min(P.rim * 2.0, f32(FN.y - 8))) { m = 0x7ffffffu; }
  while (m != 0u) { // only the cells that hold any
    let b = countTrailingZeros(m); m &= m - 1u; let bz = (b * 57u) >> 9u; let b9 = b - 9u * bz; let by = (b9 * 11u) >> 5u; let o = vec3i(vec3u(b9 - 3u * by, by, bz)) - 1; var n = c + o; var ax = -1; if (edge && wall(q0 + o)) { let g = mirror(q0 + o, q0); n = g.xyz - B; ax = g.w; }
    let t = u32(n.x + 2 + 12 * (n.y + 2 + 12 * (n.z + 2))); let e = unpack4x8unorm(mem[1000u + (t >> 1u)][t & 1u]); if (e.w == 0.0) { continue; } var q = e.xyz * 0.99609375; if (ax >= 0) { q[ax] = 1.0 - q[ax]; }
    let r = vec3f(o) + q - 0.5; let d2 = dot(r, r) / 2.25; if (d2 >= 1.0) { continue; } let w = (1.0 - d2) * (1.0 - d2) * (1.0 - d2) * e.w * 255.0; W += w; M += w * r;
  }
  return pk(vec4f(M, W));
}
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b0 = block(wid.x, l, 2); if (near && !(all(b0.xz >= vec2i(8)) && all(b0.xz + 16 <= FN.xz))) { // not deep inside, over the tank
    let under = f32(B.y + 9) < min(P.rim * 2.0, f32(FN.y - 8)); let along = (B.xz >= vec2i(8)) & (B.xz + 16 <= FN.xz); if (under && along.y) { mx = select(select(0, -1, B.x == FN.x), 1, B.x == -8); } if (under && along.x) { mz = select(select(0, -1, B.z == FN.z), 1, B.z == -8); } edge = mx == 0 && mz == 0; }
  workgroupBarrier();
  if (l < 144u) { // a thread reads a whole row, all looks at once
    let a = grab(l, -2); let b = grab(l, 0); let c = grab(l, 2); let d = grab(l, 4); let e = grab(l, 6); let f = grab(l, 8); let k = l * 6u;
    rows[l] = put(k, a) | (put(k + 1u, b) << 2u) | (put(k + 2u, c) << 4u) | (put(k + 3u, d) << 6u) | (put(k + 4u, e) << 8u) | (put(k + 5u, f) << 10u);
  } workgroupBarrier();
  for (var k = l; k < 1000u; k += 256u) { mem[k] = sum(k); } workgroupBarrier();
  for (var k = l; k < 800u; k += 256u) { mem[1000u + k] = blur(vec3i(vec3u(k % 8u, (k / 8u) % 10u, k / 80u)) - vec3i(0, 1, 1), 0); } workgroupBarrier();
  for (var k = l; k < 640u; k += 256u) { mem[k] = blur(vec3i(vec3u(k % 8u, (k / 8u) % 8u, k / 64u)) - vec3i(0, 0, 1), 1); } workgroupBarrier();
  for (var k = l; k < 512u; k += 256u) { fldO[wid.x * 512u + k] = blur(cell(k, 8u), 2); }
}
/// One axis after the other: first from 10 x 10 x 10 cells to 8 x 10 x 10, then to 8 x 8 x 10 and to the block itself.
fn look(c: vec3i, a: i32) -> vec4f { if (a == 0) { return unpk(mem[i10(c)]); } if (a == 1) { return unpk(mem[1000 + c.x + 8 * (c.y + 1 + 10 * (c.z + 1))]); } return unpk(mem[c.x + 8 * (c.y + 8 * (c.z + 1))]); }
fn blur(c: vec3i, a: i32) -> vec2u {
  if (!there(c)) { return vec2u(0u); } var e = vec3i(0); e[a] = 1; let ef = vec3f(e); var s = look(c, a) * 2.0; let free = near && !wall(B + c);
  for (var k = -1; k <= 1; k += 2) {
    var n = c + e * k; var fl = vec3f(1.0); if (free && wall(B + n)) { let m = mirror(B + n, B + c); n = m.xyz - B; if (m.w >= 0) { fl[m.w] = -1.0; } }
    let q = look(n, a); s += vec4f(q.xyz * fl + ef * f32(k) * q.w, q.w);
  }
  return pk(s * 0.25);
}
//#kernel phi
//#use P:u outIdx:r:u32 outList:r:u32 binQ:r:u32 fldI:r:vec4u phiQo:rw
var<workgroup> hood: array<vec2u, 1200>; // the field of the block and one cell around it, 12 x 10 x 10
var<workgroup> pane: array<f32, 224>; // particles in the three layers next to the glass, added up across them: 14 along the wall, 16 upwards
var<workgroup> list: array<u32, 512>; var<workgroup> many: atomic<u32>; var<workgroup> todo: u32; // cells in thin water: they take longest, so the threads share them out evenly
var<workgroup> skin: array<f32, 128>; // the same smoothed along the wall, then the thickness of the film
fn mw(c: vec3i) -> f32 { return unpack2x16float(hood[c.x + 2 + 12 * (c.y + 1 + 10 * (c.z + 1))].y).y; }
fn far(c: vec3i) -> vec4f { let j = pool(c); let e = fldI[u32(max(j, 0)) >> 1u]; return unpk(select(vec2u(0u), select(e.xy, e.zw, (j & 1) != 0), j >= 0)); }
fn both(c: vec3i, q: vec3f, o: vec3f) -> vec4f { let a = vec3i(floor(q + o)); let b = vec3i(floor(q - o)); let f = far(a); let g = far(b); return vec4f(f.xyz + vec3f(a - c) * f.w + g.xyz + vec3f(b - c) * g.w, f.w + g.w); }
fn sheet(c: vec3i, s: vec4f, d0: f32) -> f32 { // see surface.wgsl
  let X = vec3i(1, 0, 0); let Y = vec3i(0, 1, 0); let Z = vec3i(0, 0, 1); let W = s.w;
  let xp = mw(c + X); let xm = mw(c - X); let yp = mw(c + Y); let ym = mw(c - Y); let zp = mw(c + Z); let zm = mw(c - Z);
  let g = vec3f(xp - xm, yp - ym, zp - zm) * 0.5 / W;
  let xy = (mw(c + X + Y) + mw(c - X - Y) - mw(c + X - Y) - mw(c - X + Y)) * 0.25 / W; let xz = (mw(c + X + Z) + mw(c - X - Z) - mw(c + X - Z) - mw(c - X + Z)) * 0.25 / W; let yz = (mw(c + Y + Z) + mw(c - Y - Z) - mw(c + Y - Z) - mw(c - Y + Z)) * 0.25 / W;
  let dg = vec3f(xp + xm, yp + ym, zp + zm) / W - 2.0;
  let A = mat3x3f(vec3f(g.x * g.x - dg.x, g.x * g.y - xy, g.x * g.z - xz), vec3f(g.x * g.y - xy, g.y * g.y - dg.y, g.y * g.z - yz), vec3f(g.x * g.z - xz, g.y * g.z - yz, g.z * g.z - dg.z));
  var B2 = A + mat3x3f(vec3f(0.3, 0.0, 0.0), vec3f(0.0, 0.3, 0.0), vec3f(0.0, 0.0, 0.3)); for (var k = 0; k < 4; k++) { B2 = B2 * B2; B2 = B2 * (1.0 / max(abs(B2[0].x) + abs(B2[1].y) + abs(B2[2].z), 1e-9)); }
  var n = B2[0]; if (dot(B2[1], B2[1]) > dot(n, n)) { n = B2[1]; } if (dot(B2[2], B2[2]) > dot(n, n)) { n = B2[2]; } let nl = dot(n, n); if (!(nl > 1e-12)) { return d0; } n *= inverseSqrt(nl);
  let kn = dot(n, A * n); if (kn < 0.15) { return d0; } let q = vec3f(c) + 0.5;
  let h4 = vec4f(far(vec3i(floor(q + n * 1.6))).w, far(vec3i(floor(q - n * 1.6))).w, far(vec3i(floor(q + n * 3.2))).w, far(vec3i(floor(q - n * 3.2))).w); /* all at once: one after the other they would wait four times */
  let hi = max(W, max(max(h4.x, h4.y), max(h4.z, h4.w))) / P.w0; let thin = 1.0 - smoothstep(0.42, 0.66, hi); if (thin <= 0.0) { return d0; }
  let t = normalize(cross(n, select(vec3f(1.0, 0.0, 0.0), vec3f(0.0, 1.0, 0.0), abs(n.x) > 0.7))); let b = cross(n, t); var m = s; var gs = 1.0;
  // Six directions across n, 60 degrees apart, and six further out between them. All twelve looks go out at once.
  let e = mat3x3f(t, t * 0.5 + b * 0.8660254, b * 0.8660254 - t * 0.5); let h = mat3x3f(t * 0.8660254 + b * 0.5, b, b * 0.5 - t * 0.8660254);
  let u = clamp(1.0 - 1.6 * vec3f(dot(e[0], A * e[0]), dot(e[1], A * e[1]), dot(e[2], A * e[2])) / kn, vec3f(0.0), vec3f(1.0)) * 0.8; let v = clamp(1.0 - 1.6 * vec3f(dot(h[0], A * h[0]), dot(h[1], A * h[1]), dot(h[2], A * h[2])) / kn, vec3f(0.0), vec3f(1.0)) * 0.45;
  m += u.x * both(c, q, e[0] * 1.8) + u.y * both(c, q, e[1] * 1.8) + u.z * both(c, q, e[2] * 1.8) + v.x * both(c, q, h[0] * 3.4) + v.y * both(c, q, h[1] * 3.4) + v.z * both(c, q, h[2] * 3.4); gs += 2.0 * (u.x + u.y + u.z + v.x + v.y + v.z);
  let w = m.w / gs; let l = m.xyz / m.w; let ln = dot(l, n); let lt = l - n * ln; let bulk = smoothstep(0.24, 0.58, w);
  let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, w)) * bulk - 1.2 * (1.0 - bulk);
  return mix(d0, min(sqrt(ln * ln + 0.12 * dot(lt, lt)) - r, 2.5), thin * min((gs - 1.0) * 0.5, 1.0));
}
fn at(c: vec3i) -> vec4f { return unpk(hood[c.x + 2 + 12 * (c.y + 1 + 10 * (c.z + 1))]); }
fn thick(s: vec4f) -> f32 {
  let bulk = smoothstep(0.5, 1.1, s.w); let r = mix(P.dropR, P.surfR, smoothstep(0.35, 2.2, s.w)) * bulk - 1.2 * (1.0 - bulk);
  return min(min(length(s.xyz / s.w) - r, 2.5), (0.62 - s.w / P.w0) * 2.6);
}
var<private> wet = false; var<private> side = 0; var<private> flip = false;
/// Does the film on the glass count here, whatever else there is?
fn covered(c: vec3i) -> bool { if (!wet) { return false; } let y = B.y + c.y; return select(c[side], 7 - c[side], flip) <= 2 && y >= 0 && f32(y) < P.rim * 2.0 && skin[c[2 - side] + 8 * c.y] <= 1.6; }
/// Next to the glass the film on it counts, unless the water there is thicker.
fn coat(c: vec3i, d: f32) -> f32 {
  if (!wet) { return d; } let y = B.y + c.y; let e = select(c[side], 7 - c[side], flip); if (e > 2 || y < 0 || f32(y) >= P.rim * 2.0 || (near && wall(B + c))) { return d; }
  let f = skin[c[2 - side] + 8 * c.y]; return mix(min(f32(e) + 0.5 - f, 2.5), d, smoothstep(1.6, 3.0, f));
}
fn grab(k: u32) -> vec4u { let j = pool(vec3i(vec3u(k % 6u, (k / 6u) % 10u, min(k / 60u, 9u))) * vec3i(2, 1, 1) - vec3i(2, 1, 1)); return select(vec4u(0u), fldI[u32(max(j, 0)) >> 1u], j >= 0); }
fn put(k: u32, e: vec4u) { if (k < 600u) { hood[2u * k] = e.xy; hood[2u * k + 1u] = e.zw; } }
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b0 = block(wid.x, l, 1); workgroupBarrier();
  { let a = grab(l); let b = grab(l + 256u); let c = grab(l + 512u); put(l, a); put(l + 256u, b); put(l + 512u, c); } workgroupBarrier();
  // Water running down the glass is far thinner than a cell, so there the surface is a height above the wall: the thickness of the layer,
  // counted from the particles next to the glass and smoothed along it (the same for all cells above a spot of the wall).
  let zi = b0.z >= 0 && b0.z < FN.z; let xi = b0.x >= 0 && b0.x < FN.x; let lo = (zi && b0.x == -8) || (xi && b0.z == -8); let up = (zi && b0.x == FN.x) || (xi && b0.z == FN.z); let ax = select(2, 0, zi && !xi); let film = (lo || up) && b0.y >= 0 && f32(b0.y) < P.rim * 2.0;
  if (film) {
    for (var k = l; k < 224u; k += 256u) { let u = i32(k % 14u) - 3; var v = i32(k / 14u) - 4; if (B.y + v < 0) { v = -1 - 2 * B.y - v; } /* the floor mirrors too */ var S = 0.0;
      for (var e = 0; e < 3; e++) { var h = vec3i(u, v, u); h[ax] = select(e, 7 - e, lo); let j = pool(h); if (j >= 0) { S += f32(binQ[j * 2] >> 24u) * select(1.0, 0.4, e == 2); } } pane[k] = S; } workgroupBarrier();
    var t: array<f32, 1>; let wu = array<f32, 4>(1.0, 0.852143789, 0.527292424, 0.236927759); let wv = array<f32, 5>(1.0, 0.913931185, 0.697676326, 0.444858066, 0.236927759);
    for (var k = l; k < 128u; k += 256u) { var S = 0.0; for (var u = -3; u <= 3; u++) { S += wu[abs(u)] * pane[i32(k % 8u) + 3 + u + 14 * i32(k / 8u)]; } skin[k] = S / 4.232728; } workgroupBarrier();
    for (var k = l; k < 64u; k += 256u) { var S = 0.0; for (var v = -4; v <= 4; v++) { S += wv[abs(v)] * skin[i32(k) + 8 * (4 + v)]; } t[k / 256u] = max(S / 5.586787 * 1.15 - 0.07, 0.0); } workgroupBarrier();
    for (var k = l; k < 64u; k += 256u) { skin[k] = t[k / 256u]; } workgroupBarrier();
  }
  wet = film; side = ax; flip = lo; let to = wid.x * 512u;
  for (var k = l; k < 512u; k += 256u) {
    let c = cell(k, 8u); let s = at(c); var d = 2.5;
    if (s.w > 1e-3 && !(near && wall(B + c))) { if (s.w > 0.02 && s.w < 0.66 * P.w0 && !covered(c)) { list[atomicAdd(&many, 1u)] = k; continue; } d = thick(s); }
    phiQo[to + k] = coat(c, d);
  } workgroupBarrier(); if (l == 0u) { todo = atomicLoad(&many); } let n = workgroupUniformLoad(&todo);
  for (var m = l; m < n; m += 256u) { let k = list[m]; let c = cell(k, 8u); let s = at(c); phiQo[to + k] = coat(c, sheet(c, s, thick(s))); }
}

//#kernel smooth
//#use P:u outIdx:r:u32 outList:r:u32 QB:a outTmp:rw phiQi:r:vec4f phiQo:rw:vec4f binQ:rw:vec4u out:w
// Removes bumps the size of a particle, two rounds in one go, and stores the block in the 3D texture with a border of one cell, so that rays can use the
// texture filter. Empties the bins for the next frame, and on phones for encodeSkin, which shares them. Works on four cells in a row at a time.
// Says which blocks hold no surface: rays need not look into them.
var<workgroup> box: array<f32, 3136>; // 16 x 14 x 14 cells
var<workgroup> found: atomic<u32>; // any water in the block or its border?
var<workgroup> low: array<atomic<u32>, 196>; // which of them lie well inside the water, one bit each: only cells next to such a one change
fn at4(i: i32) -> vec4f { return vec4f(box[i], box[i + 1], box[i + 2], box[i + 3]); }
fn i16(c: vec3i) -> i32 { return c.x + 4 + 16 * (c.y + 3 + 14 * (c.z + 3)); }
fn even1(c: vec3i, p: f32) -> f32 { // a cell just above the rim: beside the glass it sees the mirror image in place of the water behind it
  var s = 0.0; var lo = 9.0; let q0 = B + c;
  for (var k = 0; k < 27; k++) { let o = vec3i(k % 3, (k / 3) % 3, k / 9) - 1; var n = q0 + o; if (wall(n)) { n = mirror(n, q0).xyz; } let q = box[i16(n - B)]; s += q * f32((2 - abs(o.x)) * (2 - abs(o.y)) * (2 - abs(o.z))); lo = min(lo, q); }
  return mix(p, s / 64.0, smoothstep(-0.35, -0.85, lo));
}
fn even(c: vec3i) -> vec4f {
  let i = i16(c); let p = at4(i); var go = (p <= vec4f(2.4)) & (p >= vec4f(-1.6)); let q0 = B + c;
  if (near && f32(q0.y) < P.rim * 2.0 && q0.z > -4 && q0.z < FN.z + 3) { let x = q0.x + vec4i(0, 1, 2, 3); go = go & !((x > vec4i(-4)) & (x < vec4i(FN.x + 3))); } // water on the glass stays as thin as it is, and what lies behind it does not count
  if (!any(go)) { return p; } var m = 0u; for (var z = 0; z < 3; z++) { for (var y = 0; y < 3; y++) { m |= atomicLoad(&low[(i >> 4u) - 15 + y + 14 * z]); } } if (((m >> u32(c.x + 3)) & 63u) == 0u) { return p; }
  if (near && f32(q0.y) >= P.rim * 2.0 && f32(q0.y - 1) < min(P.rim * 2.0, f32(FN.y - 8))) { var r = p; /* only the row right on top of the glass sees anything mirrored */ for (var k = 0; k < 4; k++) { if (go[k]) { r[k] = even1(c + vec3i(k, 0, 0), p[k]); } } return r; }
  var s = vec4f(0.0); var lo = vec4f(9.0);
  for (var z = -224; z <= 224; z += 224) { for (var y = -16; y <= 16; y += 16) {
    let j = i + y + z; let a = at4(j - 1); let b = vec2f(box[j + 3], box[j + 4]); let m = vec4f(a.yzw, b.x); let e = vec4f(a.zw, b); let w = select(1.0, 2.0, y == 0) * select(1.0, 2.0, z == 0);
    s += w * (a + 2.0 * m + e); lo = min(lo, min(a, min(m, e))); } }
  return select(p, mix(p, s / 64.0, smoothstep(vec4f(-0.35), vec4f(-0.85), lo)), go);
}
/// Mirrors a cell behind the glass to the nearest side.
fn outward(q: vec3i) -> vec3i {
  let d = vec4i(q.x, FN.x - 1 - q.x, q.z, FN.z - 1 - q.z); let m = min(min(d.x, d.y), min(d.z, d.w));
  if (m == d.x) { return vec3i(-1 - q.x, q.yz); } if (m == d.y) { return vec3i(q.x + 2 * d.y + 1, q.yz); } if (m == d.z) { return vec3i(q.xy, -1 - q.z); } return vec3i(q.xy, q.z + 2 * d.w + 1);
}
fn row(k: u32) -> vec3i { return vec3i(vec3u(k & 3u, (k >> 2u) % 14u, k / 56u)) * vec3i(4, 1, 1) - vec3i(4, 3, 3); }
fn get4(k: u32) -> vec4f { let j = pool(row(min(k, 783u))); return select(vec4f(2.5), phiQi[u32(max(j, 0)) >> 2u], j >= 0); }
fn put(i: i32, v: vec4f) { box[i] = v.x; box[i + 1] = v.y; box[i + 2] = v.z; box[i + 3] = v.w; if (any(v < vec4f(-0.35))) { atomicOr(&low[i >> 4u], u32(dot(select(vec4f(0.0), vec4f(1.0, 2.0, 4.0, 8.0), v < vec4f(-0.35)), vec4f(1.0))) << u32(i & 15)); } }
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let b0 = block(wid.x, l, 4); workgroupBarrier();
  { let a = get4(l); let b = get4(l + 256u); let c = get4(l + 512u); let d = get4(l + 768u); let i = i32(l) * 4; put(i, a); put(i + 1024, b); put(i + 2048, c); if (l < 16u) { put(i + 3072, d); } } workgroupBarrier();
  let r1 = vec3i(vec3u(l % 3u, (l / 3u) % 12u, l / 36u)) * vec3i(4, 1, 1) - 2; let r2 = vec3i(vec3u((l + 256u) % 3u, ((l + 256u) / 3u) % 12u, (l + 256u) / 36u)) * vec3i(4, 1, 1) - 2; // 12 x 12 x 12 cells
  { let a = even(r1); var b: vec4f; if (l < 176u) { b = even(r2); } workgroupBarrier(); put(i16(r1), a); if (l < 176u) { put(i16(r2), b); } } workgroupBarrier();
  let s1 = vec3i(vec3u(l % 3u, (l / 3u) % 10u, l / 30u)) * vec3i(4, 1, 1) - vec3i(2, 1, 1); let s2 = vec3i(vec3u((l + 256u) % 3u, ((l + 256u) / 3u) % 10u, (l + 256u) / 30u)) * vec3i(4, 1, 1) - vec3i(2, 1, 1); // 10 x 10 x 10
  { let a = even(s1); var b: vec4f; if (l < 44u) { b = even(s2); } workgroupBarrier(); put(i16(s1), a); if (l < 44u) { put(i16(s2), b); } } workgroupBarrier();
  { binQ[wid.x * 256u + l] = vec4u(0u); if (l < 128u) { phiQo[wid.x * 128u + l] = at4(i16(vec3i(vec3u(l & 1u, (l >> 1u) & 7u, l >> 4u)) * vec3i(4, 1, 1))); } }
  let over = all(b0.xz >= vec2i(0)) && all(b0.xz < FN.xz); let w = vec3u(wid.x & 15u, (wid.x >> 4u) & 15u, wid.x >> 8u) * 10u; var some = false;
  for (var k = l; k < 1000u; k += 256u) {
    var c = cell(k, 10u) - 1; let to = w + vec3u(c + 1); var deep = 0.0; var front = 2.5;
    if (near && wall(B + c)) { // behind the glass the distance simply runs on, so a film can be thinner than a cell. Under water that stands above the glass the lowest cells do
      if (over) { c.y = min(i32(ceil(min(P.rim * 2.0, f32(FN.y - 8)))) - B.y, 8); } else { front = box[i16(vec3i(clamp(c.x, 0, 7), c.y, clamp(c.z, 0, 7)))]; let o = outward(B + c) - B; deep = f32(max(abs(o.x - c.x), abs(o.z - c.z))); c = o; }
    }
    let v = box[i16(c)] - deep; if (v < select(0.0, -0.5, deep > 0.0) || front < 0.5) { some = true; } /* half a cell deep behind the glass: a dry pane. At the upright edges the film may be on the other one */ textureStore(out, to, vec4f(v, 0.0, 0.0, 0.0));
  }
  if (some) { atomicStore(&found, 1u); } workgroupBarrier(); if (l != 0u) { return; }
  let b = (B + QOi) / 8; if (atomicLoad(&found) == 0u) { outTmp[b.x + QX * (b.y + QY * b.z)] = (wid.x + 1u) | 0xf0000u; return; }
  if (any(B < vec3i(0)) || any(B >= FN) || B.y == FN.y - 8 /* the uppermost row inside the tank is ours too */) { for (var a = 0; a < 3; a++) { atomicMax(&QB[a], u32(1000 - b[a])); atomicMax(&QB[a + 3], u32(b[a] + 1)); } } // for outBox
}
//#kernel hide
//#use P:u outIdx:r:u32 outList:r:u32 OH:a outP:r fldI:r phiQi:r outSee:rw
// How much of each particle is still to be drawn as drops: those inside the surface are not, and there can be five times as many of them as of the others.
// Makes the list of the rest for spray.wgsl: place in outP, and how much in the upper 12 bits.
var<workgroup> left: array<atomic<u32>, 8>; var<workgroup> to: u32;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(local_invocation_index) l: u32) {
  if (l == 0u) { to = min(atomicLoad(&OH[5]), u32(MAXO)); } let n = workgroupUniformLoad(&to); let i = g.x; var a = 0.0;
  if (i < n && outP[i * 2u].w > 0.0) {
    let q = outP[i * 2u].xyz / P.h; let j = slotAt(vec3i(floor(q * 2.0)) + QOi); a = 1.0;
    if (j >= 0) { a = smoothstep(0.15, 0.7, phiQi[j]) * (1.0 - smoothstep(1.0, 1.8, unpk(fldI[j]).w)); let e = max(max(-q.x, q.x - Nf.x), max(-q.z, q.z - Nf.z)); if (e >= 0.0 && e < 0.7 && q.y > 0.0 && q.y < P.rim) { a = smoothstep(0.36, 0.47, phiQi[j]); } }
    if (outP[i * 2u + 1u].w < 0.5) { a = 1.0; } // splashes off the ground always
  }
  let on = a >= 0.02; let w = l >> 5u; if (on) { atomicOr(&left[w], 1u << (l & 31u)); } workgroupBarrier();
  var k = countOneBits(atomicLoad(&left[w]) & ((1u << (l & 31u)) - 1u)); for (var m = 0u; m < 8u; m++) { if (m < w || l == 0u) { k += countOneBits(atomicLoad(&left[m])); } }
  if (l == 0u) { to = atomicAdd(&OH[12], 3u * SHOWN * k) / (3u * SHOWN); k = 0u; } if (P.h < 0.0) { to = outList[0]; } workgroupBarrier();
  if (on) { outSee[to + k] = i | (u32(a * 4095.0 + 0.5) << 20u); }
}
