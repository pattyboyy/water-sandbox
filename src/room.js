// The cozy bedroom around the tank. Furniture is plain data; light is path traced once into a light map (room.wgsl).
// Everything is drawn 2.2 times life size, so the 5 m tank reads as a large aquarium with toys in it.
const X0 = -5.6, X1 = 10.7, Z0 = -6.6, Z1 = 9.1, Y0 = -0.32, Y1 = 5.3; export const ROOM = { lo: [X0, Y0, Z0], hi: [X1, Y1, Z1] };
const TYPE = { box: 0, cyl: 1, shade: 2, ball: 3, pillow: 14, duvet: 24, curtain: 34, knit: 44 };
const M = { paint: 0, wood: 1, floor: 2, cloth: 3, knit: 4, shade: 5, glow: 6, window: 7, rug: 8, book: 9, print: 10, glaze: 11, leaf: 12, brass: 13, tank: 14 };
const OAK = [0.34, 0.20, 0.10], WALNUT = [0.17, 0.085, 0.042], WALL = [0.30, 0.225, 0.160], TRIM = [0.40, 0.36, 0.30], LINEN = [0.56, 0.50, 0.42], RUST = [0.34, 0.095, 0.040], MUSTARD = [0.42, 0.23, 0.045], SAGE = [0.13, 0.17, 0.105], INK = [0.045, 0.075, 0.115], TEAL = [0.19, 0.26, 0.27], CREAM = [0.62, 0.55, 0.44];
const WARM = [1, 0.60, 0.27];
const mul = (a, b) => [a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1], a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0], a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3], a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]];
const rx = a => [Math.sin(a / 2), 0, 0, Math.cos(a / 2)], ry = a => [0, Math.sin(a / 2), 0, Math.cos(a / 2)], rz = a => [0, 0, Math.sin(a / 2), Math.cos(a / 2)];
const rot = (q, v) => { const c = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]], u = q.slice(0, 3), t = c(u, v).map((x, i) => x + q[3] * v[i]); return c(u, t).map((x, i) => v[i] + 2 * x); };
/** Deterministic random numbers, so the room is the same every time. */
const dice = seed => () => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

