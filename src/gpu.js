// Thin WebGPU engine layer: named resources, a kernel system that derives bind group
// layouts from `//#use` annotations in WGSL, cached bind groups and a GPU profiler.
//
// WGSL file format
//   <prelude shared by every kernel in the file>
//   //#kernel name
//   //#use P:u pos:r grid:rw count:a tex:t out:w smp:s     (name:mode[:wgslElementType])
//   @compute @workgroup_size(...) fn main(...) {...}
//
// modes: u uniform | r read storage | rw storage | a atomic storage | t sampled texture
//        w write-only storage texture | s sampler
// `//#if NAME` / `//#else` / `//#endif` and `//#include file` are resolved before compiling.

const U = () => GPUBufferUsage;
let nextId = 1;

const SCALAR = { f32: [4, 4], i32: [4, 4], u32: [4, 4], vec2f: [8, 8], vec2i: [8, 8], vec2u: [8, 8],
  vec3f: [16, 12], vec3i: [16, 12], vec3u: [16, 12], vec4f: [16, 16], vec4i: [16, 16], vec4u: [16, 16],
  mat4x4f: [16, 64] };

/** A uniform buffer whose WGSL struct is generated from a JS field list. */
export class Uniform {
  constructor(gpu, name, fields) {
    let off = 0; this.fields = {}; this.name = name;
    let src = `struct ${name}_t {\n`;
    for (const [k, t] of Object.entries(fields)) {
      const arr = t.match(/^array<(\w+),(\d+)>$/);
      const [al, sz] = arr ? [16, SCALAR[arr[1]][1] * +arr[2]] : SCALAR[t];
      off = Math.ceil(off / al) * al;
      this.fields[k] = { off, t: arr ? arr[1] : t };
      off += sz; src += `  ${k}: ${t},\n`;
    }
    this.size = Math.ceil(off / 16) * 16; this.wgsl = src + '};\n';
    this.ab = new ArrayBuffer(this.size);
    this.f = new Float32Array(this.ab); this.i = new Int32Array(this.ab); this.u = new Uint32Array(this.ab);
    this.kind = 'buffer'; this.id = nextId++; this.type = `${name}_t`; this.gpu = gpu;
    this.buf = gpu.device.createBuffer({ label: name, size: this.size, usage: U().UNIFORM | U().COPY_DST });
  }
  set(values) {
    for (const k in values) {
      const fd = this.fields[k]; if (!fd) throw new Error(`uniform ${this.name}.${k}?`);
      const v = values[k], o = fd.off >> 2;
      const view = fd.t.endsWith('i32') || /^vec\di$/.test(fd.t) ? this.i
        : fd.t.endsWith('u32') || /^vec\du$/.test(fd.t) ? this.u : this.f;
      if (typeof v === 'number') view[o] = v; else view.set(v, o);
    }
    return this;
  }
  upload() { this.gpu.device.queue.writeBuffer(this.buf, 0, this.ab); }
}

export class GPU {
  static async create() {
    if (!navigator.gpu) throw new Error('WebGPU is not available in this browser. Use a recent Chrome or Edge.');
    const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
    if (!adapter) throw new Error('No WebGPU adapter found.');
    const want = ['timestamp-query', 'subgroups', 'shader-f16', 'float32-filterable',
      'texture-formats-tier1', 'texture-formats-tier2', 'bgra8unorm-storage'];
    const without = new URLSearchParams(globalThis.location?.search ?? '').get('without')?.split(',') ?? []; // ?without=subgroups,float32-filterable: try the page as on a device that lacks these
    const requiredFeatures = want.filter(f => adapter.features.has(f) && !without.includes(f));
    const L = adapter.limits, requiredLimits = {};
    // Not asked for: more than the usual 8 buffers per shader. Safari on an iPhone rejects such shaders, and this way every other browser does too.
    for (const k of ['maxBufferSize', 'maxStorageBufferBindingSize',
      'maxComputeInvocationsPerWorkgroup', 'maxComputeWorkgroupSizeX', 'maxComputeWorkgroupSizeY',
      'maxStorageTexturesPerShaderStage', 'maxComputeWorkgroupStorageSize', 'maxSampledTexturesPerShaderStage'])
      requiredLimits[k] = L[k];
    const device = await adapter.requestDevice({ requiredFeatures, requiredLimits }), g = new GPU(adapter, device);
    g.compact = (await Promise.all([g.writes('r16float'), g.writes('rg16float')])).every(Boolean); return g;
  }

