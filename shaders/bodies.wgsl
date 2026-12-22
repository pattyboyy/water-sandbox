//#include grid.wgsl
//#include sdf.wgsl
// Two-way coupled rigid bodies, integrated entirely on the GPU.

//#kernel force
//#use P:u tiles:r flags:r x:r:f32 bodies:u bodyAcc:a
// Pressure impulse on each body: J = -q * rho * h^3 * d(open face fraction).
@compute @workgroup_size(8, 8, 4) fn main(@builtin(workgroup_id) wid: vec3u, @builtin(local_invocation_id) lid: vec3u) {
  let c = tileBase(tiles[wid.x]) + vec3i(lid); if (!inb(c)) { return; }
  let i = idx(c); let fl = flags[i]; if (!isFluid(fl)) { return; }
  let am = frac3(fl); var ap = vec3f(0.0); let st = vec3u(1u, u32(NX), u32(NX * NY)); var near = (fl >> 24u) & NEARBODY;
  for (var a = 0; a < 3; a++) { if (c[a] + 1 < N[a]) { let f = flags[i + st[a]]; ap[a] = frac3(f)[a]; near |= (f >> 24u) & NEARBODY; } }
  if (near == 0u) { return; }
  let m = (vec3f(c) + 0.5) * P.h; var best = 0u; var bd = 1e9;
  for (var k = 0u; k < P.nBodies; k++) {
    if (distance(m, bodies[k].pos.xyz) > bodies[k].he.w + 2.0 * P.h) { continue; }
    let d = bodySdf(bodies[k], m); if (d < bd) { bd = d; best = k; }
  }
  if (bd > 1.5 * P.h) { return; }
  let J = -(ap - am) * x[i]; let r = (m - bodies[best].pos.xyz) / P.h; let T = cross(r, J);
  for (var a = 0u; a < 3u; a++) {
    atomicAdd(&bodyAcc[best * 8u + a], i32(clamp(J[a], -50.0, 50.0) * 4096.0));
    atomicAdd(&bodyAcc[best * 8u + 4u + a], i32(clamp(T[a], -2000.0, 2000.0) * 256.0));
  }
  atomicAdd(&bodyAcc[best * 8u + 3u], 1);
}

