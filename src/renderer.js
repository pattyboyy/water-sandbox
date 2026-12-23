// Ray-traced renderer: sky bake -> sun photons (caustics) -> path-traced frame -> TAA -> bloom -> AgX.
import { Forest, LAYERS } from './forest.js'; import { Room } from './room.js';
const norm = v => { const l = Math.hypot(...v) || 1; return v.map(x => x / l); };
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const halton = (i, b) => { let f = 1, r = 0; while (i > 0) { f /= b; r += f * (i % b); i = Math.floor(i / b); } return r; };

export class Camera {
  constructor() { this.target = [2.5, 0.6, 1.25]; this.yaw = 0.9; this.pitch = 0.28; this.dist = 6; this.fov = 38; }
  basis(aspect) {
    const cp = Math.cos(this.pitch), sp = Math.sin(this.pitch);
    const back = [Math.cos(this.yaw) * cp, sp, Math.sin(this.yaw) * cp];
    const eye = this.target.map((t, i) => t + back[i] * this.dist), fwd = back.map(x => -x);
    const right = norm(cross(fwd, [0, 1, 0])), up = cross(right, fwd), t = Math.tan(this.fov * Math.PI / 360) * narrow(aspect);
    return { eye, fwd, right, up, tx: t * aspect, ty: t };
  }
}

/** Upright phones: half of what the picture lacks in width comes from a wider view, the other half from standing further back (main.js). */
export const narrow = aspect => Math.sqrt(Math.min(2.4, Math.max(1, 1.25 / aspect)));

