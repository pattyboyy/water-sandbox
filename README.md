# Water Sandbox

A real-time 3D water physics sandbox with its own WebGPU engine. No dependencies and no build step.

**Try it in the browser: https://pattyboyy.github.io/water-sandbox/**

![Waterfall in the glass tank](docs/waterfall.jpg)

| | |
| --- | --- |
| ![Wet rock below the waterfall](docs/rock.jpg) | ![Water running over stone](docs/stream.jpg) |

## Requirements

- A recent Chrome or Edge on a computer. The page says so if the browser or graphics card lacks something it needs.
- Phones are experimental: the page starts a much smaller simulation there. Held sideways, it shows only the water and one small button that brings the controls back. Safari on iPhones keeps its address bar; for the whole screen, choose Share, then Add to Home Screen, and start it from there. On an iPhone it needs iOS 26 or newer. It has not been tried on a real phone yet; if something fails, the page shows the message.
- On a computer, a fast graphics card. It is developed on an RTX 4090 at the setting High. The page picks a smaller simulation by itself on cards that are surely slower, and offers one if the picture stutters. The setting is under Performance in the panel (Simulation); `?q=mini`, `low`, `medium`, `high` or `ultra` in the address sets it directly.
- Some patience at the first start: the browser compiles all shaders, which takes about 20 seconds even on a fast computer. Later starts take a few seconds.

## Run it on your computer

```
node server.mjs
```

Then open http://localhost:8123 in a recent Chrome or Edge. Add `?q=low|medium|high|ultra` to pick the simulation size and `&scene=falls` to start in a given scene.

## Controls

| Input | Action |
| --- | --- |
| Left drag on water | Use the selected tool |
| Left drag elsewhere, or right drag | Orbit |
| Middle drag / wheel | Pan / zoom |
| Q W E D F X | Stir, Grab, Pour, Drop object, Water ball, Blast |
| Space, R, H, M, 1-9 | Pause, reset, hide the interface, sound on or off, load a scene |

## How it works

**Physics** (`shaders/fluid.wgsl`, `cg.wgsl`, `bodies.wgsl`, `whitewater.wgsl`, driven by `src/fluid.js`)
- APIC/FLIP particles on a staggered grid. A parcel takes 32 bytes: place 8, speed 8, how the speed changes around it 16 (`parcel.wgsl`). They are sorted along a space-filling curve about every 32 steps; in between, every group of 512 finds the box it fills, adds up its share in workgroup memory and only then writes to the shared grid.
- Incompressibility from conjugate gradient preconditioned by unsmoothed-aggregation algebraic multigrid, with fractional solid faces and a second-order (ghost fluid) free surface. The solver keeps its cells tile by tile and by colour (`cells.wgsl`), so each group of threads finds what it needs side by side.
- Implicit density projection keeps the volume constant without adding energy.
- Rigid bodies are coupled both ways through pressure, with added-mass stabilisation for light objects.
- Water that breaks away from the bulk flies ballistically and is drawn as refracting droplets.
- Rocks and objects get wet where water touches them, then drain and dry (`damp.wgsl`). Drops cling to the glass (`glass.wgsl`) and to floating objects (`cling.wgsl`), slide, merge and fall. On stone, plastic and steel they run together into streams that leave a track of water, follow older tracks and drip from edges. On the glass they leave their way behind as a curve (`rill.wgsl`); later drops run on in it and make it a stream, which breaks up into beads once it gets no more water. Both sides of the panes have their own film, drops and streams; the outside gets wet when water spills over the rim. Water stays behind in the hollows of the rocks and mirrors its surroundings until it has dried (`puddle.wgsl`).
- The tank is open and the glass height is adjustable: water can pour or splash over the rim, cling to the glass, run down it and wet the ground, where it pools and dries (`spill.wgsl`). Water outside the tank gets the same smooth, refracting surface as the water inside, stored only where there is any (`outlist.wgsl`, `outer.wgsl`).
- Water in the air has surface tension: flying parcels are drawn together, so sheets tear into rims, threads and lumps before they become drops.
- Spray, foam and bubbles are secondary particles spawned from turbulence, crests and kinetic energy. Surface foam is a simulation of its own on a 2.5 mm grid: every particle lays down a few millimetres of froth, which is carried by the flow, swept into lines by small upwellings, and pops, thin foam first (`foam.wgsl`).

