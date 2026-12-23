// Pressure solver: conjugate gradients, each round with one multigrid cycle (unsmoothed aggregation, Shao et al. 2022). Galerkin coarsening keeps
// six neighbours on every grid, so cut cells and free surfaces are handled exactly like on the finest one.
// All grids lie in memory tile after tile (cells.wgsl), so what a group of threads needs lies side by side.
// A cell carries all six openings itself, 0 where there is no water behind them. So nobody has to ask what kind of cell the neighbour is or where the
// tank ends, and what lies in cells without water does not matter as long as it is a number.
//#include cells.wgsl
// L: n size of the grid and where its list of tiles begins, c the same for the next smaller grid, q tiles in x, y, z and in one layer, qc for the next smaller grid, qf for the next finer one.
fn at(c: vec3i, q: vec4i) -> u32 { let t = c >> vec3u(3u, 3u, 2u); let o = c & vec3i(7, 7, 3); return u32(((t.x + q.x * t.y + q.w * t.z) << 8u) + (((c.x + c.y + c.z) & 1) << 7u) + (o.x >> 1u) + 4 * o.y + 32 * o.z); }
fn corner(t: u32, q: vec4i) -> vec3i { let i = i32(t); return vec3i(i % q.x, (i % q.w) / q.x, i / q.w) * vec3i(8, 8, 4); }
// Where the six neighbours of cell i lie. All have the other colour.
struct Six { m: vec3u, p: vec3u };
fn around(i: u32, q: vec4i) -> Six {
  let h = i32(i & 127u); let x = h & 3; let y = (h >> 2u) & 7; let z = h >> 5u; let odd = ((y + z + i32((i >> 7u) & 1u)) & 1) == 1; let ty = q.x << 8u; let tz = q.w << 8u; let o = vec3i(i32(i ^ 128u));
  return Six(vec3u(o + vec3i(select(select(-1, -253, x == 0), 0, odd), select(-4, 28 - ty, y == 0), select(-32, 96 - tz, z == 0))),
             vec3u(o + vec3i(select(0, select(1, 253, x == 3), odd), select(4, ty - 28, y == 7), select(32, tz - 96, z == 3))));
}
struct Own { m: vec3f, p: vec3f, d: f32 }; // openings on the minus and on the plus side, 1 / diagonal: 0 without water
// Of the finest grid (cells.wgsl) and of a smaller one: 1 / diagonal, 6 openings in 16 bits each.
fn own0(w: vec2u) -> Own { let a = unpack4x8unorm(w.x); let m = a.xyz; let p = vec3f(a.w, unpack4x8unorm(w.y).xy); let s = dot(m, vec3f(1.0)) + dot(p, vec3f(1.0)) + air0(w); return Own(m, p, select(0.0, 1.0 / s, s > 0.0)); }
fn own1(w: vec4u) -> Own { let a = unpack2x16float(w.z); return Own(vec3f(unpack2x16float(w.y), a.x), vec3f(a.y, unpack2x16float(w.w)), bitcast<f32>(w.x)); }
fn put1(w: Own) -> vec4u { return vec4u(bitcast<u32>(w.d), pack2x16float(w.m.xy), pack2x16float(vec2f(w.m.z, w.p.x)), pack2x16float(w.p.yz)); }
// A cell of a smaller grid, once its eight cells are added up, see coarsen.
fn merged(diag: f32, big: f32, m: vec3f, p: vec3f, less: f32) -> Own { if (big > 0.0 && diag > 1e-4 * big) { return Own(m / less, p / less, less / diag); } return Own(vec3f(0.0), vec3f(0.0), 0.0); }
// Red cells of the smaller grids go a little further than their neighbours ask for. This and the step from the finest grid to the next (1.8, not 2 as in theory) halve the error that is left after three or four rounds.
const OVER = 1.4;
// The 256 black cells that the 128 red ones of a tile touch: 128 inside, 32 on the x faces, 32 on the y faces, 64 on the z faces.
fn black(l: u32) -> vec3i {
  let i = i32(l);
  if (i < 128) { let y = (i >> 2u) & 7; let z = i >> 5u; return vec3i(2 * (i & 3) + ((y + z + 1) & 1), y, z); }
  if (i < 160) { let m = i - 128; let x = select(-1, 8, (m & 1) == 1); let z = (m >> 3u) & 3; return vec3i(x, 2 * ((m >> 1u) & 3) + ((x + z + 1) & 1), z); }
  if (i < 192) { let m = i - 160; let y = select(-1, 8, (m & 1) == 1); let z = (m >> 3u) & 3; return vec3i(2 * ((m >> 1u) & 3) + ((y + z + 1) & 1), y, z); }
  let m = i - 192; let z = select(-1, 4, (m & 1) == 1); let y = (m >> 3u) & 7; return vec3i(2 * ((m >> 1u) & 3) + ((y + z + 1) & 1), y, z);
}
fn red(l: u32) -> vec3i { let y = i32((l >> 2u) & 7u); let z = i32(l >> 5u); return vec3i(2 * i32(l & 3u) + ((y + z) & 1), y, z); }
fn box(c: vec3i) -> u32 { return u32(c.x + 1 + 10 * (c.y + 1 + 10 * (c.z + 1))); }

