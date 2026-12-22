//#include grid.wgsl
//#include sdf.wgsl
//#include dew.wgsl
// Drops that cling to floating objects. They live in the frame of the object and feel gravity less its own acceleration:
// a ball that bobs keeps them, one that is jerked away or spins throws them off. A drop is held by its edge until it has
// grown too heavy, then runs down, swallows others, and at the lowest place hangs until it is heavy enough to fall.
// On stone water behaves differently: it wets the surface and leaves a track of water, kept in cells of a few millimetres (dew.wgsl).
// What comes later follows the hollows and these tracks, so streams form, join and stay in their beds.
// Plastic and steel do not get wet: a stream on them lasts only as long as it is fed, then it breaks up into beads.
// They come from the film that breaks up when an object leaves the water, and from spray (damp.wgsl).
const KIN = DEW0 + 2u * u32(MAXD); const DVOL = 8e12;
fn vn3(p: vec3f) -> f32 { let i = vec3i(floor(p)); let f = fract(p); let u = f * f * (3.0 - 2.0 * f); var r = 0.0; for (var k = 0; k < 8; k++) { let o = vec3i(k & 1, (k >> 1) & 1, k >> 2); let w = mix(1.0 - u, u, vec3f(o)); let n = i + o; r += w.x * w.y * w.z * f32(hash(u32(n.x) + hash(u32(n.y) + hash(u32(n.z)))) >> 8u) / 16777216.0; } return r; }
//#kernel kin
//#use P:u bodies:u gDrop:rw
// Acceleration of each object, from its speed now and one frame ago.
@compute @workgroup_size(24) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (g.x >= P.nBodies) { return; } let b = bodies[g.x]; let i = KIN + g.x * 2u; let old = gDrop[i]; var a = (b.v.xyz - old.xyz) / max(P.frameDt, 1e-4) * step(0.5, old.w); let l = length(a); if (l > 60.0) { a *= 60.0 / l; }
  gDrop[i] = vec4f(b.v.xyz, 1.0); gDrop[i + 1u] = vec4f(mix(gDrop[i + 1u].xyz, a, 0.5), 0.0);
}
//#kernel bin
//#use P:u gDrop:r gBin:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (g.x >= u32(MAXD)) { return; } let i = DEW0 + 2u * g.x; let d = gDrop[i]; if (d.w <= 0.0) { return; }
  let s = dewSlot(u32(gDrop[i + 1u].w), vec3i(floor(d.xyz / DCELL))); let n = atomicAdd(&gBin[s], 1u); if (n < 15u) { atomicStore(&gBin[s + 1u + n], g.x); }
}
//#kernel join
//#use P:u gDrop:r gBin:r gGain:a
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let i = g.x; if (i >= u32(MAXD)) { return; } let d = gDrop[DEW0 + 2u * i]; if (d.w <= 0.0) { return; } let k = gDrop[DEW0 + 2u * i + 1u].w; let c0 = vec3i(floor(d.xyz / DCELL - 0.5)); var to = -1; var big = d.w;
  for (var a = 0; a < 8; a++) { let s = dewSlot(u32(k), c0 + vec3i(a & 1, (a >> 1) & 1, a >> 2)); let n = min(gBin[s], 15u);
    for (var m = 1u; m <= n; m++) { let j = gBin[s + m]; if (j == i) { continue; } let o = gDrop[DEW0 + 2u * j]; if (o.w <= 0.0 || o.w < big || (o.w == big && j < i) || gDrop[DEW0 + 2u * j + 1u].w != k) { continue; }
      if (distance(o.xyz, d.xyz) < select(0.88, 0.42, k == f32(STONE)) * (o.w + d.w)) { big = o.w; to = i32(j); } } }
  if (to >= 0) { atomicAdd(&gGain[MAXG + to], u32(d.w * d.w * d.w * DVOL)); atomicOr(&gGain[MAXG + i32(i)], 0x80000000u); }
}
//#kernel run
//#use P:u bodies:u phiTex:t solidTex:t noiseTex:t smp:s smpR:s gBin:a gDrop:rw gGain:rw GN:a wpos:rw wvel:rw WH:a damp:rw
fn locN(b: Body, p: vec3f) -> vec3f { let e = vec2f(1.0, -1.0) * 0.004 * b.he.w; return normalize(e.xyy * bodyLocal(b, p + e.xyy) + e.yyx * bodyLocal(b, p + e.yyx) + e.yxy * bodyLocal(b, p + e.yxy) + e.xxx * bodyLocal(b, p + e.xxx) + vec3f(1e-9)); }
fn sol(p: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, p / P.h / Nf, 0.0).x * P.h; }
fn solN(p: vec3f) -> vec3f { let e = vec2f(0.5 * P.h, 0.0); return normalize(vec3f(sol(p + e.xyy) - sol(p - e.xyy), sol(p + e.yxy) - sol(p - e.yxy), sol(p + e.yyx) - sol(p - e.yyx)) + vec3f(0.0, 1e-6, 0.0)); }
/// Relief of the stone as rock.wgsl draws it, about 1 cm fine: water keeps to its hollows.
fn relief(p: vec3f, w: vec3f) -> f32 { return dot(vec3f(textureSampleLevel(noiseTex, smpR, p.zy * 0.8, 3.0).r, textureSampleLevel(noiseTex, smpR, p.xz * 0.8 + 0.37, 3.0).r, textureSampleLevel(noiseTex, smpR, p.xy * 0.8 + 0.71, 3.0).r), w); }
/// Depth of the water that already runs or has run at p.
fn trackAt(p: vec3f, on: u32) -> f32 {
  let c = vec3i(floor(p / TV)); let b = trackCell(c); let k = trackKey(b, on); let h = hash(k); for (var i = 0u; i < 4u; i++) { let s = (h + i) & (TBN - 1u); if (atomicLoad(&gBin[TKEY + s]) == k) { return f32(atomicLoad(&gBin[TVAL + s * 64u + trackIn(c, b)])) * TU; } } return 0.0;
}
fn trackNew(b: vec3i, on: u32) -> i32 {
  let k = trackKey(b, on); let h = hash(k); for (var i = 0u; i < 4u; i++) { let s = (h + i) & (TBN - 1u); if (atomicLoad(&gBin[TKEY + s]) == k) { return i32(s); } }
  for (var i = 0u; i < 8u; i++) { let s = (h + i / 2u) & (TBN - 1u); let r = atomicCompareExchangeWeak(&gBin[TKEY + s], 0u, k); if (r.exchanged || r.old_value == k) { return i32(s); } } return -1;
}
/// Leaves water of depth t and half width R along the way from a to b on a surface with normal n.
fn trackLay(a: vec3f, b: vec3f, n: vec3f, R: f32, t: f32, on: u32) {
  let lo = vec3i(floor((min(a, b) - R) / TV)); let hi = min(vec3i(floor((max(a, b) + R) / TV)), lo + 9); let ab = b - a; let l2 = max(dot(ab, ab), 1e-12); var last = vec3i(-9); var s = -1;
  for (var z = lo.z; z <= hi.z; z++) { for (var y = lo.y; y <= hi.y; y++) { for (var x = lo.x; x <= hi.x; x++) {
    let c = vec3i(x, y, z); let p = (vec3f(c) + 0.5) * TV - a; let up = dot(p, n); if (abs(up) > 2.0 * TV) { continue; } let w = p - n * up; let d = w - ab * clamp(dot(w, ab) / l2, 0.0, 1.0); let q = 1.0 - dot(d, d) / (R * R); if (q <= 0.0) { continue; }
    let k = trackCell(c); if (any(k != last)) { last = k; s = trackNew(k, on); } if (s < 0) { continue; } atomicMax(&gBin[TVAL + u32(s) * 64u + trackIn(c, k)], u32(t * min(1.6 * q, 1.0) / TU));
  } } }
}
fn onStone(id: u32, i: u32, gain: u32, d: vec4f, e: vec4f) {
  let dt = P.frameDt; var v3 = select(d.w * d.w * d.w, 0.0, (gain >> 31u) == 1u) + f32(gain & 0x7fffffffu) / DVOL; let q = d.xyz / P.h; let sd = sol(d.xyz); let n = solN(d.xyz); let qo = q + n * 0.6;
  if (P.hasSolid == 0u || v3 < 1e-9 || abs(sd) > 0.05 || any(qo < vec3f(0.3)) || any(qo > Nf - 0.3) || textureSampleLevel(phiTex, smp, qo / Nf, 0.0).x < 0.0) { gDrop[i] = vec4f(0.0); return; }
  var r = min(pow(v3, 1.0 / 3.0), 0.0085); let G = P.gravity.xyz / 9.81; let out = dot(G, n); let along = G - n * out; let pull = length(along); let rough = 0.6 + 0.8 * vn3(d.xyz * 70.0);
  if (out > 0.0 && r * r * out > 2.4e-5 * rough) { // from an overhang or a sharp edge it falls
    let j = atomicAdd(&WH[0], 1u) % u32(MAXW); wpos[j] = vec4f((d.xyz + n * r) / P.h, 2.2); wvel[j] = vec4f(e.xyz + n * 0.05, pow(clamp((0.56 * r - 0.0009) / 0.0033, 0.05, 1.0), 1.0 / 3.0)); v3 *= 0.10; gDrop[i] = vec4f(d.xyz, pow(v3, 1.0 / 3.0)); gDrop[i + 1u] = vec4f(0.0, 0.0, 0.0, e.w); return;
  }
  let dir0 = along / max(pull, 1e-4); let a = pow(abs(n), vec3f(4.0)); let w = a / (a.x + a.y + a.z); let t1 = cross(n, dir0); let z = 0.007; // across the slope
  var side = -(relief(d.xyz + t1 * z, w) - relief(d.xyz - t1 * z, w)) / (2.0 * z) * 0.09; let here = trackAt(d.xyz, 0u);
  var sum = 0.0; var lean = 0.0; for (var k = -2; k <= 2; k++) { var x = d.xyz + dir0 * 0.011 + t1 * f32(k) * 0.0065; x -= n * sol(x); let t = trackAt(x, 0u); sum += t; lean += t * f32(k); } // water that ran before shows the way
  side = mix(side, 0.75 * lean / max(sum, 1e-6), 0.85 * smoothstep(0.0, 2e-4, sum));
  let hold = 0.0030 * rough * mix(1.0, 0.40, smoothstep(0.0, 2e-4, here + sum)); let to = clamp(6000.0 * (r * r * pull - hold * hold), 0.0, 0.32); let dir = normalize(dir0 + t1 * clamp(side, -1.4, 1.4) + vec3f(1e-6)); // where it is wet already nothing holds it back
  var v = mix(e.xyz - n * dot(e.xyz, n), dir * to, 1.0 - exp(-dt / 0.05)); let s = length(v); if (s < 0.003) { v = vec3f(0.0); } var p = d.xyz + v * dt; let m = solN(p); p -= m * sol(p);
  if (s > 0.01) { let wide = mix(1.7, 0.8, smoothstep(0.55, 0.97, pull)) * (0.65 + 0.7 * vn3(d.xyz * 24.0)); trackLay(d.xyz, p, m, min(0.85 * r * wide, 0.011) + 0.6 * TV, 0.26 * r / max(wide, 0.6), 0u); /* it spreads where the stone is flatter, and narrows in between */ }
  v3 = r * r * r * exp(-dt * select(0.05, 0.6, s < 0.02)) - 0.5 * r * s * dt * max(1.2e-4 - here, 0.0); // it wets dry stone at its own cost
  let c = vec3i(p / P.h); if (inb(c)) { let u = unpack2x16unorm(damp[idx(c)]); damp[idx(c)] = pack2x16unorm(vec2f(u.x, max(u.y, 0.08))); } /* tells the picture that there are tracks here */ gDrop[i] = vec4f(p, pow(max(v3, 1e-12), 1.0 / 3.0)); gDrop[i + 1u] = vec4f(v, e.w);
}
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) g: vec3u) {
  let id = g.x; if (id >= u32(MAXD)) { return; } let gain = gGain[u32(MAXG) + id]; gGain[u32(MAXG) + id] = 0u; let i = DEW0 + 2u * id; var d = gDrop[i]; if (d.w <= 0.0) { return; } var e = gDrop[i + 1u]; let k = u32(e.w);
  if (k == STONE) { onStone(id, i, gain, d, e); return; } if (k >= P.nBodies) { gDrop[i] = vec4f(0.0); return; } let b = bodies[k]; let wood = b.w.w > 0.5 && b.w.w < 1.5; let dt = P.frameDt;
  var v3 = select(d.w * d.w * d.w, 0.0, (gain >> 31u) == 1u) + f32(gain & 0x7fffffffu) / DVOL; if (wood) { v3 *= exp(-dt * 0.12); } // wood drinks them
  let sd = bodyLocal(b, d.xyz); let n = locN(b, d.xyz); let nw = qrot(b.q, n); let arm = qrot(b.q, d.xyz); let w = b.pos.xyz + arm; let q = w / P.h + nw * 0.6;
  if (v3 < 2e-11 || abs(sd) > 0.03 || (all(q > vec3f(0.0)) && all(q < Nf) && textureSampleLevel(phiTex, smp, q / Nf, 0.0).x < 0.0)) { gDrop[i] = vec4f(0.0); return; } // under water again
  seed = hash(id * 7u + hash(P.frame)); var r = min(pow(v3, 1.0 / 3.0), 0.0085); let om = b.w.xyz; let G = qrot(qinv(b.q), P.gravity.xyz - gDrop[KIN + k * 2u + 1u].xyz - cross(om, cross(om, arm))) / 9.81;
  let out = dot(G, n); let along = G - n * out; let pull = length(along); let rough = 0.72 + 0.56 * vn3(d.xyz * 90.0);
  if (out > 0.0 && r * r * out > 2.4e-5 * rough) { // hangs too heavily, or is thrown: most of it lets go
    let j = atomicAdd(&WH[0], 1u) % u32(MAXW); wpos[j] = vec4f((w + nw * r) / P.h, 2.2); wvel[j] = vec4f(bodyVel(b, w) + qrot(b.q, e.xyz) + nw * 0.05, pow(clamp((0.56 * r - 0.0009) / 0.0033, 0.05, 1.0), 1.0 / 3.0)) /* a ball of the same volume, see spray.wgsl */; v3 *= 0.10; r = pow(v3, 1.0 / 3.0); gDrop[i] = vec4f(d.xyz, r); gDrop[i + 1u] = vec4f(0.0, 0.0, 0.0, e.w); return;
  }
  let uv = min(vec2u(max(bodyUV(b, d.xyz), vec2f(0.0)) * f32(BM)), vec2u(BM - 1u)); let di = u32(NX * NY * NZ) + k * BM + uv.x + uv.y * BM * 24u; let film = unpack2x16unorm(damp[di]).x; // water that still covers this place
  let dir0 = along / max(pull, 1e-4); let t1 = cross(n, dir0); var sum = 0.0; var lean = 0.0;
  if (r > 0.0024 && pull > 0.2) { for (var a = -2; a <= 2; a++) { var x = d.xyz + dir0 * 0.010 + t1 * f32(a) * 0.0060; x -= n * bodyLocal(b, x); let t = trackAt(x, k + 1u); sum += t; lean += t * f32(a); } } // a stream shows the way
  let hold = 0.0042 * rough * mix(1.0, 0.55, max(smoothstep(0.0, 6e-4, sum), smoothstep(0.1, 0.5, film))); let to = clamp(9000.0 * (r * r * pull - hold * hold), 0.0, 0.6); let dir = normalize(dir0 + t1 * clamp(0.55 * lean / max(sum, 1e-6), -0.9, 0.9) * smoothstep(0.0, 2e-4, sum) + vec3f(1e-6)); var v = mix(e.xyz - n * dot(e.xyz, n), dir * to, 1.0 - exp(-dt / 0.07)); var s = length(v); if (s < 0.004) { v = vec3f(0.0); s = 0.0; }
  var p = d.xyz; if (s > 0.0) {
    let dy = s * dt; p += v * dt + cross(n, dir) * dy * (vn3(p * 55.0 + 7.0) - 0.5) * 1.3; v3 = r * r * r + (3e-4 * smoothstep(0.1, 0.6, film) - 5e-5) * r * dy; if (!wood) { v3 *= exp(-dy / 0.05 * smoothstep(0.0038, 0.0062, r)); } /* a large one stretches out into its stream */ // winds its way down; it sweeps up the film, and past that the thin trail costs it water
    if (s > 0.02 && r > 0.0030) { var a = p; a -= n * bodyLocal(b, a); trackLay(d.xyz, a, n, 0.30 * r + 0.6 * TV, 0.20 * r, k + 1u); let wy = unpack2x16unorm(damp[di]).y; damp[di] = pack2x16unorm(vec2f(film, select(1.0, max(wy, 0.05), wood))); } // the flag tells the picture where to look
    if (rnd() < dy / (2.6 * r)) { let t = r * (0.16 + 0.22 * rnd()); let j = atomicAdd(&GN[1], 1u) % u32(MAXD); if (gDrop[DEW0 + 2u * j].w <= 0.0) { gDrop[DEW0 + 2u * j] = vec4f(d.xyz - v / s * (1.15 * r + t) + cross(n, dir) * (rnd() - 0.5) * 0.7 * r, t); gDrop[DEW0 + 2u * j + 1u] = vec4f(0.0, 0.0, 0.0, e.w); v3 -= t * t * t; } }
  } else { v3 = r * r * r; }
  p -= n * bodyLocal(b, p); gDrop[i] = vec4f(p, pow(max(v3, 1e-12), 1.0 / 3.0)); gDrop[i + 1u] = vec4f(v, e.w);
}
//#kernel fade
//#use P:u bodies:u phiTex:t smp:s gBin:a
fn rndAt(j: u32) -> f32 { return f32(hash(j + hash(P.frame)) >> 8u) / 16777216.0; } // rounding by chance, else thin water never dries
// Tracks nothing feeds any more drain, fast while they are deep, then dry up. Blocks without water are given back.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3u) {
  if (((g.x ^ P.frame) & 3u) != 0u) { return; } let k = atomicLoad(&gBin[TKEY + g.x]); if (k == 0u) { return; } // a quarter of them each frame
  let b = trackBlock(k); var q = (vec3f(b.xyz) * 4.0 + 2.0) * TV; let dt = 4.0 * P.frameDt; let toy = b.w > 0; if (toy) { let o = bodies[b.w - 1]; q = o.pos.xyz + qrot(o.q, q); } q /= P.h;
  let gone = toy && u32(b.w) > P.nBodies; let under = all(q > vec3f(0.0)) && all(q < Nf) && textureSampleLevel(phiTex, smp, q / Nf, 0.0).x < -0.3; var any1 = false;
  for (var i = 0u; i < 64u; i++) { let j = TVAL + g.x * 64u + i; let o = atomicLoad(&gBin[j]); if (o == 0u) { continue; } var t = f32(o) * TU; t = t / sqrt(1.0 + 3e6 * dt * t * t); if (toy) { t = t * exp(-dt / 1.6) - 2e-5 * dt; } else { t = select(t - 5e-6 * dt, t * exp(-dt / 12.0), t < 3e-5); } /* what is left makes the stone dark for a while */ if (under) { t *= 0.4; } if (gone) { t = 0.0; } let u = select(u32(max(t, 0.0) / TU + rndAt(j)), 0u, t < 1.5e-6); atomicStore(&gBin[j], u); any1 = any1 || u > 0u; }
  if (!any1) { atomicStore(&gBin[TKEY + g.x], 0u); }
}
