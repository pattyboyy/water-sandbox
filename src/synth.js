// Water sound, computed sample by sample. Plain code without any browser parts, so that tests can play it to a file.
// Water itself is nearly silent: what is heard is air. A bubble of radius r rings at 3.26 / r hertz (Minnaert 1933) and dies away at
// 0.13 / r + 0.0072 r^-1.5 per second; near the surface its pitch climbs (van den Doel 2005). Waves and falls make many small and few large
// ones: counts go with r^-1.5 up to the size turbulence tears apart, and with r^-10/3 above (Deane and Stokes 2002).
const PARTS = 8, VOICES = 192, TAU = 2 * Math.PI, HINZE = 0.0011;
const sum = a => { let s = 0; for (const v of a) s += v; return s; };

/** Two-pole band-pass (state variable filter), also gives the low-pass. */
class Band { constructor() { this.a = this.b = 0; } set(f, q, rate) { this.g = Math.tan(Math.PI * Math.min(f, rate * 0.45) / rate); this.k = 1 / q; this.d = 1 / (1 + this.g * (this.g + this.k)); return this; }
  run(x) { const h = (x - (this.k + this.g) * this.a - this.b) * this.d, y = this.a + this.g * h; this.a = y + this.g * h; const l = this.b + this.g * y; this.b = l + this.g * y; this.low = l; return y * this.k; } }

export class Synth {
  constructor(rate, seed = 7) {
    this.rate = rate; this.s = seed >>> 0 || 1; this.mix = { bubbles: 1, rumble: 1, slap: 1, rush: 1, drops: 1 }; this.on = 0; this.vol = 1; this.volNow = 0;
    // voices: re, im = a turning pointer; c, s = turn per sample; e = loss per sample; f = pitch, up = climb per second
    for (const k of ['re', 'im', 'c', 'si', 'e', 'f', 'up', 'l', 'r', 'live']) this[k] = new Float32Array(VOICES);
    this.free = [...Array(VOICES).keys()]; this.used = []; this.cur = this.blank(); this.to = this.blank(); this.next = 0;
    this.lo = [new Band(), new Band()]; this.mid = [new Band(), new Band()]; this.rush = [new Band(), new Band()]; this.tick = [new Band(), new Band(), new Band(), new Band()]; this.pink = [0, 0, 0, 0, 0, 0]; this.slow = 0; this.wob = [0, 0]; this.wobTo = [0, 0]; this.dc = [0, 0, 0, 0]; this.tickIn = [0, 0];
    this.room = 0.15; const len = [1423, 1783, 2137, 2531].map(n => Math.round(n * rate / 48000)); this.lines = len.map(n => new Float32Array(n)); this.at = [0, 0, 0, 0]; this.damp = [0, 0, 0, 0];
  }
  blank() { return { air: new Float32Array(PARTS), hit: new Float32Array(PARTS), slam: new Float32Array(PARTS), out: 0, L: new Float32Array(PARTS).fill(0.7), R: new Float32Array(PARTS).fill(0.7), pitch: 1 }; }
  rnd() { this.s ^= this.s << 13; this.s >>>= 0; this.s ^= this.s >>> 17; this.s ^= this.s << 5; this.s >>>= 0; return this.s / 4294967296; }
  /** One step of the simulation: see features() in sound.js. */
  feed(m) { const t = this.to; for (const k of ['air', 'hit', 'slam', 'L', 'R']) t[k].set(m[k]); t.out = m.out ?? 0; t.pitch = m.pitch ?? 1; this.room = m.room ?? this.room; this.on = 0; }
  bubble(r, amp, gl, gr, climb) {
    const v = this.free.pop(); if (v === undefined) return; this.used.push(v); const f = 3.26 / r * this.cur.pitch, d = (0.13 / r + 0.0072 * r ** -1.5) * this.cur.pitch;
    this.re[v] = 0; this.im[v] = amp; this.f[v] = f; this.up[v] = climb * d; this.e[v] = Math.exp(-d / this.rate); this.l[v] = gl; this.r[v] = gr; this.live[v] = 7 / d * this.rate; this.turn(v);
  }
  turn(v) { const w = TAU * Math.min(this.f[v] / this.rate, 0.45), e = this.e[v]; this.c[v] = Math.cos(w) * e; this.si[v] = Math.sin(w) * e; }
  pick(a, total) { let u = this.rnd() * total, i = 0; while (i < PARTS - 1 && (u -= a[i]) > 0) i++; return i; }
  /** Radius of a new bubble: the two power laws above, cut at `max`. */
  size(max) { for (;;) { const u = this.rnd(); let r; if (this.rnd() < 0.42) r = (HINZE ** -0.5 + u * (0.00035 ** -0.5 - HINZE ** -0.5)) ** -2; else r = HINZE * (1 - u * (1 - (HINZE / 0.02) ** 1.6)) ** (-1 / 1.6); if (r <= max) return r; } } // the tail is a little fatter than in the sea: a tank gulps

