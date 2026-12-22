// Sandbox UI: scene picker, tools, look controls and HUD. Plain DOM, no dependencies.
import { SCENES, OBJECTS } from './scenes.js'; import { remember, keep } from './quality.js';
const el = (tag, attrs = {}, ...kids) => { const e = document.createElement(tag); for (const [k, v] of Object.entries(attrs)) k.startsWith('on') ? e.addEventListener(k.slice(2), v) : k in e && k !== 'list' ? e[k] = v : e.setAttribute(k, v); e.append(...kids); return e; };

export const TOOLS = {
  stir: { name: 'Stir', key: 'Q', hint: 'Drag through the water to push it around' },
  grab: { name: 'Grab', key: 'W', hint: 'Drag a floating object' },
  pour: { name: 'Pour', key: 'E', hint: 'Hold to pour water in from above' },
  drop: { name: 'Drop object', key: 'D', hint: 'Click to drop the selected object' },
  ball: { name: 'Water ball', key: 'F', hint: 'Click to drop a sphere of water' },
  blast: { name: 'Blast', key: 'X', hint: 'Click to set off an underwater burst' },
};
const WATER = {
  Clear: { absorb: [0.40, 0.075, 0.042], scat: [0.012, 0.026, 0.032] }, Tropical: { absorb: [0.85, 0.09, 0.075], scat: [0.02, 0.10, 0.12] },
  Ocean: { absorb: [1.1, 0.30, 0.13], scat: [0.02, 0.07, 0.13] }, Lake: { absorb: [0.95, 0.42, 0.62], scat: [0.07, 0.12, 0.05] }, Distilled: { absorb: [0.08, 0.02, 0.01], scat: [0.001, 0.002, 0.003] },
  Muddy: { absorb: [4.3, 5.0, 6.4], scat: [2.3, 1.85, 1.3], mud: 1 },
};