//#kernel coarsen
//#if LEVEL0
//#use L:u tileFlag:r cell:r:vec2u r:r:f32 y:rw:f32 cc:rw:vec4u cd:rw:vec4u tiles:rw tileArgs:a
const LESS = 1.8;
//#else
const LESS = 2.0;
//#if ONE
//#use L:u co:r:vec4u cc:rw:vec4u
//#else
//#use L:u co:r:vec4u cc:rw:vec4u cd:rw:vec4u
//#endif
//#endif
// The next two smaller grids (ONE: only the next). A cell stands for 2x2x2 of the finer grid: openings between those count twice against the diagonal, those on the rim join the opening of the
// new cell. As a cell moves its eight together, it pushes too hard; so all of it is divided by LESS. On the finest grid also the red half of the first sweep, y = r d.
var<workgroup> hot: atomic<u32>; var<workgroup> wm: array<vec4f, 256>; var<workgroup> wp: array<vec3f, 256>;
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u, @builtin(local_invocation_index) l: u32) {
  let n = L.n.xyz; let c = vec3i(wid * vec3u(8u, 8u, 4u) + lid); var diag = 0.0; var big = 0.0; var lo = vec3f(0.0); var hi = vec3f(0.0); var wet = all(c < L.c.xyz);
//#if LEVEL0
  if (wet) { wet = (tileFlag[at(c * 2, L.q) >> 8u] & 2u) != 0u; } // tiles without water still hold what was there before
//#endif
  if (wet) { for (var k = 0; k < 8; k++) {
    let o = vec3i(k & 1, (k >> 1u) & 1, k >> 2u); let f = c * 2 + o; if (any(f >= n)) { continue; } let i = at(f, L.q); let far = o == vec3i(1);
//#if LEVEL0
    let w = own0(cell[i]); if (((o.x + o.y + o.z) & 1) == 0) { y[i] = r[i] * w.d; }
//#else
    let w = own1(co[i]);
//#endif
    if (w.d == 0.0) { continue; } let a = select(vec3f(0.0), w.m, far); diag += 1.0 / w.d - 2.0 * (a.x + a.y + a.z); big += 1.0 / w.d; lo += select(w.m, vec3f(0.0), far); hi += select(vec3f(0.0), w.p, far);
  } }
  let e = merged(diag, big, lo, hi, LESS); cc[at(c, L.qc)] = put1(e); if (e.d != 0.0) { atomicStore(&hot, 1u); } wm[l] = vec4f(e.m, e.d); wp[l] = e.p; workgroupBarrier();
//#if LEVEL0
  if (l == 0u && atomicLoad(&hot) != 0u) { tiles[u32(L.c.w) + atomicAdd(&tileArgs[4], 1u)] = wid.x + u32(L.qc.x) * wid.y + u32(L.qc.w) * wid.z; }
//#endif
//#if !ONE
  if (any(lid >= vec3u(4u, 4u, 2u))) { return; } diag = 0.0; big = 0.0; lo = vec3f(0.0); hi = vec3f(0.0);
  for (var k = 0u; k < 8u; k++) {
    let o = vec3u(k & 1u, (k >> 1u) & 1u, k >> 2u); let f = lid * 2u + o; let i = f.x + 8u * f.y + 64u * f.z; let w = wm[i]; if (w.w == 0.0) { continue; } let far = o == vec3u(1u);
    let a = select(vec3f(0.0), w.xyz, far); diag += 1.0 / w.w - 2.0 * (a.x + a.y + a.z); big += 1.0 / w.w; lo += select(w.xyz, vec3f(0.0), far); hi += select(vec3f(0.0), wp[i], far);
  }
  let m2 = (L.c.xyz / 2 + vec3i(7, 7, 3)) / vec3i(8, 8, 4); cd[at(vec3i(wid * vec3u(4u, 4u, 2u) + lid), vec4i(m2, m2.x * m2.y))] = put1(merged(diag, big, lo, hi, 2.0));
//#endif
}

