// The page must start over by itself when the graphics device is missing or lost, and must give up after two tries: node tools/retry.mjs
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const s = await serve(0), b = await launch({ width: 640, height: 360 }), url = `http://127.0.0.1:${s.address().port}/?test=1&retry=1&scene=pool&q=low`, wait = ms => new Promise(r => setTimeout(r, ms));
const state = () => b.evaluate('({loads: +(sessionStorage.loads ?? 0), ok: !!(window.app?.renderer && !document.getElementById("msg")), text: document.getElementById("msg")?.textContent ?? ""})').catch(() => ({ loads: -1 }));
const until = async (f, ms = 25000) => { const t = Date.now(); let v; do { await wait(300); v = await state(); } while (!f(v) && Date.now() - t < ms); return v; };
let bad = 0; const say = (ok, t, v) => { bad += !ok; console.log(ok ? 'PASS' : 'FAIL', t, JSON.stringify(v)); };
// the first BREAK loads get no device
await b.send('Page.addScriptToEvaluateOnNewDocument', { source: `sessionStorage.loads = +(sessionStorage.loads ?? 0) + 1; { const k = +(/BREAK=(\\d+)/.exec(location.hash)?.[1] ?? 0), f = GPUAdapter.prototype.requestDevice; GPUAdapter.prototype.requestDevice = function (...a) { return +sessionStorage.loads <= k ? Promise.reject(new Error('A valid external Instance reference no longer exists.')) : f.apply(this, a); }; }` });
try {
  await b.navigate(url + '#BREAK=1'); let v = await until(v => v.ok); say(v.ok && v.loads === 2, 'one failed start: runs on the second try', v);
  await b.evaluate('app.gpu.device.lost.then(() => 0); app.gpu.onLost({ message: "test" }); 1'); v = await until(v => v.ok && v.loads === 3); say(v.ok && v.loads === 3, 'device lost while running: starts again', v);
  await b.evaluate('app.gpu.onLost({ message: "test" }); 1'); await wait(2000); v = await state(); say(v.loads === 3 && /Reload the page/.test(v.text), 'third time within a minute: gives up and says so', v);
} catch (e) { bad++; console.log('FAIL', e.message.slice(0, 500)); } finally { await b.close(); s.close(); } process.exitCode = +(bad > 0);
