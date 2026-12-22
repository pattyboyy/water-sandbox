// Where the drops on floating objects and on stone are kept, behind those on the glass in the same buffers. Two entries of gDrop each:
// place in the frame of the object (m) and radius (m, 0 = none), then speed in that frame and the number of the object. Stone is number 31, and its frame is the tank.
const DEW0 = u32(MAXG); const DEWB = u32(DROPX * DROPY * 8); const DEWN = 32768u; const STONE = 31u; const DCELL = 0.028; // m, search grid: two cells side by side reach as far as two drops can touch
fn dewSlot(k: u32, c: vec3i) -> u32 { return DEWB + (hash(u32(c.x) + hash(u32(c.y) + hash(u32(c.z) + k * 7919u))) & (DEWN - 1u)) * 16u; }
// Tracks of running water on stone (k = 0, in the frame of the tank) and on object k - 1 (in its own frame), behind the bins in gBin: water depth in cells of 3.5 mm, kept in blocks of 4 x 4 x 4 only where water has run.
// First the keys of the blocks (0 = free), then 64 depths each in units of TU.
const TV = 0.0035; const TBN = 65536u; const TKEY = DEWB + DEWN * 16u; const TVAL = TKEY + TBN; const TU = 1e-7;
fn trackKey(b: vec3i, k: u32) -> u32 { let c = vec3u(b + select(1, 256, k > 0u)) & vec3u(511u); return 1u + c.x + 512u * (c.y + 512u * c.z) + (k << 27u); }
fn trackBlock(key: u32) -> vec4i { let j = key - 1u; let k = i32(j >> 27u); return vec4i(vec3i(vec3u(j, j >> 9u, j >> 18u) & vec3u(511u)) - select(1, 256, k > 0), k); }
fn trackCell(b: vec3i) -> vec3i { return vec3i(floor(vec3f(b) / 4.0)); }
fn trackIn(c: vec3i, b: vec3i) -> u32 { let l = c - b * 4; return u32(l.x + 4 * (l.y + 4 * l.z)); }
