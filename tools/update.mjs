// Right after an update a browser still has the old scripts. The page must notice, fetch them again once and then run: node tools/update.mjs
import http from 'node:http'; import { readFile } from 'node:fs/promises'; import { fileURLToPath } from 'node:url'; import { launch } from './cdp.mjs';
const root = fileURLToPath(new URL('..', import.meta.url)), types = { html: 'text/html', js: 'text/javascript', css: 'text/css', png: 'image/png' }; let version = '1', says = null, broken = false, gone = false; const asked = [];
// a server like the public one: everything may be kept for ten minutes
const s = http.createServer(async (q, r) => {
  const f = new URL(q.url, 'http://x').pathname.slice(1) || 'index.html'; asked.push(f);
  if (f === 'src/main.js') gone = false; if (gone && f === 'shaders/cg.wgsl') { r.writeHead(404).end('not found'); return; }
  try { let d = await readFile(root + f); if (f === 'version.txt') d = says ?? version; if (f === 'shaders/splat.wgsl' && broken) d += '\n//#kernel broken\nfn main( {'; if (f === 'src/main.js') broken = false; if (f === 'src/main.js') d = String(d).replace(/const VERSION = '.*?'/, `const VERSION = '${version}'`) + `\nwindow.running = '${version}';`; r.writeHead(200, { 'content-type': (types[f.split('.').pop()] ?? 'text/plain') + '; charset=utf-8', 'cache-control': 'max-age=600' }); r.end(d); } catch { r.writeHead(404).end('not found'); }
});
await new Promise(ok => s.listen(0, '127.0.0.1', ok)); const b = await launch({ width: 480, height: 270 }), url = `http://127.0.0.1:${s.address().port}/?test=1&scene=pool&q=mini`, wait = ms => new Promise(r => setTimeout(r, ms));
await b.send('Page.addScriptToEvaluateOnNewDocument', { source: 'sessionStorage.loads = +(sessionStorage.loads ?? 0) + 1;' });
const go = async (at = url) => { await b.navigate(at); let v; for (let i = 0; i < 90; i++) { await wait(300); v = await b.evaluate('({ loads: +sessionStorage.loads, running: window.running, ok: !!(window.app?.renderer && !document.getElementById("msg")), text: document.getElementById("msg")?.textContent })').catch(() => null); if (v?.ok) break; } const n = asked.filter(f => f === 'src/gpu.js').length; asked.length = 0; return { ...v, scripts: n }; };
let bad = 0; const say = (ok, t, v) => { bad += !ok; console.log(ok ? 'PASS' : 'FAIL', t, JSON.stringify(v)); };
try {
  let v = await go(); say(v.ok && v.running === '1' && v.loads === 1, 'first visit: starts at once', v);
  v = await go(); say(v.ok && v.running === '1' && v.loads === 2 && v.scripts === 0, 'second visit: scripts come from the browser\'s memory', v);
  version = '2'; v = await go(); say(v.ok && v.running === '2' && v.loads === 4, 'after an update: starts over once, with the new scripts', v);
  v = await go(); say(v.ok && v.running === '2' && v.loads === 5, 'next visit: starts at once', v);
  await b.evaluate('delete sessionStorage.renewed'); says = '3'; v = await go(); say(v.ok && v.running === '2' && v.loads === 7, 'new version announced, old scripts still served: one try, then runs with what there is', v);
  await b.evaluate('delete sessionStorage.renewed'); says = null; broken = true; v = await go(url.replace('test=1&', '')); say(v.ok && v.loads === 9 && !broken, 'shaders too new for the old scripts, no new version announced: fetches the scripts again and runs', v);
  await b.evaluate('delete sessionStorage.renewed'); gone = true; v = await go(url.replace('test=1&', '')); say(v.ok && v.loads === 11 && !gone, 'old scripts ask for a shader file that no longer exists: the same', v);
} catch (e) { bad++; console.log('FAIL', e.message.slice(0, 500)); } finally { await b.close(); s.close(); } process.exitCode = +(bad > 0);
