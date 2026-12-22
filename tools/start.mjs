// How long the first start takes: node tools/start.mjs [quality] [known]. Every shader gets slightly different constants, so neither the
// browser nor the driver has it in its cache; with `known` nothing is changed. Lists the programs that were ready last.
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'high', known] = process.argv.slice(2), s = await serve(0), b = await launch({ width: 640, height: 360 });
try {
  await b.send('Page.addScriptToEvaluateOnNewDocument', { source: `{ window.LOG = []; const n = '0000' + (10 + Math.floor(Math.random() * 89)), P = GPUDevice.prototype, f = P.createShaderModule, g = P.createComputePipelineAsync;
    P.createShaderModule = function (d) { return f.call(this, { ...d, code: ${!known} ? d.code.replace(/(?<![\\w.])(0\\.5|1\\.0|2\\.0)(?![\\w.])/g, '$1' + n) : d.code }); };
    P.createComputePipelineAsync = async function (d) { const t = performance.now(), r = await g.call(this, d); LOG.push([d.label, t / 1000, performance.now() / 1000]); return r; }; }` });
  const t = Date.now(); await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=falls&q=${q}`); await new Promise(r => setTimeout(r, 300)); await b.evaluate('app.ready');
  console.log(`${known ? 'known' : 'unknown'} shaders, ${q}: ready after ${((Date.now() - t) / 1000).toFixed(1)} s`); const L = JSON.parse(await b.evaluate('JSON.stringify(LOG)')).sort((a, b) => b[2] - a[2]);
  for (const x of L.slice(0, 6)) console.log(`  ${x[0].padEnd(22)} ${x[1].toFixed(1)} to ${x[2].toFixed(1)} s`); console.log('errors:', await b.evaluate('app.gpu.errors.join(" ").slice(0, 300) || "none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 500)); } finally { await b.close(); s.close(); }