//#kernel down
//#if LEVEL0
//#use L:u tiles:r cell:r:vec2u b:r:f32 y:r:f32 cc:r:vec4u bc:rw:f32 yc:rw:f32
fn take(i: u32) -> Own { return own0(cell[i]); }
//#else
//#use L:u tiles:r co:r:vec4u b:r:f32 y:r:f32 cc:r:vec4u bc:rw:f32 yc:rw:f32
fn take(i: u32) -> Own { return own1(co[i]); }
//#endif
// On the way down: first sweep from zero, red then black, and what is left goes to the next grid. The red half is known: y = b d, times OVER on smaller grids (coarsen, less, or this step one grid further up).
// Each group works out the black cells up to one beyond its tile itself. After them nothing is left on the black cells, and on the red ones what their black neighbours bring in.
var<workgroup> fx: array<f32, 600>; var<workgroup> rr: array<f32, 128>;
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let t = tiles[u32(L.n.w) + wid.x]; if (i32(t) >= L.q.z * L.q.w) { return; } let base = corner(t, L.q); let k = black(l); let c = base + k; var v = 0.0;
  if (all(c >= vec3i(0)) && all(c < L.n.xyz)) { let i = at(c, L.q); let w = take(i); let n = around(i, L.q); v = (b[i] + dot(w.m, vec3f(y[n.m.x], y[n.m.y], y[n.m.z])) + dot(w.p, vec3f(y[n.p.x], y[n.p.y], y[n.p.z]))) * w.d; }
  fx[box(k)] = v; workgroupBarrier();
  if (l < 128u) {
    let i = (t << 8u) + l; let w = take(i); let o = box(red(l)); var s = dot(w.m, vec3f(fx[o - 1u], fx[o - 10u], fx[o - 100u])) + dot(w.p, vec3f(fx[o + 1u], fx[o + 10u], fx[o + 100u]));
//#if !LEVEL0
    if (w.d != 0.0) { s += (1.0 - OVER) * b[i]; } // without water b may be left from earlier
//#endif
    rr[l] = s;
  }
  workgroupBarrier(); if (l >= 32u) { return; }
  let f = (l & 3u) + ((l & 12u) << 1u) + ((l >> 4u) << 6u); let s = rr[f] + rr[f + 4u] + rr[f + 32u] + rr[f + 36u]; // the red ones of 2x2x2 cells: (0 0 0) (1 1 0) (1 0 1) (0 1 1)
  let d = base / 2 + vec3i(vec3u(l & 3u, (l >> 2u) & 3u, l >> 4u)); if (any(d >= L.c.xyz)) { return; } let j = at(d, L.qc); bc[j] = s; yc[j] = OVER * s * bitcast<f32>(cc[j].x);
}

