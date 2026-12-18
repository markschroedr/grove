import Foundation
import Metal
import simd

private func timed(_ e: Engine, _ work: (MTLCommandBuffer) -> Void) -> Double {
    let cb = e.queue.makeCommandBuffer()!
    work(cb)
    return cb.finish()
}

// Compile the production contact kernel with only the enumeration loop changed.
// SWEEP=1 visits every probe; SWEEP=2 skips bodies with no broad-phase candidate.
private struct Controls {
    let all, body: MTLComputePipelineState

    init(_ device: MTLDevice) throws {
        let source = try String(contentsOfFile: "Grove.metal", encoding: .utf8)
        func pipeline(_ mode: Int) throws -> MTLComputePipelineState {
            let header = """
                #define COURT 1
                #define GLOBE_RADIUS \(atriumScale)f
                #define BODY_SCALE \(atriumScale)f
                #define SWEEP \(mode)

                """
            let lib = try device.makeLibrary(source: header + source, options: nil)
            return try device.makeComputePipelineState(function: lib.makeFunction(name: "contacts")!)
        }
        all = try pipeline(1)
        body = try pipeline(2)
    }
}

private struct Sample {
    let localMS, bodyMS, allMS: Double
    let localRays, bodyRays, allRays: Int

    init(_ e: Engine, _ controls: Controls, _ scratch: MTLBuffer, _ tick: Int) {
        let bytes = e.hits.length
        func sweep(_ pipeline: MTLComputePipelineState, _ offset: Int) -> Double {
            timed(e) { e.traceContacts($0, pipeline, scratch, offset: offset) }
        }
        // The gated sweep consumes this tick's candidate counts. Alternate the
        // unfiltered sweep around the pair. Only production contacts advance time.
        let first = tick.isMultiple(of: 2)
        let before = first ? sweep(controls.all, 0) : 0
        localMS = timed(e, e.detect)
        bodyMS = sweep(controls.body, bytes)
        allMS = first ? before : sweep(controls.all, 0)
        for offset in [0, bytes] {
            precondition(
                memcmp(e.hits.contents(), scratch.contents() + offset, bytes) == 0,
                "Contact mismatch at tick \(tick), offset \(offset)")
        }
        let counts = e.counts.contents().assumingMemoryBound(to: UInt32.self)
        let totals = e.windows.totals.contents().assumingMemoryBound(to: SIMD4<UInt32>.self)
        var local = 0
        var body = 0
        var all = 0
        for (i, b) in e.original.enumerated() {
            let n = Int(counts[b.shape])
            local += Int(totals[i].x)
            if totals[i].w > 0 { body += n }
            all += n
        }
        localRays = local
        bodyRays = body
        allRays = all
    }
}

private func report(_ label: String, _ rows: ArraySlice<Sample>) {
    func times(_ key: KeyPath<Sample, Double>) -> String {
        let ms = rows.map { $0[keyPath: key] }.sorted()
        let mean = ms.reduce(0, +) / Double(ms.count)
        return String(format: "%.3f / %.3f / %.3f", mean, ms[ms.count / 2], ms[ms.count * 95 / 100])
    }
    func rays(_ key: KeyPath<Sample, Int>) -> Int {
        rows.reduce(0) { $0 + $1[keyPath: key] } / rows.count
    }
    print(
        "\(label) | \(rays(\.allRays)) \(rays(\.bodyRays)) \(rays(\.localRays)) | \(times(\.allMS)) | \(times(\.bodyMS)) | \(times(\.localMS))"
    )
}