//#kernel step
//#use P:u bodies:rw bodies0:r bodyAcc:r solidTex:t smp:s
fn invI(b: Body, t: vec3f) -> vec3f { // world-space inverse inertia applied to t
  let h = b.he.xyz; let m = 1.0 / max(b.pos.w, 1e-9); var I: vec3f;
  switch (i32(b.v.w)) {
    case 0: { I = vec3f(0.4 * h.x * h.x); }
    case 1: { I = vec3f(h.y * h.y + h.z * h.z, h.x * h.x + h.z * h.z, h.x * h.x + h.y * h.y) / 3.0; }
    case 2: { I = vec3f(h.x * h.x * 0.25 + h.y * h.y / 3.0, 0.5 * h.x * h.x, h.x * h.x * 0.25 + h.y * h.y / 3.0); }
    case 3: { let R = h.x - h.y; let r = h.y; I = vec3f(0.5 * R * R + 0.625 * r * r, R * R + 0.75 * r * r, 0.5 * R * R + 0.625 * r * r); }
    default: { I = vec3f(0.06, 0.07, 0.07) * h.x * h.x * 1.2; }
  }
  return qrot(b.q, qrot(qinv(b.q), t) / (I * m));
}
fn sol(m: vec3f) -> f32 { return textureSampleLevel(solidTex, smp, m / (Nf * P.h), 0.0).x * P.h; }
var<private> b: Body; var<private> push: vec3f;
/// One contact: the point r of the body, d inside something with the normal n, the velocity cv and the inverse mass cm.
fn contact(r: vec3f, n: vec3f, d: f32, cv: vec3f, cm: f32) {
  let im = b.pos.w; let rel = b.v.xyz + cross(b.w.xyz, r) - cv; let vn = dot(rel, n);
  push = select(push, n * d, d > length(push));
  if (vn < 0.0) {
    let kn = im + cm + dot(cross(invI(b, cross(r, n)), r), n);
    let jn = -(1.0 + select(0.0, 0.28, vn < -0.5)) * vn / kn * 0.6; var I = n * jn;
    let vt = rel - n * vn; let lt = length(vt); if (lt > 1e-4) { I -= vt / lt * min(0.35 * jn, lt / kn * 0.6); }
    b.v = vec4f(b.v.xyz + I * im, b.v.w); b.w = vec4f(b.w.xyz + invI(b, cross(r, I)), b.w.w);
  }
}
@compute @workgroup_size(16) fn main(@builtin(global_invocation_id) g: vec3u) {
  let k = g.x; if (k >= P.nBodies) { return; }
  b = bodies0[k]; let im = b.pos.w; let m = 1.0 / max(im, 1e-9);
  let L = Nf * P.h; let h3 = P.h * P.h * P.h * 1000.0;
  // ---- fluid impulse with added-mass stabilisation (stable for bodies lighter than water)
  let J = vec3f(f32(bodyAcc[k * 8u]), f32(bodyAcc[k * 8u + 1u]), f32(bodyAcc[k * 8u + 2u])) / 4096.0 * h3;
  let T = vec3f(f32(bodyAcc[k * 8u + 4u]), f32(bodyAcc[k * 8u + 5u]), f32(bodyAcc[k * 8u + 6u])) / 256.0 * h3 * P.h;
  let ma = 0.7 * b.dv.w * 1000.0; let s = m / (m + ma);
  var dv = (J + P.gravity.xyz * m * P.dt + ma * b.dv.xyz) / (m + ma);
  var dw = invI(b, T) * s + b.dw.xyz * (1.0 - s);
  let dl = length(dv); if (dl > 3.0) { dv *= 3.0 / dl; } let wl = length(dw); if (wl > 6.0) { dw *= 6.0 / wl; }
  b.dv = vec4f(dv, b.dv.w); b.dw = vec4f(dw, b.dw.w);
  let wet = select(0.0, 1.0, bodyAcc[k * 8u + 3u] > 0);
  var v = b.v.xyz + dv; var w = b.w.xyz + dw;
  v *= 1.0 - (0.02 + 0.25 * wet) * P.dt; w *= 1.0 - (0.1 + 1.2 * wet) * P.dt;
  if (P.grab.w > 0.5 && u32(P.grab.w - 0.5) == k) { v = mix(v, clamp((P.grab.xyz - b.pos.xyz) * 9.0, vec3f(-9.0), vec3f(9.0)), 0.35); w *= 0.94; b.dv = vec4f(vec3f(0.0), b.dv.w); }
  var p = b.pos.xyz; b.v = vec4f(v, b.v.w); b.w = vec4f(w, b.w.w);
  // ---- contacts: surface samples against tank walls, static SDF and the other bodies
  // First what is within reach at all: most of the time an object floats free, and then no sample is needed.
  let R = b.he.w * 1.01; let walls = any(p < vec3f(R)) || any(p > L - R); let rock = P.hasSolid > 0u && sol(p) < 1.4 * R + P.h; var mates = 0u;
  for (var o = 0u; o < P.nBodies; o++) { if (o != k && distance(p, bodies0[o].pos.xyz) <= bodies0[o].he.w + R) { mates |= 1u << o; } }
  let bx = i32(b.v.w) == 1; let ball = i32(b.v.w) == 0; let some = walls || rock || mates != 0u;
  for (var i = 0; i < 32 && some; i++) {
    var d0: vec3f;
    if (i < 26) { var j = i; if (j >= 13) { j++; } d0 = vec3f(vec3i(j % 3, (j / 3) % 3, j / 9) - 1); }
    else { // world-axis directions, so rolling shapes never rest between samples
      if (bx) { break; } var ax = vec3f(0.0); ax[(i - 26) / 2] = select(-1.0, 1.0, (i & 1) == 0); d0 = qrot(qinv(b.q), ax);
    }
    var lp = d0 * b.he.xyz; if (!bx) { let dn = normalize(d0); lp = dn * b.he.w; if (!ball) { for (var q = 0; q < 5; q++) { lp -= dn * bodyLocal(b, lp); } } }
    else { lp -= normalize(d0) * bodyLocal(b, lp); }
    if (bodyLocal(b, lp) > 0.05 * b.he.w) { continue; }
    let r = qrot(b.q, lp); let x = p + r;
    if (walls) { for (var a = 0; a < 3; a++) {
      if (x[a] < 0.0) { var n = vec3f(0.0); n[a] = 1.0; contact(r, n, -x[a], vec3f(0.0), 0.0); }
      if (x[a] > L[a]) { var n = vec3f(0.0); n[a] = -1.0; contact(r, n, x[a] - L[a], vec3f(0.0), 0.0); }
    } }
    if (rock) {
      let d = sol(x); if (d < 0.0) { let e = vec2f(P.h * 0.5, 0.0);
        contact(r, normalize(vec3f(sol(x + e.xyy) - sol(x - e.xyy), sol(x + e.yxy) - sol(x - e.yxy), sol(x + e.yyx) - sol(x - e.yyx)) + vec3f(0.0, 1e-6, 0.0)), -d, vec3f(0.0), 0.0); }
    }
    for (var u = mates; u != 0u; u &= u - 1u) {
      let B = bodies0[countTrailingZeros(u)]; if (distance(x, B.pos.xyz) > B.he.w) { continue; }
      let d = bodySdf(B, x); if (d < 0.0) { contact(r, bodyNormal(B, x), -d * 0.5, bodyVel(B, x), B.pos.w); }
    }
  }
  p += b.v.xyz * P.dt + push * 0.6;
  p = clamp(p, vec3f(0.0), L);
  let dq = qmul(vec4f(b.w.xyz * 0.5 * P.dt, 0.0), b.q); b.q = normalize(b.q + dq);
  b.pos = vec4f(p, im); bodies[k] = b;
}
