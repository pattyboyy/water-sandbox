// The blocks of 8x8x8 fine cells in which water outside the tank gets its surface (outlist.wgsl). q counts fine cells from the corner of the tank.
const QN = vec3i(QX, QY, QZ); const QOb = vec3i(QF, QG, QF); const BNi = vec3i(NX / 4, NY / 4, NZ / 4);
fn brick(q: vec3f) -> i32 { let b = vec3i(floor(q / 8.0)) + QOb; if (any(b < vec3i(0)) || any(b >= QN)) { return -1; } return b.x + QX * (b.y + QY * b.z); }
