# Grove

A procedural jungle, a forked stump and a cascade of stone rings. Native Swift + Metal on macOS. Requires hardware ray tracing.

Inspired by Olivier St-Laurent’s [The Ultimate Physics Engine](https://youtu.be/xIOm2qzDXF4) and [Extreme Geometric Complexity](https://youtu.be/c2u4i48IZtM). Independent implementation, not his unpublished algorithm.

Double-click **Grove.command** or run `./run --play`. Space releases or pauses, R resets, right-drag looks around, WASD flies, Q/E lowers/raises, Shift accelerates. Left-drag a ring and let go to throw it.

- `./run --play --bodies 1 --clear` — centred drop. Remove `--clear` to catch the rim.
- `./run --frames 180` — 1080p offscreen, four 120 Hz physics steps per frame. GPU and synchronous wall timings exclude the first three frames.
- `./run --fly --frames 270 --save` — raw BGRA8 on stdout at 30 frames per simulated second. Approach for three seconds, then release.
- `--trees 10000 --bodies 48 --detail 4 --grid 48` — defaults. Detail sets ring tessellation; grid sets contact sampling independently.

Camera rays and contact rays use the same triangle acceleration structures. At load, six sets of parallel rays sample solid intervals through the ring. At each tick, the GPU transforms short inside-out probes, finds entering faces, selects up to eight contacts per body, resolves impulses, and refits the moving instance hierarchy.

Sampling is approximate. Fine features can fall between rays. More than two solid intervals per line can hide interior surfaces. Fast motion can tunnel. Probe depth is not an exact separation distance. The demonstration uses one rigid shape, approximate inertia, and a fixed forest.