// Two perpendicular rings centred along X. In their common axial section
// through the centres the solids overlap for 1.56 < separation < 2.92 m.
// Elsewhere an intersection requires |y|, |z| <= 0.29 and radial distance
// >= 0.78*cos(pi/256), hence 0.72 < |local x| <= 1.46 for both rings.
// This rules out intersections throughout the 0.80...1.40 m control.
private func linkedRings(_ device: MTLDevice) throws {
    let world = Jungle(count: 0, detail: 4)
    for (name, start, step, count) in [
        ("clear", 0.80, 0.01, 61), ("overlap", 1.60, 0.01, 132),
        ("1-9 mm", 2.911, 0.001, 9), ("0.1-0.9 mm", 2.9191, 0.0001, 9),
    ] {
        var bodies = [Body]()
        for i in 0..<count {
            // Above all terrain, 6 m between pairs (maximum pair span < 6 m).
            let p = V(0, 100, Float(i % 12) * 6) + V(Float(i / 12) * 6, 0, 0)
            let q = p + V(Float(start + Double(i) * step), 0, 0)
            bodies.append(Body(position: F(p, 0)))
            var ring = Body(position: F(q, 0))
            ring.orientation = simd_quatf(angle: .pi / 2, axis: V(1, 0, 0)).vector
            bodies.append(ring)
        }
        let e = try Engine(device: device, jungle: world, release: bodies, grid: 48)
        _ = timed(e, e.detect)
        let records = e.hits.contents().assumingMemoryBound(to: F.self)
        var found = 0
        for i in 0..<count {
            let base = i * 16
            if (base..<(base + 16)).contains(where: { slot in
                let other = (slot / 8) ^ 1
                return records[3 * slot + 1].w > 0 && records[3 * slot].w == Float(other)
            }) {
                found += 1
            }
        }
        print("Linked pairs, \(name): \(found)/\(count) report contact")
    }
}

func benchmark(_ device: MTLDevice) throws {
    print(
        "\(device.name) | grid 48 | detection only | all, body, local: mean rays, then GPU mean / p50 / p95 ms"
    )
    let controls = try Controls(device)
    let scene = Jungle(count: 0, detail: 4, demo: .rain)
    let e = try Engine(device: device, jungle: scene, release: Rain.drop(384), grid: 48)
    let scratch = device.makeBuffer(length: e.hits.length * 2, options: .storageModeShared)!
    for i in 0..<6 { _ = Sample(e, controls, scratch, i) }
    e.reset(e.original)
    var rows = [Sample]()
    var poses = [[Body]]()
    for tick in 0..<720 {
        autoreleasepool {
            if tick >= 60 && tick < 180 && tick % 3 == 0 { poses.append(e.read()) }
            rows.append(Sample(e, controls, scratch, tick))
            _ = timed(e, e.integrate)
        }
    }
    print("All three contact buffers matched on \(rows.count) live ticks.")
    report("0-6 s", rows[...])
    report("0-0.5 s", rows[..<60])
    report("0.5-1.5 s", rows[60..<180])
    report("1.5-6 s", rows[180...])

    // Replay the exact same impact transforms at each tessellation. Rebuild
    // masks from scratch; exclude resetting the poses and rebuilding the BVH.
    for detail in [1, 4, 12] {
        try autoreleasepool {
            let world = Jungle(count: 0, detail: detail, demo: .rain)
            let trial = try Engine(device: device, jungle: world, release: poses[0], grid: 48)
            var replay = [Sample]()
            for (i, pose) in poses.enumerated() {
                trial.reset(pose)
                replay.append(Sample(trial, controls, scratch, i))
            }
            report("\(world.meshes[trial.mesh].vertices.count/3) triangles/ring", replay[...])
        }
    }
    // Same one-second impact; only increase the population outside the pile.
    for count in [389, 8192, 35000] {
        try autoreleasepool {
            var bodies = poses[20]
            for i in bodies.count..<count {
                let p = V(Float(i % 36), Float(i / 36 % 36), Float(i / 1296)) * 1.02 + V(-16, 21, 30)
                var b = Body(position: F(p, 0))
                b.velocity = F(0.7, -1.7, -0.5, 0)
                b.spin = F(1, 2, -1, 0)
                bodies.append(b)
            }
            let trial = try Engine(device: device, jungle: scene, release: bodies, grid: 48)
            let ref = device.makeBuffer(length: trial.hits.length * 2, options: .storageModeShared)!
            var cold = [Sample]()
            for i in 0..<22 {
                autoreleasepool {
                    trial.reset(bodies)
                    let sample = Sample(trial, controls, ref, i)
                    if i >= 2 { cold.append(sample) }
                }
            }
            report("\(count) bodies", cold[...])
        }
    }
    try linkedRings(device)
}
