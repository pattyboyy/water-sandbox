// Shared by the pressure solver (cg.wgsl) and the steps that set up its equations (fluid.wgsl): how it keeps the cells of the finest grid.
// Tile after tile (8x8x4 cells), in a tile first the 128 red cells (x + y + z even), then the black ones. This is cell `o` of tile `t`.
fn tidx(t: u32, o: vec3u) -> u32 { return (t << 8u) + (((o.x + o.y + o.z) & 1u) << 7u) + (o.x >> 1u) + 4u * o.y + 32u * o.z; }
// A cell with water takes 8 bytes: how far it is open towards water on the minus and on the plus side, 8 bits each, and in 16 bits what the air beside it adds to the diagonal,
// at most 50. Its root keeps that to a ten-thousandth. Without water all bits are 0.
fn put0(lo: vec3f, hi: vec3f, air: f32) -> vec2u { return vec2u(pack4x8unorm(vec4f(lo, hi.x)), pack4x8unorm(vec4f(hi.yz, 0.0, 0.0)) | (pack2x16unorm(vec2f(0.0, sqrt(air / 52.0))) & 0xffff0000u)); }
fn air0(w: vec2u) -> f32 { let a = unpack2x16unorm(w.y).y; return 52.0 * a * a; }
