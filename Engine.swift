import Foundation
import Metal
import simd

func logLine(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}
struct Body {
    var position: F
    var orientation = F(0, 0, 0, 1)
    var velocity = F.zero
    var spin = F.zero
    var stats = F.zero
    // Shape index relative to the first rigid mesh. The GPU uses the same
    // index for its local probe bank, material and inverse inertia.
    var shape: Int { Int(position.w) }
    var xyz: V { V(position.x, position.y, position.z) }
}
// Ball joint: body-local anchor in xyz, rigid instance index in w.
struct Joint {
    let a, b: F
}
struct Parameters {
    var count, grid: UInt32
    var dt: Float = 1 / 120
    var extent: Float = 1.48
}
struct Camera {
    var eye, forward, right, vertical: F
    init(from: V, to: V, lens: Float = 1.95) {
        let d = unit(to - from)
        let r = unit(cross(d, up))
        eye = F(from, 0)
        forward = F(d * lens, 0)
        right = F(r, 0)
        vertical = F(cross(r, d), 0)
    }
}
extension MTLDevice {
    func buffer<T>(_ items: [T]) -> MTLBuffer {
        items.withUnsafeBytes {
            makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)!
        }
    }
}
extension MTLComputeCommandEncoder {
    func dispatch(_ pipe: MTLComputePipelineState, _ count: Int) {
        setComputePipelineState(pipe)
        dispatchThreads(
            MTLSize(width: count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(
                width: min(pipe.maxTotalThreadsPerThreadgroup, 128), height: 1, depth: 1))
    }
}
extension MTLCommandBuffer {
    @discardableResult func finish() -> Double {
        commit()
        waitUntilCompleted()
        if let error { fatalError(error.localizedDescription) }
        return (gpuEndTime - gpuStartTime) * 1000
    }
}

final class Engine {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let vertices, offsets, instances, bodies, probes, hits, delta: MTLBuffer
    let shapes: [MTLAccelerationStructure]
    let world: MTLAccelerationStructure
    let worldDesc: MTLInstanceAccelerationStructureDescriptor
    let scratch: MTLBuffer
    let trace, solve, advance, draw, bounce, mist, resolve, reconstruct, grab: MTLComputePipelineState
    let heat: MTLComputePipelineState?
    let finishes: MTLTexture?
    var light: Lighting?
    var spotlight = false
    var cloth: Drapery?
    let bodyScale: Float
    let demo: Demo?
    let pick, counts: MTLBuffer
    let lanes = MTLSize(width: 128, height: 1, depth: 1)
    let windows: Windows
    let previousHits, joints, participants, fabricHits: MTLBuffer
    let jointCount: Int
    let capacity: Int
    var count: Int { Int(params.count) }
    private var nextThrow: Int
    var params: Parameters
    let mesh: Int
    let original: [Body]

