// Paints the rainforest clearing (forest.wgsl) into three cylindrical layers. Runs once, and again when the sun moves.
export const LAYERS = [9, 12.2, 20]; // metres from the tank centre
const LEAF6 = 72, LEAF2 = 24, TUBE = 16 * 26 * 6, VINE = 5 * 26 * 6;
// kind (see plant() in forest.wgsl), layer, groups, instances per group, vertices, distances, sizes, trunk height; then whether it shows from below, and whether it grows in patches
const PLANTS = [
  [0, 0, 5, 1, TUBE, 8.9, 9.6, 0, 0, 0, 1], [1, 0, 5, 2250, LEAF2, 8.9, 9.6, 0, 0, 0, 1], [2, 0, 170, 170, LEAF2, 6.5, 10.5, 9, 17, 0, 1], [3, 0, 60, 70, LEAF6, 8.9, 9.7, 0.4, 1.3, 0, 0, 1], [3, 0, 700, 16, LEAF6, 8.8, 9.6, 0.12, 0.42, 0, 0, 1],
  [4, 0, 15, 11, LEAF6, 9.0, 9.8, 0.8, 1.5, 0, 0, 1], [5, 0, 62, 616, LEAF2, 8.9, 9.6, 0.5, 1.15, 0.05, 0, 1], [6, 0, 8, 1, VINE, 9, 10.5, 0, 0, 0, 1],
  [0, 1, 14, 1, TUBE, 11, 14, 0, 0, 0, 1], [1, 1, 14, 2250, LEAF2, 11, 14, 0, 0, 0, 1], [2, 1, 420, 170, LEAF2, 10.5, 15, 7, 18, 0, 1], [3, 1, 210, 80, LEAF6, 11.4, 14, 0.8, 2.6, 0, 0], [3, 1, 800, 16, LEAF6, 10.6, 12.4, 0.2, 0.6, 0, 0], [4, 1, 60, 11, LEAF6, 11.5, 14, 1.2, 2.6, 0, 0], [5, 1, 110, 616, LEAF2, 11, 13.5, 0.8, 1.6, 0.05, 0],
  [5, 1, 13, 896, LEAF2, 11.6, 14, 2.0, 3.0, 2.6, 1], [6, 1, 24, 1, VINE, 10.5, 15, 0, 0, 0, 1], [7, 1, 256, 1, 144, 6.8, 18, 0, 0, 0, 0],
  [0, 2, 95, 1, TUBE, 16, 44, 0, 0, 0, 1], [1, 2, 60, 2250, LEAF2, 16, 36, 0, 0, 0, 1], [2, 2, 1500, 170, LEAF2, 15, 44, 5, 20, 0, 1], [2, 2, 1700, 170, LEAF2, 21, 46, 1.5, 15, 0, 0], [3, 2, 900, 80, LEAF6, 16, 40, 1.2, 4.2, 0, 0], [5, 2, 220, 616, LEAF2, 16, 30, 1.0, 2.0, 0.05, 0], [5, 2, 60, 896, LEAF2, 16, 36, 2.4, 3.6, 3.4, 1], [6, 2, 60, 1, VINE, 15, 30, 0, 0, 0, 1], [7, 2, 256, 1, 144, 6.8, 90, 0, 0, 0, 0],
];
const T = () => GPUTextureUsage;