//#kernel up
//#use L:u tiles:r co:r:vec4u b:r:f32 y:r:f32 yf:rw:f32
// On the way up: second sweep, black then red, black ones again up to one beyond the tile. The result is not kept, it goes straight to the red cells of the next finer grid.
var<workgroup> fx: array<f32, 600>;
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
  let t = tiles[u32(L.n.w) + wid.x]; if (i32(t) >= L.q.z * L.q.w) { return; } let base = corner(t, L.q); var k = black(l); let c = base + k; var v = 0.0;
  if (all(c >= vec3i(0)) && all(c < L.n.xyz)) { let i = at(c, L.q); let w = own1(co[i]); let n = around(i, L.q); v = (b[i] + dot(w.m, vec3f(y[n.m.x], y[n.m.y], y[n.m.z])) + dot(w.p, vec3f(y[n.p.x], y[n.p.y], y[n.p.z]))) * w.d; }
  fx[box(k)] = v; workgroupBarrier();
  if (l >= 128u) {
    let i = (t << 8u) + l - 128u; let w = own1(co[i]); k = red(l - 128u); let o = box(k); v = 0.0;
    if (w.d != 0.0) { v = OVER * (b[i] + dot(w.m, vec3f(fx[o - 1u], fx[o - 10u], fx[o - 100u])) + dot(w.p, vec3f(fx[o + 1u], fx[o + 10u], fx[o + 100u]))) * w.d + (1.0 - OVER) * y[i]; }
  }
  if (v == 0.0) { return; } let j = at((base + k) * 2, L.qf); yf[j] += v; yf[j + 4u] += v; yf[j + 32u] += v; yf[j + 36u] += v;
}

//#kernel bottom
//#use L:u tiles:r co:r:vec4u b:r:f32 yf:rw:f32
// Smallest grid (at most 512 cells): red-black sweeps in one group, an odd number of halves, which reads the same backwards. More of them make the pressure no better. Every thread keeps one cell of each colour.
var<workgroup> wx: array<f32, 720>;
struct Mine { w: Own, b: f32, o: u32, i: u32 };
fn mine(k: u32, colour: i32) -> Mine {
  let n = L.n.xyz; let h = n.x / 2; let i = i32(k); var c = vec3i((i % h) * 2, (i / h) % n.y, i / (h * n.y)); if (c.z >= n.z) { return Mine(Own(vec3f(0.0), vec3f(0.0), 0.0), 0.0, 0u, 0u); } c.x += (c.y + c.z + colour) & 1;
  let j = at(c, L.q); return Mine(own1(co[j]), b[j], u32(c.x + (n.x + 1) * (c.y + (n.y + 1) * c.z)), at(c * 2, L.qf));
}
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  if (tiles[u32(L.n.w)] != 0u) { return; } // this round is left out (gate)
  let n = L.n.xyz; let sy = u32(n.x + 1); let sz = sy * u32(n.y + 1); let me = l < u32(n.x * n.y * n.z) / 2u; var two = array<Mine, 2>(mine(l, 0), mine(l, 1));
  for (var k = l; k < 720u; k += 256u) { wx[k] = 0.0; } workgroupBarrier();
  for (var it = 0; it < 17; it++) {
    if (me) { let a = two[it & 1]; let o = a.o; wx[o] = (a.b + dot(a.w.m, vec3f(wx[o - 1u], wx[o - sy], wx[o - sz])) + dot(a.w.p, vec3f(wx[o + 1u], wx[o + sy], wx[o + sz]))) * a.w.d; }
    workgroupBarrier();
  }
  if (me) { for (var k = 0; k < 2; k++) { let v = wx[two[k].o]; let j = two[k].i; if (v != 0.0) { yf[j] += v; yf[j + 4u] += v; yf[j + 32u] += v; yf[j + 36u] += v; } } }
}

