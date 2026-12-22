// Which simulation size a visitor starts with. The address (?q=) comes first, then what was chosen last time, then a guess from the graphics card.
import { QUALITY } from './fluid.js';
const ORDER = Object.keys(QUALITY); // small to large
const stored = (k, v) => { try { if (v === undefined) return localStorage[k]; localStorage[k] = v; } catch { /* private window: not remembered, that is all */ } };

/** Guess from what the browser tells about the card: its maker and generation, not its model. So it only sorts out what is surely too slow for High; the rest is measured (watch). */
export function guess({ vendor = '', architecture = '' } = {}, touch = false) {
  const v = vendor.toLowerCase(), a = architecture.toLowerCase(); if (touch) return 'mini';
  if (v === 'nvidia') return /^(ampere|lovelace|blackwell)/.test(a) || !a ? 'high' : /^turing/.test(a) ? 'medium' : 'low';
  if (v === 'amd') return /^rdna-[3-9]/.test(a) ? 'high' : /^rdna-2/.test(a) ? 'medium' : 'low';
  return ['intel', 'apple', 'qualcomm', 'arm', 'img-tec', 'samsung', 'microsoft'].includes(v) ? 'low' : 'medium';
}
export function pick(query, info) {
  if (query.get('q') in QUALITY) return query.get('q'); if (query.has('test')) return 'high';
  const last = stored('quality'); return last in QUALITY ? last : guess(info, typeof matchMedia === 'function' && matchMedia('(pointer: coarse)').matches);
}
export const remember = q => stored('quality', q);

/** Looks at the frame rate while the picture is already as coarse as it may get. After several slow seconds in a row it offers the next smaller size, once: a game
 *  in the background can slow the page down as well, so the choice is left to the visitor. Returns the size to offer or null. */
export function watcher(now, { below = 24, seconds = 6, settle = 5 } = {}) {
  let start = -1, slow = 0, last = 0, done = false;
  return (t, { fps, coarse, paused }) => {
    if (done) return null; if (start < 0) { start = last = t; return null; } const dt = Math.min((t - last) / 1000, 1); last = t;
    if ((t - start) / 1000 < settle || paused) return null; slow = fps < below && coarse ? slow + dt : Math.max(0, slow - 2 * dt); if (slow < seconds) return null;
    done = true; const i = ORDER.indexOf(now); return i > 0 && !stored('keep:' + now) ? ORDER[i - 1] : null;
  };
}
export const keep = q => stored('keep:' + q, '1');