  /** Can shaders write this format? Asking for the feature is not enough: Safari may offer it and still reject the shaders. */
  async writes(format) {
    const d = this.device; d.pushErrorScope('validation'); let ok = true, made = null;
    try {
      const module = d.createShaderModule({ label: 'probe ' + format, code: `@group(0) @binding(0) var o: texture_storage_3d<${format}, write>;\n@compute @workgroup_size(1) fn main() { textureStore(o, vec3i(0), vec4f(0.0)); }` });
      const bgl = d.createBindGroupLayout({ entries: [{ binding: 0, visibility: GPUShaderStage.COMPUTE, storageTexture: { access: 'write-only', format, viewDimension: '3d' } }] });
      made = d.createComputePipelineAsync({ layout: d.createPipelineLayout({ bindGroupLayouts: [bgl] }), compute: { module, entryPoint: 'main' } });
    } catch { ok = false; }
    const err = d.popErrorScope(); try { await made; } catch { ok = false; } return !(await err) && ok;
  }

  constructor(adapter, device) {
    this.adapter = adapter; this.device = device; this.res = {}; this.kernels = {};
    this.indirect = new Map(); /* where each kernel last got its group count, for tools/scenes.mjs */ this.defs = {}; this.sources = {}; this.structs = {}; this.errors = []; this.lanes = Infinity; this.busy = 0; this.queue = []; this.working = new Map(); /* shaders being compiled, and since when */ this.took = {}; this.failed = new Map(); /* shaders this browser rejects, and why */
    this.bgCache = new Map(); this.prof = new Profiler(this);
    device.addEventListener('uncapturederror', e => {
      if (this.errors.length < 20) { this.errors.push(e.error.message); console.error('[gpu]', e.error.message); if (this.errors.length === 1) this.onError?.(e.error.message); }
    });
    device.lost.then(i => { this.lost = i; if (i.reason !== 'destroyed') this.onLost?.(i); });
  }

  // ---- resources -------------------------------------------------------------------------
  buffer(name, type, count, extraUsage = 0) {
    const el = { f32: 4, i32: 4, u32: 4, vec2f: 8, vec2u: 8, vec4f: 16, vec4u: 16, vec4h: 8, Body: 128 }[type];
    this.free(name);
    const buf = this.device.createBuffer({ label: name, size: Math.max(16, el * count),
      usage: U().STORAGE | U().COPY_SRC | U().COPY_DST | extraUsage });
    return this.res[name] = { kind: 'buffer', id: nextId++, name, buf, type, count, size: Math.max(16, el * count) };
  }
  /** `count` numbers out of the middle of a buffer, as if they were one of their own. */
  part(r, name, type, first, count) { return { kind: 'buffer', id: nextId++, name, buf: r.buf, type, count, size: 4 * count, offset: 4 * first }; }
  uniform(name, fields) {
    const u = new Uniform(this, name, fields); this.structs[u.type] = u.wgsl;
    return this.res[name] = u;
  }
  texture(name, format, size, { dim = size.length === 3 ? '3d' : '2d', mips = 1, usage = 0, layers = 1 } = {}) {
    this.free(name); if (!this.compact && /^rg?16float$/.test(format)) format = 'rgba16float'; // every browser can write this one
    const T = GPUTextureUsage;
    const tex = this.device.createTexture({ label: name, format, size: dim === '3d' ? size : [size[0], size[1], layers],
      dimension: dim === '3d' ? '3d' : '2d', mipLevelCount: mips,
      usage: usage || (T.TEXTURE_BINDING | T.STORAGE_BINDING | T.COPY_SRC | T.COPY_DST) });
    return this.res[name] = { kind: 'texture', id: nextId++, name, tex, view: tex.createView(), format, dim, size, mips };
  }
  mipView(res, m) {
    res.mv ??= [];
    return res.mv[m] ??= { ...res, id: nextId++, view: res.tex.createView({ baseMipLevel: m, mipLevelCount: 1 }) };
  }
  sampler(name, desc) {
    return this.res[name] = { kind: 'sampler', id: nextId++, name, smp: this.device.createSampler(desc) };
  }
  free(name) {
    const r = this.res[name]; if (!r) return;
    r.buf?.destroy(); r.tex?.destroy(); delete this.res[name];
    this.bgCache.clear();
  }