//#kernel deep
//#use L:u tiles:r co:r:vec4u b:r:f32 y:rw:f32 yf:rw:f32
// `down`, `bottom` and `up` for the two smallest grids in a single group, and the openings of the smaller one: every separate step costs time to hand over, on phones more than the work itself. One colour of the larger grid takes a thread up to seven turns.
var<workgroup> wx: array<f32, 720>;
fn place(k: u32, colour: i32, n: vec3i) -> vec3i { let h = n.x / 2; let i = i32(k); var c = vec3i((i % h) * 2, (i / h) % n.y, i / (h * n.y)); c.x += (c.y + c.z + colour) & 1; return c; }
fn flow(i: u32, w: Own) -> f32 { let n = around(i, L.q); return dot(w.m, vec3f(y[n.m.x], y[n.m.y], y[n.m.z])) + dot(w.p, vec3f(y[n.p.x], y[n.p.y], y[n.p.z])); }
fn left(i: u32) -> f32 { let w = own1(co[i]); if (w.d == 0.0) { return 0.0; } return (1.0 - OVER) * b[i] + flow(i, w); }
fn give(c: vec3i, v: f32) { if (v == 0.0) { return; } let j = at(c * 2, L.qf); yf[j] += v; yf[j + 4u] += v; yf[j + 32u] += v; yf[j + 36u] += v; }
struct Mine { w: Own, b: f32, o: u32, i: u32 };
fn small(c: vec3i) -> Own { // the same as coarsen. All eight are fetched at once: one after the other would take eight times as long
  var q: array<vec4u, 8>; var diag = 0.0; var big = 0.0; var lo = vec3f(0.0); var hi = vec3f(0.0); let e = L.n.xyz - 1;
  for (var k = 0; k < 8; k++) { let f = c * 2 + vec3i(k & 1, (k >> 1u) & 1, k >> 2u); q[k] = select(vec4u(0u), co[at(min(f, e), L.q)], all(f <= e)); }
  for (var k = 0; k < 8; k++) {
    let w = own1(q[k]); let far = vec3i(k & 1, (k >> 1u) & 1, k >> 2u) == vec3i(1); let there = w.d != 0.0; let r = select(0.0, 1.0 / w.d, there);
    let a = select(vec3f(0.0), w.m, far & vec3<bool>(there)); diag += r - 2.0 * (a.x + a.y + a.z); big += r; lo += select(vec3f(0.0), w.m, !far & vec3<bool>(there)); hi += select(vec3f(0.0), w.p, far & vec3<bool>(there));
  }
  return own1(put1(merged(diag, big, lo, hi, 2.0)));
}
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  if (tiles[u32(L.n.w)] != 0u) { return; } // see bottom
  let n = L.n.xyz; let m = L.c.xyz; let hn = u32(n.x * n.y * n.z) / 2u; let hm = u32(m.x * m.y * m.z) / 2u; let sy = u32(m.x + 1); let sz = sy * u32(m.y + 1); let me = l < hm;
  for (var k = l; k < hn; k += 256u) { let i = at(place(k, 1, n), L.q); let w = own1(co[i]); y[i] = (b[i] + flow(i, w)) * w.d; }
  for (var k = l; k < 720u; k += 256u) { wx[k] = 0.0; } storageBarrier(); workgroupBarrier();
  var two: array<Mine, 2>;
  if (me) { for (var k = 0; k < 2; k++) { let c = place(l, k, m); let j = at(c * 2, L.q); two[k] = Mine(small(c), left(j) + left(j + 4u) + left(j + 32u) + left(j + 36u), u32(c.x + (m.x + 1) * (c.y + (m.y + 1) * c.z)), j); } }
  for (var it = 0; it < 17; it++) {
    if (me) { let a = two[it & 1]; let o = a.o; wx[o] = (a.b + dot(a.w.m, vec3f(wx[o - 1u], wx[o - sy], wx[o - sz])) + dot(a.w.p, vec3f(wx[o + 1u], wx[o + sy], wx[o + sz]))) * a.w.d; }
    workgroupBarrier();
  }
  if (me) { for (var k = 0; k < 2; k++) { let v = wx[two[k].o]; let j = two[k].i; y[j] += v; y[j + 4u] += v; y[j + 32u] += v; y[j + 36u] += v; } } storageBarrier();
  for (var k = l; k < hn; k += 256u) { let c = place(k, 1, n); let i = at(c, L.q); let w = own1(co[i]); let v = (b[i] + flow(i, w)) * w.d; y[i] = v; give(c, v); } storageBarrier();
  for (var k = l; k < hn; k += 256u) { let c = place(k, 0, n); let i = at(c, L.q); let w = own1(co[i]); if (w.d != 0.0) { give(c, OVER * (b[i] + flow(i, w)) * w.d + (1.0 - OVER) * y[i]); } }
}