  process(L, R, n) {
    for (let o = 0; o < n; o += 32) this.block(L, R, o, Math.min(32, n - o));
  }
  block(L, R, o, n) {
    const c = this.cur, t = this.to, rate = this.rate, dt = n / rate; if ((this.on += dt) > 0.25) { t.air.fill(0); t.hit.fill(0); t.slam.fill(0); t.out = 0; } // nothing new for a quarter second: paused
    const k = 1 - Math.exp(-dt / 0.012), kr = 1 - Math.exp(-dt / 0.05); for (const q of ['air', 'hit', 'slam']) for (let i = 0; i < PARTS; i++) c[q][i] += (t[q][i] - c[q][i]) * k; for (let i = 0; i < PARTS; i++) { c.L[i] += (t.L[i] - c.L[i]) * kr; c.R[i] += (t.R[i] - c.R[i]) * kr; } c.out += (t.out - c.out) * k; c.pitch += (t.pitch - c.pitch) * kr; this.volNow += (this.vol - this.volNow) * kr;
    const air = sum(c.air), hit = sum(c.hit), slam = sum(c.slam);
    // ---- bubbles
    const A = air / 5e4, X = this.mix, want = 1500 * A ** 0.75 / (1 + 0.5 * A ** 0.75) + 60 * Math.min(4, hit / 8), max = Math.min(0.018, 0.0024 + 0.012 * Math.sqrt(Math.min(1.7, A))); this.next -= dt * want; let guard = 0;
    while (this.next < 0 && guard++ < 24) { this.next += -Math.log(1 - this.rnd() * 0.9999); const i = air > 1 ? this.pick(c.air, air) : this.pick(c.hit, hit), r = this.size(max), near = this.rnd();
      this.bubble(r, 0.034 * X.bubbles * Math.min(4.5, (r / 0.002) ** 1.15) * (0.10 + 1.5 * near ** 5), c.L[i], c.R[i], this.rnd() < 0.35 ? 0.05 + 0.25 * this.rnd() : 0.01); }
    for (let j = this.used.length - 1; j >= 0; j--) { const v = this.used[j]; if ((this.live[v] -= n) <= 0) { this.used[j] = this.used[this.used.length - 1]; this.used.pop(); this.free.push(v); } else { this.f[v] *= 1 + this.up[v] * dt; this.turn(v); } }
    // ---- noise bands: rumble and slap of heavy water, rush of foam, patter of drops
    const slamA = Math.sqrt(slam), jump = Math.max(0, slamA - this.slow); this.slow += (slamA - this.slow) * (1 - Math.exp(-dt / (slamA > this.slow ? 0.09 : 0.35)));
    const g = (a, w) => { let s = 0; const all = sum(w); if (all <= 0) return 0.7; for (let i = 0; i < PARTS; i++) s += a[i] * w[i]; return s / all; };
    const heavy = Math.min(1, slamA / 90), sl = g(c.L, c.slam), sr = g(c.R, c.slam), al = g(c.L, c.air), ar = g(c.R, c.air), hl = g(c.L, c.hit), hr = g(c.R, c.hit), P = c.pitch;
    for (let i = 0; i < 2; i++) { this.lo[i].set((70 + 260 * heavy) * P, 0.7, rate); this.mid[i].set((420 + 900 * heavy) * P, 0.6, rate); this.rush[i].set((900 + 900 * Math.min(1, A)) * P, 0.45, rate); this.tick[i].set((3600 + 1200 * i) * P, 2.2, rate); this.tick[i + 2].set((6400 + 1700 * i) * P, 2.6, rate); if (this.rnd() < dt * 14) this.wobTo[i] = this.rnd() * 2 - 1; this.wob[i] += (this.wobTo[i] - this.wob[i]) * (1 - Math.exp(-dt / 0.05)); }
    const gLo = (0.0009 * slamA + 0.0055 * jump) * X.rumble, gMid = (0.0012 * slamA + 0.0062 * jump) * X.slap, gRush = 0.034 * Math.sqrt(A) / (1 + 0.25 * A) * X.rush, drops = Math.min(9000, hit * 34 + c.out * 0.9), pt = drops / rate, gTick = 0.05 / Math.sqrt(1 + drops / 700) * X.drops, soft = 1 - Math.exp(-TAU * 6500 / rate);
    for (let s = 0; s < n; s++) {
      let l = 0, r = 0;
      for (let j = 0; j < this.used.length; j++) { const v = this.used[j], x = this.re[v], y = this.im[v], cc = this.c[v], ss = this.si[v]; const nx = x * cc + y * ss; this.im[v] = y * cc - x * ss; this.re[v] = nx; l += nx * this.l[v]; r += nx * this.r[v]; }
      const w0 = this.rnd() * 2 - 1, w1 = this.rnd() * 2 - 1, p = this.pink; // pink noise after Kellet, one per side
      p[0] = 0.99765 * p[0] + w0 * 0.099046; p[1] = 0.963 * p[1] + w0 * 0.2965164; p[2] = 0.57 * p[2] + w0 * 1.0526913; p[3] = 0.99765 * p[3] + w1 * 0.099046; p[4] = 0.963 * p[4] + w1 * 0.2965164; p[5] = 0.57 * p[5] + w1 * 1.0526913;
      const n0 = p[0] + p[1] + p[2] + w0 * 0.1848, n1 = p[3] + p[4] + p[5] + w1 * 0.1848, m = 0.5 * (n0 + n1);
      this.lo[0].run(m); this.lo[1].run(0.7 * m + 0.3 * n1); l += this.lo[0].low * gLo * sl; r += this.lo[1].low * gLo * sr;
      l += this.mid[0].run(n0) * gMid * sl; r += this.mid[1].run(n1) * gMid * sr;
      l += this.rush[0].run(n0) * gRush * al * (1 + 0.5 * this.wob[0]); r += this.rush[1].run(n1) * gRush * ar * (1 + 0.5 * this.wob[1]);
      let x0 = 0, x1 = 0; if (this.rnd() < pt) { const a = this.rnd(), q = this.rnd(), f = (0.2 + 0.8 * a * a) * 14 * gTick; x0 = f * q; x1 = f * (1 - q); if (this.rnd() < 0.5) { x0 = -x0; x1 = -x1; } }
      x0 = this.tickIn[0] += (x0 - this.tickIn[0]) * soft; x1 = this.tickIn[1] += (x1 - this.tickIn[1]) * soft;
      l += (this.tick[0].run(x0) + this.tick[2].run(x1)) * hl * 1.4; r += (this.tick[1].run(x1) + this.tick[3].run(x0)) * hr * 1.4;
      // ---- the room: four echo lines feeding each other
      const b = this.lines, a = this.at, d0 = b[0][a[0]], d1 = b[1][a[1]], d2 = b[2][a[2]], d3 = b[3][a[3]], h = 0.5 * (d0 + d1 + d2 + d3), fb = 0.45 + 0.42 * this.room, inp = [l, r, r, l];
      for (let i = 0, d = [d0, d1, d2, d3]; i < 4; i++) { const y = d[i] - h; this.damp[i] += (y - this.damp[i]) * 0.42; b[i][a[i]] = inp[i] * 0.5 - this.damp[i] * fb; if (++a[i] >= b[i].length) a[i] = 0; }
      l += (d0 + d2) * this.room; r += (d1 + d3) * this.room;
      // ---- no rumble below hearing, soft ceiling
      const D = this.dc; D[1] = l - D[0] + 0.9955 * D[1]; D[0] = l; D[3] = r - D[2] + 0.9955 * D[3]; D[2] = r; const q = this.volNow; L[o + s] = Math.tanh(D[1] * 1.7) * q; R[o + s] = Math.tanh(D[3] * 1.7) * q;
    }
  }
}