export function buildUI(app) {
  const { fluid, renderer: r } = app, root = el('div', { id: 'ui' }); document.body.append(root);
  const btns = {}, set = (g, id) => { for (const k in g) g[k].setAttribute('aria-pressed', k === id); };
  // ---- scenes
  const sc = {}; const scenes = el('nav', { id: 'scenes', ariaLabel: 'Scenes' }, ...Object.entries(SCENES).map(([id, s], i) => sc[id] = el('button', { textContent: s.name, title: `Load scene (${i + 1})`, onclick: () => app.load(id) })));
  app.onScene = id => { set(sc, id); sync.forEach(f => f()); };
  // ---- tools
  const hint = el('span', { id: 'hint' }); const objSel = el('select', { ariaLabel: 'Object to drop', onchange: e => { app.object = e.target.value; app.setTool('drop'); } }, ...Object.entries(OBJECTS).map(([k, o]) => el('option', { value: k, textContent: o.label })));
  app.object = 'duck'; app.setTool = t => { app.tool = t; set(btns, t); hint.textContent = TOOLS[t].hint; };
  const bar = el('div', { id: 'tools', role: 'toolbar', ariaLabel: 'Tools' }, ...Object.entries(TOOLS).map(([k, t]) => btns[k] = el('button', { onclick: () => app.setTool(k), title: `${t.hint} (${t.key})` }, t.name, el('kbd', { textContent: t.key }))), objSel);
  const play = el('button', { onclick: () => app.setPaused(!app.paused) }); app.setPaused = p => { app.paused = p; play.textContent = p ? 'Resume' : 'Pause'; }; app.setPaused(false);
  const snd = app.sound, mute = el('button', { title: 'Sound on or off (M)', onclick: () => snd.set(!snd.on) }), said = () => { mute.textContent = snd.on ? 'Mute' : 'Unmute'; }; said();
  const ctl = el('div', { id: 'transport' }, play, el('button', { textContent: 'Reset', title: 'Restart scene (R)', onclick: () => app.load(app.sceneId) }), el('button', { textContent: 'Clear objects', onclick: () => { fluid.bodyCount = 0; } }), mute);
  // ---- sliders
  const sync = []; const slider = (label, get, put, min, max, step, fmt = v => (+v).toFixed(2)) => {
    const out = el('output'), inp = el('input', { type: 'range', min, max, step, ariaLabel: label, oninput: () => { put(+inp.value); out.textContent = fmt(inp.value); } });
    const f = () => { inp.value = get(); out.textContent = fmt(inp.value); }; f(); sync.push(f); return el('label', { className: 'row' }, el('span', { textContent: label }), inp, out); };
  const sky = (k, v) => { r.look[k] = v; clearTimeout(app.skyT); app.skyT = setTimeout(() => r.skyDirty = true, 60); }; const deg = v => `${Math.round(v)}°`;
  const toggle = (label, title, get, put) => { const inp = el('input', { type: 'checkbox', ariaLabel: label, onchange: () => put(inp.checked) }); const f = () => { inp.checked = get(); }; f(); sync.push(f); return el('label', { className: 'row', title }, el('span', { textContent: label }), inp); };
  const group = (t, open, ...k) => el('details', { open }, el('summary', { textContent: t }), ...k);
  const water = el('div', { className: 'chips' }); const wb = {}; for (const k in WATER) water.append(wb[k] = el('button', { textContent: k, onclick: () => { Object.assign(r.look, { mud: 0 }, structuredClone(WATER[k])); set(wb, k); } })); set(wb, 'Clear');
  const place = el('div', { className: 'chips' }), pb = {}; for (const [k, v] of [['Black', 'black'], ['Bedroom', 'room'], ['Rainforest', 'forest'], ['Terrace', 'terrace'], ['Open sea', 'sea']]) if (!fluid.small || v === 'black' || v === 'terrace') place.append(pb[v] = el('button', { textContent: k, onclick: () => { place.classList.add('busy'); r.setPlace(v).then(() => place.classList.toggle('busy', r.place !== r.look.place)); sync.forEach(f => f()); } }));
  const winds = [], skies = [];
  const showPlace = () => { set(pb, r.look.place); winds.forEach(w => w.hidden = r.look.place !== 'sea'); skies.forEach(w => w.hidden = ['black', 'room'].includes(r.look.place)); }; sync.push(showPlace);
  const resize = v => { remember(v); const u = new URL(location); u.searchParams.set('q', v); u.searchParams.set('scene', app.sceneId); location = u; };
  const q = el('select', { ariaLabel: 'Simulation quality', onchange: e => resize(e.target.value) }, ...['mini', 'low', 'medium', 'high', 'ultra'].map(v => el('option', { value: v, textContent: v[0].toUpperCase() + v.slice(1), selected: v === app.quality })));
  const rate = el('select', { ariaLabel: 'Frame rate target', title: 'Render resolution adapts to hold this rate', onchange: e => { app.pace.target = +e.target.value; app.pace.every = Math.max(1, Math.round(app.pace.hz / app.pace.target)); } }, ...[[60, 'About 60 fps'], [120, 'About 120 fps'], [1000, 'Display maximum']].map(([v, t]) => el('option', { value: v, textContent: t })));
  const speed = el('button', { textContent: 'Measure speed', title: 'Plays three scenes and writes down where the time goes', onclick: () => { panel.classList.remove('open'); app.measure(); } });
  const panel = el('aside', { id: 'panel' }, ...(fluid.small ? [speed] : []),
    group('Physics', true, slider('Speed', () => app.timeScale, v => app.timeScale = v, 0.05, 1.5, 0.05, v => `${(+v).toFixed(2)}×`), slider('Gravity', () => -(fluid.gravity ?? [0, -9.81, 0])[1], v => fluid.gravity = [(fluid.gravity ?? [0])[0], -v, 0], 0, 25, 0.1, v => `${(+v).toFixed(1)}`),
      slider('Tilt', () => (fluid.gravity ?? [0])[0], v => fluid.gravity = [v, (fluid.gravity ?? [0, -9.81])[1], 0], -8, 8, 0.1, v => (+v).toFixed(1)), slider('Liveliness', () => fluid.cfg.flip, v => fluid.cfg.flip = v, 0.8, 1, 0.005, v => (+v).toFixed(3)), slider('Whitewater', () => fluid.cfg.foamRate[2], v => fluid.cfg.foamRate[2] = v, 0, 3, 0.05), slider('Glass height', () => fluid.cfg.rim, v => { fluid.cfg.rim = v; r.reset = true; }, 0.4, 2.55, 0.05, v => `${(+v).toFixed(2)} m`), toggle('Open top', 'Water can splash over the rim and wet the ground', () => fluid.cfg.open, v => fluid.cfg.open = v)),
    group('Surroundings', true, place, ...(winds.push(slider('Wind (m/s)', () => r.look.wind, v => r.look.wind = v, 1, 18, 0.5, v => (+v).toFixed(1)), slider('Wind direction', () => r.look.windDir, v => r.look.windDir = v, 0, 360, 1, deg)), showPlace(), winds)),
    group('Light', true, slider('Height', () => r.sunEl, v => sky('sunEl', v), 1, 85, 0.5, deg), slider('Direction', () => r.look.sunAz, v => sky('sunAz', v), 0, 360, 1, deg), ...(skies.push(slider('Clouds', () => r.look.cloud, v => sky('cloud', v), 0, 0.9, 0.01), slider('Haze', () => r.look.turb, v => sky('turb', v), 0.1, 5, 0.1, v => (+v).toFixed(1))), showPlace(), skies)),
    group('Water', true, water, slider('Ripples', () => r.opt.ripple, v => r.opt.ripple = v, 0, 4, 0.05)),
    group('Sound', true, slider('Volume', () => snd.on ? snd.volume : 0, v => snd.set(v > 0, v || snd.volume), 0, 1, 0.05, v => `${Math.round(v * 100)}%`)),
    group('Camera', false, slider('Exposure', () => r.opt.exposure, v => r.opt.exposure = v, 0.3, 3, 0.05), slider('Field of view', () => r.camera.fov, v => r.camera.fov = v, 15, 80, 1, deg), slider('Aperture', () => r.opt.lens * 1000, v => r.opt.lens = v / 1000, 0, 60, 1, v => `${v} mm`)),
    group('Performance', false, ...(fluid.small ? [] : [speed]), el('label', { className: 'row' }, el('span', { textContent: 'Simulation' }), q), el('label', { className: 'row' }, el('span', { textContent: 'Frame rate' }), rate), slider('Max resolution', () => r.opt.maxScale, v => { r.opt.maxScale = v; if (r.opt.scale > v) r.setScale(v); }, 0.5, 1, 0.05, v => `${Math.round(v * 100)}%`), el('pre', { id: 'prof' })));
  const hud = el('div', { id: 'hud' }), offer = el('div', { id: 'offer', role: 'status', hidden: true }), name = v => v[0].toUpperCase() + v.slice(1);
  app.onSlow = v => { offer.replaceChildren(el('span', { textContent: `Only ${Math.round(app.fps)} frames per second here. A smaller simulation runs faster.` }), el('button', { ariaPressed: 'true', textContent: `Switch to ${name(v)}`, onclick: () => resize(v) }), el('button', { textContent: `Keep ${name(app.quality)}`, onclick: () => { keep(app.quality); offer.hidden = true; } })); offer.hidden = false; };
  const menu = el('button', { id: 'menu', textContent: 'Settings', ariaExpanded: 'false', onclick: () => menu.ariaExpanded = String(panel.classList.toggle('open')) });
  app.gpu.onError = t => { offer.replaceChildren(el('span', { textContent: `Something went wrong on this device: ${t.replace(/\s+/g, ' ').slice(0, 220)}` }), el('button', { textContent: 'Copy this report', onclick: e => app.copyReport(app.gpu.errors.join('\n\n').slice(0, 3000) + app.about(), e.target) }), el('button', { textContent: 'Close', onclick: () => { offer.hidden = true; } })); offer.hidden = false; }; if (app.gpu.errors?.length) app.gpu.onError(app.gpu.errors[0]);
  // ---- a phone held sideways shows the water and one small button. It brings the controls back, a touch on the water puts them away.
  const more = el('button', { id: 'more', innerHTML: '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path class="shut" d="M4 8h9m5 0h2M4 16h2m5 0h9"/><circle class="shut" cx="15.5" cy="8" r="2.2"/><circle class="shut" cx="8.5" cy="16" r="2.2"/><path class="ajar" d="M6 6l12 12M18 6L6 18"/></svg>', onclick: () => app.controls(!root.classList.contains('open')) });
  app.controls = on => { root.classList.toggle('open', on); more.ariaExpanded = String(on); more.ariaLabel = more.title = on ? 'Hide controls' : 'Show controls'; if (!on) { panel.classList.remove('open'); menu.ariaExpanded = 'false'; } }; app.controls(false);
  const flat = matchMedia('(orientation: landscape) and (max-height: 520px) and (pointer: coarse)'), doc = document.documentElement, ask = doc.requestFullscreen ?? doc.webkitRequestFullscreen; let asked = false;
  const turn = () => { app.sideways = flat.matches; root.classList.toggle('wide', app.sideways); app.controls(false); asked = false; if (!app.sideways && document.fullscreenElement) document.exitFullscreen?.().catch(() => {}); }; flat.addEventListener('change', turn); turn();
  addEventListener('pointerup', e => { if (!app.sideways || asked || e.pointerType === 'mouse' || !ask || document.fullscreenElement) return; asked = true; try { ask.call(doc, { navigationUI: 'hide' })?.catch?.(() => {}); } catch { /* not allowed here */ } }); // browsers hide their bars only after a touch, and Safari on iPhones may not do it at all
  root.append(scenes, menu, more, panel, el('footer', {}, offer, hint, el('div', { id: 'dock' }, ctl, bar)), hud); app.setTool('stir'); snd.onChange = () => { said(); if (document.activeElement?.ariaLabel !== 'Volume') sync.forEach(f => f()); };
  setInterval(() => { const t = app.gpu.prof.times, sum = Object.values(t).reduce((a, b) => a + b, 0); hud.textContent = `${Math.round(app.fps ?? 0)} fps   ${sum.toFixed(1)} ms GPU   ${Math.round(r.opt.scale * 100)}% res   ${(fluid.count / 1e6).toFixed(2)} M particles`;
    const pre = panel.querySelector('#prof'); if (pre.offsetParent) pre.textContent = Object.entries(t).sort((a, b) => b[1] - a[1]).map(([k, v]) => k.padEnd(12) + v.toFixed(2).padStart(6)).join('\n'); }, 400);
  setInterval(async () => { if (document.hidden || app.gpu.lost) return; fluid.count = (await app.gpu.read(app.gpu.res.CT, 0, 16, Uint32Array))[1]; }, 700);
  addEventListener('keydown', e => { if (e.target.matches('select') || e.ctrlKey || e.metaKey || e.altKey) return; const k = e.key.toUpperCase(), ids = Object.keys(SCENES);
    if (e.code === 'Space') { e.preventDefault(); e.target.blur?.(); app.setPaused(!app.paused); } else if (k === 'M') snd.set(!snd.on); else if (k === 'R') app.load(app.sceneId); else if (k === 'H') root.hidden = !root.hidden; else if (+k >= 1 && ids[+k - 1]) app.load(ids[+k - 1]);
    else { const t = Object.keys(TOOLS).find(t => TOOLS[t].key === k); if (t) app.setTool(t); } });
}