/** Two axes across the direction of the sun. The light maps and the shadow of the leaves must use the same ones. */
const across = sun => { const su = norm(cross(Math.abs(sun[1]) > 0.9999 ? [1, 0, 0] : [0, 1, 0], sun)); return [su, cross(sun, su)]; };
export class Renderer {
  constructor(gpu, fluid, canvas) {
    const half = this.half = fluid.small ? 2 : 1; this.gpu = gpu; this.fluid = fluid; this.canvas = canvas; this.camera = new Camera(); this.frame = 0; this.reset = true;
    this.ctx = canvas.getContext('webgpu'); this.format = navigator.gpu.getPreferredCanvasFormat();
    this.ctx.configure({ device: gpu.device, format: this.format, alphaMode: 'opaque' });
    this.opt = { scale: 0.8, minScale: 0.5, maxScale: 1, taa: 0.1, sharp: 0.35, exposure: 1.1, contrast: 1.26, sat: 1.16, ripple: 1.0, film: 0.010, fine: 2, sheen: 0.12, strip: 7, lens: 0, caustics: true, foam: 1, mblur: 0.02, pn: 768 / half, cauBlend: 0.4 }; if (fluid.small) Object.assign(this.opt, { scale: 0.5, minScale: 0.35 });
    this.look = { sunEl: 21, sunAz: 214, turb: 0.65, cloud: 0.31, seed: 3, absorb: [0.40, 0.075, 0.042], scat: [0.012, 0.026, 0.032],
      floorA: [0.80, 0.83, 0.82], floorB: [0.62, 0.72, 0.74], darkA: [0.13, 0.22, 0.27], darkB: [0.08, 0.16, 0.21], solidTint: [1, 1, 1], tile: 0.25, glass: 1, place: 'black', wind: 7, windDir: 62 };
    const T = GPUTextureUsage, R = gpu.res;
    this.V = gpu.uniform('V', {
      eye: 'vec4f', fwd: 'vec4f', right: 'vec4f', up: 'vec4f', sun: 'vec4f', su: 'vec4f', sv: 'vec4f', pu: 'vec4f', pv: 'vec4f', sunW: 'vec4f', L: 'vec4f', solLo: 'vec4f', solHi: 'vec4f', absorb: 'vec4f', scat: 'vec4f',
      floorA: 'vec4f', floorB: 'vec4f', solidTint: 'vec4f', res: 'vec4f', ores: 'vec4f', jit: 'vec4f', pjit: 'vec4f', prect: 'vec4f', pickDir: 'vec4f', prevVP: 'mat4x4f', gext: 'vec2f',
      lext: 'f32', margin: 'f32', gy: 'f32', h: 'f32', pix: 'f32', time: 'f32', pn: 'vec2u', tile: 'f32', glass: 'f32', ripple: 'f32', film: 'f32', fine: 'f32', sheen: 'f32', strip: 'f32', waterY: 'f32', lens: 'f32', focus: 'f32',
      cauBlend: 'f32', taa: 'f32', reset: 'f32', exposure: 'f32', contrast: 'f32', sat: 'f32', sharp: 'f32', foamK: 'f32', frame: 'u32', nBodies: 'u32', hasSolid: 'u32', sea: 'f32', seaY: 'f32', wood: 'f32', rim: 'f32', room: 'f32', black: 'f32', simDt: 'f32', mblur: 'f32', metal: 'f32' });
    this.K = gpu.uniform('K', { sun: 'vec4f', sunI: 'f32', turb: 'f32', cloud: 'f32', seed: 'f32', row: 'f32', neutral: 'f32', lamp: 'vec4f' });
    this.LM = gpu.uniform('LM', { ext: 'array<vec4f,3>', box: 'array<vec4f,3>' });
    gpu.sampler('smpR', { magFilter: 'linear', minFilter: 'linear', mipmapFilter: 'linear', addressModeU: 'repeat', addressModeV: 'repeat' });
    this.skySize(fluid.small ? 1024 : 4096); gpu.texture('noiseTex', 'rgba16float', [1024, 1024], { mips: 11 });
    gpu.buffer('light', 'vec4f', 11, GPUBufferUsage.UNIFORM); gpu.buffer('expo', 'f32', 4); gpu.buffer('pickOut', 'vec4f', 4); gpu.buffer('photon', 'vec4f', this.opt.pn ** 2 * 2);
    const att = T.RENDER_ATTACHMENT | T.TEXTURE_BINDING;
    // Sunlight on the tank floor, on the ground and on objects. All three are drawn at once, side by side in cauRaw, with gaps so wide that no light shows up in the next map.
    const a = 1024 / half, gap = 32; this.maps = { cauFloor: [0, 0, 2 * a, a], cauGround: [0, a + gap, a, a], cauLight: [a + gap, a + gap, a, a] }; gpu.texture('cauRaw', 'rgba16float', [2 * a + gap, 2 * a + gap], { usage: att });
    for (const [n, b] of Object.entries(this.maps)) for (const k of [n, n + 'P']) gpu.texture(k, 'rgba16float', b.slice(2));
    this.quads = gpu.device.createBuffer({ label: 'quads', size: 768, usage: GPUBufferUsage.INDEX, mappedAtCreation: true }); // two triangles for each of 64 cells
    new Uint16Array(this.quads.getMappedRange()).set(Array.from({ length: 384 }, (_, i) => (i / 6 | 0) * 4 + [0, 1, 2, 0, 2, 3][i % 6])); this.quads.unmap();
    this.SE = gpu.uniform('SE', { A: 'vec4f', B: 'vec4f', C: 'vec4f', D: 'vec4f', E: 'vec4f' }); this.CI = [0, 1, 2].map(c => { const u = gpu.uniform('CI', { c: 'f32' }); u.set({ c }).upload(); return u; });
    const sea = fluid.small ? 4 : 256; /* phones have no open sea */ gpu.buffer('sea', 'vec4f', sea * sea * 6); gpu.buffer('seaF', 'f32', sea * sea * 3); for (const n of ['D', 'N']) for (const c of [0, 1, 2]) { gpu.texture('sea' + n + c, 'rgba16float', [sea, sea], { mips: Math.log2(sea) + 1 }); const t = R['sea' + n + c]; t.view = t.tex.createView(); }
    this.forest = new Forest(gpu); this.room = new Room(gpu); this.place = null; this.compiling = {};
    this.resize(canvas.width, canvas.height);
  }

