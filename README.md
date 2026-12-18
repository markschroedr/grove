# Grove

**GPU contact generation for concave rigid bodies on Apple Silicon.** Grove uses the same triangle meshes for ray-traced rendering and collision detection. The experiment is whether the cost of finding contacts can depend more on *where surfaces might meet* than on *how finely they are tessellated*.

On a 10-core Apple M4:

- **144× as many triangles per ring, 8% more mean detection time** at fixed sampling density. Same 40 impact poses, 2,048 → 294,912 triangles per ring.
- **62% fewer rays, 23% less GPU time** than tracing every probe on each body that passed the broad phase. All 720 ticks produced byte-identical contact buffers.

![Two frames from Grove: the jungle temple and a cascade of rings in the courtyard](grove.png)

## Why cull below the body level?

A broad phase asks which bodies might touch. In a settled pile the answer can be *all of them*. A bounding volume hierarchy (BVH) makes each ray query cheaper, but a full sweep still asks about the entire surface of every candidate body.

Grove separates **mesh resolution** from **contact sampling density**:

1. **Sample the solid once per rigid mesh.** Cast lines along the three local axes from both directions. Pair entry and exit hits. Store short segments inside the solid pointing out towards its boundaries. A line crossing a hole can leave the solid and enter it again.
2. **Cache possible regions of contact.** A spatial hash finds nearby bodies. A separate tree bounds static geometry. Reject packets of segments, then individual segments, using bounds expanded for motion. Reuse the resulting bit mask while the motion stays inside its margin.
3. **Recompute the actual contacts.** Trace the surviving segments against the scene BVH. An entering triangle supplies a point and normal. Project the remaining segment length onto the normal to estimate overlap. Keep at most eight contacts per body.

For candidate body *i* with *Pᵢ* probes, a sweep traces **Σ Pᵢ** rays. Grove pays for selection and traces **Σ kᵢ**, where *kᵢ* is the number of segments that survive. When most probes survive, selection can cost more than it saves. Triangle count still affects preprocessing, memory and BVH traversal.

## Measurements

```sh
./run --benchmark
```

[Benchmark source](Benchmark.swift) · Apple M4, 10 GPU cores · macOS 27.2.1 · Swift 6.4.2 · grid 48

### Does selection pay for itself?

Ringfall: 384 concave rings and five jointed spheres, six simulated seconds at 120 Hz. Each tick runs three versions of the [same contact kernel](Grove.metal) on the same poses. Only Grove's output advances the solver.

| Probe selection | Mean rays/tick | Mean GPU ms | Median | p95 |
| --- | ---: | ---: | ---: | ---: |
| All bodies, all probes | 2,073,000 | 4.726 | 4.681 | 6.418 |
| Candidate bodies, all probes | 2,016,352 | 4.669 | 4.694 | 6.357 |
| **Grove: candidate segments** | **760,326** | **3.595** | **3.658** | **6.348** |

The body-level baseline gets Grove's candidate list **for free**. Grove's time includes binning, mask selection and tracing. All timings exclude setup, BVH updates, solving and rendering. These are comparisons within one detector, not against other physics engines.

The mean improved, but the slowest impacts did not. From 0.5 to 1.5 s, p95 rose from 7.48 to 7.74 ms. From 1.5 to 6 s, every body passed the broad phase, yet segment selection still reduced mean time from 4.77 to 3.83 ms.

### What changes with mesh detail and population?

**Tessellation.** Replay 40 sets of rigid transforms from the impact interval. Rebuild the masks on each pose. Changing tessellation slightly changes the surface, so contact equality is checked across selectors at each resolution, not across resolutions.

| Triangles/ring | Mean selected rays/tick | Mean GPU ms |
| ---: | ---: | ---: |
| 2,048 | 566,809 | 3.852 |
| 32,768 | 568,741 | 3.963 |
| 294,912 | 566,835 | 4.172 |

**Sparse population.** Hold the one-second impact pose fixed and add separated rings outside the pile. Each row is the median of 20 detections with fresh masks. Grove traced 639,340 rays in all three cases.

| Bodies | All probes (ms) | Body selection (ms) | Grove (ms) |
| ---: | ---: | ---: | ---: |
| 389 | 5.45 | 5.37 | 4.03 |
| 8,192 | 33.66 | 5.45 | 4.40 |
| 35,000 | 132.99 | **5.88** | 6.42 |

