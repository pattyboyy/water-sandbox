// Data-only scenes. Units are metres; the tank interior is [0,size]. See Fluid.loadScene.
const S = [5.12, 2.56, 2.56];
const cam = (target, yaw, pitch, dist, fov = 38) => ({ target, yaw, pitch, dist, fov });
const qy = a => [0, Math.sin(a / 2), 0, Math.cos(a / 2)], qz = a => [0, 0, Math.sin(a / 2), Math.cos(a / 2)];

/** Things that can be dropped into the water. */
export const OBJECTS = {
  duck: { label: 'Rubber duck', shape: 'duck', half: [0.30, 0.30, 0.30], density: 0.22, color: [0.9, 0.6, 0.03], rough: 0.2 },
  ball: { label: 'Beach ball', shape: 'sphere', half: [0.27, 0.27, 0.27], density: 0.12, mat: 3, color: [0.8, 0.8, 0.8], rough: 0.25 },
  crate: { label: 'Timber block', shape: 'box', half: [0.21, 0.21, 0.21], density: 0.55, mat: 1 },
  plank: { label: 'Plank', shape: 'box', half: [0.55, 0.05, 0.16], density: 0.5, mat: 1 },
  ring: { label: 'Life ring', shape: 'torus', half: [0.32, 0.09, 0.32], density: 0.22, color: [0.85, 0.09, 0.04], rough: 0.25 },
  barrel: { label: 'Barrel', shape: 'cylinder', half: [0.19, 0.27, 0.19], density: 0.35, color: [0.02, 0.16, 0.42], rough: 0.3 },
  steel: { label: 'Steel sphere', shape: 'sphere', half: [0.2, 0.2, 0.2], density: 5, mat: 2, color: [0.9, 0.9, 0.92], rough: 0.1 },
};
const obj = (k, pos, extra = {}) => { const { label, ...o } = OBJECTS[k]; return { ...o, pos, ...extra }; };

