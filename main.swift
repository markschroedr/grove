import Foundation
import MetalKit
import simd

let args = CommandLine.arguments
func option(_ key: String, _ fallback: Int) -> Int {
    guard let i = args.firstIndex(of: key), i + 1 < args.count else { return fallback }
    return Int(args[i + 1])!
}
let n = option("--bodies", 48)
let detail = option("--detail", 4)
let trees = option("--trees", 10000)
let grid = option("--grid", 48)
precondition(n > 0 && detail > 0 && grid > 0 && trees >= 0)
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
        fatalError("Choose --demo atrium, rain, breakshot, vortex or steps")
    }
    return d
}()
let device = MTLCreateSystemDefaultDevice()!
let engine = try Engine(
    device: device, jungle: Jungle(count: trees, detail: detail, demo: demo),
    release: demo?.release(count: args.contains("--bodies") ? n : nil) ?? release(n),
    grid: grid, extra: demo != nil || args.contains("--play") ? 48 : 0)

func still(_ p: V = V(7, 5, 10)) -> Camera { Camera(from: p, to: V(0, 2.4, 0)) }

func inspect(_ frames: Int) {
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
func smooth(_ lo: Float, _ hi: Float, _ x: Float) -> Float {
    let v = min(1, max(0, (x - lo) / (hi - lo)))
    return v * v * (3 - 2 * v)
}
func movie(_ frames: Int) {
    let w = option("--width", 1920)
    let h = w * 9 / 16
    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    desc.usage = [.shaderWrite]
    desc.storageMode = .shared
    let image = device.makeTexture(descriptor: desc)!
    let save = args.contains("--save")
    let fly = args.contains("--fly")
    let showcase = args.contains("--light")
    let forest = args.contains("--forest")
    var gpu = [Double]()
    var wall = [Double]()
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    for frame in 0..<frames {
        autoreleasepool {
            let start = CACurrentMediaTime()
            let cb = engine.queue.makeCommandBuffer()!
            let t = Float(frame) / 30
            let frozen = args.contains("--frozen") || (fly && frame < 90) || (showcase && frame < 96)
            let camera: Camera
            if let demo {
                camera = demo.camera(t)
                engine.spotlight = demo == .atrium && (23..<30).contains(t)
                if !frozen, let kind = demo.toss(at: frame) { engine.toss(cb, camera, kind) }
            } else if forest {
                let a = smooth(0, 6, t)
                let eye = V(-8.1 - 3.6 * a, 1.69 + 2.3 * a, 2.1 + 4.4 * a)
                camera = Camera(from: eye, to: eye + V(-1, 0.21 + 0.64 * a, 0.48), lens: 1.77)
            } else if showcase {
                // Skim the spheres, pull back for the drop and arc around the pile.
                let a = smooth(0, 3.25, t)
                let b = smooth(2.8, 5.1, t)
                let c = smooth(4.8, 11, t)
                let eye = V(
                    -3.3 + 6.7 * a + 2.2 * b - 11 * c, 1.45 + 5.95 * a - 3.4 * b + 1.7 * c,
                    7.45 - 3 * a + 7.15 * b + 2.5 * c)
                let target = V(
                    -1.51 + 2.54 * a - 0.23 * b, 1.05 + 4.95 * a - 4.7 * smooth(3.35, 4.92, t),
                    4.2 - 4.2 * a + 1.6 * c)
                camera = Camera(from: eye, to: target, lens: 1.88 + 0.55 * a - 0.55 * b)
            } else if fly {
                let f = max(0, 1 - t / 3)
                let eye = V(6 + 30 * f * f, 4.7 + 62 * f * f, 9 + 90 * f * f)
                camera = Camera(from: eye, to: V(0, 2.3 + 6 * f, -15 * f))
            } else {
                camera = still()
            }
            if !frozen { for _ in 0..<4 { engine.step(cb) } }
            engine.render(cb, image, camera)
            let ms = cb.finish()
            if frame >= min(3, frames - 1) {
                gpu.append(ms)
                wall.append((CACurrentMediaTime() - start) * 1000)
            }
            if save {
                image.getBytes(
                    &bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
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
if args.contains("--play") {
    play(engine, start: demo?.camera(0))
} else if args.contains("--inspect") {
    inspect(option("--ticks", 360))
} else {
    movie(option("--frames", demo == nil ? 12 : (demo == .atrium ? Atrium.frames : 450)))
}
