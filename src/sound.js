// Sound of the water. The graphics card counts what makes noise (air taken in, drops landing, water stopped hard) in eight parts
// of the tank; this file turns the counts into physical rates, works out where each part is heard, and feeds synth.js.
export const PARTS = 8;

/** Reads the running counters: 16 from the whitewater, landed drops, 8 from the solver. */
export async function counters(gpu) {
  const { WH, OH } = gpu.res, [a, b] = await Promise.all([gpu.read(WH, 64, 64, Uint32Array), gpu.read(OH, 0, 96, Uint32Array)]);
  return Uint32Array.of(...a, ...b.subarray(16, 24), b[1]);
}

/** What happened between two readings `dt` seconds apart: air (parcels/s), hit and slam (watts), out (drops/s), left and right gain. */
export function features(now, old, dt, app) {
  const f = app.fluid, r = app.renderer, m = f.h ** 3 / 8 * 1000, k = (f.h / 0.02667) ** 3, d = i => { const v = (now[i] - old[i]) >>> 0; return (v > 0x7fffffff ? now[i] : v) / dt; }; // counters start over with the scene
  const air = [], hit = [], slam = [], L = [], R = [], b = r.b, [lx, , lz] = f.size, start = Math.min(1, Math.max(0, (f.time - 0.1) / 0.4)); // a new scene settles for a moment: not a splash
  for (let i = 0; i < PARTS; i++) {
    air.push(d(i) * k * 0.4 / Math.max(0.25, f.cfg.foamRate[2])); hit.push(d(8 + i) / 4 * m * 0.02); slam.push(d(16 + i) * m * 0.5);
    let pan = 0, gain = 1; if (b?.eye) { const v = [lx * ((i & 3) + 0.5) / 4, 0.6, lz * (i > 3 ? 0.75 : 0.25)].map((p, a) => p - b.eye[a]), len = Math.hypot(...v), n = Math.hypot(...b.right); pan = v.reduce((s, c, a) => s + c * b.right[a] / n, 0) / Math.max(len, 0.3); gain = Math.min(2.2, 5.5 / Math.max(len, 1)); }
    pan = Math.max(-1, Math.min(1, pan * 1.25)); L.push(gain * Math.cos((pan + 1) * Math.PI / 4)); R.push(gain * Math.sin((pan + 1) * Math.PI / 4));
  }
  for (const a of [air, hit, slam]) for (let i = 0; i < PARTS; i++) a[i] *= start; return { air, hit, slam, out: d(24) * k, L, R };
}

const ROOM = { black: 0.1, room: 0.32, forest: 0.05, terrace: 0.04, sea: 0.02 }; // how much the surroundings echo

/** Plays the water. Browsers only allow sound after a click or a key press, so it starts with the first one. */
export class Sound {
  constructor(app) {
    this.app = app; this.on = true; this.volume = 0.5; this.busy = 0; this.old = null; try { Object.assign(this, JSON.parse(localStorage.sound ?? '{}')); } catch { /* private window: keep the defaults */ }
    const first = () => { if (this.on) this.start(); }; for (const k of ['pointerdown', 'pointerup', 'keydown']) addEventListener(k, first, { capture: true }); this.quit = () => { for (const k of ['pointerdown', 'pointerup', 'keydown']) removeEventListener(k, first, { capture: true }); };
  }
  save() { try { localStorage.sound = JSON.stringify({ on: this.on, volume: this.volume }); } catch { /* not remembered, that is all */ } }
  set(on, volume = this.volume) { this.on = on; this.volume = volume; this.save(); if (on) this.start(); this.node?.port.postMessage({ vol: on ? volume : 0 }); clearTimeout(this.rest); if (!on) this.rest = setTimeout(() => this.ctx?.suspend(), 400); this.onChange?.(); }
  async start() {
    if (this.ctx) { if (this.ctx.state === 'suspended') await this.ctx.resume(); if (this.ctx.state === 'running') this.quit(); return; } if (!window.AudioWorkletNode) return;
    const c = this.ctx = new AudioContext({ latencyHint: 'interactive' });
    try { await c.audioWorklet.addModule(new URL('./sound-worklet.js', import.meta.url)); const n = this.node = new AudioWorkletNode(c, 'water', { numberOfInputs: 0, outputChannelCount: [2] }); n.port.postMessage({ vol: this.on ? this.volume : 0 }); n.connect(c.destination); await c.resume(); if (c.state === 'running') this.quit(); }
    catch (e) { console.warn('No sound:', e.message); }
  }
  /** After every frame: read what happened in the water and pass it on. */
  async frame() {
    const { app } = this, { gpu, fluid: f } = app; if (!this.node || !this.on || app.paused || gpu.lost || this.busy > 1 || this.ctx.state !== 'running') return;
    this.busy++; const time = f.time, nr = this.asked = (this.asked ?? 0) + 1; try {
      const now = await counters(gpu), old = this.old; if (old && old.nr > nr) return; this.old = { now, time, nr }; const dt = time - (old?.time ?? time); if (dt <= 0 || dt > 0.5) return; // overtaken by a later reading; or the first one of a scene
      const s = app.timeScale, m = features(now, old.now, dt, app); for (const k of ['air', 'hit', 'slam']) m[k] = m[k].map(v => v * s); m.out *= s; m.pitch = Math.min(1.15, Math.max(0.3, s ** 0.5)); m.room = ROOM[app.renderer.place] ?? 0.1; this.last = m; this.node.port.postMessage(m); // slow motion sounds slower and deeper
    } catch { /* the device went away: silence */ } finally { this.busy--; }
  }
}