**Frame pacing** (`src/main.js`)
- Frames are drawn on every n-th display refresh to hold the chosen rate, and the traced resolution adapts between 50% and the maximum you set (Performance panel).

**Rendering** (`shaders/scene.wgsl`, `render.wgsl`, `caustics.wgsl`, `sky.wgsl`, driven by `src/renderer.js`)
- The liquid surface is a distance field rebuilt every frame and ray traced with multi-bounce refraction, total internal reflection and absorption. What a ray needs only later is parked in shared memory, so that more rays run side by side.
- Caustics and shadows come from about 450,000 sun rays traced through the water each frame.
- By default the tank stands in plain black, lit by a soft light that only the water, glass and objects see (`studio` in `sky.wgsl`). Other surroundings are in the panel.
- The bedroom at dusk: 367 simple shapes (`src/room.js`), ray traced exactly, also in reflections and through the water (`roomcore.wgsl`). Its light, with all bounces, is path traced into a light map: a rough version at load, refined over the first few seconds (`room.wgsl`, `roomlm.wgsl`). A lamp above the tank makes the caustics; the Sun sliders move it. Spilled water wets the floorboards.
- Other surroundings: a rainforest clearing, generated and painted into parallax layers (`forest.wgsl`, `wood.wgsl`, `src/forest.js`); a terrace; or an open sea with wind waves from a JONSWAP spectrum by FFT, with sun glitter and whitecaps (`ocean.wgsl`, `sea.wgsl`).
- Physically based atmosphere with ray-marched clouds, volumetric light shafts and foam, temporal antialiasing, bloom and AgX tone mapping.
- Sound without recordings: the simulation counts air, landing drops and hard impacts, and a synthesizer turns them into ringing bubbles, slaps and patter (`sound.js`, `synth.js`). Mute with M.

## Tests

| Command | Checks |
| --- | --- |
| `node tools/physics.mjs low 120 40 dam` | Volume, energy and solver convergence (`dam`, `calm`, `float`) |
| `node tools/interact.mjs` | Every tool, with real mouse and keyboard events |
| `node tools/retry.mjs` | The page starts again by itself when the graphics device is missing or lost |
| `node tools/update.mjs` | Right after an update the page replaces the old scripts the browser still has |
| `node tools/sheet.mjs shots/all.png medium "pool:150,falls:200"` | Renders scenes to a contact sheet |
| `node tools/spikes.mjs high dam:60 200` | Runaway droplets and energy gain |
| `node tools/still.mjs shots/s dam:46 high '{"old":"app.fluid.cfg.sheets=false","new":"app.fluid.cfg.sheets=true"}'` | One frozen state rendered with several settings |
| `node tools/float.mjs` | Floating heights against Archimedes |
| `node tools/weir.mjs medium 0.6 "[0.14]"` | Overflow across the glass against weir theory |
| `node tools/sea.mjs` | Open sea: wave height, slopes and foam cover against theory |
| `node tools/listen.mjs` | Live sound: starts on the first click, follows the water, mute, pause, slow motion |
| `node tools/sound.mjs out high falls 240` | Record a scene's sound to `out.wav` |
| `node tools/relief.mjs shots/relief.png vortex:240 high` | Surface height map and roughness in millimetres |
| `node tools/ab.mjs high dam:70 '{"a":"","b":"app.fluid.cfg.sheets=false"}' 8 1` | Interleaved A/B timing of code options |
| `node tools/start.mjs high` | How long the first start takes when every shader is new (`known` at the end: when none is) |
| `node tools/bench.mjs high dam 40 40` | GPU time per pass at 1440p |

They start a headless Chrome; set `CHROME` if it is installed somewhere unusual.
