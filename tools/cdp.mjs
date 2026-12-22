// Minimal zero-dependency Chrome DevTools Protocol driver (Node >= 22 has a native WebSocket).
import { spawn } from 'node:child_process';
import { mkdirSync, rmdirSync, appendFileSync, readdirSync, readFileSync, writeFileSync, statSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const CHROME = process.env.CHROME ||
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe';

export async function launch({ width = 1600, height = 900, headed = false, limit = +(process.env.LIMIT ?? 75) } = {}) {
  // Persistent profiles keep the compiled-shader cache warm; a lock directory hands each run its own. Runs share the graphics card with
  // everything else on this computer: several starting at the same moment have reset its driver twice, which hits every open program.
  // So at most two run at once (SLOTS), they start at least five seconds apart, and whoever comes later waits.
  // A run that was killed cannot take its lock away: the lock names its processes, and once they are all gone it counts for nothing.
  const alive = p => { try { process.kill(p, 0); return true; } catch (e) { return e.code !== 'ESRCH'; } }, drop = l => { try { rmSync(join(l, 'pids'), { force: true }); rmdirSync(l); } catch {} };
  const dead = l => { try { const p = readFileSync(join(l, 'pids'), 'utf8').trim().split(' ').map(Number).filter(v => v > 0); /* a crash of the computer leaves only zero bytes */ return p.length ? !p.some(alive) : Date.now() - statSync(l).mtimeMs > 2e4; } catch { return false; } };
  const take = (l, old) => { try { mkdirSync(l); try { writeFileSync(join(l, 'pids'), String(process.pid)); } catch {} return true; } catch { try { if (dead(l) || Date.now() - statSync(l).mtimeMs > old) drop(l); } catch {} return false; } };
  const sleep = ms => new Promise(r => setTimeout(r, ms)), slots = Math.min(3, +(process.env.SLOTS ?? 2)), gate = join(tmpdir(), 'watersim-chrome-start.lock'), t0 = Date.now(); let dir, lock, told = false;
  while (!lock) { for (let i = 0; i < slots && !lock; i++) { const l = join(tmpdir(), `watersim-chrome-${i}.lock`); if (take(l, 6e5)) { lock = l; dir = join(tmpdir(), `watersim-chrome-${i}`); } }
    if (!lock) { if (Date.now() - t0 > 3e5) throw new Error('No free test browser for five minutes'); if (!told && Date.now() - t0 > 5000) { told = true; console.log('waiting for a free test browser'); } await sleep(250 + Math.random() * 250); } }
  const unlock = () => drop(lock); process.on('exit', unlock);
  while (!take(gate, 15000)) await sleep(200 + Math.random() * 200); setTimeout(() => drop(gate), 5000).unref(); process.on('exit', () => { if (Date.now() - t1 < 5000) drop(gate); }); const t1 = Date.now();
  // Chrome stops storing compiled shaders once this cache is full (about 70 MB) and then compiles everything on every run.
  const cache = join(dir, 'Default', 'DawnWebGPUCache'); try { let n = 0; for (const f of readdirSync(cache)) n += statSync(join(cache, f)).size; if (n > 4e7) rmSync(cache, { recursive: true, force: true }); } catch {}
  const args = [
    '--remote-debugging-port=0', `--user-data-dir=${dir}`, '--no-first-run',
    '--no-default-browser-check', '--disable-extensions', '--disable-background-networking',
    '--disable-component-update', '--disable-sync', '--mute-audio',
    '--enable-unsafe-webgpu', '--enable-webgpu-developer-features',
    '--force-high-performance-gpu', '--hide-scrollbars',
    '--disable-gpu-watchdog', `--window-size=${width},${height}`,
  ];
  if (!headed) args.unshift('--headless=new');
  // Watchdog: a stalled GPU or page must never leave a test hanging.
  const dog = setTimeout(() => { console.log(`FAIL watchdog: no result after ${limit} s`); try { spawn('taskkill', ['/PID', String(proc.pid), '/T', '/F'], { stdio: 'ignore' }).on('exit', () => { unlock(); process.exit(2); }); } catch { process.exit(2); } }, limit * 1000);
  let proc; const start = () => new Promise((res, rej) => {
    proc = spawn(CHROME, [...args, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] }); try { writeFileSync(join(lock, 'pids'), `${process.pid} ${proc.pid}`); } catch {}
    let buf = '';
    const t = setTimeout(() => rej(new Error('Chrome did not start:\n' + buf)), 20000);
    proc.stderr.on('data', d => {
      buf += d; if (process.env.CHROMELOG) appendFileSync(process.env.CHROMELOG, d);
      const m = buf.match(/DevTools listening on (ws:\/\/\S+)/);
      if (m) { clearTimeout(t); res(m[1]); }
    });
    proc.on('exit', c => { clearTimeout(t); rej(new Error('Chrome exited ' + c + '\n' + buf)); });
  });
  // Code 21: the browser that had this profile before is still shutting down. Give it a moment. Code 0: Chrome restarted itself (after an update or a crash
  // of the computer) and now runs without us. The lock says this profile is ours alone, so whatever still holds it is a leftover: ask it to close.
  const leftover = async () => { try { const [port, path] = readFileSync(join(dir, 'DevToolsActivePort'), 'utf8').trim().split(/\s+/), w = new WebSocket(`ws://127.0.0.1:${port}${path}`);
    await Promise.race([sleep(3000), new Promise(r => { w.onclose = w.onerror = r; w.onopen = () => w.send('{"id":1,"method":"Browser.close"}'); })]); } catch {} };
  let wsUrl; for (let k = 1; !wsUrl; k++) { try { wsUrl = await start(); } catch (e) { const code = e.message.match(/^Chrome exited (21|0)\b/)?.[1]; if (k > 4 || !code) throw e; if (code === '0' || k > 1) { await sleep(1000); await leftover(); } await sleep(1000 * k); } }
  const port = new URL(wsUrl).port;
  const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  const page = list.find(t => t.type === 'page');
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let id = 0; const pending = new Map(); const handlers = [];
  ws.onmessage = e => {
    const m = JSON.parse(e.data);
    if (m.id) {
      const p = pending.get(m.id); pending.delete(m.id);
      m.error ? p.rej(new Error(m.error.message)) : p.res(m.result);
    } else for (const h of handlers) h(m.method, m.params);
  };
  const send = (method, params = {}) => new Promise((res, rej) => {
    pending.set(++id, { res, rej }); ws.send(JSON.stringify({ id, method, params }));
  });
  await send('Runtime.enable'); await send('Page.enable'); await send('Log.enable');
  await send('Emulation.setDeviceMetricsOverride',
    { width, height, deviceScaleFactor: 1, mobile: false });
  const evaluate = async (expression) => {
    const r = await send('Runtime.evaluate',
      { expression, awaitPromise: true, returnByValue: true, userGesture: true });
    if (r.exceptionDetails)
      throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
    return r.result.value;
  };
  return {
    send, evaluate, on: h => handlers.push(h),
    navigate: url => send('Page.navigate', { url }),
    screenshot: async () => Buffer.from(
      (await send('Page.captureScreenshot', { format: 'png' })).data, 'base64'),
    close: async () => {
      clearTimeout(dog);
      // The browser may be gone before its answer arrives: never wait for that longer than two seconds.
      try { await Promise.race([send('Browser.close'), sleep(2000)]); } catch {}
      try { ws.close(); } catch {}
      await new Promise(r => setTimeout(r, 400));
      try { proc.kill(); } catch {}
      unlock();
    },
  };
}