export class Forest {
  constructor(gpu) {
    this.gpu = gpu; const f = { FP: { sun: 'vec4f', su: 'vec4f', sv: 'vec4f', mode: 'f32', tile: 'f32', half: 'f32', last: 'f32', r0: 'f32', r1: 'f32' }, FK: { kind: 'f32', groups: 'f32', per: 'f32', seed: 'f32', r0: 'f32', r1: 'f32', s0: 'f32', s1: 'f32', th: 'f32', patchy: 'f32' } };
    this.passes = Array.from({ length: 15 }, () => gpu.uniform('FP', f.FP));
    this.plants = PLANTS.map((p, i) => { const u = gpu.uniform('FK', f.FK); u.set({ kind: p[0], groups: p[2], per: p[3], seed: i + 1, r0: p[5], r1: p[6], s0: p[7], s1: p[8], th: p[9], patchy: p[11] ?? 0 }).upload(); return { u, layer: p[1], n: p[2] * p[3], verts: p[4], high: p[10], kind: p[0] }; });
    this.litterK = gpu.uniform('FK', f.FK); this.litterK.set({ kind: 9, groups: 14000, per: 1, seed: 77, s0: 4 }).upload(); this.allocate(false);
  }
  /** Small stand-ins until the forest is first shown, so the other venues do not pay for it. */
  allocate(full) {
    const g = this.gpu, C = T().COPY_SRC | T().COPY_DST, mips = full ? 8 : 1; for (const i of [0, 1, 2]) g.texture('fL' + i, 'rgba8unorm', full ? [8192, 2048] : [8, 8], { mips });
    g.texture('fCap', 'rgba16float', full ? [2048, 2048] : [8, 8], { usage: T().RENDER_ATTACHMENT | T().TEXTURE_BINDING }); g.texture('fShadow', 'depth32float', full ? [4096, 4096] : [8, 8], { usage: T().RENDER_ATTACHMENT | T().TEXTURE_BINDING });
    g.texture('litter', 'rgba16float', full ? [2048, 2048] : [8, 8], { mips: full ? 10 : 1, usage: T().RENDER_ATTACHMENT | T().TEXTURE_BINDING | T().STORAGE_BINDING | C }); this.full = full;
  }
  async compile() {
    const g = this.gpu, R = g.res, alias = { fTile: 'fCap', layerOut: 'fL0', src: 'fL0', out: 'hdr' };
    await Promise.all([g.load('forest.wgsl', { only: ['draw', 'pack', 'mip', 'join'], alias }), g.load('forest.wgsl', { variant: 'SUN', only: ['draw'], alias }), g.load('forest.wgsl', { variant: 'TOP', only: ['draw'], alias })]);
    const depth = { format: 'depth32float', depthWriteEnabled: true, depthCompare: 'less' }, targets = [{ format: 'rgba16float' }], multisample = { count: 4 };
    await g.renderPipeline('forest.draw', { targets, depth, multisample }); await g.renderPipeline('forest.draw@SUN', { depth }); await g.renderPipeline('forest.draw@TOP', { targets, depth });
  }
  /** Expects the open sky in skyTex and its light in `light`; leaves the forest's view in both. */
  bake(sun, su, sv, renderer) {
    const g = this.gpu, R = g.res, q = g.device.queue, tex = (n, f, s, o) => g.device.createTexture({ label: n, format: f, size: s, usage: T().RENDER_ATTACHMENT, ...o }); if (!this.full) this.allocate(true); const fresh = !this.littered;
    const dummyShadow = { kind: 'texture', id: -7, view: (this.noShadow ??= tex('noShadow', 'depth32float', [4, 4], { usage: T().TEXTURE_BINDING | T().RENDER_ATTACHMENT })).createView() }, dummyLitter = { kind: 'texture', id: -8, view: (this.noLitter ??= tex('noLitter', 'rgba16float', [4, 4], { usage: T().TEXTURE_BINDING })).createView() };
    const base = { sun: [...sun, 0], su: [...su, 0], sv: [...sv, 0], half: 26 }; let u = 0; const pass = o => { const p = this.passes[u++]; p.set({ tile: 0, last: 0, r0: 0, r1: 0, ...base, ...o }).upload(); return p; };
    const draw = (rp, key, FP, list, over) => { const k = g.kernels[key]; rp.setPipeline(k.pipeline); for (const p of list) { rp.setBindGroup(0, g.bind(k, { FP, FK: p.u, ...over })); rp.draw(p.verts, p.n); } rp.end(); };
    const D = (view, store = 'store') => ({ view, depthLoadOp: 'clear', depthStoreOp: store, depthClearValue: 1 }), A = (view, resolveTarget, clearValue = [0, 0, 0, 0]) => ({ view, resolveTarget, loadOp: 'clear', storeOp: resolveTarget ? 'discard' : 'store', clearValue });
    let e = g.device.createCommandEncoder(); const dz = tex('fz', 'depth32float', [2048, 2048]);
    if (fresh) { draw(e.beginRenderPass({ colorAttachments: [A(g.mipView(R.litter, 0).view, undefined, [0.028, 0.019, 0.011, 0])], depthStencilAttachment: D(dz.createView(), 'discard') }), 'forest.draw@TOP', pass({ mode: 3 }), [{ u: this.litterK, verts: LEAF6, n: 56000 }], { litter: dummyLitter, fShadow: dummyShadow }); g.compute(e, 'forest', p => renderer.mips(p, R.litter)); this.littered = true; } else u++;
    draw(e.beginRenderPass({ colorAttachments: [], depthStencilAttachment: D(R.fShadow.view) }), 'forest.draw@SUN', pass({ mode: 2 }), this.plants.filter(p => p.kind !== 7), { litter: dummyLitter, fShadow: dummyShadow });
    draw(e.beginRenderPass({ colorAttachments: [A(R.fCap.view)], depthStencilAttachment: D(dz.createView(), 'discard') }), 'forest.draw@TOP', pass({ mode: 1 }), this.plants.filter(p => p.high)); q.submit([e.finish()]);
    const ms = tex('fms', 'rgba16float', [2048, 2048], { sampleCount: 4 }), mz = tex('fmz', 'depth32float', [2048, 2048], { sampleCount: 4 }), tl = tex('fTile', 'rgba16float', [2048, 2048], { usage: T().RENDER_ATTACHMENT | T().TEXTURE_BINDING }), fTile = { kind: 'texture', id: -9 - (this.n = (this.n ?? 0) + 1), view: tl.createView() };
    for (const l of [0, 1, 2]) for (let tile = 0; tile < 4; tile++) {
      e = g.device.createCommandEncoder(); const P = pass({ mode: 0, tile, last: +(l === 2), r0: l ? LAYERS[l - 1] : 0, r1: l === 1 ? LAYERS[1] : l === 2 ? 40 : 0 });
      draw(e.beginRenderPass({ colorAttachments: [A(ms.createView(), fTile.view)], depthStencilAttachment: D(mz.createView(), 'discard') }), 'forest.draw', P, this.plants.filter(p => p.layer === l));
      g.compute(e, 'forest', p => p.run('forest.pack', 256, 256, 1, { FP: P, fTile, layerOut: g.mipView(R['fL' + l], 0) })); q.submit([e.finish()]);
    }
    e = g.device.createCommandEncoder(); const tmp = g.device.createTexture({ format: 'rgba16float', size: [4096, 2048], usage: T().STORAGE_BINDING | T().COPY_SRC });
    g.compute(e, 'forest', p => {
      for (const l of [0, 1, 2]) { const t = R['fL' + l]; for (let m = 1; m < t.mips; m++) p.run('forest.mip', Math.ceil((8192 >> m) / 8), Math.ceil((2048 >> m) / 8), 1, { src: g.mipView(t, m - 1), layerOut: g.mipView(t, m) }); }
      p.run('forest.join', 512, 256, 1, { FP: this.passes[1], out: { kind: 'texture', id: -1e6 - this.n, view: tmp.createView() } });
    });
    e.copyTextureToTexture({ texture: tmp }, { texture: R.skyTex.tex }, [4096, 2048]); q.submit([e.finish()]); g.bgCache.clear(); for (const t of [dz, ms, mz, tl, tmp]) t.destroy();
  }
}