  async compile() {
    const g = this.gpu, R = g.res, f16 = R.hdr;
    const alias = { out: f16, src: f16, prev: f16, hist: f16, low: f16, bloom: f16, srcT: R.tDepth, outT: R.tDepth, wetIn: R.wetTex, wetOut: R.wetTmp, cloudOut: R.cloudTex, outD: g.mipView(R.seaD0, 0), outN: g.mipView(R.seaN0, 0) };
    const add = { srcFactor: 'one', dstFactor: 'one', operation: 'add' }, over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha', operation: 'add' };
    const load = (f, o) => g.load(f, { ...o, alias }), hdr = { format: 'rgba16float' }, draw = (k, t = { format: this.format }) => g.renderPipeline(k, { targets: [t].flat() }), drops = [{ ...hdr, blend: { color: over, alpha: over } }, { ...hdr, writeMask: 0 }]; // drops go on the picture but not into the history (post.taa)
    // The path tracer takes longest by far, so it goes first.
    await Promise.all([this.setPlace(this.look.place), load('sky.wgsl', this.fluid.small ? { only: ['studio', 'irradiance', 'mip', 'noise'] } : {}), load('caustics.wgsl'), load('splat.wgsl').then(() => draw('splat.splat', { ...hdr, blend: { color: add, alpha: add } })), load('post.wgsl', { extra: { COARSE: this.fluid.small } }).then(() => Promise.all([draw('post.present'), draw('post.taa', [hdr, hdr])])),
      load('spray.wgsl').then(() => Promise.all(['spray.draw', 'spray.drops', 'spray.spill'].map(k => draw(k, drops)))), load('spill.wgsl', this.fluid.small ? { only: ['begin', 'move', 'end', 'sweep', 'cloud', 'cloudMap'] } : { extra: { FLOOR: true } }), ...(this.fluid.small ? [] : [load('ocean.wgsl'), load('ocean.wgsl', { variant: 'COL', only: ['fft'] })])]);
    const enc = g.device.createCommandEncoder();
    g.compute(enc, 'init', p => { p.run('sky.noise', 128, 128, 1, { out: g.mipView(R.noiseTex, 0) }); this.mips(p, R.noiseTex); }); g.device.queue.submit([enc.finish()]);
  }
  mips(p, tex) {
    for (let m = 1; m < tex.mips; m++) p.run('sky.mip', Math.ceil((tex.size[0] >> m) / 8) || 1, Math.ceil((tex.size[1] >> m) / 8) || 1, 1, { src: this.gpu.mipView(tex, m - 1), out: this.gpu.mipView(tex, m) });
  }

  resize(w, h) {
    const g = this.gpu; this.w = Math.max(16, w | 0); this.h = Math.max(16, h | 0); this.canvas.width = this.w; this.canvas.height = this.h;
    this.setScale(this.opt.scale);
    this.fit();
    for (const n of ['histA', 'histB', 'full']) g.texture(n, 'rgba16float', [this.w, this.h], { usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.RENDER_ATTACHMENT });
    this.nb = Math.max(3, Math.min(7, Math.floor(Math.log2(Math.min(this.w, this.h))) - 3)); const b = [this.w >> 1, this.h >> 1];
    g.texture('bloomD', 'rgba16float', b, { mips: this.nb }); g.texture('bloomU', 'rgba16float', b, { mips: this.nb }); this.reset = true;
  }

  /** Buffers for the traced picture. The PC takes them at full size; phones trace about half of it and only make room for a little more. */
  fit() {
    const g = this.gpu, small = this.fluid.small, k = small ? Math.min(1, this.opt.scale + 0.1) : 1, s = [Math.ceil(this.w * k), Math.ceil(this.h * k)];
    g.texture('hdr', 'rgba16float', s, { usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING }); g.texture('tDepth', small ? 'r32float' : 'rg32float', s); // lite.wgsl writes nothing but the distance
  }
  skySize(w) { const g = this.gpu; if (g.res.skyTex?.size[0] !== w) g.texture('skyTex', 'rgba16float', [w, w / 2], { mips: 9 }); }