  // ---- shaders ---------------------------------------------------------------------------
  async fetchSource(file) {
    return this.sources[file] ??= (async () => {
      const inl = globalThis.__SHADERS?.[file]; if (inl) return inl;
      const r = await fetch(`shaders/${file}`, { cache: 'no-store' });
      if (!r.ok) throw new Error(`shader ${file}: ${r.status}`);
      return r.text();
    })();
  }
  async preprocess(file, defs, seen = new Set()) {
    if (seen.has(file)) return ''; seen.add(file);
    const out = [], stack = [], text = await this.fetchSource(file); for (const [, f] of text.matchAll(/^\s*\/\/#include\s+(\S+)/mg)) this.fetchSource(f).catch(() => {}); // all at once, or a slow connection waits for one after the other
    for (const line of text.split(/\r?\n/)) {
      const m = line.match(/^\s*\/\/#(if|else|endif|include)\s*(!?)(\S*)/);
      if (m) {
        if (m[1] === 'if') stack.push(!!defs[m[3]] !== (m[2] === '!'));
        else if (m[1] === 'else') stack.push(!stack.pop());
        else if (m[1] === 'endif') stack.pop();
        else if (stack.every(Boolean)) out.push(await this.preprocess(m[3], defs, seen));
        continue;
      }
      if (stack.every(Boolean)) out.push(line);
    }
    return out.join('\n');
  }

  declare(use, alias) {
    const entries = [], names = []; let src = '';
    const structs = new Set();
    use.forEach((u, i) => {
      const [name, mode, t] = u.split(':'); const a = alias?.[name], r = typeof a === 'object' ? a : this.res[a ?? name];
      const V = GPUShaderStage.COMPUTE | GPUShaderStage.FRAGMENT | (mode === 'rw' || mode === 'a' || mode === 'w' ? 0 : GPUShaderStage.VERTEX);
      const e = { binding: i, visibility: V }; names.push(name);
      const type = t || r?.type; const d = `@group(0) @binding(${i}) var`;
      if (this.structs[type]) structs.add(this.structs[type]);
      if (mode === 'u') { e.buffer = { type: 'uniform' }; src += `${d}<uniform> ${name}: ${type === 'Body' || (!t && type === 'vec4f' && r.count > 1) ? `array<${type}, ${r.count}>` : type};\n`; }
      else if (mode === 'r' || mode === 'rw' || mode === 'a') {
        if (!type) throw new Error(`no type for buffer ${name}`);
        e.buffer = { type: mode === 'r' ? 'read-only-storage' : 'storage' };
        src += `${d}<storage, ${mode === 'r' ? 'read' : 'read_write'}> ${name}: array<${mode === 'a' ? `atomic<${type}>` : type}>;\n`;
      } else if (mode === 't') {
        if (!r) throw new Error(`texture ${name}?`);
        const depth = r.format.startsWith('depth'), uint = r.format.endsWith('uint');
        const cube = r.dim === 'cube';
        e.texture = { sampleType: depth ? 'depth' : uint ? 'uint' : r.format.endsWith('32float') ? 'unfilterable-float' /* many phones cannot filter these; they are only read texel by texel */ : 'float', viewDimension: r.dim };
        src += `${d} ${name}: ${depth ? 'texture_depth_2d' : `texture_${cube ? 'cube' : r.dim}<${uint ? 'u32' : 'f32'}>`};\n`;
      } else if (mode === 'w') {
        if (!r) throw new Error(`texture ${name}?`);
        e.storageTexture = { access: 'write-only', format: r.format, viewDimension: r.dim };
        src += `${d} ${name}: texture_storage_${r.dim}<${r.format}, write>;\n`;
      } else if (mode === 's') { e.sampler = { type: 'filtering' }; src += `${d} ${name}: sampler;\n`; }
      else throw new Error(`bad mode ${u}`);
      entries.push(e);
    });
    return { layout: this.device.createBindGroupLayout({ entries }), names, src: [...structs].join('') + src };
  }

  constants() {
    return Object.entries(this.defs).filter(([, v]) => typeof v !== 'boolean').map(([k, v]) =>
      typeof v === 'string' ? `const ${k} = ${v};` : `const ${k}: ${Number.isInteger(v) ? 'i32' : 'f32'} = ${v};`).join('\n') + '\n';
  }

  async module(label, code) {
    const mod = this.device.createShaderModule({ label, code });
    const info = await mod.getCompilationInfo();
    const errs = info.messages.filter(m => m.type === 'error');
    if (errs.length) {
      const lines = code.split('\n');
      const txt = errs.slice(0, 6).map(m => { const l = lines[m.lineNum - 1] ?? '', k = Math.max(0, (m.linePos || 1) - 40); return `${label}:${m.lineNum}: ${m.message}\n   ${l.slice(k, k + 150)}`; }).join('\n'); // the lines are long: only what stands around the place
      this.errors.push(txt); throw new Error('WGSL ' + txt);
    }
    return mod;
  }

  /** Phones: only `lanes` shaders are compiled at a time, because all at once needs more memory than a phone gives a page. */
  async lane() { if (this.busy >= this.lanes) await new Promise(r => this.queue.push(r)); else this.busy++; return () => { const next = this.queue.shift(); if (next) next(); else this.busy--; }; }

  /** Compile every kernel in a file. `variant` adds boolean defines ('A+B': two) and suffixes the kernel names; `alias` gives a texture, or its name, to stand in for a per-pass one. */
  async load(file, { variant = null, only = null, except = null, extra = {}, alias = null } = {}) {
    const defs = { ...this.defs, SUBGROUPS: this.device.features.has('subgroups'), ...extra, ...(variant ? Object.fromEntries(variant.split('+').map(v => [v, true])) : {}) };
    const text = await this.preprocess(file, defs);
    const [prelude, ...parts] = text.split(/^\s*\/\/#kernel\s+/m);
    const ns = file.replace('.wgsl', '');
    await Promise.all(parts.map(async part => {
      const name = part.match(/^\S+/)[0]; if ((only && !only.includes(name)) || except?.includes(name)) return;
      const body = part.slice(name.length);
      const use = [...body.matchAll(/^\s*\/\/#use\s+(.*)$/mg)].flatMap(m => m[1].trim().split(/\s+/));
      const key = `${ns}.${name}${variant ? '@' + variant : ''}`; this.todo = (this.todo ?? 0) + 1; this.done ??= 0;
      const d = this.declare(use, alias);
      const enables = (this.device.features.has('subgroups') ? 'enable subgroups;\n' : '') +
        (this.device.features.has('shader-f16') ? 'enable f16;\n' : '');
      const free = await this.lane(), t0 = performance.now(); this.working.set(key, t0); try {
      const mod = await this.module(key, enables + this.constants() + d.src + prelude + body);
      const layout = this.device.createPipelineLayout({ bindGroupLayouts: [d.layout] });
      const k = { key, names: d.names, bgl: d.layout, module: mod, layout };
      if (/@compute/.test(body)) k.pipeline = await this.device.createComputePipelineAsync(
        { label: key, layout, compute: { module: mod, entryPoint: 'main' } });
      this.kernels[key] = k; this.took[key] = performance.now() - t0; this.onProgress?.(++this.done, this.todo); } catch (e) { this.failed.set(key, e.message); throw e; } finally { this.working.delete(key); free(); }
    }));
  }

  async renderPipeline(key, desc) {
    const k = this.kernels[key];
    try { k.pipeline = await this.device.createRenderPipelineAsync({ label: key, layout: k.layout,
      vertex: { module: k.module, entryPoint: 'vs' },
      fragment: desc.targets && { module: k.module, entryPoint: 'fs', targets: desc.targets }, multisample: desc.multisample,
      primitive: desc.primitive || { topology: 'triangle-list' }, depthStencil: desc.depth }); } catch (e) { this.failed.set(key, e.message); throw e; }
    return k;
  }

  bind(k, over) {
    let key = k.key; const rs = k.names.map(n => {
      const r = over?.[n] ?? this.res[n];
      if (!r) throw new Error(`${k.key}: missing resource ${n}`);
      key += '|' + r.id; return r;
    });
    let bg = this.bgCache.get(key);
    if (!bg) {
      if (this.bgCache.size > 6000) this.bgCache.clear();
      bg = this.device.createBindGroup({ label: k.key, layout: k.bgl, entries: rs.map((r, i) => ({ binding: i,
        resource: r.kind === 'buffer' ? r.offset === undefined ? { buffer: r.buf } : { buffer: r.buf, offset: r.offset, size: r.size } : r.kind === 'texture' ? r.view : r.smp })) });
      this.bgCache.set(key, bg);
    }
    return bg;
  }

  // ---- encoding --------------------------------------------------------------------------
  /** Phones: every pass costs time to open and close, so what follows without a break shares one. While the speed report runs each step has its own again, to be timed. */
  join(enc, label, fn) {
    if (!this.fewer || this.prof.detail) return fn();
    this.held = enc.beginComputePass({ label, timestampWrites: this.prof.slot(label) }); try { fn(); } finally { this.held.end(); this.held = null; }
  }
  compute(enc, label, fn) {
    const held = this.held, pass = held ?? enc.beginComputePass({ label, timestampWrites: this.prof.slot(label) });
    const get = n => { const k = this.kernels[n]; if (!k) throw new Error('kernel ' + n); return k; };
    fn({
      run: (n, x, y = 1, z = 1, over) => { const k = get(n); pass.setPipeline(k.pipeline);
        pass.setBindGroup(0, this.bind(k, over)); pass.dispatchWorkgroups(x, y, z); },
      ind: (n, res, off, over) => { const k = get(n); pass.setPipeline(k.pipeline);
        pass.setBindGroup(0, this.bind(k, over)); const full = res.full?.[off / 16]; // browsers run a check of their own before every indirect dispatch (35 us in Chrome, 4 for a direct one): where the most is known, start that many
        if (full) pass.dispatchWorkgroups(...full); else { pass.dispatchWorkgroupsIndirect(res.buf, off); this.indirect.set(n, [res, off]); } },
    });
    if (!held) pass.end();
  }

  async read(res, off = 0, size = res.size, Type = Float32Array) {
    const rb = this.device.createBuffer({ size, usage: U().COPY_DST | U().MAP_READ });
    const enc = this.device.createCommandEncoder();
    enc.copyBufferToBuffer(res.buf, (res.offset ?? 0) + off, rb, 0, size); this.device.queue.submit([enc.finish()]);
    await rb.mapAsync(GPUMapMode.READ);
    const out = new Type(rb.getMappedRange().slice(0)); rb.destroy(); return out;
  }
}

/** Per-pass GPU timings through timestamp queries, smoothed over time. */
class Profiler {
  constructor(gpu) {
    this.gpu = gpu; this.max = 64; this.times = {}; this.enabled = gpu.device.features.has('timestamp-query');
    this.busy = 0; this.labels = null; if (!this.enabled) return;
    this.qs = gpu.device.createQuerySet({ type: 'timestamp', count: this.max * 2 });
    this.rb = gpu.device.createBuffer({ size: this.max * 16, usage: U().QUERY_RESOLVE | U().COPY_SRC });
    this.maps = [0, 1, 2].map(() => ({ free: true, buf: gpu.device.createBuffer({ size: this.max * 16, usage: U().COPY_DST | U().MAP_READ }) }));
  }
  begin() { this.labels = this.enabled ? [] : null; }
  slot(label) {
    if (!this.labels || this.labels.length >= this.max) return undefined;
    const i = this.labels.push(label) - 1;
    return { querySet: this.qs, beginningOfPassWriteIndex: i * 2, endOfPassWriteIndex: i * 2 + 1 };
  }
  end(enc) {
    if (!this.labels?.length) return null;
    const m = this.maps.find(m => m.free); if (!m) return null;
    const n = this.labels.length, labels = this.labels; m.free = false;
    enc.resolveQuerySet(this.qs, 0, n * 2, this.rb, 0); enc.copyBufferToBuffer(this.rb, 0, m.buf, 0, n * 16);
    return () => m.buf.mapAsync(GPUMapMode.READ).then(() => {
      const t = new BigUint64Array(m.buf.getMappedRange()), acc = {};
      for (let i = 0; i < n; i++) { const d = Number(t[i * 2 + 1] - t[i * 2]) / 1e6; if (d >= 0 && d < 1000) acc[labels[i]] = (acc[labels[i]] || 0) + d; }
      m.buf.unmap(); m.free = true;
      for (const k in acc) this.times[k] = this.times[k] === undefined ? acc[k] : this.times[k] * 0.9 + acc[k] * 0.1;
      for (const k in this.times) if (!(k in acc) && (this.times[k] *= 0.9) < 0.002) delete this.times[k]; // some steps run every second frame: what is shown is the mean
    }).catch(() => { m.free = true; });
  }
}
