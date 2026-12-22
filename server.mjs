// Zero-dependency static server: `node server.mjs [port]`
import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, normalize, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
const root = fileURLToPath(new URL('.', import.meta.url));
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wgsl': 'text/plain', '.css': 'text/css', '.png': 'image/png', '.json': 'application/json' };
export function serve(port = 8123) {
  const s = http.createServer(async (req, res) => {
    const path = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    const file = normalize(join(root, path === '/' ? 'index.html' : path));
    if (!file.startsWith(root.endsWith(sep) ? root : root + sep)) { res.writeHead(403).end(); return; }
    try { const data = await readFile(file); res.writeHead(200, { 'content-type': (types[extname(file)] ?? 'application/octet-stream') + '; charset=utf-8', 'cache-control': 'no-store' }); res.end(data); }
    catch { res.writeHead(404).end('not found'); }
  });
  return new Promise((ok, no) => { s.on('error', no); s.listen(port, '127.0.0.1', () => ok(s)); });
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = +(process.argv[2] ?? process.env.PORT ?? 8123); await serve(port); console.log(`Water sandbox: http://localhost:${port}/`);
}