  /** Traced resolution relative to the canvas. It can change every frame. */
  setScale(s) { this.opt.scale = Math.min(1, Math.max(0.3, s)); this.rw = Math.max(16, Math.round(this.w * this.opt.scale)); this.rh = Math.max(16, Math.round(this.h * this.opt.scale)); }

  /** Under the trees a low sun would never reach the clearing; in the bedroom it is a lamp on the ceiling. */
  get sunEl() { return Math.max({ forest: 40, room: 58, black: 58 }[this.place] ?? 0, this.look.sunEl); }
  sunDir() { const e = this.sunEl * Math.PI / 180, a = this.look.sunAz * Math.PI / 180; return [Math.cos(e) * Math.cos(a), Math.sin(e), Math.cos(e) * Math.sin(a)]; }
  light() { const g = this.gpu, e = g.device.createCommandEncoder(); g.compute(e, 'sky', p => { this.mips(p, g.res.skyTex); p.run('sky.irradiance', 1); }); g.device.queue.submit([e.finish()]); }
  /** The bedroom's light starts rough and keeps improving over the next few seconds (see render). */
  bakeRoom() {
    this.skyDirty = false; const s = this.sunDir(), key = s.join(); if (key === this.roomKey) return; this.roomKey = key;
    this.room.build(s, this.fluid.size); this.K.set({ sun: [...s, 0], sunI: 20, lamp: [8.4, 7.7, 6.6, 1] }).upload(); this.view(); this.light(); for (let i = 0; i < 16; i++) this.room.gather(); this.room.join(); this.light();
  }
  /** Switch the surroundings. Their version of the path tracer is compiled on first use; until then the old ones stay. */
  async setPlace(p) {
    const small = this.fluid.small; if (small && p !== 'terrace') p = 'black'; /* the others would need the big shader */ this.look.place = p; const v = p.toUpperCase(), file = small ? 'lite' : 'render', k = `${file}.trace@${v}`; if (!this.gpu.kernels[k]) await (this.compiling[k] ??= Promise.all([this.gpu.load(file + '.wgsl', { variant: v, alias: { out: 'hdr', outT: 'tDepth' } }), { room: this.room, forest: this.forest }[p]?.compile(), small && p !== 'black' && this.gpu.load('sky.wgsl', { only: ['sky'], alias: { out: 'hdr' } })]));
    if (this.look.place === p && this.place !== p) { this.place = p; this.tracer = k; this.skyDirty = true; this.reset = true; }
  }
  /** Bake sky, clouds and lighting. Split into bands so no single submission hogs the GPU. */
  bakeSky() {
    const g = this.gpu, R = g.res, l = this.look, q = g.device.queue; if (this.place === 'room') return this.bakeRoom(); this.roomKey = null; this.skySize(this.fluid.small && this.place === 'black' ? 1024 : 4096 / this.half); // black is a few soft lamps: they need no fine picture
    if (this.place === 'black') { this.skyDirty = false; this.K.set({ sun: [...this.sunDir(), 0], sunI: 20, lamp: [9.2, 9.1, 8.8, 0.7] }).upload(); const e = g.device.createCommandEncoder(); g.compute(e, 'sky', p => p.run('sky.studio', R.skyTex.size[0] / 8, R.skyTex.size[1] / 8, 1, { out: g.mipView(R.skyTex, 0) })); q.submit([e.finish()]); return this.light(); }
    this.K.set({ lamp: [0, 0, 0, 0], sun: [...this.sunDir(), 0], sunI: 20, turb: l.turb, cloud: l.cloud, seed: l.seed, neutral: this.place === 'forest' ? 0.6 : 0 });
    for (let row = 0; row < 2048 / this.half; row += 128) {
      this.K.set({ row }).upload(); const e = g.device.createCommandEncoder(); g.compute(e, 'sky', p => p.run('sky.sky', 512 / this.half, 16, 1, { out: g.mipView(R.skyTex, 0) })); q.submit([e.finish()]);
    }
    const light = () => { const e = g.device.createCommandEncoder(); g.compute(e, 'sky', p => { this.mips(p, R.skyTex); p.run('sky.irradiance', 1); }); q.submit([e.finish()]); };
    light(); this.skyDirty = false; if (this.place === 'forest') { const s = this.sunDir(); this.forest.bake(s, ...across(s), this); light(); }
  }

