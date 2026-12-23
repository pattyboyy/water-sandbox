import { GPU } from './gpu.js'; import { Fluid, QUALITY } from './fluid.js'; import { Renderer, narrow } from './renderer.js'; import { SCENES } from './scenes.js'; import { buildUI, bindInput } from './ui.js'; import { Sound } from './sound.js'; import { pick, watcher } from './quality.js'; import { measure } from './speed.js';
const Q = new URLSearchParams(location.search), app = window.app = { paused: false, timeScale: 1, quality: 'high', clock: { frames: 0, script: 0, longest: 0 } };
const VERSION = '202612230132'; // set on every upload, the same as in version.txt
const canvas = document.getElementById('view'), msg = document.getElementById('msg'), fail = t => { document.body.append(msg); msg.textContent = t; };
/** A driver hiccup can take the graphics device away. Everything on it is gone then, so start over: at most twice a minute, and never in tests. */
const retry = () => {
  if (Q.has('test') && !Q.has('retry')) return false; let t = []; try { t = JSON.parse(sessionStorage.retries ?? '[]').filter(v => Date.now() - v < 60000); if (t.length >= 2 || !navigator.gpu) return false; sessionStorage.retries = JSON.stringify([...t, Date.now()]); } catch { return false; }
  setTimeout(() => location.reload(), 800); return true;
};
/** Browsers keep the scripts of a page for ten minutes, but the shaders always come fresh. Right after an update the two do not fit together: fetch the scripts again then, once. */
const renew = async failed => {
  try {
    if (!failed) { const r = await fetch('version.txt', { cache: 'no-store' }); if (!r.ok || (await r.text()).trim() === VERSION) return; app.outdated = true; }
    if (Date.now() - (sessionStorage.renewed ?? 0) < 600000) return; sessionStorage.renewed = Date.now();
    const own = new URL('.', location.href).href, files = performance.getEntriesByType('resource').map(e => e.name).filter(n => n.startsWith(own) && /\.(js|css)$/.test(n));
    await Promise.all([...files, 'src/sound-worklet.js'].map(async n => (await fetch(n, { cache: 'reload' })).arrayBuffer())); location.reload(); await new Promise(() => {});
  } catch { } // offline, or nothing may be stored: go on with what there is
};
let baseLook;
app.load = id => { const s = SCENES[id] ?? SCENES.dam, r = app.renderer; app.sceneId = SCENES[id] ? id : 'dam'; app.fluid.loadScene(structuredClone(s)); Object.assign(r.camera, structuredClone(s.camera)); r.camera.dist *= narrow(shape = aspect());
  if (s.look || app.sceneLook) { for (const k of ['cloud', 'sunEl', 'turb', 'sunAz']) r.look[k] = s.look?.[k] ?? baseLook[k]; r.skyDirty = true; } app.sceneLook = !!s.look; r.reset = true; app.onScene?.(app.sceneId); };
