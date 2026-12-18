import Foundation
import MetalKit
import simd

let args = CommandLine.arguments
func fail(_ message: String) -> Never {
    logLine("Grove: " + message)
    exit(1)
}
func option(_ key: String, _ fallback: Int) -> Int {
    guard let i = args.firstIndex(of: key) else { return fallback }
    let minimum = key == "--trees" ? 0 : (key == "--width" ? 2 : 1)
    guard i + 1 < args.count, let value = Int(args[i + 1]), value >= minimum else {
        fail("\(key) requires an integer of at least \(minimum).")
    }
    return value
}
let n = option("--bodies", 48)
let detail = option("--detail", 4)
let trees = option("--trees", 10000)
let grid = option("--grid", 48)
let clear = args.contains("--clear")
func release(_ count: Int) -> [Body] {
    var result = [Body(position: F(clear ? 0 : 1.03, 6, 0, 0))]
    var rng = Seed()
    for p in [V(-2.6, 0.98, 3.8), V(0, 0.98, 4.4), V(2.6, 0.98, 3.5)] where result.count < count {
        result.append(Body(position: F(p, 1)))
    }
    for i in 0..<(count - result.count) {
        let col = i % 5
        let row = i / 5 % 3
        let level = i / 15
        let x = Float(col - 2) * 3.2 + 0.2 * rng.next()
        let z = -3.1 - Float(row) * 3.2
        var b = Body(
            position: F(
                x, 11 + Float(row) * 1.32 + Float(level) * 2.4 + 0.25 * rng.next(), z, i % 4 == 1 ? 1 : 0))
        b.velocity = F(rng.next() - 0.5, -rng.next(), 1.7 + rng.next() * 2, 0)
        b.spin = F(rng.next() - 0.5, 0.2, rng.next() - 0.5, 0)
        result.append(b)
    }
    return result
}
let demo: Demo? = {
    guard let i = args.firstIndex(of: "--demo") else { return nil }
    guard i + 1 < args.count, let d = Demo(rawValue: args[i + 1]) else {
        fail("Choose --demo atrium, rain, breakshot, vortex or steps.")
    }
    return d
}()
guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
    fail("This Mac needs a Metal device with ray tracing support.")
}
func makeEngine(_ scene: Demo?) -> Engine {
    do {
        return try Engine(
            device: device, jungle: Jungle(count: trees, detail: detail, demo: scene),
            release: scene?.release(count: args.contains("--bodies") ? n : nil) ?? release(n),
            grid: grid, extra: scene != nil || args.contains("--play") ? 48 : 0)
    } catch {
        fail(error.localizedDescription)
    }
}

func still(_ p: V = V(7, 5, 10)) -> Camera { Camera(from: p, to: V(0, 2.4, 0)) }

