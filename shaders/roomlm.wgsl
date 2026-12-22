// Turns the running sums of the light map into textures. A small filter that keeps to one face, and to texels of
// similar brightness, takes out the remaining grain; its reach shrinks as more paths come in.
//#kernel resolve
//#use RK:u rAcc:r rAccD:r rOwn:r:u32 lmOut:w ldOut:w
fn lum(c: vec3f) -> f32 { return dot(c, vec3f(0.2126, 0.7152, 0.0722)); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let W = i32(RK.w); let H = i32(RK.h); let c = vec2i(g.xy); if (c.x >= W || c.y >= H) { return; } let i = c.x + c.y * W; let own = rOwn[i]; if (own == 0xffffffffu) { return; }
  let n0 = RK.iter + 1.0; let W0 = n0 * (n0 + 1.0) * 0.5; // the weights so far; what rAcc.w holds beyond them is how much of the tank lamp was seen
  var m = 0.0; var mw = 0.0; for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { let n = c + vec2i(x, y); if (any(n < vec2i(0)) || n.x >= W || n.y >= H) { continue; } let j = n.x + n.y * W; if (rOwn[j] == own && rAcc[j].w > 0.0) { m += lum(rAcc[j].rgb) / W0; mw += 1.0; } } } m /= max(mw, 1.0);
  let s = 0.12 + 1.6 / sqrt(RK.iter + 1.0); let R = 3; var vis = 0.0; var vw = 0.0; var a = vec3f(0.0); var d = vec4f(0.0); var w = 0.0; let fall = 1.0 / (2.0 * RK.blur * RK.blur);
  for (var y = -R; y <= R; y++) { for (var x = -R; x <= R; x++) { let n = c + vec2i(x, y); if (any(n < vec2i(0)) || n.x >= W || n.y >= H) { continue; } let j = n.x + n.y * W; let A = rAcc[j]; if (rOwn[j] != own || A.w == 0.0) { continue; }
    let v = A.rgb / W0; let e = (lum(v) - m) / (s * m + 1e-4); let k = exp(-f32(x * x + y * y) * fall - e * e) + 1e-7; a += v * k; d += rAccD[j] / W0 * k; let kv = exp(-f32(x * x + y * y) * 1.1) + 1e-6; vis += (A.w / W0 - 1.0) * kv; vw += kv; w += k; } }
  textureStore(lmOut, c, vec4f(a / max(w, 1e-9), vis / max(vw, 1e-9))); textureStore(ldOut, c, vec4f(d.xyz / max(d.w, 1e-6), 1.0));
}