// Conjugate gradients, S = [r z, step length, beta, first r z, 4 numbers of gate, sums of step lengths along z0 to z5 (8 to 13), the last direction in terms of z0 to z5 (14 to 19), rounds so far].
// The directions themselves are never formed: S keeps what each z adds to the pressure, and A p follows from A z and the last A p.
//#kernel top
//#use L:u tiles:r cell:r:vec2u b:r:f32 y:r:f32 z:rw:f32 psum:rw:vec2f
// `up` on the finest grid, the end of a cycle, keeps its result: z. On the way: r z, and how far z A z falls short of it. On the red cells nothing is left now, so there A z = r. On the
// black ones nothing was left before the red ones changed by v, so A z = r - (sum of the openings times v), and turned round that sum is v times what the black neighbours bring in.
var<workgroup> fx: array<f32, 600>;
//#if SUBGROUPS
var<workgroup> ws: array<vec2f, 64>; var<workgroup> wn: atomic<u32>;
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32, @builtin(subgroup_invocation_id) sid: u32) {
//#else
var<workgroup> ws: array<vec2f, 128>; var<workgroup> wp: array<vec2f, 16>;
@compute @workgroup_size(256) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) l: u32) {
//#endif
  let t = tiles[wid.x]; if (i32(t) >= L.q.z * L.q.w) { return; } let k = black(l); let c = corner(t, L.q) + k; var v = 0.0; var sum = vec2f(0.0);
  if (all(c >= vec3i(0)) && all(c < L.n.xyz)) { let i = at(c, L.q); let w = own0(cell[i]); let n = around(i, L.q); let r = b[i]; v = (r + dot(w.m, vec3f(y[n.m.x], y[n.m.y], y[n.m.z])) + dot(w.p, vec3f(y[n.p.x], y[n.p.y], y[n.p.z]))) * w.d; if (l < 128u) { z[i] = v; sum.x = r * v; } }
  fx[box(k)] = v; workgroupBarrier();
  if (l < 128u) {
    let i = (t << 8u) + l; let w = own0(cell[i]); let o = box(red(l)); let r = b[i]; let s = dot(w.m, vec3f(fx[o - 1u], fx[o - 10u], fx[o - 100u])) + dot(w.p, vec3f(fx[o + 1u], fx[o + 10u], fx[o + 100u]));
    let x = (r + s) * w.d; z[i] = x; sum += vec2f(r * x, (x - y[i]) * s);
  }
//#if SUBGROUPS
  let a = subgroupAdd(sum); if (sid == 0u) { ws[atomicAdd(&wn, 1u)] = a; }
  workgroupBarrier();
  if (l == 0u) { var q = vec2f(0.0); for (var j = 0u; j < atomicLoad(&wn); j++) { q += ws[j]; } psum[wid.x] = q; }
//#else
  if (l < 128u) { ws[l] = sum; } workgroupBarrier();
  if (l < 16u) { var q = vec2f(0.0); for (var j = 0u; j < 8u; j++) { q += ws[l * 8u + j]; } wp[l] = q; }
  workgroupBarrier();
  if (l == 0u) { var q = vec2f(0.0); for (var j = 0u; j < 16u; j++) { q += wp[j]; } psum[wid.x] = q; }
//#endif
}

//#kernel sums
//#use psum:r:vec2f tileArgs:r S:rw
var<workgroup> w: array<vec2f, 256>;
fn part(k: u32, n: u32) -> vec2f { return select(vec2f(0.0), psum[k], k < n); }
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) l: u32) {
  let n = tileArgs[0]; var s = vec2f(0.0); for (var k = l; k < n; k += 1024u) { s += part(k, n) + part(k + 256u, n) + part(k + 512u, n) + part(k + 768u, n); } // four at a time: the card need not wait for one after the other
  w[l] = s; workgroupBarrier();
  for (var q = 128u; q > 0u; q >>= 1u) { if (l < q) { w[l] += w[l + q]; } workgroupBarrier(); }
  if (l != 0u) { return; } let rz = w[0].x; let zAz = rz - w[0].y;
//#if FIRST
  let al = select(0.0, rz / zAz, zAz > 1e-20); S[0] = rz; S[1] = al; S[2] = 0.0; S[3] = rz;
  for (var i = 8u; i < 20u; i++) { S[i] = 0.0; } S[8] = al; S[14] = 1.0; S[20] = 1.0;
//#else
  if (n == 0u) { return; } // this round is left out (gate)
  let be = select(0.0, rz / S[0], S[0] > 1e-20); let pAp = zAz - select(0.0, be * rz / S[1], S[1] > 0.0); let al = select(0.0, rz / pAp, pAp > 1e-20); // z A p' = - r z / (last step length), as z stands at right angles to the last r
  let k = min(u32(S[20]), 5u); S[0] = rz; S[1] = al; S[2] = be; S[14u + k] = 1.0; S[20] = f32(k + 1u);
  for (var i = 0u; i <= k; i++) { if (i < k) { S[14u + i] *= be; } S[8u + i] += al * S[14u + i]; }
//#endif
}

