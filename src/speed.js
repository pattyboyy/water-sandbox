// Speed report: plays three scenes for a few seconds each and writes down where the time goes. Phones differ too much to guess it.
const wait = ms => new Promise(r => setTimeout(r, ms));
const SCENES = [['dam', 'Dam break'], ['falls', 'Waterfall'], ['pool', 'Pool']];

export async function measure(app, say, { settle = 2500, length = 4000 } = {}) {
  const was = app.sceneId, paused = app.paused, f = app.fluid, r = app.renderer, out = [], secs = Math.round(SCENES.length * (settle + length) / 1000); if (paused) app.setPaused(false); app.gpu.prof.detail = true;
  for (const [i, [id, name]] of SCENES.entries()) {
    app.load(id); say(`Measuring: ${name} (${i + 1} of ${SCENES.length}, ${secs} s in all). Please leave the screen on.`); await wait(settle);
    const c = app.clock, a = { ...c }, T = {}; let n = 0; c.longest = 0; const t0 = performance.now();
    while (performance.now() - t0 < length) { await wait(200); n++; for (const k in app.gpu.prof.times) T[k] = (T[k] ?? 0) + app.gpu.prof.times[k]; }
    const t = performance.now() - t0, k = Math.max(1, c.frames - a.frames), all = Object.values(T).reduce((x, y) => x + y, 0) / n;
    out.push(`${name}: ${(1000 * k / t).toFixed(1)} fps, longest frame ${Math.round(c.longest)} ms, JavaScript ${((c.script - a.script) / k).toFixed(1)} ms, graphics ${all.toFixed(1)} ms, ${(f.count / 1e6).toFixed(2)} M particles, ${f.sub} step${f.sub > 1 ? 's' : ''}, picture ${r.rw}x${r.rh} for ${r.w}x${r.h}\n  `
      + Object.keys(T).sort((x, y) => T[y] - T[x]).map(x => `${x} ${(T[x] / n).toFixed(2)}`).join(', '));
  }
  app.gpu.prof.detail = false; app.load(was); if (paused) app.setPaused(true);
  return `Speed report, size ${app.quality}, ${r.place}, screen ${innerWidth}x${innerHeight} at ${devicePixelRatio}, ${Math.round(app.pace.hz)} Hz${app.gpu.errors.length ? `\ngraphics errors: ${app.gpu.errors.slice(0, 3).join(' | ').slice(0, 600)}` : ''}\n\n${out.join('\n\n')}`;
}