app.draw = () => { const e = app.gpu.device.createCommandEncoder(); app.renderer.render(e); const done = app.gpu.prof.end(e); app.gpu.device.queue.submit([e.finish()]); return done?.(); };
app.tick = dt => { app.pre?.(); app.gpu.prof.begin(); if (!app.paused) app.fluid.step(dt); const d = app.draw(); app.sound?.frame(); return d; };
/** Deterministic stepping for the test harness. */
app.advance = async (n, dt = 1 / 60, drawEvery = 1) => { for (let i = 0; i < n; i++) { app.pre?.(); app.gpu.prof.begin(); app.fluid.step(dt); if (i % drawEvery === 0 || i > n - 14) await app.draw(); if (i % 4 === 3) await app.gpu.device.queue.onSubmittedWorkDone(); } await app.gpu.device.queue.onSubmittedWorkDone(); };
const size = () => { const k = Math.min(devicePixelRatio, app.fluid?.small ? 1.5 : 2); return [(canvas.clientWidth || innerWidth) * k, (canvas.clientHeight || innerHeight) * k]; };
function aspect() { const [w, h] = size(); return w / h; }
/** The browser and what it offers, for a report. */
const about = g => `\n\n${navigator.userAgent}\nformats: ${g.compact ? 'compact' : 'wide'}\nlimits (device/adapter): ${['maxStorageBuffersPerShaderStage', 'maxStorageBuffersInFragmentStage', 'maxStorageBuffersInVertexStage', 'maxStorageTexturesPerShaderStage', 'maxSampledTexturesPerShaderStage', 'maxUniformBuffersPerShaderStage', 'maxBindingsPerBindGroup', 'maxComputeWorkgroupStorageSize', 'maxComputeInvocationsPerWorkgroup', 'maxBufferSize'].map(k => `${k.slice(3)} ${g.device.limits[k]}/${g.adapter.limits[k]}`).join(', ')}\nfeatures: ${[...g.device.features].join(' ')}\nlanguage: ${[...(navigator.gpu.wgslLanguageFeatures ?? [])].join(' ')}`;
app.about = () => about(app.gpu); app.copyReport = async (text, button) => { try { await navigator.clipboard.writeText(text); button.textContent = 'Copied'; } catch { button.textContent = 'Please take a screenshot'; } };
/** Some shaders were rejected: wait for the others, then list all of them with the reasons, so that one report is enough. */
async function rejected(e) {
  if (app.outdated) return fail('This page is just being updated. Please open it again in a few minutes.');
  const g = app.gpu; for (let i = 0; i < 120 && g.working.size; i++) { fail(`This browser rejects ${g.failed.size} of ${g.todo} shaders. Checking the others…`); await new Promise(r => setTimeout(r, 250)); }
  const why = new Map(); for (const [k, m] of g.failed) { const t = m.replace(/^WGSL /, '').replaceAll(k, '').replace(/^:\d+: /, '').trim(); why.set(t, [...(why.get(t) ?? []), k]); }
  const text = `${g.failed.size} of ${g.todo} shaders rejected\n\n` + [...why].map(([t, k]) => `${k.join(', ')}\n${t.slice(0, 420)}`).join('\n\n') + `` + about(g);
  report('This browser does not accept some parts of the simulation yet. Please send this report:', text); console.error(text); throw e;
}
/** A page of text over the simulation, with a button to copy it. */
function report(title, text, close = false) {
  fail(''); const pre = document.createElement('pre'), copy = document.createElement('button'), row = document.createElement('div'); pre.textContent = text; copy.textContent = 'Copy this report'; copy.onclick = () => app.copyReport(text, copy); row.append(copy);
  if (close) { const x = document.createElement('button'); x.textContent = 'Close'; x.onclick = () => { msg.className = ''; msg.remove(); }; row.append(' ', x); } msg.className = 'report'; msg.append(title, row, pre);
}
app.measure = async () => { if (app.measuring) return; app.measuring = true; try { const text = await measure(app, fail); report('Where the time goes on this device:', text + about(app.gpu), true); return text; } finally { app.measuring = false; } };
app.ready = (async () => {
  const newest = renew(), gpu = app.gpu = await GPU.create(); await newest; gpu.onLost = i => { if (retry()) fail('The graphics card dropped the page. Starting again…'); else fail(`The GPU device was lost (${i.message || i.reason}). Reload the page to restart.`); };
  app.quality = pick(Q, gpu.adapter.info); const tooSlow = watcher(app.quality);
  let from = performance.now(); const show = () => { if (app.stopped) return; const s = (performance.now() - from) / 1000, w = [...(gpu.working ?? [])].sort((a, b) => a[1] - b[1]).slice(0, 4).map(([k, t]) => `${k} ${Math.round((performance.now() - t) / 1000)} s`); msg.textContent = `Compiling shaders… ${gpu.done ?? 0} of ${gpu.todo ?? 0}${s > 25 ? `\n${Math.round(s)} seconds so far. Working on: ${w.join(', ')}` : ''}`; };
  gpu.onProgress = show; const clock = setInterval(show, 1000);
  app.fluid = new Fluid(gpu, QUALITY[app.quality]); if (app.fluid.small) gpu.lanes = 4; if (Q.has('lanes')) gpu.lanes = +Q.get('lanes'); [canvas.width, canvas.height] = size();
  app.renderer = new Renderer(gpu, app.fluid, canvas); baseLook = structuredClone(app.renderer.look); await Promise.all([app.renderer.compile(), app.fluid.compile()]); gpu.onProgress = null; clearInterval(clock);
  app.sound = new Sound(app); buildUI(app); bindInput(app); app.load(Q.get('scene') ?? 'dam'); msg.remove(); if (Q.has('test')) document.getElementById('ui').hidden = !Q.has('ui'); else { requestAnimationFrame(loop); setInterval(() => { const r = app.renderer, q = tooSlow(performance.now(), { fps: app.fps ?? 60, coarse: r.opt.scale <= r.opt.minScale * 1.1, paused: app.paused || document.hidden }); if (q) app.onSlow?.(q); }, 500); } return 'ok';
})().catch(async e => { app.stopped = true; const g = app.gpu; if (g && !Q.has('test')) await renew(true); if (g?.failed.size) return rejected(e); if (retry()) fail('The graphics card dropped the page while it was starting. Trying again…'); else fail(e.message); console.error(e); throw e; });
// Frame pacing: draw on every n-th display refresh, never queue more than two frames, and trade render
// resolution for speed. An uncapped loop would keep the GPU at 100% and starve every other program.
const pace = app.pace = { target: 60, hz: 60, every: 1, inflight: 0, gaps: [], n: 0, wait: 30 };
let last = 0, lastRaf = 0, sm = 1 / 60;
function loop(t) {
  if (app.gpu.lost) return; requestAnimationFrame(loop); const gap = t - lastRaf; lastRaf = t;
  if (gap > 1 && gap < 60 && pace.gaps.push(gap) >= 60) { pace.gaps.sort((a, b) => a - b); const one = pace.gaps.filter(g => g < pace.gaps[6] * 1.5); pace.hz = Math.min(500, 1000 * one.length / one.reduce((a, b) => a + b, 0)); pace.gaps.length = 0; const e = pace.hz / pace.target; if (Math.abs(e - pace.every) > 0.58) pace.every = Math.max(1, Math.round(e)); } // not back and forth where the estimate lies near a half (90 and 150 Hz)
  if (++pace.n < pace.every || pace.inflight >= 2) return; pace.n = 0;
  const dt = Math.min(0.1, (t - last) / 1000 || 1 / 60); last = t; sm += (Math.min(dt, app.fluid.small ? 1 / 30 : 1 / 40) - sm) * 0.12; app.fps = 1 / (1 / (app.fps || 60) * 0.95 + dt * 0.05); // physics follows a smoothed clock; the step is capped so slow frames cannot explode
  const c = app.clock, t0 = performance.now(); app.tick(Math.max(sm, 1 / 400) * app.timeScale); c.script += performance.now() - t0; c.frames++; c.longest = Math.max(c.longest, dt * 1000); pace.inflight++; app.gpu.device.queue.onSubmittedWorkDone().finally(() => pace.inflight--); if (--pace.wait <= 0) adapt();
}
function adapt() {
  const r = app.renderer, o = r.opt, T = app.gpu.prof.times, all = Object.values(T).reduce((a, b) => a + b, 0), px = T.trace ?? 0; pace.wait = 8; if (!px) return;
  
  // When physics alone misses the target, blurring the picture would not save it: tracing always keeps a fair share. Drops belong to the picture here, but only the rays get cheaper with fewer pixels.
  const budget = pace.budget = Math.max(pace.every * 1000 / pace.hz * 0.85, (all - px - (T.spray ?? 0)) / 0.705), want = Math.min(o.maxScale, Math.max(o.minScale, o.scale * Math.sqrt(Math.max(0.05, (budget - all + px) / px)))), k = want / o.scale;
  if (k < 0.96 || k > 1.05 || (k > 1.001 && want === o.maxScale)) { r.setScale(o.scale + Math.max(-0.12, Math.min(0.05, want - o.scale))); pace.wait = 24; }
}
/** A turned phone also changes how far away the camera has to stand (see narrow). */
let shape = aspect(); const fit = () => { const r = app.renderer, [w, h] = size(), a = w / h; if (!r || ((w | 0) === r.w && (h | 0) === r.h)) return; r.camera.dist *= narrow(a) / narrow(shape); shape = a; r.resize(w, h); };
addEventListener('resize', () => { fit(); setTimeout(fit, 350); }); // iPhones report the new size a little late