/** All pieces, in groups that rays can skip as a whole. sun: direction towards the lamp above the tank. */
function furnish(sun, L) {
  const G = [], lamps = [], tiny = [], rnd = dice(7); let g;
  const group = () => G.push(g = []); const add = (t, c, h, mat, col, o = {}) => { g.push({ t, c, h, mat, col, r: 0, q: [0, 0, 0, 1], seed: 0, faces: 63, s: 0.05, ...o }); };
  const box = (lo, hi, mat, col, o) => add('box', lo.map((v, i) => (v + hi[i]) / 2), lo.map((v, i) => (hi[i] - v) / 2), mat, col, o);
  const lamp = (x, y, z, r0, r1, hy, I = 11, glow = 4.4) => { add('shade', [x, y, z], [r0, hy, r1], M.shade, WARM, { seed: glow, faces: 0 }); add('ball', [x, y - 0.06, z], [0.09, 0.11, 0.09], M.glow, WARM, { seed: 40, faces: 0 }); lamps.push([x, y - 0.06, z, 0.12, ...WARM.map(v => v * I), glow / I, r0, hy, r1, y]); };
  const book = (x, y, z, w, h, d, o) => add('box', [x, y + h / 2, z], [w / 2, h / 2, d / 2], M.book, [RUST, SAGE, INK, MUSTARD, [0.30, 0.24, 0.17], [0.20, 0.05, 0.045], [0.09, 0.115, 0.12], [0.44, 0.36, 0.26]][Math.floor(rnd() * 8)], { r: 0.012, seed: rnd(), s: 0.09, ...o });
  // 0: only used while baking
  group(); box([X0, Y0 - 0.2, Z0], [X1, Y0, Z1], M.floor, OAK, { faces: 8, s: 0.05 }); box([-0.18, Y0, -0.18], [L[0] + 0.18, 0, L[2] + 0.18], M.tank, OAK, { faces: 0 });
  // walls, with an opening for the window
  const wx0 = -4.1, wx1 = -0.7, wy0 = 1.35, wy1 = 4.25, wall = (lo, hi, faces, o) => box(lo, hi, M.paint, WALL, { faces, seed: 1, s: 0.06, ...o }); group();
  wall([X0, Y0, Z0 - 0.4], [wx0, Y1, Z0], 33); wall([wx1, Y0, Z0 - 0.4], [X1, Y1, Z0], 33); g.at(-2).faces = 34; wall([wx0, Y0, Z0 - 0.4], [wx1, wy0, Z0], 40); wall([wx0, wy1, Z0 - 0.4], [wx1, Y1, Z0], 36);
  wall([X0 - 0.2, Y0, Z0], [X0, Y1, Z1], 2); wall([X1, Y0, Z0], [X1 + 0.2, Y1, Z1], 1); wall([X0, Y0, Z1], [X1, Y1, Z1 + 0.2], 16); box([X0, Y1, Z0], [X1, Y1 + 0.2, Z1], M.paint, [0.42, 0.37, 0.30], { faces: 4, s: 0.07 });
  group(); for (const x of [-3.4, 0.6, 4.6, 8.6]) box([x - 0.17, Y1 - 0.34, Z0], [x + 0.17, Y1, Z1], M.wood, WALNUT, { r: 0.03, seed: x * 0.17 + 1, s: 0.08, faces: 7 });
  const trim = (lo, hi, o) => box(lo, hi, M.paint, TRIM, { r: 0.02, s: 0.08, ...o }); group(); // skirting and rail
  for (const [y0, y1, d] of [[Y0, 0.0, 0.05], [1.72, 1.84, 0.07]]) { trim([wx1 + 0.12, y0, Z0], [X1, y1, Z0 + d]); trim([X0, y0, Z0], [wx0 - 0.12, y1, Z0 + d]); }
  trim([wx0, Y0, Z0], [wx1, 0, Z0 + 0.05]); group(); for (const [y0, y1, d] of [[Y0, 0.0, 0.05], [1.72, 1.84, 0.07]]) trim([X0, y0, Z0], [X0 + d, y1, Z1]); group(); for (const [y0, y1, d] of [[Y0, 0.0, 0.05], [1.72, 1.84, 0.07]]) trim([X1 - d, y0, Z0], [X1, y1, Z1]);
  group(); for (const [y0, y1, d] of [[Y0, 0.0, 0.05], [1.72, 1.84, 0.07]]) trim([X0, y0, Z1 - d], [X1, y1, Z1]);
  // window, seat and curtains
  group(); box([wx0, wy0, Z0 - 0.36], [wx1, wy1, Z0 - 0.33], M.window, [1, 1, 1], { faces: 0, seed: 1.5 }); const bar = (a, b) => trim([a[0], a[1], Z0 - 0.33], [b[0], b[1], Z0 - 0.22], { r: 0.02 });
  bar([wx0, wy0], [wx0 + 0.13, wy1]); bar([wx1 - 0.13, wy0], [wx1, wy1]); bar([wx0, wy0], [wx1, wy0 + 0.13]); bar([wx0, wy1 - 0.13], [wx1, wy1]); const wc = (wx0 + wx1) / 2; bar([wc - 0.07, wy0], [wc + 0.07, wy1]); for (const y of [2.32, 3.28]) bar([wx0, y - 0.035], [wx1, y + 0.035]);
  trim([wx0 - 0.14, wy0 - 0.10, Z0 - 0.3], [wx1 + 0.14, wy0 + 0.02, Z0 + 0.22], { s: 0.05 }); trim([wx0 - 0.14, wy1, Z0], [wx1 + 0.14, wy1 + 0.16, Z0 + 0.07]); trim([wx0 - 0.14, wy0, Z0], [wx0, wy1, Z0 + 0.06]); trim([wx1, wy0, Z0], [wx1 + 0.14, wy1, Z0 + 0.06]);
  add('ball', [-3.55, wy0 + 0.19, Z0 - 0.02], [0.13, 0.17, 0.13], M.glaze, [0.10, 0.20, 0.19], { seed: 0.3 });
  group(); for (const x of [-4.62, -0.18]) add('curtain', [x, 2.23, Z0 + 0.24], [0.62, 2.42, 0.13], M.cloth, [0.36, 0.17, 0.085], { s: 0.04 }); add('cyl', [wc, 4.72, Z0 + 0.24], [0.035, 2.95, 0.035], M.brass, [0.75, 0.52, 0.25], { q: rz(Math.PI / 2), faces: 0 });
  group(); box([-4.05, Y0, Z0 + 0.05], [-0.75, 0.42, Z0 + 1.25], M.wood, OAK, { r: 0.025, seed: 0.4 }); for (const x of [-3.225, -1.575]) { box([x - 0.74, -0.2, Z0 + 1.25], [x + 0.74, 0.30, Z0 + 1.28], M.wood, OAK, { r: 0.02, seed: 0.6 }); add('ball', [x, 0.12, Z0 + 1.31], [0.045, 0.045, 0.045], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); }
  add('duvet', [-2.4, 0.56, Z0 + 0.65], [1.62, 0.17, 0.60], M.cloth, SAGE, { r: 0.12, s: 0.04 }); add('pillow', [-3.55, 1.05, Z0 + 0.42], [0.44, 0.17, 0.42], M.cloth, MUSTARD, { q: mul(ry(0.35), rx(-1.2)), s: 0.03 }); add('pillow', [-1.25, 1.03, Z0 + 0.45], [0.42, 0.16, 0.40], M.cloth, LINEN, { q: mul(ry(-0.4), rx(-1.15)), seed: 1, s: 0.03 });
  // bed
  const bx = 3.9; group(); add('box', [bx, 1.12, Z0 + 0.2], [2.02, 1.44, 0.09], M.wood, WALNUT, { r: 0.08, seed: 0.2 }); for (const x of [-1.34, 0, 1.34]) add('box', [bx + x, 1.62, Z0 + 0.30], [0.60, 0.72, 0.025], M.wood, OAK, { r: 0.02, seed: 0.35 + x });
  box([bx - 1.95, -0.12, Z0 + 0.25], [bx + 1.95, 0.36, -1.92], M.wood, WALNUT, { r: 0.04, seed: 0.8 }); add('box', [bx, 0.38, -1.88], [2.0, 0.56, 0.07], M.wood, WALNUT, { r: 0.06, seed: 0.1 }); for (const x of [-1.85, 1.85]) for (const z of [-1.95, Z0 + 0.35]) box([bx + x - 0.09, Y0, z - 0.09], [bx + x + 0.09, 0, z + 0.09], M.wood, WALNUT, { r: 0.02, seed: 0.5, s: 0.08 });
  add('box', [bx, 0.62, -4.15], [1.84, 0.30, 2.16], M.cloth, CREAM, { r: 0.10 });
  add('duvet', [bx, 0.80, -3.55], [2.03, 0.33, 1.62], M.cloth, LINEN, { r: 0.24, s: 0.04, seed: 1.7 }); add('duvet', [bx, 1.10, -4.92], [1.99, 0.13, 0.34], M.cloth, CREAM, { r: 0.12, s: 0.04 }); add('knit', [bx + 0.15, 0.86, -2.62], [2.09, 0.345, 0.52], M.knit, RUST, { r: 0.25, s: 0.04, q: ry(0.05) });
  group(); for (const [x, y, z, h, a, w, col, sd] of [[-0.92, 1.38, -5.86, [0.84, 0.25, 0.50], -0.95, 0.03, CREAM, 0], [0.94, 1.38, -5.86, [0.84, 0.25, 0.50], -0.95, -0.04, CREAM, 0], [-0.98, 1.42, -5.44, [0.62, 0.22, 0.52], -1.02, 0.10, SAGE, 1], [0.90, 1.42, -5.46, [0.62, 0.22, 0.52], -1.02, -0.08, SAGE, 1], [-0.05, 1.38, -5.12, [0.52, 0.20, 0.40], -0.95, 0.04, RUST, 0]]) add('pillow', [bx + x, y, z], h, M.cloth, col, { q: mul(ry(w), rx(-a)), s: 0.03, seed: sd });
  // night stands
  for (const [x, k] of [[1.02, 0], [6.78, 1]]) {
    group(); const z = Z0 + 0.72, y = 0.86; box([x - 0.60, Y0 + 0.18, z - 0.52], [x + 0.60, y, z + 0.50], M.wood, WALNUT, { r: 0.03, seed: 0.3 + k }); box([x - 0.68, y, z - 0.56], [x + 0.68, y + 0.07, z + 0.56], M.wood, WALNUT, { r: 0.03, seed: 0.9 + k, s: 0.03 }); for (const yy of [0.10, 0.58]) { box([x - 0.52, yy - 0.19, z + 0.50], [x + 0.52, yy + 0.19, z + 0.53], M.wood, OAK, { r: 0.02, seed: yy + k }); add('ball', [x, yy, z + 0.56], [0.045, 0.045, 0.045], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); }
    for (const a of [-0.5, 0.5]) for (const b of [-0.42, 0.4]) box([x + a - 0.05, Y0, z + b - 0.05], [x + a + 0.05, Y0 + 0.18, z + b + 0.05], M.wood, WALNUT, { s: 0.09 });
    add('ball', [x, y + 0.36, z - 0.08], [0.25, 0.31, 0.25], M.glaze, k ? [0.10, 0.20, 0.19] : [0.46, 0.40, 0.31], { s: 0.03, seed: k }); add('cyl', [x, y + 0.74, z - 0.08], [0.035, 0.12, 0.035], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); lamp(x, y + 1.20, z - 0.08, 0.50, 0.33, 0.36);
    if (k) { add('cyl', [x + 0.40, y + 0.17, z + 0.30], [0.10, 0.11, 0.10], M.glaze, [0.42, 0.13, 0.06], { s: 0.03 }); } else { let yy = y + 0.07; for (const [w, h, d, a] of [[0.50, 0.09, 0.36, 0.2], [0.44, 0.07, 0.33, -0.15], [0.40, 0.08, 0.30, 0.35]]) { add('box', [x + 0.28, yy + h / 2, z + 0.27], [w / 2, h / 2, d / 2], M.book, [INK, MUSTARD, RUST][Math.round(yy * 10) % 3], { r: 0.012, q: ry(a), seed: 0.1 + yy, s: 0.05 }); yy += h; } }
  }
  // prints and a string of lights above the bed
  group(); for (const [x, y, w, h, s] of [[-1.30, 3.40, 0.44, 0.58, 0.13], [0, 3.48, 0.60, 0.46, 0.41], [1.34, 3.38, 0.42, 0.55, 0.77]]) { add('box', [bx + x, y, Z0 + 0.03], [w + 0.05, h + 0.05, 0.03], M.wood, WALNUT, { r: 0.015, seed: s, s: 0.08 }); add('box', [bx + x, y, Z0 + 0.055], [w, h, 0.012], M.print, CREAM, { seed: s, faces: 32 }); }
  group(); { let last; const N = 30, xa = 0.45, xb = 7.35; for (let i = 0; i <= N; i++) { const u = i / N, s = (u * 3) % 1, p = [xa + (xb - xa) * u, 4.62 - 0.42 * 4 * s * (1 - s), Z0 + 0.06]; if (last) { const d = p.map((v, k) => v - last[k]), l = Math.hypot(...d); add('cyl', p.map((v, k) => (v + last[k]) / 2), [0.008, l / 2, 0.008], M.glaze, [0.03, 0.03, 0.025], { q: rz(-Math.atan2(d[0], d[1])), faces: 0 }); } add('ball', [p[0], p[1] - 0.045, p[2] + 0.01], [0.026, 0.036, 0.026], M.glow, [1, 0.66, 0.32], { seed: 16, faces: 0 }); tiny.push([p[0], p[1] - 0.045, p[2] + 0.03, 0.04, 0.085, 0.052, 0.030, 0, 0, 0, 0, 0]); last = p; } }
  // book case
  { const x = X0, d = 0.78, z0 = -5.35, z1 = -2.35, top = 4.1, S = [0.02, 0.86, 1.66, 2.44, 3.22]; group(); for (const z of [z0, z1]) box([x, Y0, z - 0.04], [x + d, top, z + 0.04], M.wood, OAK, { r: 0.015, seed: z, s: 0.06 }); box([x, Y0, z0], [x + 0.04, top, z1], M.wood, OAK, { seed: 0.7, s: 0.06 }); for (const y of [...S, top]) box([x, y - 0.035, z0], [x + d, y + 0.035, z1], M.wood, OAK, { r: 0.015, seed: y, s: 0.05 });
    S.forEach((y, j) => { group(); let z = z0 + 0.08; const end = z1 - 0.1 - (j === 2 ? 1.0 : j === 4 ? 0.75 : 0.15 + rnd() * 0.3); while (z < end) { const w = 0.07 + rnd() * 0.11, h = 0.42 + rnd() * 0.24, dd = 0.42 + rnd() * 0.12; if (z + w > end) break; book(x + d - 0.10 - dd / 2, y + 0.035, z + w / 2, dd, h, w - 0.008, { q: [0, 0, 0, 1] }); z += w; }
      if (j === 2) { add('ball', [x + 0.42, y + 0.30, z1 - 0.52], [0.24, 0.27, 0.24], M.glaze, [0.36, 0.115, 0.05], { s: 0.04 }); add('cyl', [x + 0.42, y + 0.58, z1 - 0.52], [0.075, 0.08, 0.075], M.glaze, [0.36, 0.115, 0.05], { s: 0.04 }); } if (j === 4) { add('ball', [x + 0.42, y + 0.24, z1 - 0.40], [0.21, 0.21, 0.21], M.glaze, [0.10, 0.17, 0.20], { s: 0.04 }); } }); }
  // reading chair with a floor lamp and a side table
  { const c = [-3.75, 0, 0.45], q = ry(-0.30), at = v => { const p = rot(q, v); return [c[0] + p[0], p[1], c[2] + p[2]]; }, o = (e = {}) => ({ q, r: 0.13, s: 0.04, ...e }); group();
    add('duvet', at([0, 0.18, 0]), [0.95, 0.30, 0.98], M.cloth, TEAL, o()); add('duvet', at([0.10, 0.62, 0]), [0.82, 0.19, 0.70], M.cloth, TEAL, o({ r: 0.15 })); add('duvet', at([-0.80, 1.02, 0]), [0.24, 0.98, 0.94], M.cloth, TEAL, { r: 0.2, s: 0.04, q: mul(q, rz(0.16)) }); for (const z of [-0.88, 0.88]) add('duvet', at([0.02, 0.60, z]), [0.95, 0.44, 0.20], M.cloth, TEAL, o({ r: 0.17 }));
    add('pillow', at([-0.36, 1.18, 0.06]), [0.42, 0.17, 0.42], M.cloth, MUSTARD, { q: mul(q, mul(ry(-Math.PI / 2), rx(1.15))), s: 0.03 }); for (const x of [-0.75, 0.78]) for (const z of [-0.8, 0.8]) add('cyl', at([x, -0.21, z]), [0.05, 0.11, 0.05], M.wood, WALNUT, { s: 0.1 });
    group(); const lx = -4.60, lz = -1.20; add('cyl', [lx, Y0 + 0.03, lz], [0.38, 0.03, 0.38], M.brass, [0.75, 0.52, 0.25], { s: 0.06 }); add('cyl', [lx, 1.45, lz], [0.03, 1.75, 0.03], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); lamp(lx, 3.42, lz, 0.60, 0.40, 0.40, 14);
    group(); add('cyl', [-4.55, 0.78, 2.35], [0.55, 0.035, 0.55], M.wood, OAK, { s: 0.04, seed: 0.3 }); add('cyl', [-4.55, 0.22, 2.35], [0.06, 0.54, 0.06], M.wood, WALNUT, { s: 0.08 }); add('cyl', [-4.55, Y0 + 0.03, 2.35], [0.34, 0.03, 0.34], M.wood, WALNUT, { s: 0.08 }); add('cyl', [-4.32, 0.93, 2.22], [0.10, 0.115, 0.10], M.glaze, CREAM, { s: 0.03 }); add('box', [-4.72, 0.86, 2.42], [0.24, 0.045, 0.17], M.book, RUST, { q: ry(0.5), r: 0.012, seed: 0.62 }); }
  group(); add('box', [X0 + 0.03, 3.25, 1.05], [0.03, 0.66, 0.96], M.wood, WALNUT, { r: 0.015, s: 0.08 }); add('box', [X0 + 0.055, 3.25, 1.05], [0.90, 0.60, 0.012], M.print, CREAM, { q: ry(Math.PI / 2), seed: 0.29, faces: 32 });
  // plant in the corner
  { group(); const p = [-4.55, 0, 4.7]; add('cyl', [p[0], 0.08, p[2]], [0.42, 0.40, 0.42], M.glaze, [0.42, 0.36, 0.28], { s: 0.05 }); add('ball', [p[0], 0.46, p[2]], [0.38, 0.05, 0.38], M.cloth, [0.03, 0.02, 0.012], { s: 0.08 });
    for (let i = 0; i < 16; i++) { const a = i * 2.4 + rnd() * 0.5, up = 0.55 + rnd() * 1.9, out = 0.35 + rnd() * 0.55, dip = 0.15 + rnd() * 0.9, s = 0.75 + rnd() * 0.5, tip = [p[0] + Math.cos(a) * out, 0.5 + up, p[2] + Math.sin(a) * out], b = [p[0], 0.45, p[2]], d = tip.map((v, k) => v - b[k]), l = Math.hypot(...d), y = [d[0] / l, d[1] / l, d[2] / l], ax = [y[2], 0, -y[0]], sl = Math.hypot(...ax) || 1, th = Math.acos(y[1]);
      add('cyl', tip.map((v, k) => (v + b[k]) / 2), [0.015, l / 2, 0.015], M.leaf, [0.05, 0.10, 0.03], { q: [ax[0] / sl * Math.sin(th / 2), 0, ax[2] / sl * Math.sin(th / 2), Math.cos(th / 2)], faces: 0 }); const q = mul(ry(-a + Math.PI / 2), rx(dip)), f = rot(q, [0, 0, 0.42 * s]); add('ball', tip.map((v, k) => v + f[k]), [0.24 * s, 0.018, 0.46 * s], M.leaf, [0.045 + rnd() * 0.03, 0.13 + rnd() * 0.05, 0.035], { q, s: 0.07 }); } }
  // wardrobe, door and dresser along the right wall
  group(); box([X1 - 1.25, Y0 + 0.15, -5.6], [X1, 4.2, -2.3], M.wood, OAK, { r: 0.03, seed: 0.55, s: 0.07 }); for (const z of [-4.78, -3.12]) { box([X1 - 1.29, Y0 + 0.28, z - 0.78], [X1 - 1.25, 4.08, z + 0.78], M.wood, OAK, { r: 0.02, seed: z * 0.3 + 2, s: 0.06 }); add('cyl', [X1 - 1.34, 1.85, z + (z < -4 ? 0.66 : -0.66)], [0.025, 0.24, 0.025], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); }
  group(); trim([X1 - 0.09, Y0, 0.45], [X1, 4.35, 0.62]); trim([X1 - 0.09, Y0, 2.75], [X1, 4.35, 2.92]); trim([X1 - 0.09, 4.2, 0.45], [X1, 4.38, 2.92]); trim([X1 - 0.04, Y0, 0.62], [X1, 4.2, 2.75]); for (const [a, b] of [[0.0, 1.5], [1.8, 3.9]]) trim([X1 - 0.065, a, 0.88], [X1 - 0.04, b, 2.49], { r: 0.02 }); add('ball', [X1 - 0.15, 1.72, 0.80], [0.07, 0.07, 0.07], M.brass, [0.75, 0.52, 0.25], { faces: 0 });
  group(); box([X1 - 1.15, Y0 + 0.15, 4.2], [X1 - 0.05, 1.45, 7.6], M.wood, WALNUT, { r: 0.03, seed: 0.25 }); for (const y of [0.12, 0.72, 1.18]) for (const z of [5.05, 6.75]) { box([X1 - 1.18, y - 0.20, z - 0.78], [X1 - 1.15, y + 0.17, z + 0.78], M.wood, WALNUT, { r: 0.02, seed: y + z }); add('ball', [X1 - 1.21, y, z], [0.04, 0.04, 0.04], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); }
  add('ball', [X1 - 0.6, 1.80, 4.95], [0.25, 0.33, 0.25], M.glaze, [0.46, 0.40, 0.31], { s: 0.03 }); lamp(X1 - 0.6, 2.60, 4.95, 0.50, 0.33, 0.36); add('box', [X1 - 0.03, 3.3, 6.5], [0.03, 0.72, 0.60], M.wood, WALNUT, { r: 0.015, s: 0.08 }); add('box', [X1 - 0.055, 3.3, 6.5], [0.54, 0.66, 0.012], M.print, CREAM, { q: ry(-Math.PI / 2), seed: 0.91, faces: 32 });
  // the wall behind the usual view
  group(); for (const [x, y, w, h, s] of [[1.0, 3.2, 0.85, 0.62, 0.55], [3.1, 3.2, 0.50, 0.66, 0.08], [4.8, 3.2, 0.72, 0.52, 0.66]]) { add('box', [x, y, Z1 - 0.03], [w + 0.05, h + 0.05, 0.03], M.wood, WALNUT, { r: 0.015, s: 0.08 }); add('box', [x, y, Z1 - 0.055], [w, h, 0.012], M.print, CREAM, { q: ry(Math.PI), seed: s, faces: 32 }); }
  // rug under the bed
  group(); add('box', [bx, Y0 + 0.025, -3.35], [3.35, 0.025, 2.35], M.rug, [0.20, 0.058, 0.032], { r: 0.02, s: 0.05, faces: 63 });
  // lamp over the tank, on the ceiling where its light comes from
  { const c = L.map(v => v / 2), t = (Y1 - 0.62 - c[1]) / sun[1], p = [c[0] + sun[0] * t, Y1 - 0.62, c[2] + sun[2] * t], y = sun, ax = [y[2], 0, -y[0]], sl = Math.hypot(...ax) || 1, th = Math.acos(Math.min(1, y[1])), q = [ax[0] / sl * Math.sin(th / 2), 0, ax[2] / sl * Math.sin(th / 2), Math.cos(th / 2)], f = rot(q, [0, 0.26, 0]);
    group(); add('cyl', p.map((v, i) => v + f[i]), [0.34, 0.26, 0.34], M.glaze, [0.03, 0.028, 0.025], { q, s: 0.06 }); add('cyl', p.map((v, i) => v - f[i] * 0.02), [0.29, 0.012, 0.29], M.glow, [1, 0.88, 0.70], { q, seed: 60, faces: 0 }); add('cyl', [p[0] + f[0], Y1 - 0.12, p[2] + f[2]], [0.03, 0.24, 0.03], M.brass, [0.75, 0.52, 0.25], { faces: 0 }); }
  return { G, lamps, tiny };
}

