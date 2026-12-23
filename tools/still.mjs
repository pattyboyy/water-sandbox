// Renders one frozen simulation state with several settings, so only the setting differs:
// node tools/still.mjs outPrefix scene:frames q '{"camera":{"dist":3},"old":"app.fluid.cfg.sheets=false","new":"app.fluid.cfg.sheets=true"}' [w] [h]
import { writeFileSync } from 'node:fs'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, sf, q, json, w = '1600', h = '900'] = process.argv.slice(2), { camera = {}, ...vars } = JSON.parse(json), [scene, frames] = sf.split(':');
const s = await serve(0), b = await launch({ width: +w, height: +h }); const errs = []; b.on((m, p) => { if (m === 'Runtime.consoleAPICalled' && p.type === 'error') errs.push(p.args.map(a => a.value ?? a.description).join(' ')); });
try {
  await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 500)); await b.evaluate('app.ready');
  await b.evaluate(`Object.assign(app.renderer.camera, ${JSON.stringify(camera)}); app.advance(${+frames}, 1/60, 1000)`);
  for (const [name, js] of Object.entries(vars)) {
    await b.evaluate(`(async () => { ${js}; const f = app.fluid; f.setParams(1/60, 2); const e = app.gpu.device.createCommandEncoder(); app.gpu.prof.begin(); if (!f.asleep()) { f.spilt = false; f.ahead(e, 'QA', 'QB', 'QC'); f.encodeSpill(e); } f.encodeSurface(e); f.cleared.clear(); app.gpu.prof.end(e); app.gpu.device.queue.submit([e.finish()]); for (let i = 0; i < 24; i++) { app.gpu.prof.begin(); await app.draw(); } await app.gpu.device.queue.onSubmittedWorkDone(); })()`);
    const r = await b.send('Page.captureScreenshot', { format: 'png' }); writeFileSync(`${out}_${name}.png`, Buffer.from(r.data, 'base64'));
  }
  console.log('errors:', errs.length ? errs.slice(0, 5).join('\n') : 'none');
} catch (e) { console.log('FAIL', e.message ?? e); } finally { await b.close?.(); s.close?.(); process.exit(0); }