func inspect(_ engine: Engine, _ frames: Int) {
    for tick in 1...frames {
        autoreleasepool {
            let cmd = engine.queue.makeCommandBuffer()!
            engine.step(cmd)
            let ms = cmd.finish()
            let b = engine.read()[0]
            if tick % 12 == 0 || (tick >= 78 && tick < 90) {
                print(
                    String(
                        format:
                            "tick %3d %.3fms | %.3f %.3f %.3f | v %.3f w %.3f | hits %.0f %.0f depth %.4f spin %.3f",
                        tick, ms, b.position.x, b.position.y, b.position.z, simd_length(b.velocity),
                        simd_length(b.spin), b.stats.x, b.stats.y, b.stats.z, b.stats.w))
            }
        }
    }
}
func percentiles(_ v: [Double]) -> String {
    let a = v.sorted()
    return String(format: "%.2f/%.2f ms", a[a.count / 2], a[Int(Double(a.count) * 0.95)])
}
func movie(
    _ engine: Engine, _ shots: [Shot], _ frames: Int, fps: Int = 30,
    startTime: Float = 0, releaseTime: Float = 0
) {
    let demo = engine.demo
    let meter = Performance(device.name)
    let stepCount = 120 / fps
    let w = option("--width", 1920)
    let h = w * 9 / 16
    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    desc.usage = [.shaderWrite]
    desc.storageMode = .shared
    let image = device.makeTexture(descriptor: desc)!
    let save = args.contains("--save")
    var gpu = [Double]()
    var wall = [Double]()
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    // Continue the closing shot at the correct simulation time on frame zero.
    for _ in 0..<Int(startTime * 2) where !args.contains("--frozen") {
        autoreleasepool {
            let cb = engine.queue.makeCommandBuffer()!
            for _ in 0..<60 { engine.step(cb) }
            cb.finish()
        }
    }
    for frame in 0..<frames {
        autoreleasepool {
            let t = startTime + Float(frame) / Float(fps)
            let camera = shots.isEmpty ? still() : shots.camera(t)
            engine.spotlight = demo == .atrium && (132..<145).contains(t)
            if save && (frame == 0 || shots.contains(where: { $0.end == t })) {
                // A cut has no useful history. Settle the lighting at the incoming pose
                // without advancing the simulation or charging hidden frames to the meter.
                engine.light?.number = 0
                for _ in 0..<8 {
                    let warm = engine.queue.makeCommandBuffer()!
                    engine.render(warm, image, camera)
                    warm.finish()
                }
            }
            let start = CACurrentMediaTime()
            let cb = engine.queue.makeCommandBuffer()!
            if !args.contains("--frozen") && t >= releaseTime {
                if frame % (fps / 30) == 0, let kind = demo?.toss(at: frame / (fps / 30)) {
                    engine.toss(cb, camera, kind)
                }
                for _ in 0..<stepCount { engine.step(cb) }
            }
            engine.render(cb, image, camera)
            let ms = cb.finish()
            if frame >= min(3, frames - 1) {
                gpu.append(ms)
                wall.append((CACurrentMediaTime() - start) * 1000)
            }
            if save {
                image.getBytes(
                    &bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                _ = meter.measure(ms, bodies: engine.count, refresh: fps / 2)
                meter.stamp(&bytes, width: w, height: h)
                FileHandle.standardOutput.write(Data(bytes))
            }
        }
    }
    let states = engine.read()
    let stat = states.reduce(F.zero) { $0 + $1.stats }
    logLine(
        "\(w)×\(h) | GPU p50/p95 \(percentiles(gpu)) | serial frame \(percentiles(wall)) | allocated \(device.currentAllocatedSize/1_048_576) MiB"
    )
    logLine(
        "\(states.count) bodies, static \(Int(stat.x)), mutual \(Int(stat.y)), max probe depth \(states.map{$0.stats.z}.max()!), lowest y \(states.map{$0.position.y}.min()!), mean speed \(states.map{simd_length($0.velocity)}.reduce(0,+)/Float(states.count))"
    )
}
if args.contains("--benchmark") {
    try benchmark(device)
} else if args.contains("--reel") {
    // 240 s at 60 fps, two native simulation steps per frame. Never interpolate frames.
    func part(_ scene: Demo?, _ shots: [Shot], seconds: Int, from: Float = 0, releaseAt: Float = 0) {
        autoreleasepool {
            movie(makeEngine(scene), shots, seconds * 60, fps: 60, startTime: from, releaseTime: releaseAt)
        }
    }
    part(nil, [Valley.ridge], seconds: 10, from: 12)
    part(nil, [Valley.forest], seconds: 10)
    part(.atrium, Atrium.tour, seconds: 158)
    part(.rain, Rain.tour, seconds: 32)
    part(nil, Valley.cascade, seconds: 18, releaseAt: 7)
    part(nil, [Valley.ridge], seconds: 12)
} else {
    let engine = makeEngine(demo)
    let shots: [Shot]
    let delay: Float
    if let demo {
        shots = demo.tour
        delay = 0
    } else if args.contains("--forest") {
        shots = [Valley.forest]
        delay = 0
    } else if args.contains("--light") {
        shots = Valley.cascade
        delay = 7
    } else if args.contains("--fly") {
        shots = [Valley.approach]
        delay = 3
    } else {
        shots = []
        delay = 0
    }
    if args.contains("--play") {
        play(engine, start: demo?.tour.camera(0))
    } else if args.contains("--inspect") {
        inspect(engine, option("--ticks", 360))
    } else {
        movie(
            engine, shots, option("--frames", shots.last.map { Int($0.end * 30) } ?? 12), releaseTime: delay
        )
    }
}