  view() {
    const f = this.fluid, o = this.opt, l = this.look, b = this.camera.basis(this.w / this.h), sun = this.sunDir(), L = f.size, m = 0.18;
    const [su, sv] = across(sun);
    const black = +(this.place === 'black'), sea = +(this.place === 'sea'), wood = +(this.place === 'forest'), room = this.place === 'room' ? this.room.groups ?? 0 : 0, gy = sea ? -8 : -0.32, seaY = -0.62, c = L.map(v => v / 2);
    if (this.rays?.key !== '' + [sun, L]) {
      // The lattice of sun rays is laid out on the level, so that its cells fall on the floor as squares, and turned so that few rays miss the tank.
      // Its lines keep 10 degrees away from the rows of the floor map (off), or the light would flicker. k: how much longer the level is than what the sun sees of it.
      const k = Math.min(1 / sun[1], 2), P = [...Array(8).keys()].map(i => [(i & 1 ? L[0] + m : -m) - c[0], (i & 2 ? L[1] : 0) - c[1], (i & 4 ? L[2] + m : -m) - c[2]]).map(p => [dot(p, su), dot(p, sv) * k]);
      const F = [...Array(90).keys()].map(i => { const x = Math.cos(i * Math.PI / 180), y = Math.sin(i * Math.PI / 180), pu = su.map((v, i) => v * x + sv[i] * y / k), pv = sv.map((v, i) => v * x / k - su[i] * y), A = P.map(p => p[0] * x + p[1] * y), B = P.map(p => p[1] * x - p[0] * y), r = [Math.min(...A), Math.min(...B), Math.max(...A), Math.max(...B)];
        const off = Math.min(...[pu, pv].map(v => { const q = v[1] / sun[1], a = (Math.atan2(v[2] - sun[2] * q, v[0] - sun[0] * q) * 180 / Math.PI + 360) % 90; return Math.min(a, 90 - a); })); return { pu, pv, r, w: r[2] - r[0], h: r[3] - r[1], off, area: (r[2] - r[0]) * (r[3] - r[1]) }; });
      const lim = Math.min(10, Math.max(...F.map(f => f.off))), b = F.filter(f => f.off >= lim).reduce((x, y) => y.area < x.area ? y : x), s = Math.sqrt(Math.max(F[0].area, b.area)) / o.pn; this.rays = { ...b, k, key: '' + [sun, L], n: [b.w / s | 0, b.h / s | 0] };
    }
    const lext = Math.hypot(...L) / 2 + m, gext = [L[0] / 2 + 3.5, L[2] / 2 + 3.5], i = (this.frame % 16) + 1, k = 1 / 1.333, si = k; // refracted sun direction, pointing up
    const ct = Math.sqrt(1 - k * k * (1 - sun[1] ** 2)), sunW = [sun[0] * si, ct, sun[2] * si];
    const tc = [b.right.map(x => x / b.tx), b.up.map(x => x / b.ty), b.fwd], M = new Float32Array(16);
    [tc[0], tc[1], [0, 0, 0], tc[2]].forEach((v, row) => { for (let q = 0; q < 3; q++) M[q * 4 + row] = v[q]; M[12 + row] = row === 2 ? 1 : -dot(v, b.eye); });
    f.setGround(black ? 3 : room ? 2 : wood ? 1 : 0); if (room) this.clampEye(b);
    if (wood) { const x = b.eye[0] - c[0], z = b.eye[2] - c[2], q = Math.hypot(x, z) / (LAYERS[0] - 0.8); if (q > 1) { b.eye[0] = c[0] + x / q; b.eye[2] = c[2] + z / q; } b.eye[1] = Math.max(b.eye[1], gy + 0.15); }
    if (sea) b.eye[1] = Math.max(b.eye[1], seaY + this.seaTop + 0.1); this.b = b; f.groundY = sea ? seaY : gy;
    this.V.set({ eye: [...b.eye, 1], fwd: [...b.fwd, 0], right: [...b.right.map(x => x * b.tx), 0], up: [...b.up.map(x => x * b.ty), 0], sun: [...sun, 0], su: [...su, 0], sv: [...sv, 0], pu: [...this.rays.pu, 0], pv: [...this.rays.pv, 1 / this.rays.k], sunW: [...sunW, 0],
      L: [...L, 0], solLo: [...f.solBox[0], 0], solHi: [...f.solBox[1], 0], absorb: [...l.absorb, 0], scat: [...l.scat, l.mud ?? 0], floorA: [...(black ? l.darkA : l.floorA), 0], floorB: [...(black ? l.darkB : l.floorB), 0], solidTint: [...l.solidTint, 0], res: [this.rw, this.rh, 1 / this.rw, 1 / this.rh], ores: [this.w, this.h, 1 / this.w, 1 / this.h],
      jit: [halton(i, 2) - 0.5, halton(i, 3) - 0.5, 0, 0], pjit: [halton(i, 5) - 0.5, halton(i, 7) - 0.5, 0, 0], prect: this.rays.r, prevVP: this.prevVP ?? M, gext, lext, margin: m, gy, h: f.h,
      pix: 2 * b.ty / this.h, time: f.time, pn: this.rays.n, tile: l.tile, glass: l.glass, ripple: o.ripple, film: o.film /* m, waves on running films */, fine: o.fine, strip: o.strip, sheen: o.sheen /* slope of the ripples too fine to draw */, waterY: f.scene?.waterY ?? 0.4, lens: o.lens, focus: o.focus ?? this.camera.dist, cauBlend: this.reset ? 1 : this.fluid.small ? 1 - (1 - o.cauBlend) ** 2 : o.cauBlend,
      taa: o.taa, reset: +this.reset, exposure: o.exposure * (wood ? 0.86 : room ? 0.68 + 0.3 * (1 - Math.min(1, Math.max(0, (this.camera.dist - 1.2) / 3.3))) : black ? 2.1 : 1) /* darker in the bedroom while its lamps are in view */, contrast: o.contrast, sat: o.sat, sharp: o.sharp, foamK: f.cfg.foam ? o.foam * 26 : 0, frame: this.frame, nBodies: f.bodyCount, hasSolid: +(f.prims.length > 0), sea, seaY, wood, rim: f.rimCells * f.h, room, black, mblur: o.mblur, metal: +!!f.scene?.metal, simDt: Math.min(0.05, Math.max(0, f.time - (this.simT ?? f.time))) }); this.simT = f.time;
    this.V.upload(); this.prevVP = M;
    const ext = [[L[0] / 2 + m, L[2] / 2 + m], gext, [lext, lext]], tx = [2 * ext[0][0] / 2048, 2 * gext[0] / 1024, 2 * lext / 1024].map(v => v * this.half);
    this.LM.set({ ext: ext.flatMap((e, i) => [...e, tx[i], 1 / this.gpu.res.cauRaw.size[0]]), box: Object.values(this.maps).flat() }).upload();
  }

