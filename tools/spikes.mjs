// Runaway-droplet and energy regression: node tools/spikes.mjs [quality] [scene:startFrame] [frames]
// Prints how often the fastest particle exceeds 15 and 20 m/s, and how much total energy ever rises (should be ~0 without emitters or wave makers).
import { execFileSync } from 'node:child_process';
const [q = 'high', scene = 'dam:2', frames = '200'] = process.argv.slice(2);
const js = `const f=app.fluid,V=[];let last=1e9,up=0;const T=performance.now();
for(let k=0;k<${+frames}&&performance.now()-T<45000;k++){f.step(1/60);const s=await f.stats(),e=s.ke+9.81*s.meanY;V.push(s.vmax);up+=Math.max(0,e-last);last=e;}
const W=[...V].sort((a,b)=>a-b);return 'frames '+V.length+'  vmax median '+W[W.length>>1].toFixed(1)+' max '+W.at(-1).toFixed(1)+'  over 15: '+V.filter(v=>v>15).length+'  over 20: '+V.filter(v=>v>20).length+'  energy rise '+up.toFixed(4)+' J/kg'`;
process.stdout.write(execFileSync(process.execPath, [new URL('./page.mjs', import.meta.url).pathname.replace(/^\/(\w:)/, '$1'), q, scene, js]));
