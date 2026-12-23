// Parcel speed with a ninth of the gradient in w, in 8 bytes, as exact as the gradients next to it: going through all parcels takes as long as reading them from memory.
fn speed(q: vec2u) -> vec4f { return vec4f(unpack2x16float(q.x), unpack2x16float(q.y)); }
// Many graphics chips cut off the digits that do not fit. Every speed would shrink a little in every step, 2 % of the energy each second: so round first.
// Up from the share `up` of a step on (of 8192). g2p changes it from frame to frame: a falling drop gains the same speed every time, and rounded the same way every time gravity would be up to 4 % off.
fn kept(v: vec4f, up: u32) -> vec2u { let r = bitcast<vec4f>((bitcast<vec4u>(v) + up) & vec4u(0xffffe000u)); return vec2u(pack2x16float(r.xy), pack2x16float(r.zw)); }
// Where a parcel is, also in 8 bytes: 20 + 19 + 19 bits, in steps of 1/4096 of a cell (1/8192 if the tank is not longer than 128 cells), and 6 bits that stay with it and shape its drops.
const PF = f32(NOTCH); const GONE = vec2u(0xffffffffu);
fn place(q: vec2u) -> vec3f { return vec3f(vec3u(q.x & 0xfffffu, (q.x >> 20u) | ((q.y >> 7u) & 0x7f000u), q.y & 0x7ffffu)) / PF; }
fn gone(q: vec2u) -> bool { return q.x == 0xffffffffu; }
// Rounded to the nearest step. What is slower than about 0.3 mm/s stands still, so calm water really comes to rest.
fn placed(p: vec3f, id: u32) -> vec2u { let u = vec3u(p * PF + 0.5); return vec2u(u.x | (u.y << 20u), u.z | ((u.y >> 12u) << 19u) | (id << 26u)); }