  /** Open sea. Wind speed (m/s) and a fixed fetch set the JONSWAP spectrum; see ocean.wgsl. */
  ocean(enc) {
    const g = this.gpu, R = g.res, l = this.look, U = Math.max(0.5, l.wind), F = 4000, G = 9.81, dt = Math.max(0, Math.min(0.1, this.fluid.time - (this.seaT ?? this.fluid.time))), t = this.seaClock = (this.seaClock ?? 100) + dt, X = G * F / (U * U), a = l.windDir * Math.PI / 180;
    const alpha = 0.076 * X ** -0.22, wp = 22 * (G * G / (U * F)) ** (1 / 3), Hs = this.seaHs = 4 * Math.sqrt(0.305 * alpha * G * G / wp ** 4); this.seaTop = 1.05 * Hs + 0.02;
    // Whitecaps: waves break where the surface compresses beyond a threshold, set so that coverage follows Monahan's
    // 3.84e-6 U^3.41. The compression is close to Gaussian with the variance of the slopes in each patch.
    const mss = (a0, b0) => { let s = 0; const n = 160, r = Math.log(b0 / a0) / n; for (let i = 0; i < n; i++) { const k = a0 * Math.exp((i + 0.5) * r), w = Math.sqrt(G * k), q = Math.exp(-((w - wp) ** 2) / (2 * (w <= wp ? 0.07 : 0.09) ** 2 * wp * wp));
      s += alpha * G * G / w ** 5 * Math.exp(-1.25 * (wp / w) ** 4) * 3.3 ** q * G / (2 * w) * k * k * k * r; } return s; };
    const c0 = 2 * Math.PI / 17.3 * 5, c1 = 2 * Math.PI / 3.9 * 5, W = Math.min(0.2, 3.84e-6 * U ** 3.41) / 14, q = Math.sqrt(-2 * Math.log(W)), z = q - (2.515517 + 0.802853 * q + 0.010328 * q * q) / (1 + 1.432788 * q + 0.189269 * q * q + 0.001308 * q ** 3);
    const sd = [mss(0.05, c0), mss(c0, c1)].map(v => 0.95 * Math.sqrt(v)), E = sd.flatMap(s => [1 - z * s, 2.6 / s]);
    this.SE.set({ E, A: [83, 17.3, 3.9, 0.95], B: [2 * Math.PI / 17.3 * 5, 2 * Math.PI / 3.9 * 5, wp, 3.3], C: [alpha, Math.cos(a), Math.sin(a), t], D: [dt, this.seaTop, Hs, 0] }).upload(); this.seaT = this.fluid.time;
    g.compute(enc, 'ocean', p => {
      p.run('ocean.evolve', 32, 32, 3); p.run('ocean.fft', 256, 3); p.run('ocean.fft@COL', 256, 3);
      for (const c of [0, 1, 2]) { const D = R['seaD' + c], N = R['seaN' + c]; p.run('ocean.resolve', 32, 32, 1, { CI: this.CI[c], outD: g.mipView(D, 0), outN: g.mipView(N, 0) }); this.mips(p, D); this.mips(p, N); }
    });
  }