//#kernel gate
//#use tileArgs:r S:rw gateArgs:rw gate:u tiles:r gateTiles:rw
// Lists of tiles for one more round, or empty ones once the error is small. S[0] S[2] is where the next round would start if the
// error keeps falling as it did; per cell it does not depend on the size of the grid. S[4..5] extra rounds, S[6..7] error before them.
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let e = S[0] * min(S[2], 1.0) / max(f32(tileArgs[0]) * 256.0, 1.0); let on = e > gate.d.x;
  if (g.x < arrayLength(&tiles)) { gateTiles[g.x] = select(1u << 20u, tiles[g.x], on); }
  if (g.x == 0u) { let k = u32(gate.d.y); if (gate.d.z > 0.0) { S[4u + k] = 0.0; S[6u + k] = e; } if (on) { S[4u + k] += 1.0; } gateArgs[0] = select(0u, tileArgs[0], on); }
}

//#kernel less
//#if LEFT
//#use L:u tiles:r S:r cell:r:vec2u z:r:f32 Ap:r:f32 r:r:f32 y:rw:f32 gate:u
//#else
//#use L:u tiles:r S:r cell:r:vec2u z:r:f32 Ap:rw:f32 r:rw:f32 y:rw:f32
//#endif
// What is left after a round, and the red half of the next first sweep. Every thread has a red cell and a black one. The last round does without; LEFT (for the tests) makes up for it: y is what it left.
fn seen(a: vec3f, v: vec3f) -> vec3f { return select(vec3f(0.0), a * v, a > vec3f(0.0)); } // z lies in borrowed memory (fluid.js, lent): without water there may be anything, even what is not a number
@compute @workgroup_size(4, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_index) h: u32) {
  let t = tiles[wid.x]; if (i32(t) >= L.q.z * L.q.w) { return; }
//#if LEFT
  if (u32(S[20]) != u32(gate.d.x)) { return; }
//#endif
  let i = (t << 8u) + h; let j = i + 128u; let w = own0(cell[j]); let n = around(j, L.q); var a = r[i];
  let sum = seen(w.m, vec3f(z[n.m.x], z[n.m.y], z[n.m.z])) + seen(w.p, vec3f(z[n.p.x], z[n.p.y], z[n.p.z])); var c = 0.0; if (w.d != 0.0) { c = z[j] / w.d - (sum.x + sum.y + sum.z); }
//#if !FIRST
  a += S[2] * Ap[i]; c += S[2] * Ap[j];
//#endif
//#if LEFT
  y[i] = r[i] - S[1] * a; y[j] = r[j] - S[1] * c;
//#else
  Ap[i] = a; Ap[j] = c; let q = r[i] - S[1] * a; r[i] = q; r[j] -= S[1] * c; y[i] = q * own0(cell[i]).d;
//#endif
}

//#kernel done
//#if TWO
//#use L:u tiles:r S:r z:r:f32 z1:r:f32 x:rw:f32
//#else
//#use L:u tiles:r S:r z:r:f32 z1:r:f32 z2:r:f32 z3:r:f32 x:rw:f32
//#endif
// The pressure, back in the order row by row that everybody else uses. LATE: rounds five and six.
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let t = tiles[wid.x]; if (i32(t) >= L.q.z * L.q.w) { return; } let c = corner(t, L.q) + vec3i(lid); let i = at(c, L.q); let n = L.n.xyz;
//#if LATE
  if (S[20] < 5.0) { return; } var v = S[12] * z[i]; if (S[20] > 5.0) { v += S[13] * z1[i]; }
//#else
  var v = S[8] * z[i]; if (S[20] > 1.0) { v += S[9] * z1[i]; }
//#if !TWO
  if (S[20] > 2.0) { v += S[10] * z2[i]; } if (S[20] > 3.0) { v += S[11] * z3[i]; }
//#endif
//#endif
  x[u32(c.x + n.x * (c.y + n.y * c.z))] += v;
}