    init(device d: MTLDevice, jungle: Jungle, release: [Body], grid: Int, extra: Int = 0) throws {
        device = d
        let q = d.makeCommandQueue()!
        queue = q
        demo = jungle.demo
        let court = jungle.curtains != nil
        bodyScale = court ? atriumScale : 1
        let files =
            ["Grove.metal", "Windows.metal"] + (court ? ["Drapery.metal", "Palace.metal"] : []) + [
                "Light.metal"
            ]
        let emitters = release.indices.prefix { Instance.mask($0, release[$0], jungle.demo) == 4 }.count
        let radius = jungle.demo == .atrium ? Atrium.globeRadius : bodyScale
        let header = """
            #define COURT \(court ? 1:0)
            #define BODY_SCALE \(bodyScale)f
            #define GLOBE_RADIUS \(radius)f
            #define LIGHT_COUNT \(emitters)

            """
        let source = try files.map { try String(contentsOfFile: $0, encoding: .utf8) }.joined(
            separator: "\n")
        let library = try d.makeLibrary(source: header + source, options: nil)
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            try d.makeComputePipelineState(function: library.makeFunction(name: name)!)
        }
        trace = try pipeline("contacts")
        solve = try pipeline("solve")
        advance = try pipeline("advance")
        heat = court ? try pipeline("heat") : nil
        draw = try pipeline("draw")
        bounce = try pipeline("bounce")
        mist = try pipeline("mist")
        resolve = try pipeline("resolve")
        reconstruct = try pipeline("reconstruct")
        grab = try pipeline("grab")
        pick = d.buffer([F.zero, F.zero])
        let shapeSampler = try pipeline("sampleShape")
        let compact = try pipeline("compact")
        let kinds = jungle.rigidCount
        counts = d.makeBuffer(length: kinds * 4, options: .storageModeShared)!
        capacity = release.count + extra
        let links = jungle.joints
        jointCount = links.count
        joints = links.isEmpty ? d.makeBuffer(length: 32)! : d.buffer(links)
        participants = d.makeBuffer(length: capacity * 4, options: .storageModePrivate)!
        fabricHits = d.makeBuffer(length: (1 + capacity * 8) * 4, options: .storageModePrivate)!
        nextThrow = release.count
        original = release
        params = Parameters(count: UInt32(release.count), grid: UInt32(grid))
        let index = jungle.meshes.count - kinds
        mesh = index
        var inst = release.enumerated().map { Instance.rigid(index, $0.element, $0.offset, jungle.demo) }
        inst += Array(repeating: Instance.hidden(index), count: extra)
        // One hierarchy for every ray. Only the leading instances move.
        instances = d.buffer(inst + jungle.instances)
        bodies = d.buffer(release + Array(repeating: Body(position: .zero), count: extra))
        probes = d.makeBuffer(length: kinds * 12 * grid * grid * 32, options: .storageModeShared)!
        hits = d.makeBuffer(length: capacity * 8 * 48, options: .storageModeShared)!
        previousHits = d.makeBuffer(length: hits.length, options: .storageModeShared)!
        delta = d.makeBuffer(length: capacity * 24, options: .storageModeShared)!
        var base = [UInt32]()
        var all = [F]()
        for m in jungle.meshes {
            base.append(UInt32(all.count))
            all += m.vertices
        }
        let vertexBuffer = d.buffer(all)
        vertices = vertexBuffer
        offsets = d.buffer(base)
        let build = q.makeCommandBuffer()!
        finishes = court ? try Lighting.finishes(build, pipeline("carve")) : nil
        func make(_ desc: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
            let sizes = d.accelerationStructureSizes(descriptor: desc)
            let storage = d.makeAccelerationStructure(size: sizes.accelerationStructureSize)!
            let tmp = d.makeBuffer(
                length: max(256, sizes.buildScratchBufferSize), options: .storageModePrivate)!
            let enc = build.makeAccelerationStructureCommandEncoder()!
            enc.build(
                accelerationStructure: storage, descriptor: desc, scratchBuffer: tmp, scratchBufferOffset: 0
            )
            enc.endEncoding()
            return storage
        }
        var fabricDesc: MTLPrimitiveAccelerationStructureDescriptor?
        let blas = jungle.meshes.enumerated().map { id, m in
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = vertexBuffer
            g.vertexBufferOffset = Int(base[id]) * 16
            g.vertexStride = 16
            g.triangleCount = m.vertices.count / 3
            g.opaque = true
            let desc = MTLPrimitiveAccelerationStructureDescriptor()
            desc.geometryDescriptors = [g]
            if court && id == 1 {
                desc.usage = .refit
                fabricDesc = desc
            }
            return make(desc)
        }
        shapes = blas
        if let fabricDesc, let fabric = jungle.curtains {
            cloth = try Drapery(d, library, fabric, fabricDesc, blas[1])
        }
        let desc = MTLInstanceAccelerationStructureDescriptor()
        desc.instanceCount = instances.length / MemoryLayout<Instance>.stride
        desc.instanceDescriptorBuffer = instances
        desc.instancedAccelerationStructures = blas
        desc.usage = .refit
        worldDesc = desc
        world = make(desc)
        let sizes = d.accelerationStructureSizes(descriptor: desc)
        scratch = d.makeBuffer(
            length: max(256, sizes.refitScratchBufferSize, sizes.buildScratchBufferSize),
            options: .storageModePrivate)!
        let e = build.makeComputeCommandEncoder()!
        for shape in 0..<kinds {
            e.setAccelerationStructure(blas[index + shape], bufferIndex: 0)
            e.setBuffer(probes, offset: shape * 12 * grid * grid * 32, index: 1)
            var local = params
            local.extent = shape == 4 ? radius * 1.01 : [1.48, 1.01, 1.01, 3.8][shape] * bodyScale
            e.setBytes(&local, length: 16, index: 2)
            e.dispatch(shapeSampler, grid * grid * 6)
        }
        e.setComputePipelineState(compact)
        e.setBuffer(probes, offset: 0, index: 0)
        e.setBuffer(counts, offset: 0, index: 1)
        e.dispatchThreadgroups(
            MTLSize(width: kinds, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: compact.threadExecutionWidth, height: 1, depth: 1))
        e.endEncoding()
        let ms = build.finish()
        windows = try Windows(d, library, jungle, capacity, grid, counts, probes)
        let total =
            (jungle.instances + inst.prefix(release.count)).reduce(0) {
                $0 + jungle.meshes[Int($1.mesh)].vertices.count / 3
            }
        logLine(
            "\(d.name) | \(total) instanced triangles, \(all.count/3) unique, \(release.count) bodies | \(6*grid*grid) chord casts per shape at load | build \(Int(ms)) ms"
        )
    }