  render(enc) {
    const g = this.gpu, R = g.res, d8 = v => Math.ceil(v / 8); if (this.rw > R.hdr.size[0] || this.rh > R.hdr.size[1]) this.fit(); if (this.look.place !== this.place) this.setPlace(this.look.place); if (this.skyDirty !== false) this.bakeSky(); if (this.place === 'room' && this.room.passes < this.room.total && this.room.gather(6)) { if (this.room.passes % 40 === 0 || this.room.passes === this.room.total) { this.room.join(); this.light(); } } this.seaTop ??= 0.5; if (this.place === 'sea') this.ocean(enc); this.view();
    const now = this.fluid.frame, turn = now === this.seen ? this.frame : now; this.seen = now;
    if (this.opt.caustics && (!this.fluid.small || this.reset || turn % 2 === 1)) { // phones: the light on the floor is new in every second frame, the one without density correction (fluid.js)
      const [nx, ny] = this.rays.n, f = this.fluid; g.compute(enc, 'photons', p => p.run('caustics.photons', d8(nx), d8(ny)));
      const pass = enc.beginRenderPass({ label: 'caustics', colorAttachments: [{ view: R.cauRaw.view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 0] }], timestampWrites: g.prof.slot('caustics') }), k = g.kernels['splat.splat'];
      pass.setPipeline(k.pipeline); pass.setBindGroup(0, g.bind(k)); pass.setIndexBuffer(this.quads, 'uint16'); pass.drawIndexed(384, Math.ceil((nx - 1) * (ny - 1) / 64)); pass.end();
      // On black nobody sees the ground, and without objects there is nothing for the third map: it fades to nothing first, then it rests.
      this.bare = f.bodyCount || f.prims.length ? 0 : (this.bare ?? 0) + 1; const rest = this.bare > 40, s = rest && this.place === 'black' ? R.cauFloor.size : R.cauRaw.size;
      for (const n of ['cauFloor', ...(this.place === 'black' ? [] : ['cauGround']), ...(rest ? [] : ['cauLight'])]) [R[n], R[n + 'P']] = [R[n + 'P'], R[n]];
      g.compute(enc, 'caustics', p => p.run('post.filter', d8(s[0]), d8(s[1]), 1, { src: R.cauRaw }));
    }
    g.compute(enc, 'trace', p => p.run(this.tracer, d8(this.rw), d8(this.rh), 1, { out: R.hdr, outT: R.tDepth }));
    [R.histA, R.histB] = [R.histB, R.histA];
    // The traced picture blended with earlier frames; one goes on the screen, one is kept for the next frame. Drops move too fast to be blended, and their edges are already smooth: they go on top, at full resolution.
    const pass0 = enc.beginRenderPass({ label: 'spray', colorAttachments: [R.full, R.histA].map(t => ({ view: t.view, loadOp: 'clear', storeOp: 'store' })), timestampWrites: g.prof.slot('spray') });
    const use = (name, over) => { const k = g.kernels[name]; pass0.setPipeline(k.pipeline); pass0.setBindGroup(0, g.bind(k, over)); }, sprites = (name, buf, off) => { use(name); pass0.drawIndirect(buf, off); };
    use('post.taa', { src: R.hdr, srcT: R.tDepth, hist: R.histB }); pass0.draw(3);
    sprites('spray.drops', R.DA.buf, 0); sprites('spray.spill', R.DA.buf, 16); if (this.fluid.cfg.foam && this.opt.foam > 0) sprites('spray.draw', R.DA.buf, 32); pass0.end();
    g.compute(enc, 'post', p => {
      const D = i => g.mipView(R.bloomD, i), Um = i => g.mipView(R.bloomU, i), s = i => [d8(R.bloomD.size[0] >> i) || 1, d8(R.bloomD.size[1] >> i) || 1];
      for (let i = 0; i < this.nb; i++) p.run('post.down', ...s(i), 1, { src: i ? D(i - 1) : R.full, out: D(i) });
      for (let i = this.nb - 2; i >= 0; i--) p.run('post.up', ...s(i), 1, { src: D(i), low: i === this.nb - 2 ? D(i + 1) : Um(i + 1), out: Um(i) });
      p.run('post.exposure', 1, 1, 1, { src: D(this.nb - 1) });
    });
    const pass = enc.beginRenderPass({ label: 'present', colorAttachments: [{ view: this.ctx.getCurrentTexture().createView(), loadOp: 'clear', storeOp: 'store' }] });
    const k = g.kernels['post.present']; pass.setPipeline(k.pipeline); pass.setBindGroup(0, g.bind(k, { src: R.full, bloom: g.mipView(R.bloomU, 0) })); pass.draw(3); pass.end();
    this.frame++; this.reset = false;
  }
  /** World-space ray through a pixel (CSS pixels relative to the canvas). */
  clampEye(b) { const t = this.camera.target, d = this.room.reach(t, b.fwd.map(v => -v), this.camera.dist); b.eye = t.map((v, i) => v - b.fwd[i] * d); }
  ray(nx, ny) { const b = this.camera.basis(this.w / this.h); if (this.place === 'room') this.clampEye(b); const x = nx * 2 - 1, y = 1 - ny * 2; return { o: b.eye, d: norm(b.fwd.map((f, i) => f + b.right[i] * b.tx * x + b.up[i] * b.ty * y)) }; }
  async pick(nx, ny) {
    const g = this.gpu, { d } = this.ray(nx, ny); this.V.set({ pickDir: [...d, 0] }).upload();
    const e = g.device.createCommandEncoder(); g.compute(e, 'pick', p => p.run('caustics.pick', 1)); g.device.queue.submit([e.finish()]);
    const r = await g.read(g.res.pickOut); return { solid: [r[0], r[1], r[2]], id: r[3], water: [r[4], r[5], r[6]], kind: r[7], dir: d };
  }
}