At 35,000 bodies the free body-level filter wins. The extra bodies still cost Grove time to bin and dispatch. This is not a simulation of 35,000 simultaneous contacts.

### What can the samples miss?

Matching a full probe sweep only establishes that selection preserved its output. A separate geometric check uses pairs of perpendicular rings with analytically known clearance or overlap. A single convex hull per ring would fill the holes and report overlap in all 61 clear poses.

| Pair configuration | Pairs reporting contact |
| --- | ---: |
| Interlinked but clear | 0 / 61 |
| Overlap of 10 mm or more along the centre line | 132 / 132 |
| 1–9 mm overlap | 9 / 9 |
| 0.1–0.9 mm overlap | **0 / 9** |

Those misses are specific to this orientation, scale and probe pattern. Finer tessellation alone cannot guarantee detection. Each line stores at most two solid intervals, and discrete steps can miss fast crossings.

## Run

Use a Mac with Metal ray tracing and the Swift compiler from Xcode or its Command Line Tools. Tested on Apple M4. Grove generates its scenes locally and compiles the Metal shaders at launch. No asset downloads or third-party libraries are required to play.

```sh
./run --demo rain --play
```

Press **Space** to start the simulation.

| Scene | Command |
| --- | --- |
| Jungle, glass and polished metal | `./run --play` |
| Courtyard with hanging bowls and responsive curtains | `./run --demo atrium --play` |
| Ringfall | `./run --demo rain --play` |
| Billiard terrace, open funnel or temple steps | `./run --demo breakshot --play` (or `vortex`, `steps`) |

The matching `.command` files launch the same scenes from Finder.

**Controls:** WASD to fly, Q/E to descend or climb, Shift to accelerate. Left-drag to grab and release. Space pauses or resumes physics, R resets the scene, L toggles the flashlight, Esc quits.

**Throws:** 1 metal ball, 2 jade ring, 3 glass ball, 4 glass ring. The courtyard scenes also have 5 mirror cube and 6 wooden pail. Tap or hold F to repeat. The oldest throw is recycled after 48 throws.

## Rendering and simulation

[Swift](Engine.swift) builds the scene and submits Metal work. [Contact selection](Windows.metal), rigid contacts, joint solving and [cloth motion](Drapery.metal) run on the GPU. Six pinned curtains deform under wind and impact; they lack self-collision. The forest is static.

[The renderer](Light.metal) traces sunlight, diffuse bounce and up to two specular bounces. It reconstructs a stable pixel grid from jittered samples before applying heat refraction. Glass transmits light without caustics or fracture.

## Measure and record

```sh
./run --demo rain --frames 180
```

With rendering and four physics steps per frame, this six-second Ringfall run measured **38.29 ms median / 47.21 ms p95** GPU time at 1920×1080 offscreen on the same M4. The terminal reports median and p95 GPU and serial frame times after three warm-up frames. The overlay shows the chip, GPU milliseconds per frame and rigid-body count. GPU timings exclude video capture and encoding.

- `--trees 10000 --bodies 48 --detail 4 --grid 48` are jungle defaults. Detail sets ring tessellation; grid sets contact sampling independently.
- `--save` writes raw BGRA8 to stdout. Use `--demo atrium` (158 s), `--demo rain` (32 s), `--forest`, `--light` or `--fly` for individual routes at 30 fps.
- `--reel --save` records a four-minute loop at 60 fps with two physics steps per running frame. Playback rate is independent of rendering speed.

To encode the loop, install FFmpeg with VideoToolbox support and run:

```sh
./run --reel --save | ffmpeg -f rawvideo -pix_fmt bgra -s 1920x1080 -framerate 60 -i - \
  -vf 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p' -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
  -c:v h264_videotoolbox -b:v 32M -g 120 -movflags +faststart -metadata comment="Inspired by Olivier St-Laurent" Grove.mp4
```

## Credits

Inspired by Olivier St-Laurent’s [The Ultimate Physics Engine](https://youtu.be/xIOm2qzDXF4) and [Extreme Geometric Complexity](https://youtu.be/c2u4i48IZtM). Grove is an independent experiment, not an implementation of his unpublished algorithm.

The courtyard takes visual inspiration from the Sponza Atrium benchmark: Marko Dabrović’s original model and Frank Meinl’s redesign at Crytek ([scene history](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/Sponza/README.md)). Grove generates its own geometry and materials. No meshes or textures from those models are included.

## License

[MIT](LICENSE)
