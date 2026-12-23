fn lum(c: vec3f) -> f32 { return dot(c, vec3f(0.2126, 0.7152, 0.0722)); }
//#kernel taa
//#use V:u bodies:u src:t srcT:t hist:t smp:s gridU0:r cloudV:r
//#include sdf.wgsl
// Temporal antialiasing and upsampling with variance clipping in a tone-compressed space. Drawn, not calculated, so that the spray can go on top in the same pass:
// it gets on the picture, but not into the history. Nothing has to be copied, and phones keep the picture in their fast memory all the while.
struct Two { @location(0) full: vec4f, @location(1) hist: vec4f };
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.5, 1.0); }
@fragment fn fs(@builtin(position) p: vec4f) -> Two { let c = blended(floor(p.xy)); return Two(c, c); }
fn enc(c: vec3f) -> vec3f { let k = c / (1.0 + lum(c)); return vec3f(0.25 * k.r + 0.5 * k.g + 0.25 * k.b, 0.5 * k.r - 0.5 * k.b, -0.25 * k.r + 0.5 * k.g - 0.25 * k.b); }
fn dec(y: vec3f) -> vec3f { let k = max(vec3f(y.x + y.y - y.z, y.x + y.z, y.x - y.y - y.z), vec3f(0.0)); return k / max(1.0 - lum(k), 1e-3); }
fn catmull(uv: vec2f, sz: vec2f) -> vec3f {
  let p = uv * sz; let c = floor(p - 0.5) + 0.5; let f = p - c; let w0 = f * (-0.5 + f * (1.0 - 0.5 * f)); let w1 = 1.0 + f * f * (-2.5 + 1.5 * f); let w2 = f * (0.5 + f * (2.0 - 1.5 * f)); let w3 = f * f * (-0.5 + 0.5 * f);
  let w12 = w1 + w2; let t0 = (c - 1.0) / sz; let t3 = (c + 2.0) / sz; let t12 = (c + w2 / w12) / sz; var r = vec4f(0.0);
  r += vec4f(textureSampleLevel(hist, smp, vec2f(t12.x, t0.y), 0.0).rgb, 1.0) * w12.x * w0.y; r += vec4f(textureSampleLevel(hist, smp, vec2f(t0.x, t12.y), 0.0).rgb, 1.0) * w0.x * w12.y;
  r += vec4f(textureSampleLevel(hist, smp, t12, 0.0).rgb, 1.0) * w12.x * w12.y; r += vec4f(textureSampleLevel(hist, smp, vec2f(t3.x, t12.y), 0.0).rgb, 1.0) * w3.x * w12.y; r += vec4f(textureSampleLevel(hist, smp, vec2f(t12.x, t3.y), 0.0).rgb, 1.0) * w12.x * w3.y;
  return max(r.rgb / r.a, vec3f(0.0));
}
/// The same for water in flight outside the grid, from the coarse map made in spill.wgsl.
fn flying(w: vec3f) -> vec4f {
  let S = vec3f(96.0, 64.0, 64.0); let x = (w - vec3f(-1.28, -0.32, -1.28)) / vec3f(V.L.x + 2.56, 5.12, V.L.z + 2.56) * S - 0.5; let b = floor(x); let f = x - b; var s = vec3f(0.0); var ws = 0.0;
  for (var k = 0; k < 8; k++) {
    let o = vec3i(k & 1, (k >> 1) & 1, k >> 2); let n = vec3i(b) + o; if (any(n < vec3i(0)) || any(vec3f(n) >= S)) { continue; }
    let j = (n.x + 96 * (n.y + 64 * n.z)) * 4; let m = mix(1.0 - f, f, vec3f(o)); let a = m.x * m.y * m.z; s += a * vec3f(f32(cloudV[j]), f32(cloudV[j + 1]), f32(cloudV[j + 2])) / 64.0; ws += a * f32(cloudV[j + 3] >> 16u);
  }
  if (ws < 0.1) { return vec4f(0.0); } s /= ws; let sp = length(s); return vec4f(s * V.simDt * smoothstep(0.4, 1.3, sp), sp);
}
/// How far the water at w moved since the last picture, and its speed. Slow water counts as still: what shows there is mostly the floor below it.
fn moved(w: vec3f) -> vec4f {
  let N = vec3f(f32(NX), f32(NY), f32(NZ)); let q = w / V.h - 0.5; if (V.simDt <= 0.0) { return vec4f(0.0); } if (any(q < vec3f(-0.6)) || any(q > N - vec3f(0.4, 3.0, 0.4))) { return flying(w); }
  let b = floor(q); let f = q - b; var s = vec3f(0.0); var ws = 0.0;
  for (var k = 0; k < 8; k++) {
    let o = vec3f(f32(k & 1), f32((k >> 1) & 1), f32(k >> 2)); let c = vec3u(clamp(b + o, vec3f(0.0), N - 1.0)); let u = gridU0[c.x + u32(NX) * (c.y + u32(NY) * c.z)];
    let m = mix(1.0 - f, f, o); let a = m.x * m.y * m.z * f32((bitcast<u32>(u.w) & 7u) == 7u); s += u.xyz * a; ws += a;
  }
  if (ws < 0.1) { return vec4f(0.0); } s /= ws; let sp = length(s); return vec4f(s * V.simDt * smoothstep(0.4, 1.3, sp), sp);
}
fn onScreen(w: vec3f) -> vec2f { let r = w - V.eye.xyz; return vec2f(dot(r, V.right.xyz) / dot(V.right.xyz, V.right.xyz), dot(r, V.up.xyz) / dot(V.up.xyz, V.up.xyz)) / max(dot(r, V.fwd.xyz), 0.05) * vec2f(0.5, -0.5) + 0.5; }
//#if COARSE
// Phones trace a quarter of the pixels. There the past often does not fit what splashes now, and pixels that got a ray in this frame stood out from those that did not: a checkerboard on fast foam and drops.
// So the past is held to the colours right beside the pixel, gives way where it does not fit, and a frame that counts for much is taken smoothly.
const NARROW = 0.9; const SLACK = 1.0; const MISFIT = 0.5; const SMOOTH = 0.7;
//#else
const NARROW = 0.0; const SLACK = 1.25; const MISFIT = 0.0; const SMOOTH = 0.0;
//#endif
fn blended(g: vec2f) -> vec4f {
  let os = vec2f(textureDimensions(hist)); let uv = (g + 0.5) / os; let is = V.res.xy; // the traced part of the buffer
  let sp = uv * is - V.jit.xy; let ip = vec2i(floor(sp)); var m1 = vec3f(0.0); var m2 = vec3f(0.0); var cur = vec3f(0.0); var ws = 0.0; var wn = 0.0; var near = 1e9; var wmax = 0.0;
  //#if COARSE
  let layers = 0.0; let sharp = 2.3; // lite.wgsl does not say what lies behind the surface
  //#else
  var layers = 0.0; for (var k = 0; k < 5; k++) { layers += 0.2 * step(textureLoad(srcT, clamp(ip + vec2i(k / 3, k % 3 - 1) * vec2i(k % 2 * 2 - 1, 1), vec2i(0), vec2i(is) - 1), 0).y, -0.5); } let sharp = mix(2.3, 0.75, layers); // softer where several layers of water leave dotted lines
  //#endif
  for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) {
    let q = clamp(ip + vec2i(x, y), vec2i(0), vec2i(is) - 1); let c = enc(textureLoad(src, q, 0).rgb); near = min(near, textureLoad(srcT, q, 0).x);
    let d = vec2f(ip + vec2i(x, y)) + 0.5 - sp; let w = exp(-dot(d, d) * sharp); cur += c * w; ws += w; wmax = max(wmax, w); let wq = exp(-dot(d, d) * NARROW); m1 += c * wq; m2 += c * c * wq; wn += wq;
  } }
  cur /= ws; m1 /= wn; var sd = sqrt(max(m2 / wn - m1 * m1, vec3f(0.0)));
  let nd = (uv * 2.0 - 1.0) * vec2f(1.0, -1.0); let wp = V.eye.xyz + normalize(V.fwd.xyz + V.right.xyz * nd.x + V.up.xyz * nd.y) * near;
  //#if COARSE
  if (near > 9e3 && all(m2 == vec3f(0.0))) { let p = V.prevVP * vec4f(wp, 1.0); if (all(textureSampleLevel(hist, smp, p.xy / p.w * vec2f(0.5, -0.5) + 0.5, 0.0).rgb == vec3f(0.0))) { return vec4f(0.0, 0.0, 0.0, 1.0); } } // black, and black before: half of an upright screen
  var mv = moved(wp); let bh = 0u;
  //#else
  var mv = moved(wp); var bh = u32(abs(textureLoad(srcT, clamp(ip, vec2i(0), vec2i(is) - 1), 0).y)); if (bh == 1u) { bh = 0u; } if (bh > 1u && bh < 256u) { mv = vec4f(0.0, -f32(bh - 2u) / 200.0 * V.simDt, 0.0, 0.0); bh = 0u; } /* a drop on the glass goes its own way, whatever moves behind it */
  //#endif
  // A floating object carries its own pixels along. Without this its edges and colours started over in every frame and showed the coarse grid of the traced picture.
  let rim = 0.006 + 2.2 * V.pix * near * os.y / is.y; // the nearest point comes from up to a pixel and a half beside this one
  var hits = false; for (var k = 0u; k < V.nBodies; k++) { let b = bodies[k]; if (distance(wp, b.pos.xyz) > b.he.w + rim) { continue; } if (bodySdf(b, wp) < rim) { mv = vec4f(bodyVel(b, wp) * V.simDt, 0.0); hits = true; break; } }
  if (bh > 0u && !hits && mv.w < 1.3) { let m2 = moved((vec3f(vec3u(bh, bh >> 8u, bh >> 16u) & vec3u(255u)) - 0.5) / 254.0 * V.L.xyz); if (m2.w > mv.w) { mv = m2; } } // seen through calm water or against the glass
  // Fast water smears along its way while the shutter is open, for as long as the drops do (0.006 s at normal speed).
  if (mv.w > 0.5) {
    let mb = (onScreen(wp + mv.xyz * 0.18) - onScreen(wp - mv.xyz * 0.18)) * is * max(layers, smoothstep(1.2, 2.4, mv.w)); /* slower clear water shows the floor, which stands still */ let len = length(mb); let st = mb * min(1.0, V.mblur * is.y / max(len, 1e-3));
    if (min(len, V.mblur * is.y) > 1.0) {
      let n = clamp(i32(length(st) / 1.1), 2, 20); let side = vec2f(-st.y, st.x) / max(length(st), 1e-3) * 0.5; var s = cur; var w = 1.0; let ts = vec2f(textureDimensions(src));
      for (var i = 0; i < n; i++) {
        let q = clamp(sp + st * ((f32(i) + 0.5) / f32(n) - 0.5) + side * f32((i & 1) * 2 - 1), vec2f(0.5), is - 0.5); /* zigzag, or the pixel grid shows through */ let t = textureLoad(srcT, vec2i(q), 0).x; let k = smoothstep(0.35, 0.15, abs(t - near)); let c = enc(textureSampleLevel(src, smp, q / ts, 0.0).rgb); s += c * k; w += k;
      }
      cur = s / w; m1 = mix(m1, cur, 0.8); sd *= 0.5;
    }
  }
  let pc = V.prevVP * vec4f(wp - mv.xyz, 1.0); let pu = pc.xy / pc.w * vec2f(0.5, -0.5) + 0.5; var o = cur;
  if (V.reset < 0.5 && pc.w > 0.0 && all(pu > vec2f(0.0)) && all(pu < vec2f(1.0))) {
    var h = enc(catmull(pu, os)); let e = sd * SLACK + 0.002; let d = h - m1; let k = max(abs(d.x) / e.x, max(abs(d.y) / e.y, abs(d.z) / e.z)); if (k > 1.0) { h = m1 + d / k; }
    // ripples on fast water look new in every frame: blending with the past would only wash them out
    let al = clamp(max(max(V.taa * mix(0.6, 1.4, wmax), 0.6 * smoothstep(0.7, 2.4, mv.w)), MISFIT * smoothstep(0.8, 2.0, k)), 0.02, 1.0); o = mix(h, mix(cur, m1, SMOOTH * smoothstep(0.1, 0.4, al)), al);
  }
  return vec4f(dec(o), 1.0);
}
//#kernel filter
//#use V:u LM:u src:t cauFloorP:t cauGroundP:t cauLightP:t cauFloor:w cauGround:w cauLight:w
// The three light maps come side by side in one picture (splat.wgsl); each is smoothed and blended with its last state. P: that last state.
fn soft(g: vec2i, b: vec4f) -> vec4f { let o = vec2i(b.xy); let z = vec2i(b.zw) - 1; var s = vec4f(0.0);
  for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { s += textureLoad(src, o + clamp(g + vec2i(x, y), vec2i(0), z), 0) * f32((2 - abs(x)) * (2 - abs(y))); } } return s / 16.0; }
