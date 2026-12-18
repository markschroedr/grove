# Grove

A Swift and Metal playground for macOS. Throw a ring at a forked stump. It can catch on a branch or slip straight over it. Camera rays and collision queries hit the same triangles, including the hole in the ring.

![Two frames from Grove: the jungle temple and a cascade of rings in the courtyard](grove.png)

Inspired by Olivier St-Laurent’s [The Ultimate Physics Engine](https://youtu.be/xIOm2qzDXF4) and [Extreme Geometric Complexity](https://youtu.be/c2u4i48IZtM). Grove is an independent experiment, not an implementation of his unpublished algorithm.

The courtyard takes visual inspiration from the Sponza Atrium benchmark: Marko Dabrović’s original model and Frank Meinl’s redesign at Crytek ([scene history](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/Sponza/README.md)). Grove generates its own geometry and materials. No meshes or textures from those models are included.

## Run

Use a Mac with Metal ray tracing and the Swift compiler from Xcode or its Command Line Tools. Tested on Apple M4. Grove generates its scenes locally and compiles the Metal shaders at launch. No asset downloads or third-party libraries are required to play.

```sh
./run --demo rain --play
```

Press **Space** to release 384 rings and five jointed lights. Right-drag to look around. Press **1** to throw a metal ball down the centre of the view.

| Scene | Command |
| --- | --- |
| Jungle, glass and polished metal | `./run --play` |
| Courtyard with hanging bowls and responsive curtains | `./run --demo atrium --play` |
| Ringfall | `./run --demo rain --play` |
| Billiard terrace, open funnel or temple steps | `./run --demo breakshot --play` (or `vortex`, `steps`) |

The matching `.command` files launch the same scenes from Finder.

**Controls:** WASD to fly, Q/E to descend or climb, Shift to accelerate. Left-drag to grab and release. Space pauses or resumes physics, R resets the scene, L toggles the flashlight, Esc quits.

**Throws:** 1 metal ball, 2 jade ring, 3 glass ball, 4 glass ring. The courtyard scenes also have 5 mirror cube and 6 wooden pail. Tap or hold F to repeat. The oldest throw is recycled after 48 throws.

## Try the same collision two ways

```sh
./run --play --bodies 1 --clear
./run --play --bodies 1
```

Run these separately. Release with Space each time. The first ring drops over the stump. The second starts 1.03 m off-centre, so its rim catches.

## How it works

- **Geometry:** [Jungle.swift](Jungle.swift) and [Palace.swift](Palace.swift) generate the valley and a Sponza-inspired courtyard. A single Metal instance hierarchy serves rendering, picking and physics.
- **Contacts:** [Windows.metal](Windows.metal) narrows the search using nearby geometry and motion bounds. [Grove.metal](Grove.metal) traces short rays from sampled solid intervals against the actual meshes. The bounds never supply contact points or normals.
- **Motion:** The GPU solves rigid contacts and ball joints together at a nominal 120 Hz. Six pinned curtains deform under wind and impact. Their updated triangles participate in rendering and contact queries.
- **Light:** [Light.metal](Light.metal) traces sunlight, diffuse bounce and up to two specular bounces. It reconstructs a stable pixel grid from jittered samples, then bends the view through rising hot air.

**Limits:** Sampling can miss grazes, thin features and fast motion. Each probe line stores at most two solid intervals. Trees are fixed. Curtains lack self-collision. Glass transmits light without caustics or fracture.

## Measure and record

```sh
./run --demo rain --frames 180
```

This runs offscreen at 1920×1080 with four physics steps per frame. The terminal reports median and p95 GPU and serial frame times after three warm-up frames. The overlay shows the chip, GPU milliseconds per frame and rigid-body count. GPU timings exclude video capture and encoding.

- `--trees 10000 --bodies 48 --detail 4 --grid 48` are jungle defaults. Detail sets ring tessellation; grid sets contact sampling independently.
- `--save` writes raw BGRA8 to stdout. Use `--demo atrium` (158 s), `--demo rain` (32 s), `--forest`, `--light` or `--fly` for individual routes at 30 fps.
- `--reel --save` records a four-minute loop at 60 fps with two physics steps per running frame. Playback rate is independent of rendering speed.

To encode the loop, install FFmpeg with VideoToolbox support and run:

```sh
./run --reel --save | ffmpeg -f rawvideo -pix_fmt bgra -s 1920x1080 -framerate 60 -i - \
  -vf 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p' -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
  -c:v h264_videotoolbox -b:v 32M -g 120 -movflags +faststart -metadata comment="Inspired by Olivier St-Laurent" Grove.mp4
```

## License

[MIT](LICENSE)
