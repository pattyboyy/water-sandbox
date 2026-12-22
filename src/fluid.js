// Fluid solver driver: owns simulation resources and encodes each physics step.
//
// One frame = sort -> N x [ P2G -> classify -> multigrid-PCG pressure solve -> project -> bodies -> G2P ]
//             -> implicit density projection -> surface reconstruction.

export const QUALITY = {
  mini:   { dims: [96, 48, 48],    maxP: 7.6e5, maxW: 1.0e5, small: true }, // phones
  low:    { dims: [128, 64, 64],   maxP: 1.7e6, maxW: 2.6e5 },
  medium: { dims: [160, 80, 80],   maxP: 3.2e6, maxW: 5.2e5 },
  high:   { dims: [192, 96, 96],   maxP: 5.6e6, maxW: 1.0e6 },
  ultra:  { dims: [256, 128, 128], maxP: 13.3e6, maxW: 1.6e6 },
};
export const MAX_BODIES = 24, MAX_PRIMS = 64, SHAPES = { sphere: 0, box: 1, cylinder: 2, torus: 3, duck: 4 };
const PRIM = { sphere: 0, box: 1, cylinder: 2, torus: 3, ellipsoid: 4, plane: 5, tube: 6 };

const EMIT = { pos: 'vec4f', vel: 'vec4f', ext: 'vec4f', count: 'u32', seed: 'u32', shape: 'u32', first: 'u32', rate: 'f32', acc: 'f32', sway: 'f32' };
export class Fluid {
  constructor(gpu, { dims, maxP, maxW, small = false }) {
    this.gpu = gpu; this.small = small; /* phones: helper pictures at half the size, or the page needs more memory than they allow */ const half = small ? 2 : 1; this.dims = dims; this.maxP = Math.round(maxP); this.maxW = Math.round(maxW);
    const [NX, NY, NZ] = dims; this.cells = NX * NY * NZ;
    this.maxG = NX > 150 ? 65536 : 32768; /* drops on the glass */ this.maxD = this.maxG / 2; /* drops on floating objects and stone */ this.maxO = NX > 200 ? 1048576 : small ? 131072 : 524288; /* water in flight: Colliding dams throws 0.3 million parcels on High, over 0.6 on Ultra; what does not fit bounces off the open top */ gpu.defs = { NX, NY, NZ, MAXP: this.maxP, MAXW: this.maxW, MAXO: this.maxO, WX: 1024, WY: 768, MAXG: this.maxG, MAXD: this.maxD, DROPX: 1536, DROPY: 128, HALF: small, CELLB: `${Math.ceil(Math.log2(this.cells))}u` /* bits for the number of a cell */ };
    // bricks for the surface of water outside the tank: 1.28 m to each side, down to the floor and up to the ceiling
    { const k = 4 * 5.12 / NX, QF = Math.ceil(1.28 / k), QG = Math.ceil(0.32 / k - 0.01); this.maxQ = NX > 200 ? 16128 : NX > 180 ? 12288 : small ? 2048 : 6144; /* at most 16383: outer.atlas needs four groups each */ this.maxE = small ? 65536 : 262144; Object.assign(gpu.defs, { QF, QG, QX: NX / 4 + 2 * QF, QY: NY / 2 + QG, QZ: NZ / 4 + 2 * QF, MAXQ: this.maxQ, MAXE: this.maxE }); this.nQ = (NX / 4 + 2 * QF) * (NY / 2 + QG) * (NZ / 4 + 2 * QF); }
    this.cfg = { keep: 7, densEvery: small ? 2 : 1 /* parcels drift apart slowly: at one step per frame every second frame keeps the volume as well */, substeps: 0, pcg: small ? 2 : 4, pcgRho: 2, moreRho: small ? 0 : 4, more: small ? 0 : 2 /* phones: two rounds are as close to twelve as four are, twelve themselves differ as much from run to run */, tolRho: 3e-5, tol: 1e-5, flip: 0.97, affDamp: 0.0, vmax: 30, densK: 1.0,
      dropR: 0.72, surfR: 1.06, smooth: 2, density: true, ghost: true, sheets: true, open: true, rim: 2, lip: 0.78, beads: 4200 /* drops per m2 that a receding film leaves on glass */, foam: true, foamE: [0.6, 7, 14, 75], foamRate: [8, 24, 1, 100], foamLife: 2.6, foamLay: 6.5e-4, fallAir: 32, cohere: [3000, 30, 0.6, 0], boil: 0.11, pop: 2.2, holes: 0.62, shred: 0.45, stir: 1.5e-4, shut: 0.02, fine: 1.6, beat: 0.07, gath: [0.5, 0.1], sunk: 3.5, milk: 0.3, lump: 0.011 };
    this.h = 0.025; this.time = 0; this.frame = 0; this.bodyCount = 0; this.count = 0;
    this.tool = null; this.blast = null; this.emitQueue = [];
    const B = GPUBufferUsage.INDIRECT;
    this.P = gpu.uniform('P', {
      gravity: 'vec4f', tool: 'vec4f', toolDir: 'vec4f', toolVel: 'vec4f', blast: 'vec4f', vortex: 'vec4f',
      wave: 'vec4f', sink: 'vec4f', sinkExt: 'vec4f', grab: 'vec4f', foamE: 'vec4f', foamRate: 'vec4f', cohere: 'vec4f',
      dt: 'f32', h: 'f32', time: 'f32', flip: 'f32', affDamp: 'f32', vmax: 'f32', densK: 'f32', blastV: 'f32',
      dropR: 'f32', surfR: 'f32', w0: 'f32', foamLife: 'f32', foamLay: 'f32', fallAir: 'f32', frameDt: 'f32', nBodies: 'u32', nPrims: 'u32', hasSolid: 'u32', frame: 'u32', ghost: 'u32', sheets: 'u32', open: 'u32', gy: 'f32', rim: 'f32', lip: 'f32', ground: 'f32', beads: 'f32' });
    this.Es = [gpu.uniform('E', EMIT)]; this.kept = 0; this.moved = true; this.cleared = new Set(); this.most = null; this.fed = 0; this.loads = 0; gpu.fewer = small; this.peek = gpu.device.createBuffer({ size: 80, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    this.F = gpu.uniform('F', { a: 'array<vec4f,12>', b: 'array<vec4f,12>', v: 'array<vec4f,12>', n: 'f32' });
    this.hard = 0; this.watching = false;
    this.gates = [0, 1, 2, 3].map(() => gpu.uniform('gate', { d: 'vec4f' }));
    this.axes = ['X', 'Y', 'Z'].map((n, i) => { const u = gpu.uniform('axis', { d: 'vec4i' }); u.set({ d: [+(i == 0), +(i == 1), +(i == 2), 0] }).upload(); return u; });
    this.lagU = [0, 1, 2, 3].map(() => gpu.uniform('lag', { k: 'f32' }));
    const pc = n => small ? 64 : n, px = s => small ? [4, 4] : s; // only the PC draws drops, puddles and a wet floor: phones save 60 MB
    const C = this.cells, M = this.maxP, S1 = Math.ceil(C / 256), S2 = Math.ceil(S1 / 256);
    for (const [n, t, c, u] of [
      ['pos', 'vec4f', M], ['vel', small ? 'vec2u' : 'vec4f', M], ['aff', 'vec4u', M], ['pos2', 'vec4f', M], ['vel2', small ? 'vec2u' : 'vec4f', M], ['aff2', 'vec4u', M],
      ['slot', 'u32', M], ['cellCount', 'u32', C], ['srcA', 'u32', C], ['cellStart', 'u32', C], ['sum1', 'u32', S1], ['sum2', 'u32', S2], ['off1', 'u32', S1], ['off2', 'u32', Math.max(S2, 4)],
      ['zero', 'u32', 4], ['sumTop', 'u32', 4],
      ['CT', 'u32', 4, GPUBufferUsage.UNIFORM], ['args', 'u32', 4, B], ['gridA', 'i32', C * 8], ['gridU', 'vec4f', C], ['gridU0', 'vec4f', C], ['gridU2', 'vec4f', C],
      ['gridS', 'vec4f', C], ['flags', 'u32', C], ['solidF', 'u32', C], ['restRho', 'f32', C], ['idiag', 'f32', C], ['gfm', 'u32', C],
      ['prs', 'f32', C], ['psi', 'f32', C], ['pr', 'f32', C], ['pz', 'f32', C], ['pp', 'f32', C], ['pAp', 'f32', C],
      ['S', 'f32', 8], ['gateArgs', 'u32', 4], ['stat', 'u32', 8], ['bodies', 'Body', MAX_BODIES, GPUBufferUsage.UNIFORM], ['bodies0', 'Body', MAX_BODIES], ['bodyAcc', 'i32', MAX_BODIES * 8],
      ['binA', 'u32', C * 16], ['surfArgs', 'u32', 4, B], ['wpos', 'vec4f', this.maxW], ['wvel', 'vec4f', this.maxW], ['WH', 'u32', 32, B], ['sprayIdx', 'u32', this.maxW], ['foamIdx', 'u32', this.maxW], ['dropIdx', 'u32', this.maxW], ['DA', 'u32', 4, B], ['mistA', 'u32', C / 8], ['outP', 'vec4f', this.maxO * 2], ['outP2', 'vec4f', this.maxO * 2], /* position and velocity in turn */ ['OH', 'u32', 24, B], ['outA', 'f32', this.maxO], ['edgeP', 'vec4f', this.maxE], ['QA', 'u32', 16, B], ['QB', 'u32', 8], ['QC', 'u32', this.nQ], ['outIdx', 'u32', this.nQ], ['outTmp', 'u32', this.nQ], ['outArgs', 'u32', 8, B], ['outList', 'u32', this.maxQ], ['outBox', 'vec4f', 2], ...(small ? [] : [['binQ', 'u32', this.maxQ * 1024], ['fldQ', 'vec2u', this.maxQ * 512], ['fldQ2', 'vec2u', this.maxQ * 512], ['phiQ', 'f32', this.maxQ * 512]]), ['phiQ2', 'f32', this.maxQ * 512], ['wetA', 'u32', pc(1024 * 768)], ['cloudA', 'u32', 393216], ['cloudV', 'i32', 393216 * 4], ['damp', 'u32', C + 48 * 48 * 24], ['foamA', 'u32', C * 8], ['foamB', 'u32', C / 64],
      ['gDrop', 'vec4f', this.maxG + 2 * this.maxD + 48], ['gGain', 'u32', pc(this.maxG + this.maxD)], ['gBin', 'u32', pc(1536 * 128 * 8 + 32768 * 16 + 65536 * 65 + 2 * 3840 * 256 + this.maxG)], ['gFilm', 'f32', pc(8 * (NX + NZ) * NY)], ['GN', 'u32', 4], ['bricksA', 'u32', C / 64], ['bricksB', 'u32', C / 64], ['blkSeen', 'u32', C / 64], ['blkKind', 'u32', C / 64], ['prims', 'vec4f', MAX_PRIMS * 4], ['pud', 'u32', pc(16 * NX * NZ * 10)],
    ]) gpu.buffer(n, t, c, u);
    if (small) { // phones: scratch of encodeOuter lies in buffers that nobody needs at that time, 28 MB less. The sort's second copy of the parcels is free until the next sort, binA until the surface step fills it.
      if (this.maxQ * 512 * 8 > M * 16 || this.maxQ * 512 * 4 > M * 8 || this.maxQ * 1024 > C * 16) throw new Error('scratch does not fit'); const R = gpu.res, as = (n, r, type) => { R[n] = { ...r, name: n, type }; }; as('binQ', R.binA, 'u32'); as('fldQ', R.pos2, 'vec2u'); as('fldQ2', R.aff2, 'vec2u'); as('phiQ', R.vel2, 'f32');
    }
    // multigrid hierarchy
    this.levels = []; let n = [...dims], off = 0;
    for (;;) { this.levels.push({ n, off }); off += Math.ceil(n[0] / 8) * Math.ceil(n[1] / 8) * Math.ceil(n[2] / 4);
      if (n[0] * n[1] * n[2] <= 512) break; n = n.map(v => v / 2); }
    gpu.buffer('tiles', 'u32', off); if (!small) gpu.buffer('gateTiles', 'u32', off); gpu.buffer('psum', 'f32', (small ? 3 : 1) * this.levels[1].off);
    gpu.buffer('bandTiles', 'u32', this.levels[1].off); gpu.buffer('tileFlag', 'u32', this.levels[1].off); gpu.buffer('tileArgs', 'u32', 32, B);
    this.levels.forEach((l, i) => {
      const nx = this.levels[i + 1] ?? l; l.count = l.n[0] * l.n[1] * l.n[2];
      l.U = gpu.uniform('L', { n: 'vec4i', c: 'vec4i', lv: 'vec4i' }); l.U.set({ n: [...l.n, l.off], c: [...nx.n, nx.off], lv: [i, 0, 0, 0] }).upload();
      if (i) { l.x = gpu.buffer('lx' + i, 'f32', l.count); l.b = gpu.buffer('lb' + i, 'f32', l.count); l.co = gpu.buffer('lc' + i, 'vec4f', l.count); }
    });
    { // see gpu.compute and fluid.wipe
      const T = this.levels.map(l => [Math.ceil(l.n[0] / 8) * Math.ceil(l.n[1] / 8) * Math.ceil(l.n[2] / 4)]); gpu.res.tileArgs.full = [...T, ...Array(7 - T.length), T[0]]; // not for surfArgs: eight groups per tile, half of them empty, cost the graphics card more than the check
    }
    const F = this.fdims = dims.map(v => v * 2);
    gpu.texture('solidTex', 'r16float', F); gpu.texture('sA', 'rgba16float', F); gpu.texture('sB', 'rgba16float', F); gpu.res.cohT = gpu.res.sB; /* where the last frame's water lay: fluid.g2p */
    gpu.texture('velT', 'rgba16float', small ? dims : [4, 4, 4]); gpu.texture('difT', 'rgba16float', small ? dims : [4, 4, 4]); // fluid.blend
    gpu.texture('phiTex', 'r16float', F); gpu.texture('phiTmp', 'r16float', F); gpu.texture('phiO', 'r16float', [160, 160, this.maxQ / 256 * 10]); gpu.texture('foamTex', 'r16float', F); gpu.texture('wetTex', 'rgba16float', px([1024, 768])); gpu.texture('wetTmp', 'rgba16float', px([1024, 768])); gpu.texture('dampTex', 'rgba8unorm', dims); gpu.texture('pudTex', 'rgba16float', px([4 * dims[0], 4 * dims[2]])); gpu.texture('paneTex', 'rg16float', px([4 * (dims[0] + dims[2]), dims[1]])); gpu.texture('bodyDamp', 'rgba8unorm', px([48 * 24, 48])); gpu.texture('cloudTex', 'rg16float', [96, 64, 64]); gpu.texture('mistTex', 'r16float', F.map(v => v / 4));
    const RT = GPUTextureUsage; const fm = small ? 1024 : 3072; /* 3 mm: a phone never comes closer */ gpu.texture('foamMap', 'rgba16float', [fm, Math.round(fm * dims[2] / dims[0])], { usage: RT.STORAGE_BINDING | RT.TEXTURE_BINDING, mips: 5 });
    { const s = [1024 / half, Math.round(1024 / half * dims[2] / dims[0])], q = [2048 / half, Math.round(2048 / half * dims[2] / dims[0])]; gpu.texture('foamSp', 'rgba16float', q, { usage: RT.RENDER_ATTACHMENT | RT.TEXTURE_BINDING }); gpu.texture('flowA', 'rgba16float', s); gpu.texture('flowB', 'rgba16float', s); gpu.texture('laceTex', 'rgba16float', [1024 / half, 1024 / half], { mips: small ? 8 : 9 }); /* phones never look at the finest level */ gpu.texture('boilTex', 'rgba16float', [512, 512]); gpu.texture('topTex', 'rgba16float', [dims[0], dims[2]]); gpu.texture('foamQA', 'rgba16float', q); gpu.texture('foamQB', 'rgba16float', q); }
    gpu.sampler('smpL', { magFilter: 'linear', minFilter: 'linear', mipmapFilter: 'linear', addressModeU: 'repeat', addressModeV: 'repeat', maxAnisotropy: 8 }); this.Fl = gpu.uniform('Fl', { fresh: 'f32', boil: 'f32', pop: 'f32', holes: 'f32', shred: 'f32', stir: 'f32', shut: 'f32', fine: 'f32', beat: 'f32', gath: 'vec2f', sunk: 'f32', milk: 'f32', lump: 'f32' });
    gpu.sampler('smp', { magFilter: 'linear', minFilter: 'linear', mipmapFilter: 'linear' });
    // element types for buffers that shaders reinterpret
    gpu.structs.Body = ''; gpu.structs.Prim = '';
  }

  async compile() {
    if (!this.gpu.res.noiseTex) { this.gpu.texture('noiseTex', 'rgba16float', [4, 4]); this.gpu.sampler('smpR', { magFilter: 'linear', minFilter: 'linear', mipmapFilter: 'linear', addressModeU: 'repeat', addressModeV: 'repeat' }); } // tests run without the renderer: stone without relief
    // Everything at once: the first start has to compile all of it, and taking turns doubled the wait.
    // `out`/`src` need a representative texture when layouts are declared.
    const g = this.gpu, R = g.res, add = { srcFactor: 'one', dstFactor: 'one', operation: 'add' };
    await Promise.all([g.load('fluid.wgsl', { alias: { order: 'slot' }, except: this.small ? ['g2p', 'sortEnd', 'p2g', 'count', 'reorder', 'p2gTile', 'shift'] : ['blend', 'scanTop', 'count', 'reorder'] }), ...(this.small ? [] : [g.load('fluid.wgsl', { variant: 'ORDER', only: ['count', 'reorder', 'p2gTile', 'p2gRho', 'sortEnd'], alias: { order: 'slot' } })]), ...(this.small ? [g.load('fluid.wgsl', { variant: 'TEX', only: ['g2p', 'shift'] }), g.load('fluid.wgsl', { variant: 'ORDER', only: ['count', 'reorder', 'p2gTile', 'p2gRho'], alias: { order: 'slot' } }), g.load('fluid.wgsl', { variant: 'MOVED', only: ['p2gTile'] }), g.load('fluid.wgsl', { variant: 'SHIFT', only: ['extrapolate'] }), g.load('whitewater.wgsl', { variant: 'TEX', only: ['move'] })] : []), g.load('fluid.wgsl', { variant: 'DENS', only: ['project'] }), g.load('fluid.wgsl', { variant: 'GHOST', only: ['classify', 'setup', 'project'] }), g.load('fluid.wgsl', { variant: 'FIRST', only: ['extrapolate'] }), g.load('fluid.wgsl', { variant: 'LATER', only: ['extrapolate'] }), ...(this.small ? [g.load('mg.wgsl', { only: ['pre', 'restrict', 'postB', 'postR', 'residual'] }), g.load('mg.wgsl', { variant: 'LEVEL0', only: ['pre', 'restrict', 'postB', 'coarsen'] }), g.load('mglite.wgsl'), g.load('mglite.wgsl', { variant: 'TWO', only: ['spmv', 'sums'] }), g.load('surface.wgsl', { variant: 'DROPS', only: ['mist'], alias: { out: 'phiTex' } })]
        : [g.load('mg.wgsl'), g.load('mg.wgsl', { variant: 'LEVEL0' }), ...['ALPHA', 'BETA', 'ALPHA+GATED', 'BETA+GATED'].map(variant => g.load('mg.wgsl', { variant, only: ['reduce'] }))]),
      g.load('bodies.wgsl'), ...(this.small ? [] /* lite.wgsl draws neither drops nor puddles */ : [g.load('cling.wgsl'), g.load('glass.wgsl', { alias: { paneOut: 'paneTex' } }), g.load('puddle.wgsl', { alias: { out: 'pudTex' } }), g.load('damp.wgsl', { only: ['bodies'], alias: { out: 'bodyDamp' } })]), g.load('solids.wgsl', { alias: { out: 'solidTex' } }),
      g.load('surface.wgsl', { only: ['bin', 'brickDist', ...(this.small ? [] : ['args', 'gather', 'blur'])], alias: { out: 'sA', src: 'sB' } }),
      g.load('surface.wgsl', { only: ['drops', ...(this.small ? [] : ['dropsEnd', 'mist', 'phiClear', 'phi', 'smooth', 'bricks'])], alias: { out: 'phiTex', src: 'sA', phiT: 'phiTex', phiQi: 'phiQ' } }),
      ...(this.small ? [g.load('surface.wgsl', { variant: 'BLOCKS', only: ['look', 'kind', 'gather', 'blur3'], alias: { out: 'sA', src: 'sB' } }), g.load('surface.wgsl', { variant: 'BLOCKS', only: ['phi', 'smooth2', 'bricks'], alias: { out: 'phiTex', src: 'sA', phiQi: 'phiQ' } })] : []),
      g.load('outlist.wgsl', { except: this.small ? [] : ['rest'], alias: { src: 'outTmp', dst: 'outIdx' } }), g.load('outer.wgsl', { alias: { out: 'phiO', fldI: 'fldQ', fldO: 'fldQ2', phiQi: 'phiQ', phiQo: 'phiQ2' } }),
      g.load('whitewater.wgsl', { except: this.small ? ['move', 'begin'] : [], alias: { out: 'foamTex' } }).then(() => g.renderPipeline('whitewater.lace', { targets: [{ format: 'rgba16float', blend: { color: add, alpha: add } }] })),
      g.load('damp.wgsl', { only: ['solid'], alias: { out: 'dampTex' } }), g.load('foam.wgsl', { except: [this.small ? 'shrink' : 'shrink4'], alias: { laceIn: 'laceTex', foamIn: 'foamMap', map1: 'foamMap', map2: 'foamMap', map3: 'foamMap', map4: 'foamMap' } })]);
    { const e = g.device.createCommandEncoder(), t = R.laceTex, big = this.small ? g.texture('laceBig', 'rgba16float', [1024, 1024]) : null, lv = [...big ? [big] : [], ...Array.from({ length: t.mips }, (_, m) => g.mipView(t, m))]; g.compute(e, 'init', p => { p.run('foam.lace', 128, 128, 1, { laceTex: lv[0] }); p.run('foam.boil', 64, 64); for (let m = 1; m < lv.length; m++) p.run('foam.mip', Math.ceil((1024 >> m) / 8), Math.ceil((1024 >> m) / 8), 1, { laceIn: lv[m - 1], laceTex: lv[m] }); }); g.device.queue.submit([e.finish()]); if (big) g.free('laceBig'); }
  }

  // ---- scene -------------------------------------------------------------------------------
  /** Load a data-only scene: solids, liquid volumes, bodies, emitters and forces. */
  loadScene(sc) {
    const g = this.gpu, R = g.res, q = g.device.queue, [NX, NY, NZ] = this.dims;
    this.outer = 30; this.alert = 0; this.most = null; this.fed = 0; this.loads++; R.args.full = undefined; this.wipe = this.spilt; this.spilt = false; this.scene = sc; this.h = sc.size[0] / NX; this.cfg.rim = sc.rim ?? 2; this.size = this.dims.map(v => v * this.h); this.time = 0; this.emitQueue = []; this.emitAcc = {};
    this.prims = sc.solids ?? []; this.writePrims();
    this.bodyCount = 0; this.bodyData = new Float32Array(MAX_BODIES * 32); for (const b of sc.bodies ?? []) this.addBody(b, false);
    this.pushBodies();
    const fl = sc.fluid ?? []; const a = new Float32Array(48), b = new Float32Array(48), v = new Float32Array(48);
    fl.forEach((f, i) => { if (f.sphere) { a.set(f.sphere, i * 4); b[i * 4 + 3] = f.r; } else { a.set(f.min, i * 4); b.set(f.max, i * 4); b[i * 4 + 3] = -1; } v.set(f.vel ?? [0, 0, 0], i * 4); });
    this.F.set({ a, b, v, n: fl.length }).upload();
    this.setParams(1 / 60, 1); const enc = g.device.createCommandEncoder();
    for (const n of ['CT', 'args', 'prs', 'psi', 'gridS', 'bodyAcc', 'S', 'stat', 'wpos', 'WH', 'foamB', 'foamA', 'mistA', 'outP', 'OH', 'damp', 'outBox', 'outIdx', 'srcA', 'cloudV', 'gDrop', 'gGain', 'gBin', 'gFilm', 'GN', 'blkKind']) enc.clearBuffer(R[n].buf);
    if (g.kernels['spill.wetInit']) g.compute(enc, 'spill', p => p.run('spill.wetInit', 128, 96, 1, { wetOut: R.wetTex }));
    this.bakeSolids(enc);
    g.compute(enc, 'init', p => { p.run('fluid.fill', NX / 4, NY / 4, NZ / 4); p.run('fluid.fillEnd', 1); });
    this.encodeSort(enc, true); this.encodeSurface(enc, true); this.encodeDamp(enc); q.submit([enc.finish()]);
  }
  /** Dry the ground and shape it for another kind of floor: 0 slabs, 1 soil, 2 boards, 3 smooth. */
  setGround(k) { if (this.ground === k) return; this.ground = k; if (!this.scene || !this.gpu.kernels['spill.wetInit']) return; this.setParams(this.lastDt ?? 1 / 60, 1); const e = this.gpu.device.createCommandEncoder(); this.gpu.compute(e, 'spill', p => p.run('spill.wetInit', 128, 96, 1, { wetOut: this.gpu.res.wetTex })); this.gpu.device.queue.submit([e.finish()]); }
  writePrims() {
    const d = new Float32Array(MAX_PRIMS * 16);
    this.prims.forEach((p, i) => { d.set([...p.pos, PRIM[p.type], ...(p.size ?? [1, 1, 1]), p.blend ?? 0, ...(p.q ?? [0, 0, 0, 1]), p.mat ?? 0, p.op ?? 0, p.noise ?? 0, p.freq ?? 1], i * 16); });
    this.gpu.device.queue.writeBuffer(this.gpu.res.prims.buf, 0, d);
  }
  bakeSolids(enc) {
    const [NX, NY, NZ] = this.dims, F = this.fdims;
    this.gpu.compute(enc, 'init', p => { p.run('solids.bake', F[0] / 4, F[1] / 4, F[2] / 4, { out: this.gpu.res.solidTex }); p.run('solids.fractions', NX / 4, NY / 4, NZ / 4); });
    this.pudStep = 0;
  }
  rebake() { this.writePrims(); this.setParams(this.lastDt ?? 1 / 60, 1); const e = this.gpu.device.createCommandEncoder(); this.bakeSolids(e); this.gpu.device.queue.submit([e.finish()]); }

  addBody({ shape = 'box', pos, half = [0.2, 0.2, 0.2], q = [0, 0, 0, 1], density = 0.5, vel = [0, 0, 0], ang = [0, 0, 0], mat = 0, color = [0.8, 0.3, 0.1], rough = 0.4 }, push = true) {
    const s = SHAPES[shape], [a, b, c] = half;
    const vol = [4.19 * a ** 3, 8 * a * b * c, 2 * Math.PI * a * a * b, 2 * Math.PI ** 2 * (a - b) * b * b, 0.33 * a ** 3][s];
    const R = [a, Math.hypot(a, b, c), Math.hypot(a, b), a, 0.85 * a][s];
    const full = this.bodyCount >= MAX_BODIES, i = full ? (this.recycle = ((this.recycle ?? -1) + 1) % MAX_BODIES) : this.bodyCount++;
    const rec = [...pos, 1 / (vol * density * 1000), ...q, ...vel, s, ...ang, mat, a, b, c, R, 0, 0, 0, vol, 0, 0, 0, density, ...color, rough];
    if (push) for (let y = 0, z = new Uint32Array(48); y < 48; y++) this.gpu.device.queue.writeBuffer(this.gpu.res.damp.buf, (this.cells + i * 48 + y * 1152) * 4, z); // new objects start dry
    if (push) this.gpu.device.queue.writeBuffer(this.gpu.res.bodies.buf, i * 128, new Float32Array(rec)); else this.bodyData.set(rec, i * 32);
    return i;
  }
  pushBodies() { this.gpu.device.queue.writeBuffer(this.gpu.res.bodies.buf, 0, this.bodyData); }

  /** Height of the glass in whole cells. A closed tank reaches up to the lid. */
  get rimCells() { return this.cfg.open && this.gpu.kernels['spill.move'] ? Math.min(this.dims[1], Math.max(4, Math.round(this.cfg.rim / this.h))) : this.dims[1]; }

  // ---- stepping ----------------------------------------------------------------------------
  setParams(dt, sub) {
    const c = this.cfg, s = this.scene, t = this.tool, b = this.blast, g = this.gravity ?? s.gravity ?? [0, -9.81, 0];
    this.P.set({ gy: this.groundY ?? -0.32, gravity: [...g, 0], dt: dt / sub, h: this.h, time: this.time, flip: c.flip, affDamp: c.affDamp, vmax: Math.min(c.vmax, 5 * this.h * sub / dt * 1.5), densK: c.densK, foamE: c.foamE, foamRate: c.foamRate, cohere: c.cohere, foamLife: c.foamLife, foamLay: c.foamLay, fallAir: c.fallAir, frameDt: dt,
      dropR: c.dropR, surfR: c.surfR, w0: 2.154, nBodies: this.bodyCount, nPrims: this.prims.length, hasSolid: +(this.prims.length > 0), frame: this.frame, ghost: +this.cfg.ghost, sheets: +this.cfg.sheets, open: +(this.cfg.open && !!this.gpu.kernels['spill.move']), rim: this.rimCells, beads: c.beads, lip: c.lip, ground: this.ground ?? 0,
      tool: t ? [...t.pos, t.r] : [0, 0, 0, 0], toolDir: t ? [...t.dir, t.len] : [0, 0, 0, 0], toolVel: t ? [...t.vel, t.k] : [0, 0, 0, 0],
      blast: b ? [...b.pos, b.r] : [0, 0, 0, 0], blastV: b ? b.v : 0, vortex: s.vortex ? [s.vortex.pos[0] / this.h, s.vortex.pos[1] / this.h, s.vortex.r / this.h, s.vortex.k] : [0, 0, 1, 0],
      wave: s.wave ? [s.wave.amp, s.wave.omega, s.wave.width / this.h, (s.waterY ?? 0.7) / this.h] : [0, 0, 0, 0],
      sink: s.sink ? [...s.sink.pos.map(v => v / this.h), 1] : [0, 0, 0, 0], sinkExt: s.sink ? [...s.sink.half.map(v => v / this.h), 0] : [0, 0, 0, 0],
      grab: this.grab ? [...this.grab.pos, this.grab.id + 1] : [0, 0, 0, 0] });
    this.P.upload(); this.lastDt = dt;
  }

  /** Physics steps per frame. The cells of a phone are twice as wide as at High and allow steps twice as long: one is enough down to 44 frames per
   *  second. Two steps cost time themselves, so it goes back to one as soon as the measured times say that one would hold the rate. */
  steps(dt) {
    if (!this.small) return dt > 0.0095 ? 2 : 1; const s = this.sub ?? 1, T = this.gpu.prof.times, one = ['water', 'sort', 'p2g', 'grid', 'pressure', 'project', 'bodies', 'g2p'].reduce((a, k) => a + (T[k] ?? 0), 0) / s / 1000;
    const want = s === 1 ? (dt > 1 / 44 ? 2 : 1) : (dt - one < 1 / 45 ? 1 : 2); this.held = (this.held ?? 0) + 1; this.patience ??= 30; if (want === s || this.held < this.patience) return s;
    this.held = 0; if (want === 2) this.patience = Math.min(600, this.patience * 1.6); return want;
  }

  /** Advance by dt seconds. Submits one command buffer for sources and one for the solver. */
  step(dt) {
    const g = this.gpu, q = g.device.queue, sub = this.sub = this.cfg.substeps || this.steps(dt);
    this.time += dt; this.frame++; this.setParams(dt, sub);
    if (this.emitQueue.length || this.blast) this.outer = 30, this.spilt = true;
    const enc = g.device.createCommandEncoder(), out = !!g.kernels['spill.move'], dens = this.cfg.density && (sub > 1 || this.frame % this.cfg.densEvery === 0), srcs = [...(this.scene.emitters ?? []), ...this.emitQueue.splice(0)];
    if (this.small) this.stepSmall(enc, sub, dt, srcs, out, dens); else {
      if (srcs.length) g.compute(enc, 'emit', p => srcs.forEach((e, i) => this.emit(p, e, dt, i)));
      for (let s = 0; s < sub; s++) { if (out) this.encodeFlight(enc); this.encodeSort(enc); this.encodeSubstep(enc, s); }
      if (this.cfg.foam) this.encodeFoam(enc);
      if (out) this.encodeSpill(enc); if (dens) this.encodeDensity(enc);
      this.encodeSurface(enc); this.encodeDamp(enc); this.encodePuddles(enc); this.encodeGlass(enc); enc.clearBuffer(g.res.srcA.buf);
    }
    if (!this.watching) { enc.copyBufferToBuffer(g.res.outArgs.buf, 0, this.peek, 0, 32); enc.copyBufferToBuffer(g.res.CT.buf, 0, this.peek, 32, 16); enc.copyBufferToBuffer(g.res.S.buf, 0, this.peek, 48, 32); }
    q.submit([enc.finish()]); if (this.blast && (this.blast.t -= dt) <= 0) this.blast = null; this.watch();
  }
  /** The same step for phones. Clearing buffers, copying and calculating interrupt one another there, so everything that is cleared goes first and the rest runs on in as few passes as possible. */
  stepSmall(enc, sub, dt, srcs, out, dens) {
    const g = this.gpu, R = g.res, awake = this.outer > 0, cloud = out && (this.wipe || (this.spilt && awake));
    for (let s = 0; s < sub; s++) {
      this.ahead(enc, 'cellCount', 'gridA', ...(this.bodyCount ? ['bodyAcc', 'bodies0'] : []), ...(s ? [] : ['foamA', 'foamB', 'DA', 'mistA', ...(dens ? ['psi'] : []), ...(cloud ? ['cloudA', 'cloudV'] : []), ...(awake ? ['QA', 'QB', 'QC'] : ['binA'])])); // awake: binA is lent to encodeOuter first
      g.join(enc, 'water', () => { if (!s && srcs.length) g.compute(enc, 'emit', p => srcs.forEach((e, i) => this.emit(p, e, dt, i))); if (out && (awake || this.alert > 0)) this.encodeFlight(enc); this.encodeSort(enc); this.encodeSubstep(enc, s); });
    }
    if (dens) this.ahead(enc, 'gridA'); if (srcs.length) enc.clearBuffer(R.srcA.buf);
    if (this.cfg.foam) g.join(enc, 'foam', () => this.encodeSpray(enc)); if (this.cfg.foam) this.encodeLace(enc);
    const rest = () => { if (this.cfg.foam) this.encodeFoamMap(enc); if (out) this.encodeSpill(enc); if (dens) this.encodeDensity(enc); this.encodeOuter(enc); }, skin = () => { this.encodeSkin(enc); this.encodeDamp(enc); };
    if (awake) { g.join(enc, 'skin', rest); this.ahead(enc, 'binA'); g.join(enc, 'skin', skin); } else g.join(enc, 'skin', () => { rest(); skin(); });
    this.cleared.clear();
  }
  /** Clears buffers before their turn comes; `clear` then leaves them alone. */
  ahead(enc, ...names) { for (const n of names) { this.cleared.delete(n); this.clear(enc, n); this.cleared.add(n); } }
  clear(enc, ...names) { const R = this.gpu.res; for (const n of names) { if (this.cleared.delete(n)) continue; if (this.gpu.held) throw new Error(`${n} has to be cleared before the pass`); if (n === 'bodies0') enc.copyBufferToBuffer(R.bodies.buf, 0, R.bodies0.buf, 0, R.bodies.size); else enc.clearBuffer(R[n].buf); } }
  /** Even skipped solver steps cost time to encode, so all of them are only there while the water hits something hard.
   *  The first extra density step is always there; once it is used, the others join within a few frames. */
  watch() {
    if (this.outer > 0) this.outer--; if (this.alert > 0) this.alert--; if (this.hard > 0) this.hard--; if (this.watching) return; this.watching = true; const fed = this.fed, load = this.loads;
    this.peek.mapAsync(GPUMapMode.READ).then(() => { const a = new Uint32Array(this.peek.getMappedRange().slice(0)), S = new Float32Array(a.buffer, 48); this.peek.unmap(); this.watching = false; if (load !== this.loads) return;
      this.most = a[8] + a[4] * 256 - fed; // no more parcels than this can be in the tank, not counting what flowed in since the scene began. See encodeSort
      if (!this.small) { if (this.cfg.moreRho && S[4] + S[5] > 0) this.hard = 20; return; }
      if (a[7] > 0) this.alert = 30; if (a[4] > 0 || a[7] > 1) { this.outer = 30; this.spilt = true; } }, () => { this.watching = false; }); // phones: is water outside the tank, at its rim or about to be there? Then its surface is worked out for the next half second (encodeOuter)
  }
  emit(p, e, dt, i) {
    if (e.until && this.time > e.until) return;
    const g = this.gpu, h = this.h, sp = Math.hypot(...e.vel); let n, rate = 1, acc = 0;
    if (e.shape === 'ball') n = 4.19 * (e.r / h) ** 3 * 8; else if (e.shape === 'box') n = 8 * e.half[0] * e.half[1] * e.half[2] / h ** 3 * 8;
    else { rate = Math.PI * (e.r / h) ** 2 * sp * dt / h * 8; acc = e.acc ?? 0; const f = rate + acc; n = Math.floor(f); e.acc = f - n; }
    n = Math.min(Math.round(n), 4e5); if (n < 1) return;
    const E = this.Es[i] ??= g.uniform('E', EMIT); E.set({ pos: [...e.pos.map(v => v / h), (e.r ?? 0) / h], vel: [...e.vel, e.turb ?? 0], ext: e.half ? [...e.half.map(v => v / h), 0] : [0, 0, 0, 0], count: n, rate, acc, sway: this.cfg.sway ?? 0.3, first: this.fed >>> 0, seed: (this.frame * 7793 + Math.random() * 1e6) >>> 0, shape: e.shape === 'ball' ? 1 : e.shape === 'box' ? 2 : 0 }).upload();
    p.run('fluid.emit', Math.ceil(n / 256), 1, 1, { E }); p.run('fluid.emitEnd', 1, 1, 1, { E }); this.fed += n;
  }

  /** Wet marks on rocks and objects. */
  encodeDamp(enc) {
    const R = this.gpu.res, [NX, NY, NZ] = this.dims;
    this.gpu.compute(enc, 'damp', p => { if (this.prims.length) p.run('damp.solid', NX / 8, NY / 8, NZ / 4, { out: R.dampTex }); if (this.bodyCount && !this.small) p.run('damp.bodies', 6 * this.bodyCount, 6, 1, { out: R.bodyDamp }); });
  }
  /** Water in the hollows of the rocks (puddle.wgsl). Finding the hollows takes many small steps, spread over the first half second. */
  encodePuddles(enc) {
    if (!this.prims.length || this.scene.metal) return; const R = this.gpu.res, [NX, , NZ] = this.dims, x = NX / 2, z = NZ / 2, fill = 4 * (NX + NZ), name = 320;
    this.gpu.compute(enc, 'damp', p => { const s = this.pudStep;
      if (s < fill + name) { if (!s) { p.run('puddle.top', x, z); p.run('puddle.show', x, z, 1, { out: R.pudTex }); } for (let i = 0; i < 48; i++) p.run(s + i < fill ? 'puddle.fill' : 'puddle.name', x, z); this.pudStep += 48; return; }
      if (this.pudStep++ & 1) return; // levels change slowly: every second frame is enough
      p.run('puddle.gain', x, z); p.run('puddle.live', x, z); p.run('puddle.show', x, z, 1, { out: R.pudTex }); });
  }
  /** Drops and streams on both sides of the panes. */
  encodeGlass(enc) {
    const g = this.gpu, [NX, NY, NZ] = this.dims, n = this.maxG / 256; if (!this.cfg.beads) return;
    g.compute(enc, 'glass', p => { p.run('glass.film', Math.ceil((NX + NZ) / 2), NY / 8, 1, { paneOut: g.res.paneTex }); if (this.cfg.open && g.kernels['spill.move']) p.ind('glass.spat', g.res.outArgs, 0); });
    enc.clearBuffer(g.res.gBin.buf, 0, 4 * (1536 * 128 * 8 + 32768 * 16)); /* the tracks behind them stay */
    g.compute(enc, 'glass', p => { p.run('glass.bin', n); p.run('glass.join', n); p.run('glass.slide', n);
      if (this.bodyCount || this.prims.length) { const m = this.maxD / 256; p.run('cling.kin', 1); p.run('cling.bin', m); p.run('cling.join', m); p.run('cling.run', m); p.run('cling.fade', 1024); } });
  }
  /** Water outside the tank: droplets in flight and the film on the ground. */
  /** Water outside the tank flies on. Once per substep, so that what leaves in between does not bunch up at the rim. */
  encodeFlight(enc) {
    const g = this.gpu, R = g.res; g.compute(enc, 'spill', p => { p.run('outlist.count', 1); p.run('spill.begin', 1); p.ind('spill.move', R.outArgs, 0); p.run('spill.end', 1); });
    [R.outP, R.outP2] = [R.outP2, R.outP];
  }
  encodeSpill(enc) {
    const g = this.gpu, R = g.res; if (this.small && !this.wipe && !(this.spilt && this.outer > 0)) return; this.wipe = false; // nothing in flight for the last half second, or dry since the scene began. What an earlier scene left is wiped once
    if (!this.small) { g.compute(enc, 'spill', p => p.run('spill.wet', 128, 96, 1, { wetIn: R.wetTex, wetOut: R.wetTmp })); [R.wetTex, R.wetTmp] = [R.wetTmp, R.wetTex]; } // lite.wgsl shows a dry floor
    this.clear(enc, 'cloudA', 'cloudV'); g.compute(enc, 'spill', p => { p.run('outlist.count', 1); p.ind('spill.cloud', R.outArgs, 0); p.run('spill.cloudMap', 12, 8, 16, { cloudOut: R.cloudTex }); });
  }
  /** The parcels are only moved every eighth step or so (or when the buffer is nearly full, to be rid of what is gone). Otherwise their order is written down, in the free copy of `aff`. */
  encodeSort(enc, first = false) {
    this.moved = first || (++this.kept > this.cfg.keep && (!this.small || this.frame & 1)) /* phones: not together with the volume correction */ || (this.most ?? 0) + this.fed > 0.96 * this.maxP; if (this.moved) this.kept = 0;
    const g = this.gpu, R = g.res, C = this.cells; this.clear(enc, 'cellCount');
    R.args.full = this.most === null ? undefined : [[Math.ceil(Math.min(this.maxP, this.most + this.fed) / 256)]]; // browsers check every dispatch whose size is on the graphics card: start as many groups as there can be parcels
    g.compute(enc, 'sort', p => {
      p.ind('fluid.count@ORDER', R.args, 0);
      p.run('fluid.reduce256', Math.ceil(C / 256), 1, 1, { src: R.cellCount, dst: R.sum1 });
      if (this.small) p.run('fluid.scanTop', 1, 1, 1, { src: R.sum1, dst: R.off1 }); else {
        p.run('fluid.reduce256', Math.ceil(R.sum1.count / 256), 1, 1, { src: R.sum1, dst: R.sum2 });
        p.run('fluid.scan256', 1, 1, 1, { src: R.sum2, carry: R.zero, dst: R.off2 });
        p.run('fluid.scan256', Math.ceil(R.sum1.count / 256), 1, 1, { src: R.sum1, carry: R.off2, dst: R.off1 });
      }
      p.run('fluid.scan256', Math.ceil(C / 256), 1, 1, { src: R.cellCount, carry: R.off1, dst: R.cellStart });
      if (this.moved) p.ind('fluid.reorder@ORDER', R.args, 0); else p.ind('fluid.order', R.args, 0, { order: R.aff2 });
      if (!this.small) p.run(this.moved ? 'fluid.sortEnd' : 'fluid.sortEnd@ORDER', 1); // phones: see fluid.p2gTile@MOVED
    });
    if (this.moved) for (const n of ['pos', 'vel', 'aff']) { const a = R[n], b = R[n + '2']; R[n] = b; R[n + '2'] = a; }
  }

  /** Cell types, forces and the pressure system. The surface dates from the end of the last frame, so
   *  substep s looks it up where the flow came from. */
  gridSetup(p, x, s = 0) {
    const R = this.gpu.res, G = this.cfg.ghost ? '@GHOST' : '', lag = this.lagU[Math.min(s, 3)]; lag.set({ k: s * this.lastDt / this.sub / this.h }).upload();
    this.classify(p, x, G, lag); p.ind('fluid.gridUpdate', R.tileArgs, 112); if (G) p.ind('fluid.ghost', R.tileArgs, 112, { lag });
    p.ind('fluid.setup' + G, R.tileArgs, 0, { r: R.pr }); this.coarsen(p);
  }
  encodeSubstep(enc, s) {
    const g = this.gpu, R = g.res, G = this.cfg.ghost; this.clear(enc, 'gridA');
    const [NX, NY, NZ] = this.dims;
    g.compute(enc, 'p2g', p => this.cfg.globalP2G ? p.ind('fluid.p2g', R.args, 0) : p.run('fluid.p2gTile' + (!this.moved ? '@ORDER' : this.small ? '@MOVED' : ''), Math.ceil(NX / 8), Math.ceil(NY / 8), Math.ceil(NZ / 4), { order: R.aff2 }));
    g.compute(enc, 'grid', p => this.gridSetup(p, R.prs, s));
    g.compute(enc, 'pressure', p => {
      p.ind('mg.residual', R.tileArgs, 0, { L: this.levels[0].U, x: R.prs, r: R.pr }); if (this.small) this.solve2(p, R.prs); else this.pcg(p, R.prs, this.cfg.pcg, this.hard > 0 ? this.cfg.more : 0, 0);
    });
    g.compute(enc, 'project', p => {
      p.ind(G ? 'fluid.project@GHOST' : 'fluid.project', R.tileArgs, 112, { x: R.prs });
      for (let i = 0; i < 4; i++) p.ind(i ? 'fluid.extrapolate@LATER' : G ? 'fluid.extrapolate@FIRST' : 'fluid.extrapolate', R.tileArgs, 112, i & 1 ? { src: R.gridU2, dst: R.gridU } : { src: R.gridU, dst: R.gridU2 });
      if (this.prims.length) p.ind('fluid.constrain', R.tileArgs, 112);
    });
    if (this.bodyCount) {
      this.clear(enc, 'bodyAcc', 'bodies0');
      g.compute(enc, 'bodies', p => { p.ind('bodies.force', R.tileArgs, 0, { x: R.prs }); p.run('bodies.step', Math.ceil(MAX_BODIES / 16)); });
    }
    g.compute(enc, 'g2p', p => { if (this.small) p.ind('fluid.blend', R.tileArgs, 112); p.ind(this.small ? 'fluid.g2p@TEX' : 'fluid.g2p', R.args, 0); });
  }
  encodeFoam(enc) { this.encodeSpray(enc); this.encodeLace(enc); this.encodeFoamMap(enc); }
  encodeSpray(enc) {
    const g = this.gpu, R = g.res, n = Math.ceil(this.maxW / 256), F = this.fdims; this.clear(enc, 'foamA', 'foamB');
    g.compute(enc, 'whitewater', p => {
      if (!this.small) p.run('whitewater.begin', 1); /* phones: see fluid.scanTop */ p.ind('whitewater.spawn', R.args, 0); p.run(this.small ? 'whitewater.move@TEX' : 'whitewater.move', n); p.run('whitewater.splat', n);
      p.run('whitewater.resolve', F[0] / 8, F[1] / 8, F[2] / 4, { out: R.foamTex });
    });
  }
  encodeLace(enc) {
    const g = this.gpu, R = g.res, pass = enc.beginRenderPass({ label: 'lace', colorAttachments: [{ view: R.foamSp.view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 0] }], timestampWrites: g.prof.slot('lace') });
    const k = g.kernels['whitewater.lace']; pass.setPipeline(k.pipeline); pass.setBindGroup(0, g.bind(k)); pass.drawIndirect(R.WH.buf, 32); pass.end();
  }
  encodeFoamMap(enc) {
    const g = this.gpu, R = g.res;
    const fresh = !(this.time > this.foamT); this.foamT = this.time; // time went back: the scene starts over
    this.Fl.set({ fresh: +fresh, boil: this.cfg.boil, pop: this.cfg.pop, holes: this.cfg.holes, shred: this.cfg.shred, stir: this.cfg.stir, shut: this.cfg.shut, fine: this.cfg.fine, beat: this.cfg.beat, gath: this.cfg.gath, sunk: this.cfg.sunk, milk: this.cfg.milk, lump: this.cfg.lump }).upload();
    g.compute(enc, 'lace2', p => { p.run('foam.top', Math.ceil(this.dims[0] / 8), Math.ceil(this.dims[2] / 8)); p.run('foam.flow', Math.ceil(R.flowA.size[0] / 8), Math.ceil(R.flowA.size[1] / 8), 1, { flowA: R.flowA, flowB: R.flowB }); p.run('foam.sim', Math.ceil(R.foamQA.size[0] / 8), Math.ceil(R.foamQA.size[1] / 8), 1, { flowA: R.flowB, foamQA: R.foamQA, foamQB: R.foamQB }); p.run('foam.weave', Math.ceil(R.foamMap.size[0] / 8), Math.ceil(R.foamMap.size[1] / 8), 1, { flowA: R.flowB, foamQA: R.foamQB, foamMap: g.mipView(R.foamMap, 0) });
      if (this.small) p.run('foam.shrink4', Math.ceil(R.foamMap.size[0] / 16), Math.ceil(R.foamMap.size[1] / 16), 1, { foamIn: g.mipView(R.foamMap, 0), ...Object.fromEntries([1, 2, 3, 4].map(m => ['map' + m, g.mipView(R.foamMap, m)])) });
      else for (let m = 1; m < R.foamMap.mips; m++) p.run('foam.shrink', Math.ceil((R.foamMap.size[0] >> m) / 8), Math.ceil((R.foamMap.size[1] >> m) / 8), 1, { foamIn: g.mipView(R.foamMap, m - 1), foamMap: g.mipView(R.foamMap, m) }); }); [R.flowA, R.flowB] = [R.flowB, R.flowA]; [R.foamQA, R.foamQB] = [R.foamQB, R.foamQA];
  }
  encodeDensity(enc) {
    const g = this.gpu, R = g.res; this.clear(enc, 'gridA', 'psi');
    g.compute(enc, 'density', p => {
      if (this.moved) p.ind('fluid.p2gRho', R.args, 0); else p.ind('fluid.p2gRho@ORDER', R.args, 0, { order: R.aff2 }); this.classify(p, R.psi); p.ind('fluid.setupRho', R.tileArgs, 0, { r: R.pr }); this.coarsen(p);
      if (this.small) this.solve2(p, R.psi); else this.pcg(p, R.psi, this.cfg.pcgRho, this.hard > 0 ? this.cfg.moreRho : Math.min(1, this.cfg.moreRho), 1);
      p.ind('fluid.project@DENS', R.tileArgs, 112, { x: R.psi });
      p.ind('fluid.extrapolate', R.tileArgs, 112, { src: R.gridU, dst: R.gridU2 });
      if (this.small) { p.ind('fluid.extrapolate@SHIFT', R.tileArgs, 112, { src: R.gridU2 }); p.ind('fluid.shift@TEX', R.args, 0); } else { p.ind('fluid.extrapolate@LATER', R.tileArgs, 112, { src: R.gridU2, dst: R.gridU }); p.ind('fluid.shift', R.args, 0); }
    });
  }
  classify(p, x, variant = '', lag) {
    const R = this.gpu.res, [NX, NY, NZ] = this.dims, T = [Math.ceil(NX / 8), Math.ceil(NY / 8), Math.ceil(NZ / 4)];
    p.run('fluid.wipe', ...T, { z: R.pz, p: R.pp }); p.run('fluid.classify' + variant, ...T, { x, lag });
    p.run('fluid.band', Math.ceil(T[0] / 4), Math.ceil(T[1] / 4), Math.ceil(T[2] / 4));
  }
  coarsen(p) {
    const L = this.levels;
    for (let l = 0; l + 1 < L.length; l++) {
      const n = L[l + 1].n; if (this.small && l === L.length - 3) { p.run('mglite.coarsen2', Math.ceil(n[0] / 8), Math.ceil(n[1] / 8), Math.ceil(n[2] / 4), { L: L[l].U, co: L[l].co, cc: L[l + 1].co, cd: L[l + 2].co, bc: L[l + 1].b }); return; }
      p.run('mg.coarsen' + (l ? '' : '@LEVEL0'), Math.ceil(n[0] / 8), Math.ceil(n[1] / 8), Math.ceil(n[2] / 4),
        { L: L[l].U, co: L[l].co, cc: L[l + 1].co, xc: L[l + 1].x, bc: L[l + 1].b });
    }
  }
  vcycle(p, b, x, more) {
    const L = this.levels, R = this.gpu.res, A = R.tileArgs, last = L.length - 1, T = more ? { tiles: R.gateTiles } : {};
    const at = l => l ? { L: L[l].U, co: L[l].co, b: L[l].b, x: L[l].x, ...T } : { L: L[0].U, b, x, ...T };
    const nm = (n, l) => `mg.${n}${l ? '' : '@LEVEL0'}`;
    for (let l = 0; l < last; l++) { p.ind(nm('pre', l), A, l * 16, at(l)); p.ind(nm('restrict', l), A, (l + 1) * 16, { ...at(l), bc: L[l + 1].b }); }
    p.run('mg.bottom', 1, 1, 1, at(last));
    for (let l = last - 1; l >= 0; l--) { p.ind(nm('postB', l), A, l * 16, { ...at(l), xc: L[l + 1].x }); p.ind(nm('postR', l), A, l * 16, at(l)); }
  }
  /** Phones: two rounds of `pcg` written out, 24 steps instead of 38 for the same result. The first direction is z itself, so nothing is copied; the second one is never formed,
   *  because its length follows from the sums; the pressure is changed once, at the end (mglite.wgsl). */
  solve2(p, x) {
    const L = this.levels, R = this.gpu.res, A = R.tileArgs, U = L[0].U, e = L.length - 1, d = e - 1, b = R.pr, z1 = R.pz, z2 = R.pp, Ap = R.pAp;
    const at = l => ({ L: L[l].U, co: L[l].co, b: L[l].b, x: L[l].x }), cycle = z => {
      p.ind('mg.pre@LEVEL0', A, 0, { L: U, b, x: z }); p.ind('mg.restrict@LEVEL0', A, 16, { L: U, b, x: z, bc: L[1].b });
      for (let l = 1; l < d; l++) { p.ind('mg.pre', A, l * 16, at(l)); p.ind('mg.restrict', A, (l + 1) * 16, { ...at(l), bc: L[l + 1].b }); }
      p.run('mglite.deep', 1, 1, 1, { ...at(d), cd: L[e].co });
      for (let l = d - 1; l > 0; l--) { p.ind('mg.postB', A, l * 16, { ...at(l), xc: L[l + 1].x }); p.ind('mg.postR', A, l * 16, at(l)); }
      p.ind('mg.postB@LEVEL0', A, 0, { L: U, b, x: z, xc: L[1].x }); p.ind('mglite.last', A, 0, { L: U, b, x: z });
    };
    cycle(z1); p.ind('mglite.spmv', A, 0, { L: U, p: z1, Ap }); p.run('mglite.sums', 1); p.ind('mglite.less', A, 0, { L: U, Ap, r: b });
    cycle(z2); p.ind('mglite.spmv@TWO', A, 0, { L: U, p: z2, Ap }); p.run('mglite.sums@TWO', 1); p.ind('mglite.done', A, 0, { L: U, p: z1, z: z2, x });
  }
  /** Conjugate gradients: `iters` rounds, then up to `more` that find empty lists of tiles once the error is small. Calm water never
   *  needs them, a hard impact does for a few frames. `which`: 0 pressure, 1 density. */
  pcg(p, x, iters, more = 0, which = 0) {
    const R = this.gpu.res, L = this.levels[0].U, r = R.pr, z = R.pz, d = R.pp;
    for (let k = 0; k < iters + more; k++) {
      const x1 = k >= iters, A = R.tileArgs, T = x1 ? { tiles: R.gateTiles } : {}, one = n => p.run(x1 ? n + '+GATED' : n, 1, 1, 1, x1 ? { tileArgs: R.gateArgs } : undefined);
      if (x1) { const u = this.gates[which * 2 + (k > iters)]; u.set({ d: [which ? this.cfg.tolRho : this.cfg.tol, which, +(k === iters), 0] }).upload(); p.run('mg.gate', Math.ceil(R.tiles.count / 256), 1, 1, { gate: u }); }
      this.vcycle(p, r, z, x1);
      p.ind('mg.dotRZ', A, 0, { L, r, z, ...T }); one(k ? 'mg.reduce@BETA' : 'mg.reduce'); p.ind('mg.dir', A, 0, { L, z, p: d, ...T });
      p.ind('mg.spmv', A, 0, { L, p: d, Ap: R.pAp, ...T }); one('mg.reduce@ALPHA'); p.ind('mg.axpy', A, 0, { L, p: d, Ap: R.pAp, x, r, ...T });
    }
  }

  /** Surface of the water that left the tank (outlist.wgsl, outer.wgsl). Costs next to nothing while there is none. */
  encodeOuter(enc) {
    const g = this.gpu, R = g.res, nq = Math.ceil(this.nQ / 64), [fld, fld2, phi] = this.small ? [R.pos2, R.aff2, R.vel2] : [R.fldQ, R.fldQ2, R.phiQ]; /* the sort swaps its copies: always the free one */
    if (this.small && !this.outer) { this.phiQnow = phi; g.compute(enc, 'outer', p => p.run('outlist.rest', 1)); return; } // fluid.g2p keeps an eye on the rim
    this.clear(enc, 'QA', 'QB', 'QC');
    if (!this.cfg.open || !g.kernels['spill.move']) { this.phiQnow = phi; g.compute(enc, 'outer', p => p.run('outlist.args', 1)); return; }
    g.compute(enc, 'outer', p => {
      p.ind('outlist.edge', R.args, 0); p.run('outlist.both', 1); p.ind('outlist.tally', R.outArgs, 16); p.ind('outlist.mark', R.outArgs, 16); p.run('outlist.alloc', nq); p.run('outlist.args', 1);
      let s = R.outTmp, t = R.outIdx; for (const ax of [0, 1, 2]) { p.run('outlist.dist', nq, 1, 1, { axis: this.axes[ax], src: s, dst: t }); [s, t] = [t, s]; }
      p.ind('outer.clear', R.QA, 16); p.ind('outer.bin', R.outArgs, 16); p.ind('outer.gather', R.QA, 16, { fldO: fld }); let a = fld, b = fld2;
      for (const ax of [0, 1, 2]) { p.ind('outer.blur', R.QA, 16, { fldI: a, fldO: b, axis: this.axes[ax] }); [a, b] = [b, a]; }
      p.ind('outer.phi', R.QA, 16, { fldI: a, phiQo: phi }); let c = phi, d = R.phiQ2;
      for (let i = 0; i < this.cfg.smooth; i++) { p.ind('outer.smooth', R.QA, 16, { phiQi: c, phiQo: d }); [c, d] = [d, c]; }
      p.ind('outer.atlas', R.QA, 32, { phiQi: c, out: R.phiO }); p.ind('outer.hide', R.outArgs, 0, { fldI: a, phiQi: c }); this.phiQnow = c;
    });
  }
  encodeSurface(enc, init = false) {
    this.encodeOuter(enc); this.encodeSkin(enc, init);
  }
  encodeSkin(enc, init = false) {
    const g = this.gpu, R = g.res, F = this.fdims; this.clear(enc, 'binA', 'DA', 'mistA'); if (!this.cfg.foam) this.clear(enc, 'foamB');
    if (init) { enc.clearBuffer(R.gridA.buf); }
    g.compute(enc, 'surface', p => {
      if (init) { p.ind('fluid.p2gRho', R.args, 0); this.classify(p, R.psi); }
      // PC: every tile near water, listed. Phones: only the blocks near the surface, looked up block by block (surface.kind).
      const A = R.surfArgs, K = F.map(v => v / 8), all = this.small ? (n, over) => p.run(`surface.${n}@BLOCKS`, ...K, over) : (n, over) => p.ind('surface.' + n, A, 0, over); p.ind('surface.bin', R.args, 0);
      if (this.small) { p.run('surface.look@BLOCKS', ...K); p.run('surface.kind@BLOCKS', ...K); } else { p.run('surface.args', 1); p.run('surface.phiClear', K[0], K[1], 2 * K[2]); }
      let a = R.sA, b = R.sB; all('gather', { out: a });
      if (this.small) { all('blur3', { src: a, out: b }); [a, b] = [b, a]; } else for (const ax of [0, 1, 2]) { all('blur', { src: a, axis: this.axes[ax], out: b }); [a, b] = [b, a]; }
      all('phi', { src: a, out: this.small ? R.phiTmp : R.phiTex, phiQi: this.phiQnow });
      if (this.small) all('smooth2', { src: R.phiTmp, out: R.phiTex }); else for (let i = 0; i < this.cfg.smooth; i++) all('smooth', i & 1 ? { src: R.phiTmp, out: R.phiTex } : { src: R.phiTex, out: R.phiTmp });
      if (!this.small && this.cfg.smooth & 1) [R.phiTex, R.phiTmp] = [R.phiTmp, R.phiTex];
      p.ind('surface.drops', R.args, 0, { src: a, phiT: R.phiTex }); if (!this.small) p.run('surface.dropsEnd', 1); p.run(this.small ? 'surface.mist@DROPS' : 'surface.mist', Math.ceil(F[0] / 32), Math.ceil(F[1] / 32), Math.ceil(F[2] / 16), { out: R.mistTex });
      const B = F.map(v => Math.ceil(v / 32)); p.run(this.small ? 'surface.bricks@BLOCKS' : 'surface.bricks', ...B, { src: R.phiTex });
      p.run('surface.brickDist', ...B, { axis: this.axes[0], src: R.bricksA, dst: R.bricksB });
      p.run('surface.brickDist', ...B, { axis: this.axes[1], src: R.bricksB, dst: R.bricksA });
      p.run('surface.brickDist', ...B, { axis: this.axes[2], src: R.bricksA, dst: R.bricksB });
    });
  }

  /** Read back diagnostics: used by the test harness and the HUD. */
  async stats() {
    const g = this.gpu, R = g.res, U = this.levels[0].U; if (this.small && !g.kernels['mglite.done@LEFT']) { await g.load('mglite.wgsl', { variant: 'LEFT', only: ['done'] }); for (const n of ['statX', 'statR']) g.buffer(n, 'f32', this.cells); }
    const enc = g.device.createCommandEncoder(); enc.clearBuffer(R.stat.buf);
    if (this.small) { // solve2 never works out what is left after its second round: r - A (what that round added)
      enc.clearBuffer(R.statX.buf); enc.copyBufferToBuffer(R.pr.buf, 0, R.statR.buf, 0, R.pr.size);
      g.compute(enc, 'stats', p => { p.ind('mglite.done@LEFT', R.tileArgs, 0, { L: U, p: R.pz, z: R.pp, x: R.statX }); p.ind('mg.residual', R.tileArgs, 0, { L: U, x: R.statX, r: R.statR }); });
    }
    g.compute(enc, 'stats', p => { p.run('fluid.stats', Math.ceil(this.maxP / 256)); p.ind('fluid.statsGrid', R.tileArgs, 0, { r: this.small ? R.statR : R.pr }); });
    g.device.queue.submit([enc.finish()]);
    const [wh, s, ct, S, da, oh] = await Promise.all([g.read(R.WH, 0, 64, Uint32Array), g.read(R.stat, 0, 32, Uint32Array), g.read(R.CT, 0, 16, Uint32Array), g.read(R.S), g.read(R.DA, 0, 16, Uint32Array), g.read(R.OH, 0, 32, Uint32Array)]);
    ct[0] = ct[1]; /* without what is gone */ this.count = ct[0];
    return { particles: ct[0], vmax: s[0] / 1000, ke: s[1] / 8 / Math.max(1, ct[0]), meanY: s[2] / 4 / Math.max(1, ct[0]) * this.h,
      fluidCells: s[3], ppc: ct[0] / Math.max(1, s[3]), resMean: s[4] / 1e4 / Math.max(1, s[3]), resMax: s[5] / 1e5, rho0: S[3], rho: S[0], more: [S[4], S[5]], left: [S[6], S[7]], spray: wh[4] / (this.small ? 9 : 3), drops: da[1], foam: wh[9], outside: Math.min(oh[5], this.maxO), landed: oh[1], foamSpawned: wh[0] };
  }
}