export class Room {
  constructor(gpu) { this.gpu = gpu; this.RK = gpu.uniform('RK', { iter: 'f32', spp: 'f32', w: 'f32', h: 'f32', lamps: 'f32', tiny: 'f32', blur: 'f32', y0: 'f32' }); gpu.buffer('rPrim', 'vec4f', 512 * 6); gpu.buffer('rGrp', 'vec4f', 128); gpu.buffer('rLamp', 'vec4f', 64 * 3); this.allocate(8, 8); this.passes = 0; this.total = 96; this.band = 0; }
  allocate(w, h) { const g = this.gpu; this.w = w; this.lh = h; g.buffer('rOwn', 'u32', w * h); g.buffer('rAcc', 'vec4f', w * h); g.buffer('rAccD', 'vec4f', w * h); g.texture('rLM', 'rgba16float', [w, h]); g.texture('rLD', 'rgba16float', [w, h]); }
  async compile() {
    const g = this.gpu; await Promise.all([g.load('room.wgsl', { alias: { out: 'hdr' } }), g.load('roomlm.wgsl', { alias: { lmOut: 'rLM', ldOut: 'rLD' } })]);
  }
  /** Lay out the furniture for this light direction and unwrap it onto the light map. */
  build(sun, L) {
    const { G, lamps, tiny } = furnish(sun, L), all = G.flat(), f = new Float32Array(all.length * 24), u = new Uint32Array(f.buffer), grp = new Float32Array(G.length * 8), W = 1024, tiles = [];
    all.forEach((p, i) => { const h = p.h, dim = v => Math.max(2, Math.ceil(2 * v / p.s)); f.set([...p.c, TYPE[p.t], ...h, p.r, ...p.q, ...p.col, p.mat], i * 24); u.fill(0xffffffff, i * 24 + 16, i * 24 + 22); f[i * 24 + 22] = p.s; f[i * 24 + 23] = p.seed;
      for (let k = 0; k < 6; k++) if (p.faces >> k & 1) { const a = k >> 1; tiles.push({ i, k, w: dim(h[(a + 1) % 3]), h: dim(h[(a + 2) % 3]) }); } });
    tiles.sort((a, b) => b.h - a.h || b.w - a.w); let x = 0, y = 0, row = 0; for (const t of tiles) { if (x + t.w > W) { x = 0; y += row; row = 0; } t.x = x; t.y = y; x += t.w; row = Math.max(row, t.h); } const H = Math.ceil((y + row) / 8) * 8, own = new Uint32Array(W * H).fill(0xffffffff);
    for (const t of tiles) { u[t.i * 24 + 16 + t.k] = t.x | t.y << 16; for (let j = 0; j < t.h; j++) own.fill(t.i << 3 | t.k, (t.y + j) * W + t.x, (t.y + j) * W + t.x + t.w); }
    let n = 0; G.forEach((g, j) => { const lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9]; for (const p of g) { const e = p.h.map(v => v + (TYPE[p.t] > 9 ? 0.1 : 0.005)); if (p.t === 'shade') e[0] = e[2] = Math.max(e[0], e[2]); const ax = [0, 1, 2].map(k => rot(p.q, [0, 1, 2].map(m => m === k ? e[k] : 0))); for (let k = 0; k < 3; k++) { const r = Math.abs(ax[0][k]) + Math.abs(ax[1][k]) + Math.abs(ax[2][k]); lo[k] = Math.min(lo[k], p.c[k] - r); hi[k] = Math.max(hi[k], p.c[k] + r); } } grp.set([...lo, n, ...hi, n + g.length], j * 8); n += g.length; });
    if (this.w !== W || this.lh !== H) this.allocate(W, H); const R = this.gpu.res, q = this.gpu.device.queue; q.writeBuffer(R.rPrim.buf, 0, f); q.writeBuffer(R.rGrp.buf, 0, grp); q.writeBuffer(R.rOwn.buf, 0, own); q.writeBuffer(R.rLamp.buf, 0, new Float32Array([...lamps, ...tiny].flat()));
    this.groups = G.length; this.count = all.length; this.nl = lamps.length; this.nt = tiny.length; this.passes = 0; this.band = 0; this.solid = G.slice(5).flat().filter(p => p.t !== 'curtain').map(p => { const ax = [0, 1, 2].map(k => rot(p.q, [0, 1, 2].map(m => m === k ? p.h[k] : 0))); return { c: p.c, r: [0, 1, 2].map(k => Math.abs(ax[0][k]) + Math.abs(ax[1][k]) + Math.abs(ax[2][k])) }; });
    const e = this.gpu.device.createCommandEncoder(); e.clearBuffer(R.rAcc.buf); e.clearBuffer(R.rAccD.buf); q.submit([e.finish()]);
  }
  /** Four more light paths per texel, for the whole map or for one of `parts` strips of it. Returns true when a round is complete. */
  gather(parts = 1) {
    const g = this.gpu, R = g.res, rows = Math.ceil(this.lh / 8 / parts), done = this.band + 1 >= parts; this.RK.set({ iter: this.passes, spp: 4, w: this.w, h: this.lh, lamps: this.nl, tiny: this.nt, blur: Math.max(0.8, 2.4 - this.passes / 40), y0: this.band * rows * 8 }).upload(); const e = g.device.createCommandEncoder();
    g.compute(e, 'room', p => { p.run('room.gather', this.w / 8, rows); if (done) p.run('roomlm.resolve', this.w / 8, this.lh / 8, 1, { lmOut: R.rLM, ldOut: R.rLD }); }); g.device.queue.submit([e.finish()]);
    this.band = done ? 0 : this.band + 1; this.passes += done; return done;
  }
  /** The room as seen from the tank, into the sky map. */
  join() {
    const g = this.gpu, R = g.res, e = g.device.createCommandEncoder(); g.compute(e, 'room', p => p.run('room.join', 512, 256, 1, { out: g.mipView(R.skyTex, 0) })); g.device.queue.submit([e.finish()]);
  }
  /** How far a camera at distance d along dir from o can be before it meets a wall or furniture. */
  reach(o, dir, d) {
    for (let k = 0; k < 3; k++) { const w = dir[k] > 0 ? ROOM.hi[k] - 0.35 : ROOM.lo[k] + (k === 1 ? 0.25 : 0.35); if (Math.abs(dir[k]) > 1e-6) d = Math.min(d, Math.max(0.5, (w - o[k]) / dir[k])); }
    for (const b of this.solid ?? []) { let a = 0, z = d; for (let k = 0; k < 3; k++) { const i = 1 / (dir[k] || 1e-9), r = b.r[k] + 0.22, t0 = (b.c[k] - o[k] - r) * i, t1 = (b.c[k] - o[k] + r) * i; a = Math.max(a, Math.min(t0, t1)); z = Math.min(z, Math.max(t0, t1)); } if (a < z && a > 0.5) d = a; } return d;
  }
}
