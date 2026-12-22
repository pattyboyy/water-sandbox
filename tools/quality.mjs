// Checks which simulation size a visitor starts with and when a smaller one is offered. Needs no browser: node tools/quality.mjs
const store = {}; globalThis.localStorage = new Proxy(store, { get: (o, k) => o[k], set: (o, k, v) => { o[k] = String(v); return true; } });
const { guess, pick, watcher, remember, keep } = await import('../src/quality.js'); let bad = 0;
const ok = (name, got, want) => { const y = got === want; bad += !y; console.log(`${y ? 'PASS' : 'FAIL'} ${name}: ${got}${y ? '' : ` (expected ${want})`}`); };
for (const [v, a, w] of [['nvidia', 'lovelace', 'high'], ['nvidia', 'ampere', 'high'], ['nvidia', 'blackwell', 'high'], ['nvidia', 'turing', 'medium'], ['nvidia', 'pascal', 'low'], ['amd', 'rdna-3', 'high'], ['amd', 'rdna-2', 'medium'], ['amd', 'gcn-5', 'low'], ['intel', 'gen-12lp', 'low'], ['apple', 'metal-3', 'low'], ['qualcomm', 'adreno-7xx', 'low'], ['', '', 'medium']]) ok(`${v || 'unknown card'} ${a}`, guess({ vendor: v, architecture: a }), w);
ok('touch screen', guess({ vendor: 'apple', architecture: 'apple' }, true), 'mini'); const Q = s => new URLSearchParams(s), intel = { vendor: 'intel', architecture: 'gen-12lp' };
ok('address wins', pick(Q('q=ultra'), intel), 'ultra'); ok('nonsense in the address', pick(Q('q=huge'), intel), 'low'); ok('tests always High', pick(Q('test'), intel), 'high');
/** Feed the watcher 40 s of frames; returns "size at second" or "never". */
const run = (now, f) => { const w = watcher(now); for (let t = 0; t <= 40; t += 0.5) { const q = w(t * 1000, { fps: 60, coarse: true, paused: false, ...f(t) }); if (q) return `${q} at ${t} s`; } return 'never'; };
ok('steady 60', run('high', () => ({})), 'never'); ok('steady 12', run('high', () => ({ fps: 12 })), 'medium at 10.5 s'); ok('slow but still sharp', run('high', () => ({ fps: 12, coarse: false })), 'never');
ok('3 s hitch', run('high', t => ({ fps: t > 15 && t < 18 ? 8 : 60 })), 'never'); ok('paused', run('high', () => ({ fps: 5, paused: true })), 'never'); ok('Mini has nothing below', run('mini', () => ({ fps: 8 })), 'never'); ok('Low offers Mini', run('low', () => ({ fps: 8 })), 'mini at 10.5 s');
keep('high'); ok('after "Keep High"', run('high', () => ({ fps: 12 })), 'never'); ok('other sizes still ask', run('medium', () => ({ fps: 12 })), 'low at 10.5 s'); remember('medium'); ok('last choice remembered', pick(Q(''), { vendor: 'nvidia', architecture: 'lovelace' }), 'medium');
console.log(bad ? `${bad} FAILED` : 'all passed'); process.exit(bad ? 1 : 0);