    func read() -> [Body] {
        Array(
            UnsafeBufferPointer(start: bodies.contents().assumingMemoryBound(to: Body.self), count: count)
        )
    }
    func reset(_ state: [Body]) {
        precondition(state.count == original.count)
        nextThrow = state.count
        params.count = UInt32(state.count)
        // Called only between runs, after outstanding frames finish.
        state.withUnsafeBytes {
            bodies.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
        memset(pick.contents(), 0, pick.length)
        memset(windows.anchors.contents(), 0, windows.anchors.length)
        memset(previousHits.contents(), 0, previousHits.length)
        light?.number = 0
        let out = instances.contents().assumingMemoryBound(to: Instance.self)
        for i in state.indices {
            out[i] = Instance.rigid(mesh, state[i], i, demo)
        }
        for i in count..<capacity { out[i] = Instance.hidden(mesh) }
        let cb = queue.makeCommandBuffer()!
        cloth?.reset()
        cloth?.update(self, cb, reset: true)
        rebuild(cb)
        cb.finish()
    }

    // Only insertion can change the mesh or mask of a slot. Rebuild the
    // instance level then; motion still refits it. Never rebuild a mesh.
    func rebuild(_ cb: MTLCommandBuffer) {
        let enc = cb.makeAccelerationStructureCommandEncoder()!
        enc.build(
            accelerationStructure: world, descriptor: worldDesc, scratchBuffer: scratch,
            scratchBufferOffset: 0)
        enc.endEncoding()
    }
    func toss(_ cb: MTLCommandBuffer, _ camera: Camera, _ kind: ThrowKind) {
        let id = nextThrow
        precondition(id < capacity)
        nextThrow = id + 1 == capacity ? original.count : id + 1
        params.count = max(params.count, UInt32(id + 1))
        let body = kind.body(camera, scale: bodyScale)
        var ins = Instance(mesh + body.shape, body.xyz)
        ins.mask = kind.glass ? 2 : 1
        // Queue the writes after prior frames instead of mutating in-flight state.
        let copy = cb.makeBlitCommandEncoder()!
        func upload<T>(_ value: T, _ dst: MTLBuffer) {
            let stride = MemoryLayout<T>.stride
            copy.copy(
                from: device.buffer([value]), sourceOffset: 0, to: dst, destinationOffset: id * stride,
                size: stride)
        }
        // A recycled slot has a new identity on both sides of any old contact.
        if count == capacity {
            copy.fill(buffer: previousHits, range: 0..<previousHits.length, value: 0)
        }
        upload(body, bodies)
        upload(ins, instances)
        copy.fill(buffer: pick, range: 0..<pick.length, value: 0)
        copy.endEncoding()
        rebuild(cb)
    }
    func refit(_ cb: MTLCommandBuffer) {
        let e = cb.makeAccelerationStructureCommandEncoder()!
        e.refit(
            sourceAccelerationStructure: world, descriptor: worldDesc,
            destinationAccelerationStructure: nil,
            scratchBuffer: scratch, scratchBufferOffset: 0)
        e.endEncoding()
    }
    func scene(_ cb: MTLCommandBuffer) -> MTLComputeCommandEncoder {
        let e = cb.makeComputeCommandEncoder()!
        for b in shapes { e.useResource(b, usage: .read) }
        e.setAccelerationStructure(world, bufferIndex: 0)
        e.setBuffer(instances, offset: 0, index: 3)
        e.setBuffer(vertices, offset: 0, index: 4)
        e.setBuffer(offsets, offset: 0, index: 5)
        return e
    }
    func detect(_ cb: MTLCommandBuffer) {
        windows.encode(self, cb)
        traceContacts(cb, trace, hits)
    }
    func traceContacts(
        _ cb: MTLCommandBuffer, _ kernel: MTLComputePipelineState, _ output: MTLBuffer, offset: Int = 0
    ) {
        let e = scene(cb)
        e.setBuffer(windows.active, offset: 0, index: 11)
        e.setBuffer(windows.totals, offset: 0, index: 12)
        e.setBuffer(bodies, offset: 0, index: 6)
        e.setBuffer(probes, offset: 0, index: 7)
        e.setBuffer(output, offset: offset, index: 8)
        e.setBytes(&params, length: 16, index: 9)
        e.setBuffer(counts, offset: 0, index: 10)
        e.setComputePipelineState(kernel)
        e.dispatchThreadgroups(
            MTLSize(width: count, height: 1, depth: 1),
            threadsPerThreadgroup: lanes)
        e.endEncoding()
    }
    func drag(_ cb: MTLCommandBuffer, _ eye: V, _ aim: V, _ held: Bool) {
        let e = scene(cb)
        e.setBuffer(bodies, offset: 0, index: 2)
        e.setBytes(&params, length: 16, index: 1)
        e.setBuffer(pick, offset: 0, index: 3)
        var input = (F(eye, held ? 1 : 0), F(aim, params.dt))
        e.setBytes(&input, length: 32, index: 4)
        e.dispatch(grab, 1)
        e.endEncoding()
    }
    func step(_ cb: MTLCommandBuffer) {
        detect(cb)
        integrate(cb)
    }
    func integrate(_ cb: MTLCommandBuffer) {
        let e = cb.makeComputeCommandEncoder()!
        e.setBuffer(bodies, offset: 0, index: 0)
        e.setBuffer(delta, offset: 0, index: 2)
        e.setBytes(&params, length: 16, index: 4)
        e.setBuffer(previousHits, offset: 0, index: 6)
        e.setBuffer(joints, offset: 0, index: 7)
        e.setBuffer(participants, offset: 0, index: 8)
        e.setBuffer(fabricHits, offset: 0, index: 9)
        for pass in 0..<8 {
            var first: UInt32 = pass == 0 ? 1 : 0
            e.setBytes(&first, length: 4, index: 5)
            e.setBuffer(hits, offset: 0, index: 1)
            e.setBytes(&params, length: 16, index: 3)
            e.dispatch(solve, count * 8 + jointCount)
            e.setBuffer(instances, offset: 0, index: 1)
            e.setBuffer(hits, offset: 0, index: 3)
            var last: UInt32 = pass == 7 ? 1 : 0
            e.setBytes(&last, length: 4, index: 5)
            e.dispatch(advance, count)
        }
        e.endEncoding()
        cloth?.update(self, cb)
        refit(cb)
    }
    func render(_ cb: MTLCommandBuffer, _ image: MTLTexture, _ camera: Camera) {
        if light?.direct.width != image.width || light?.direct.height != image.height {
            light = Lighting(device, image, capacity * MemoryLayout<Instance>.stride)
        }
        light!.encode(self, cb, image, camera)
    }
}