fn blend(p: vec4f, s: vec4f) -> vec4f { return select(mix(p, s, V.cauBlend), s, any(p != p)); }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let c = vec2i(g.xy); let low = c.y >= i32(LM.box[1].y); let k = select(0, select(1, 2, c.x >= i32(LM.box[2].x)), low); let b = LM.box[k]; let q = c - vec2i(b.xy); if (any(q < vec2i(0)) || any(q >= vec2i(b.zw)) || (k == 1 && V.black > 0.5)) { return; } let s = soft(q, b);
  if (k == 0) { textureStore(cauFloor, q, blend(textureLoad(cauFloorP, q, 0), s)); } else if (k == 1) { textureStore(cauGround, q, blend(textureLoad(cauGroundP, q, 0), s)); } else { textureStore(cauLight, q, blend(textureLoad(cauLightP, q, 0), s)); }
}
//#kernel down
//#use src:t smp:s out:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); if (any(vec2f(g.xy) >= sz)) { return; } let uv = (vec2f(g.xy) + 0.5) / sz; let e = 0.5 / sz; var s = textureSampleLevel(src, smp, uv, 0.0).rgb * 4.0;
  s += textureSampleLevel(src, smp, uv + vec2f(-e.x, -e.y) * 2.0, 0.0).rgb + textureSampleLevel(src, smp, uv + vec2f(e.x, -e.y) * 2.0, 0.0).rgb + textureSampleLevel(src, smp, uv + vec2f(-e.x, e.y) * 2.0, 0.0).rgb + textureSampleLevel(src, smp, uv + vec2f(e.x, e.y) * 2.0, 0.0).rgb;
  textureStore(out, g.xy, vec4f(min(s / 8.0, vec3f(400.0)), 1.0));
}
//#kernel up
//#use src:t low:t smp:s out:w
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) g: vec3u) {
  let sz = vec2f(textureDimensions(out)); if (any(vec2f(g.xy) >= sz)) { return; } let uv = (vec2f(g.xy) + 0.5) / sz; let e = 1.0 / sz; var s = vec3f(0.0);
  for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { s += textureSampleLevel(low, smp, uv + vec2f(f32(x), f32(y)) * e, 0.0).rgb * f32((2 - abs(x)) * (2 - abs(y))); } }
  textureStore(out, g.xy, vec4f(mix(textureLoad(src, g.xy, 0).rgb, s / 16.0, 0.62), 1.0));
}
//#kernel exposure
//#use V:u src:t expo:rw light:r
@compute @workgroup_size(1) fn main() {
  if (V.black > 0.5) { // fixed studio light: expose for the light that falls on the tank, so white foam always ends up just below white
    expo[0] = 3.14159265 / max(lum(light[0].rgb * V.sun.y + max(light[1].rgb * 0.282095 + 0.488603 * light[2].rgb, vec3f(0.0))), 1e-3); return;
  }
  let sz = vec2i(textureDimensions(src)); var s = 0.0; var w = 0.0;
  for (var y = 0; y < sz.y; y++) { for (var x = 0; x < sz.x; x++) { let d = (vec2f(f32(x), f32(y)) + 0.5) / vec2f(sz) - 0.5; let k = exp(-dot(d, d) * 5.0); let l = lum(textureLoad(src, vec2i(x, y), 0).rgb); s += log2(max(l, 1e-4)) * k; w += k; } }
  let ev = clamp(0.27 / exp2(s / w), 0.004, 40.0); let old = expo[0]; expo[0] = select(mix(old, ev, 0.05), ev, V.reset > 0.5 || !(old > 0.0));
}
//#kernel present
//#use V:u src:t bloom:t smp:s expo:r
struct VO { @builtin(position) pos: vec4f, @location(0) uv: vec2f };
@vertex fn vs(@builtin(vertex_index) i: u32) -> VO { let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u)); return VO(vec4f(p * 2.0 - 1.0, 0.0, 1.0), vec2f(p.x, 1.0 - p.y)); }
fn agx(c0: vec3f) -> vec3f { // AgX display transform with a mild "punchy" look
  let m = mat3x3f(0.842479062253094, 0.0423282422610123, 0.0423756549057051, 0.0784335999999992, 0.878468636469772, 0.0784336, 0.0792237451477643, 0.0791661274605434, 0.879142973793104);
  let mi = mat3x3f(1.19687900512017, -0.0528968517574562, -0.0529716355144438, -0.0980208811401368, 1.15190312990417, -0.0980434501171241, -0.0990297440797205, -0.0989611768448433, 1.15107367264116);
  var x = clamp((log2(max(m * c0, vec3f(1e-10))) + 12.47393) / 16.5, vec3f(0.0), vec3f(1.0)); let x2 = x * x; let x4 = x2 * x2;
  x = 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
  x = pow(max(x, vec3f(0.0)), vec3f(V.contrast)); let l = lum(x); x = l + (x - l) * V.sat; return pow(max(mi * x, vec3f(0.0)), vec3f(2.2));
}
@fragment fn fs(i: VO) -> @location(0) vec4f {
  let d = i.uv - 0.5; let r2 = dot(d, d); let sz = vec2f(textureDimensions(src)); let px = 1.0 / sz;
  var c = textureSampleLevel(src, smp, i.uv, 0.0).rgb;
  let b4 = textureSampleLevel(src, smp, i.uv + vec2f(px.x, 0.0), 0.0).rgb + textureSampleLevel(src, smp, i.uv - vec2f(px.x, 0.0), 0.0).rgb + textureSampleLevel(src, smp, i.uv + vec2f(0.0, px.y), 0.0).rgb + textureSampleLevel(src, smp, i.uv - vec2f(0.0, px.y), 0.0).rgb;
  c = max(c + clamp(c - b4 * 0.25, -c * 0.4, c * 0.4) * V.sharp, vec3f(0.0)); c = mix(c, textureSampleLevel(bloom, smp, i.uv, 0.0).rgb, 0.045);
  c *= expo[0] * V.exposure * (1.0 - r2 * 0.55); c = agx(c); c = select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, c * 12.92, c < vec3f(0.0031308));
  let n = fract(52.9829189 * fract(dot(i.pos.xy + f32(V.frame % 64u) * 5.588238, vec2f(0.06711056, 0.00583715)))) - 0.5; return vec4f(c + n * 0.012 * select(1.0, smoothstep(0.0, 0.05, lum(c)), V.black > 0.5), 1.0);
}