/** Mouse and touch input: tools act on the live water surface, dragging elsewhere orbits. */
export function bindInput(app) {
  const c = app.renderer.canvas, r = app.renderer, f = app.fluid; let mode = null, last = null, hit = null, plane = 0, body = null; const pts = new Map();
  const rel = e => { const b = c.getBoundingClientRect(); return [(e.clientX - b.left) / b.width, (e.clientY - b.top) / b.height]; };
  const inTank = p => p[0] > -0.05 && p[0] < f.size[0] + 0.05 && p[2] > -0.05 && p[2] < f.size[2] + 0.05 && p[1] > -0.02 && p[1] < f.size[1];
  const at = (e, d) => { const [x, y] = rel(e), k = r.ray(x, y), s = d / k.d.reduce((a, v, i) => a + v * r.b.fwd[i], 0); return { p: k.o.map((o, i) => o + k.d[i] * s), d: k.d }; };
  const depth = p => p.reduce((a, v, i) => a + (v - r.b.eye[i]) * r.b.fwd[i], 0), g = v => v.map(x => x / f.h);
  c.addEventListener('contextmenu', e => e.preventDefault());
  for (const t of ['touchstart', 'touchmove']) c.addEventListener(t, e => e.preventDefault(), { passive: false }); // else a swipe through the water counts as scrolling, and the browser swallows the next tap on a button
  c.addEventListener('pointerdown', async e => {
    if (app.sideways) app.controls(false); c.setPointerCapture(e.pointerId); pts.set(e.pointerId, [e.clientX, e.clientY]); last = [e.clientX, e.clientY]; if (pts.size === 2) { mode = 'pinch'; release(); return; }
    if (e.button === 1) { mode = 'pan'; return; } if (e.button === 2 || e.shiftKey) { mode = 'orbit'; return; }
    // Click tools still fire if the button was released before the GPU pick came back.
    mode = 'pending'; const t = app.tool, click = t === 'drop' || t === 'ball' || t === 'blast'; const h = await r.pick(...rel(e)); if (mode !== 'pending' && !click) return; hit = h.kind > 0 ? h.water : h.solid; const id = h.id - 10;
    if (!inTank(hit)) { if (mode === 'pending') mode = 'orbit'; return; } plane = depth(hit); const top = Math.min(f.size[1] - 0.35, Math.max(hit[1] + 0.8, 1.7));
    if (t === 'grab' && id >= 0 && id < f.bodyCount) { body = id; const b = await app.gpu.read(app.gpu.res.bodies, id * 128, 128); const c0 = [b[0], b[1], b[2]]; plane = depth(c0); const m = at(e, plane).p; app.grabOff = c0.map((v, i) => v - m[i]); f.grab = { id, pos: c0 }; mode = 'grab'; }
    else if (t === 'pour') { mode = 'pour'; app.pour = [hit[0], f.size[1] - 0.12, hit[2]]; }
    else if (t === 'drop') { const { label, ...o } = (await import('./scenes.js')).OBJECTS[app.object]; const a = Math.random() * 6.28, m = Math.max(...o.half) + 0.05; f.addBody({ ...o, pos: [Math.min(f.size[0] - m, Math.max(m, hit[0])), top, Math.min(f.size[2] - m, Math.max(m, hit[2]))], q: [0, Math.sin(a / 2), 0, Math.cos(a / 2)], ang: [Math.random() * 2 - 1, 0, Math.random() * 2 - 1] }); mode = null; }
    else if (t === 'ball') { const R = 0.32; f.emitQueue.push({ shape: 'ball', pos: [Math.min(f.size[0] - R, Math.max(R, hit[0])), f.size[1] - R - 0.1, Math.min(f.size[2] - R, Math.max(R, hit[2]))], r: R, vel: [0, -2, 0] }); mode = null; }
    else if (t === 'blast') { f.blast = { pos: g([hit[0], Math.max(0.1, hit[1] - 0.18), hit[2]]), r: 0.25 / f.h, v: 95, t: 0.1 }; mode = null; }
    else mode = 'stir';
  });
  c.addEventListener('pointermove', e => {
    if (!pts.has(e.pointerId)) return; const old = pts.get(e.pointerId); pts.set(e.pointerId, [e.clientX, e.clientY]); const dx = e.clientX - (last?.[0] ?? e.clientX), dy = e.clientY - (last?.[1] ?? e.clientY), cam = r.camera;
    if (mode === 'pinch' && pts.size === 2) { const [a, b] = [...pts.values()], o = [...pts.entries()].find(([k]) => k !== e.pointerId)[1]; cam.dist *= Math.hypot(old[0] - o[0], old[1] - o[1]) / Math.max(10, Math.hypot(a[0] - b[0], a[1] - b[1])); cam.dist = Math.min(30, Math.max(1, cam.dist)); return; }
    if (mode === 'orbit') { cam.yaw += dx * 0.005; cam.pitch = Math.min(1.54, Math.max(-0.06, cam.pitch + dy * 0.005)); }
    else if (mode === 'pan') { const s = cam.dist * r.b.ty * 2 / c.clientHeight; cam.target = cam.target.map((t, i) => t - r.b.right[i] * dx * s + r.b.up[i] * dy * s); cam.target[1] = Math.max(-0.2, cam.target[1]); }
    else if (mode === 'stir') { const a = at({ clientX: last[0], clientY: last[1] }, plane).p, b = at(e, plane), now = performance.now(), dt = Math.max(0.008, (now - (app.stirT ?? now - 16)) / 1000); app.stirT = now;
      const v = b.p.map((p, i) => Math.max(-9, Math.min(9, (p - a[i]) / Math.min(dt, 0.05)))); f.tool = { pos: g(b.p.map((p, i) => p + b.d[i] * 0.25)), r: 0.26 / f.h, dir: b.d, len: 0.45 / f.h, vel: v, k: 0.75 }; app.toolT = now; }
    else if (mode === 'grab') f.grab.pos = at(e, plane).p.map((v, i) => v + app.grabOff[i]);
    else if (mode === 'pour') { const p = at(e, plane).p; app.pour[0] = Math.min(f.size[0] - 0.15, Math.max(0.15, p[0])); app.pour[2] = Math.min(f.size[2] - 0.15, Math.max(0.15, p[2])); }
    last = [e.clientX, e.clientY];
  });
  const release = () => { f.tool = null; f.grab = null; app.pour = null; }; const up = e => { pts.delete(e.pointerId); if (!pts.size) { mode = null; release(); } };
  c.addEventListener('pointerup', up); c.addEventListener('pointercancel', up);
  c.addEventListener('wheel', e => { e.preventDefault(); r.camera.dist = Math.min(30, Math.max(0.6, r.camera.dist * Math.exp(e.deltaY * 0.0011))); }, { passive: false });
  app.pre = () => { if (f.tool && performance.now() - app.toolT > 60) f.tool = null; if (app.pour && !app.paused) f.emitQueue.push({ pos: app.pour, r: 0.11, vel: [0, -3.2, 0], turb: 0.25, get acc() { return app.pourAcc ?? 0; }, set acc(v) { app.pourAcc = v; } }); };
}