export const SCENES = {
  dam: { name: 'Dam break', size: S, waterY: 0.5, camera: cam([2.5, 0.8, 1.25], 1.12, 0.19, 7.3),
    fluid: [{ min: [0, 0, 0], max: [1.45, 1.85, 2.56] }, { min: [1.45, 0, 0], max: [5.12, 0.12, 2.56] }],
    solids: [{ type: 'cylinder', pos: [3.15, 0.8, 0.78], size: [0.17, 0.85, 0] }, { type: 'cylinder', pos: [3.15, 0.8, 1.78], size: [0.17, 0.85, 0] }] },
  pool: { name: 'Floating toys', size: S, waterY: 0.8, camera: cam([2.5, 0.75, 1.25], 1.05, 0.3, 6.5),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.85, 2.56] }],
    bodies: [obj('duck', [1.6, 1.3, 1.3], { q: qy(0.6) }), obj('ball', [2.7, 1.7, 0.8]), obj('crate', [3.5, 1.5, 1.5], { q: [0.2, 0.3, 0.1, 0.92] }), obj('ring', [4.2, 1.6, 0.9]), obj('steel', [0.9, 2.1, 0.6])] },
  waves: { name: 'Shore break', size: S, waterY: 0.7, camera: cam([2.7, 0.65, 1.25], 1.32, 0.16, 7.0),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.72, 2.56] }], wave: { amp: 1.35, omega: 3.7, width: 0.6 },
    solids: [{ type: 'box', pos: [4.35, -0.02, 1.28], size: [1.95, 0.42, 1.6], q: qz(0.34), noise: 0.03, freq: 2.2 },
      { type: 'ellipsoid', pos: [4.3, 0.78, 0.55], size: [0.36, 0.42, 0.32], noise: 0.07, freq: 3.1, blend: 0.12 }] },
  falls: { name: 'Waterfall', size: S, waterY: 0.35, camera: cam([2.4, 0.95, 1.25], 1.0, 0.2, 7.0),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.36, 2.56] }],
    solids: [{ type: 'box', pos: [0.45, 0.6, 1.28], size: [0.95, 0.78, 1.7], noise: 0.09, freq: 1.9 }, { type: 'box', pos: [0.55, 1.35, 0.35], size: [0.75, 0.42, 0.55], noise: 0.12, freq: 2.1, blend: 0.2 },
      { type: 'box', pos: [0.55, 1.35, 2.25], size: [0.75, 0.42, 0.55], noise: 0.12, freq: 2.3, blend: 0.2 }, { type: 'ellipsoid', pos: [2.35, 0.1, 0.75], size: [0.42, 0.38, 0.36], noise: 0.08, freq: 2.8, blend: 0.1 },
      { type: 'ellipsoid', pos: [2.9, 0.05, 1.95], size: [0.5, 0.42, 0.38], noise: 0.08, freq: 2.6, blend: 0.1 }, { type: 'ellipsoid', pos: [3.9, 0.02, 1.1], size: [0.35, 0.3, 0.4], noise: 0.07, freq: 3.0, blend: 0.1 }],
    emitters: [{ pos: [0.12, 1.66, 1.05], r: 0.18, vel: [1.7, 0, 0], turb: 0.15 }, { pos: [0.12, 1.66, 1.5], r: 0.18, vel: [1.7, 0, 0], turb: 0.15 }], sink: { pos: [5.06, 0.55, 1.28], half: [0.06, 0.18, 1.28] } },
  drop: { name: 'Water sphere', size: S, waterY: 0.35, camera: cam([2.5, 0.85, 1.25], 1.2, 0.17, 7.0),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.38, 2.56] }, { sphere: [2.56, 1.85, 1.28], r: 0.56, vel: [0, -2.5, 0] }] },
  twin: { name: 'Colliding dams', size: S, waterY: 0.5, camera: cam([2.56, 0.85, 1.25], 1.35, 0.2, 7.2),
    fluid: [{ min: [0, 0, 0], max: [0.95, 1.9, 2.56] }, { min: [4.17, 0, 0], max: [5.12, 1.9, 2.56] }] },
  storm: { name: 'Storm in a box', size: S, waterY: 0.85, camera: cam([2.5, 0.85, 1.25], 1.08, 0.13, 6.8), look: { cloud: 0.62, sunEl: 13, turb: 1.6 },
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.88, 2.56] }], wave: { amp: 1.7, omega: 3.45, width: 0.7 },
    bodies: [obj('duck', [2.4, 1.3, 1.3]), obj('barrel', [3.4, 1.4, 0.8], { q: qz(1.4) }), obj('plank', [1.6, 1.4, 1.9]), obj('ring', [4.0, 1.4, 1.7])] },
  vortex: { name: 'Whirlpool', size: S, waterY: 0.8, camera: cam([2.56, 0.6, 1.25], 1.2, 0.42, 6.4),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.95, 2.56] }], vortex: { pos: [2.56, 1.28], r: 0.26, k: 2.5 },
    bodies: [obj('ball', [1.2, 1.4, 1.3], { half: [0.17, 0.17, 0.17] }), obj('crate', [3.9, 1.3, 1.6], { half: [0.13, 0.13, 0.13] })] },
  brim: { name: 'Overflow', size: S, rim: 0.8, waterY: 0.8, camera: cam([2.56, 0.45, 1.25], 1.15, 0.27, 6.6),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.79, 2.56] }], emitters: [{ pos: [1.5, 1.42, 1.28], r: 0.135, vel: [0, -3.6, 0], turb: 0.15 }], metal: true,
    // Behind every outlet is a pocket of air: right at a closed end the solver would hold the water back.
    // A gooseneck pipe: half a ring (a ring cut off below its middle), the riser, the end piece and two collars.
    solids: [{ type: 'torus', pos: [1.15, 1.55, 1.28], size: [0.35, 0.15, 0], q: [Math.SQRT1_2, 0, 0, Math.SQRT1_2] }, { type: 'box', pos: [1.15, 2.55, 1.28], size: [2, 1, 2], op: 2 },
      { type: 'cylinder', pos: [0.8, 0.77, 1.28], size: [0.15, 0.79, 0] }, { type: 'tube', pos: [1.5, 1.48, 1.28], size: [0.16, 0.09, 0.018] }, { type: 'tube', pos: [1.5, 1.42, 1.28], size: [0.17, 0.025, 0.026] }, { type: 'cylinder', pos: [0.8, 0.03, 1.28], size: [0.22, 0.05, 0], blend: 0.03 }],
    bodies: [obj('duck', [3.7, 1.05, 0.9], { q: qy(2.4) }), obj('ball', [3.2, 1.2, 1.9])] },
  jets: { name: 'Fountain', size: S, waterY: 0.4, camera: cam([2.56, 0.9, 1.25], 1.18, 0.18, 7.0),
    fluid: [{ min: [0, 0, 0], max: [5.12, 0.4, 2.56] }],
    emitters: [[1.0, 5.25], [1.78, 5.85], [2.56, 6.25], [3.34, 5.85], [4.12, 5.25]].map(([x, v]) => ({ pos: [x, 0.45, 1.28], r: 0.055, vel: [0, v, 0], turb: 0.1 })), metal: true,
    solids: [1.0, 1.78, 2.56, 3.34, 4.12].flatMap(x => [{ type: 'cylinder', pos: [x, 0.13, 1.28], size: [0.095, 0.15, 0] }, { type: 'tube', pos: [x, 0.37, 1.28], size: [0.08, 0.1, 0.015] }, { type: 'cylinder', pos: [x, 0.02, 1.28], size: [0.13, 0.04, 0], blend: 0.05 }]), sink: { pos: [2.56, 0.62, 0.04], half: [2.56, 0.12, 0.04] } },
};
