//#include pane.wgsl
//#include dew.wgsl
// Streams on the glass: the ways that drops have run, kept as curves. The strip is ruled into rows of 8 mm; a drop that has crossed
// one leaves a piece of curve in the cell where it came in at the top. Two words each, behind the tracks on stone in gBin:
// where it enters (10 bits, in the cell), where it leaves (12 bits, from two cells left to three right of it), how much of the row is done (5 bits);
// then a mark, the time of the last drop (16 bits, 1/20 s) and the half width that it left (8 bits, 1/64 mm). 0 = no water.
const RD = 0.4 * GCELL; const RNX = 3840; const RNY = 256; const RILL = TVAL + TBN * 64u; const RTOP = RILL + 2u * u32(RNX * RNY); // from RTOP on: where each drop crossed the last line (its s + 1 as f32; 0 = not yet)
fn rillSlot(c: vec2i) -> u32 { return RILL + 2u * u32((c.x + RNX) % RNX + c.y * RNX); }
fn rillPack(top: f32, low: f32, end: f32) -> u32 { let t = top - floor(top); let l = clamp((low - floor(top) + 2.0) / 5.0, 0.0, 1.0); return u32(t * 1023.0) | (u32(l * 4095.0) << 10u) | (u32(clamp(end * 32.0 - 1.0, 0.0, 31.0)) << 22u); } // in cells
/// Entry and exit (cells, from the left edge of the cell) and the finished part of the row.
fn rillWay(a: u32) -> vec3f { return vec3f(f32(a & 1023u) / 1023.0, f32((a >> 10u) & 4095u) / 4095.0 * 5.0 - 2.0, (f32((a >> 22u) & 31u) + 1.0) / 32.0); }
fn rillMark(t: f32, R: f32) -> u32 { return 0x80000000u | ((u32(t * 20.0) & 0xffffu) << 8u) | u32(clamp(R * 64000.0, 1.0, 255.0)); }
fn rillAge(b: u32, t: f32) -> f32 { return f32((u32(t * 20.0) - (b >> 8u)) & 0xffffu) * 0.05; }
/// Half width as time goes on without new water: the stream drains.
fn rillWide(b: u32, age: f32) -> f32 { return f32(b & 255u) / 64000.0 / sqrt(1.0 + 0.22 * max(age - 0.4, 0.0)); }
