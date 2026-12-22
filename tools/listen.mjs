// Checks the live sound in a real page: silent before the first click, follows the water, and mute, pause and volume work. The browser itself is muted.
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const s = await serve(0), b = await launch({ width: 1280, height: 720 }), wait = ms => new Promise(r => setTimeout(r, ms)); let bad = 0; const ok = (n, c, d = '') => { if (!c) bad++; console.log(c ? 'PASS' : 'FAIL', n, d); };
const key = async (k, code) => { for (const type of ['keyDown', 'keyUp']) await b.send('Input.dispatchKeyEvent', { type, key: k, code }); }, url = `http://127.0.0.1:${s.address().port}/?scene=pool&q=medium`;
const level = async (ms = 700) => +(await b.evaluate(`(async()=>{ const c=app.sound.ctx; if(!c) return -120; if(!window.ear){ window.ear=c.createAnalyser(); ear.fftSize=8192; app.sound.node.connect(ear); } let e=0,n=0; const a=new Float32Array(8192); for(const t=performance.now();performance.now()-t<${ms};){ await new Promise(r=>setTimeout(r,90)); ear.getFloatTimeDomainData(a); for(const v of a) e+=v*v; n+=a.length; } return (10*Math.log10(e/n+1e-12)).toFixed(1); })()`));
try {
  await b.navigate(url); await wait(500); await b.evaluate('app.ready'); await wait(3500); ok('no sound before the first click', await b.evaluate('!app.sound.ctx'));
  await key('q', 'KeyQ'); await wait(1200); ok('sound runs after the first key', await b.evaluate("app.sound.ctx?.state==='running'&&!!app.sound.node")); const calm = await level();
  await b.evaluate("app.load('dam')"); await wait(600); const loud = await level(900); ok('a dam break is much louder than a still pool', loud > calm + 12, `${calm} dB -> ${loud} dB`);
  await b.evaluate("app.load('falls')"); await wait(3500); const falls = await level(); ok('the waterfall is heard', falls > -50 && falls < -15, `${falls} dB`); console.log('last reading', await b.evaluate("JSON.stringify(app.sound.last,(k,v)=>typeof v==='number'?+v.toFixed(2):v)"));
  await key(' ', 'Space'); await wait(900); const paused = await level(); ok('silent while paused', paused < -70, `${paused} dB`); await key(' ', 'Space'); await wait(1200); const again = await level(); ok('back after resuming', again > falls - 8, `${again} dB`);
  await key('m', 'KeyM'); await wait(900); const st = await b.evaluate("app.sound.ctx.state+' '+[...document.querySelectorAll('#transport button')].map(x=>x.textContent).join('|')"); ok('M mutes', st.startsWith('suspended') && st.includes('Unmute'), st);
  await key('m', 'KeyM'); await wait(1000); const back = await level(); ok('M again brings it back', back > falls - 8, `${back} dB`);
  await b.evaluate('app.timeScale=0.2'); await wait(1500); const slow = await b.evaluate('app.sound.last.pitch.toFixed(2)'); ok('slow motion lowers the pitch', slow < 0.5, slow); await b.evaluate('app.timeScale=1');
  await b.evaluate('app.sound.set(false)'); await b.navigate(url); await wait(500); await b.evaluate('app.ready'); await key('q', 'KeyQ'); await wait(800); ok('muted stays muted after a reload', await b.evaluate('!app.sound.on&&!app.sound.ctx')); await b.evaluate('localStorage.removeItem("sound")');
  const e = await b.evaluate('app.gpu.errors.join("\\n").slice(0,1500)||"none"'); ok('no GPU errors', e === 'none', e);
} catch (e) { bad++; console.log('FAIL', e.message.slice(0, 1500)); } finally { await b.close(); s.close(); } process.exitCode = bad ? 1 : 0;
