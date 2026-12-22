// Plays recorded simulation steps (60 per second) through the synthesizer into a stereo WAV file.
import { writeFileSync } from 'node:fs';
export function wav(path, synth, steps, pad = 0.5) {
  const rate = synth.rate, per = rate / 60, n = Math.round((steps.length + pad * 60) * per), L = new Float32Array(n), R = new Float32Array(n); synth.volNow = synth.vol; let t0 = process.hrtime.bigint();
  for (let i = 0, o = 0; o < n; i++) { if (steps[i]) synth.feed(steps[i]); const e = Math.min(n, Math.round((i + 1) * per)); synth.process(L.subarray(o, e), R.subarray(o, e), e - o); o = e; }
  const ms = Number(process.hrtime.bigint() - t0) / 1e6, d = Buffer.alloc(44 + n * 4); d.write('RIFF', 0); d.writeUInt32LE(36 + n * 4, 4); d.write('WAVEfmt ', 8); d.writeUInt32LE(16, 16); d.writeUInt16LE(1, 20); d.writeUInt16LE(2, 22); d.writeUInt32LE(rate, 24); d.writeUInt32LE(rate * 4, 28); d.writeUInt16LE(4, 32); d.writeUInt16LE(16, 34); d.write('data', 36); d.writeUInt32LE(n * 4, 40);
  for (let i = 0; i < n; i++) { d.writeInt16LE(Math.round(Math.max(-1, Math.min(1, L[i])) * 32767), 44 + i * 4); d.writeInt16LE(Math.round(Math.max(-1, Math.min(1, R[i])) * 32767), 46 + i * 4); }
  writeFileSync(path, d); console.log(`${path}: ${(n / rate).toFixed(1)} s of sound took ${ms.toFixed(0)} ms to compute (${(ms / 10 / (n / rate)).toFixed(1)} % of one core)`); return { L, R };
}
