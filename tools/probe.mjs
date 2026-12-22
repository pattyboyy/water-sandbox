// Prints what WebGPU exposes on this machine.
import { launch } from './cdp.mjs';
import http from 'node:http';
const srv = http.createServer((q, r) => { r.setHeader('content-type', 'text/html'); r.end('<h1>x</h1>'); });
await new Promise(r => srv.listen(0, '127.0.0.1', r));
const b = await launch();
try {
  await b.navigate(`http://127.0.0.1:${srv.address().port}/`);
  await new Promise(r => setTimeout(r, 500));
  console.log(await b.evaluate(`(async()=>{
    if(!navigator.gpu) return 'NO WEBGPU '+navigator.userAgent;
    const a=await navigator.gpu.requestAdapter({powerPreference:'high-performance'});
    if(!a) return 'no adapter';
    const L={}; for(const k in a.limits) L[k]=a.limits[k];
    return JSON.stringify({ua:navigator.userAgent.match(/Chrome\\S+/)[0],
      info:{v:a.info.vendor,a:a.info.architecture,d:a.info.device,desc:a.info.description,sgmin:a.info.subgroupMinSize,sgmax:a.info.subgroupMaxSize},
      features:[...a.features],wgsl:[...navigator.gpu.wgslLanguageFeatures],fmt:navigator.gpu.getPreferredCanvasFormat(),L},null,1)})()`));
} finally { await b.close(); srv.close(); }
