# Grove

A procedural jungle, a forked stump and a cascade of jade, glass and polished metal. Native Swift + Metal on macOS. Requires hardware ray tracing.

Inspired by Olivier St-Laurent’s [The Ultimate Physics Engine](https://youtu.be/xIOm2qzDXF4) and [Extreme Geometric Complexity](https://youtu.be/c2u4i48IZtM). Independent implementation, not his unpublished algorithm.

Double-click **Grove.command** or run `./run --play`. Space releases or pauses, R resets, right-drag looks around, WASD flies, Q/E lowers/raises, Shift accelerates. Left-drag a body and let go to throw it.

Press **1** metal ball, **2** jade ring, **3** glass ball or **4** glass ring to throw from the centre of the view. Tap or hold **F** to repeat the selected throw while flying. After 48 throws the oldest thrown object is reused. R clears throws and restores the release.

- **Rain.command** or `./run --demo rain --play` — drop 384 rings and five jointed lights into the courtyard. Space releases them. `--bodies N` changes the ring count. Use `./run --demo rain --save` for the camera route with seven throws.
- **Atrium.command** or `./run --demo atrium --play` — original procedural Sponza interpretation. L toggles the camera light. 5 throws a mirror cube, 6 a wooden pail. `./run --demo atrium --save` records 54 seconds. The six lower fabrics are pinned, damped membranes driven by contact impulses and wind, not full cloth with self-collision. The balcony swags and chains are fixed. Five mobile globes light the side aisle with approximate falloff and ray-traced occlusion from opaque geometry.
- `./run --demo breakshot --play` — fly around the billiard terrace. Also try `vortex` (open funnel) or `steps` (temple cascade).
- `./run --demo vortex --save` — 15-second camera and throw sequence. The same three cases work here.

- `./run --play --bodies 1 --clear` — centred drop. Remove `--clear` to catch the rim.
- `./run --frames 180` — 1080p offscreen, four 120 Hz physics steps per frame. GPU and synchronous wall timings exclude the first three frames.
- `./run --forest --frames 180 --save` — rise through the understory toward the canopy.
- `./run --light --frames 330 --save` — pass the spheres and glass ring, then release the cascade. Same output format as the flight below.
- `./run --fly --frames 270 --save` — raw BGRA8 on stdout at 30 frames per simulated second. Approach for three seconds, then release.
- `--trees 10000 --bodies 48 --detail 4 --grid 48` — defaults. Detail sets ring tessellation; grid sets contact sampling independently.

Camera, light and contact rays share one instance hierarchy. At load, six sets of parallel rays sample solid intervals through each mesh. The GPU bins moving bodies and searches a static bounding tree. It filters packets of short inside-out probes, then rejects individual segments using conservative triangle projection intervals. These bounds only reject work; actual contacts still come from Metal triangle hits. Motion inside the stored margins reuses the same probe mask. Crowded queries above 128 candidates keep all probes.

The solver selects up to eight contacts per body, protects fixed supports, and reuses impulses for nearby, aligned slow contacts. Ball joints share the contact iterations and velocity updates. Only contacts with fabric drive the curtains. The engine refits the scene hierarchy after motion.

The renderer traces sun visibility and up to two specular bounces at native resolution. Glass traces both faces, with thickness-dependent absorption. Shadows approximate transmission without caustics. Glass is rigid and does not fracture. Diffuse indirect light uses one cosine-weighted ray per 2×2 pixels near the camera. Motion reprojection and depth/normal rejection reuse lighting across frames. Distant surfaces use a sky approximation. Light shafts sample foreground visibility at 1/8 width and height.

Sampling is approximate. Fine features can fall between rays. More than two solid intervals per line can hide interior surfaces. Fast motion can tunnel. Probe depth is not an exact separation distance. The jungle uses two rigid shapes, approximate ring inertia, and a fixed forest. The courtyard adds mirror cubes and a hollow pail; handle and shell contacts are sampled, not guaranteed.
