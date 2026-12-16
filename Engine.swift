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
    var xyz: V { V(position.x, position.y, position.z) }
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
    let vertices, offsets, fixed, mobile, bodies, probes, hits, delta: MTLBuffer
    let shapes: [MTLAccelerationStructure]
    let world, moving: MTLAccelerationStructure
    let movingDesc: MTLInstanceAccelerationStructureDescriptor
    let scratch: MTLBuffer
    let trace, solve, advance, draw, grab: MTLComputePipelineState
    let pick: MTLBuffer
    let count: Int
    var params: Parameters
    let mesh: Int
    let original: [Body]

    init(device d: MTLDevice, jungle: Jungle, release: [Body], grid: Int) throws {
        precondition(d.supportsRaytracing)
        device = d
        let q = d.makeCommandQueue()!
        queue = q
        let library = try d.makeLibrary(
            source: String(contentsOfFile: "Grove.metal", encoding: .utf8), options: nil)
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            try d.makeComputePipelineState(function: library.makeFunction(name: name)!)
        }
        trace = try pipeline("contacts")
        solve = try pipeline("solve")
        advance = try pipeline("advance")
        draw = try pipeline("draw")
        grab = try pipeline("grab")
        pick = d.buffer([F.zero, F.zero])
        let shapeSampler = try pipeline("sampleShape")
        count = release.count
        original = release
        params = Parameters(count: UInt32(release.count), grid: UInt32(grid))
        let index = jungle.meshes.count - 1
        mesh = index
        let inst = release.map { Instance(index, $0.xyz) }
        fixed = d.buffer(jungle.instances)
        mobile = d.buffer(inst)
        bodies = d.buffer(release)
        probes = d.makeBuffer(length: 12 * grid * grid * 32, options: .storageModePrivate)!
        hits = d.makeBuffer(length: count * 8 * 48, options: .storageModeShared)!
        delta = d.makeBuffer(length: count * 24, options: .storageModeShared)!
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
        func make(_ desc: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
            let sizes = d.accelerationStructureSizes(descriptor: desc)
            let storage = d.makeAccelerationStructure(size: sizes.accelerationStructureSize)!
            let tmp = d.makeBuffer(
                length: max(256, sizes.buildScratchBufferSize), options: .storageModePrivate)!
            let enc = build.makeAccelerationStructureCommandEncoder()!
            enc.build(
                accelerationStructure: storage, descriptor: desc, scratchBuffer: tmp, scratchBufferOffset: 0)
            enc.endEncoding()
            return storage
        }
        let blas = jungle.meshes.enumerated().map { id, m in
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = vertexBuffer
            g.vertexBufferOffset = Int(base[id]) * 16
            g.vertexStride = 16
            g.triangleCount = m.vertices.count / 3
            g.opaque = true
            let desc = MTLPrimitiveAccelerationStructureDescriptor()
            desc.geometryDescriptors = [g]
            return make(desc)
        }
        shapes = blas
        func top(_ instances: MTLBuffer) -> MTLInstanceAccelerationStructureDescriptor {
            let desc = MTLInstanceAccelerationStructureDescriptor()
            desc.instanceCount = instances.length / 64
            desc.instanceDescriptorBuffer = instances
            desc.instancedAccelerationStructures = blas
            return desc
        }
        world = make(top(fixed))
        let desc = top(mobile)
        desc.usage = .refit
        movingDesc = desc
        moving = make(desc)
        scratch = d.makeBuffer(
            length: max(256, d.accelerationStructureSizes(descriptor: desc).refitScratchBufferSize),
            options: .storageModePrivate)!
        let e = build.makeComputeCommandEncoder()!
        e.setAccelerationStructure(blas[index], bufferIndex: 0)
        e.setBuffer(probes, offset: 0, index: 1)
        e.setBytes(&params, length: 16, index: 2)
        e.dispatch(shapeSampler, grid * grid * 6)
        e.endEncoding()
        let ms = build.finish()
        let total =
            jungle.instances.reduce(0) { $0 + jungle.meshes[Int($1.mesh)].vertices.count / 3 } + count
            * jungle.meshes[index].vertices.count / 3
        logLine(
            "\(d.name) | \(total) instanced triangles, \(all.count/3) unique, \(jungle.meshes[index].vertices.count/3) per body | \(release.count) bodies × \(6*grid*grid) chord casts at load | build \(Int(ms)) ms"
        )
    }

    func read() -> [Body] {
        Array(UnsafeBufferPointer(start: bodies.contents().assumingMemoryBound(to: Body.self), count: count))
    }
    func reset(_ state: [Body]) {
        precondition(state.count == count)
        // Called only between runs, after outstanding frames finish.
        state.withUnsafeBytes { bodies.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        memset(pick.contents(), 0, pick.length)
        let out = mobile.contents().assumingMemoryBound(to: Instance.self)
        for i in state.indices {
            let b = state[i]
            let q = simd_quatf(vector: b.orientation)
            var ins = Instance(mesh, b.xyz)
            let x = q.act(V(1, 0, 0))
            let y = q.act(up)
            let z = q.act(V(0, 0, 1))
            ins.a = F(x, y.x)
            ins.b = F(y.y, y.z, z.x, z.y)
            ins.c.x = z.z
            out[i] = ins
        }
        let cb = queue.makeCommandBuffer()!
        refit(cb)
        cb.finish()
    }
    func refit(_ cb: MTLCommandBuffer) {
        let e = cb.makeAccelerationStructureCommandEncoder()!
        e.refit(
            sourceAccelerationStructure: moving, descriptor: movingDesc, destinationAccelerationStructure: nil,
            scratchBuffer: scratch, scratchBufferOffset: 0)
        e.endEncoding()
    }
    func scene(_ cb: MTLCommandBuffer) -> MTLComputeCommandEncoder {
        let e = cb.makeComputeCommandEncoder()!
        for b in shapes { e.useResource(b, usage: .read) }
        e.setAccelerationStructure(world, bufferIndex: 0)
        e.setAccelerationStructure(moving, bufferIndex: 1)
        e.setBuffer(fixed, offset: 0, index: 2)
        e.setBuffer(mobile, offset: 0, index: 3)
        e.setBuffer(vertices, offset: 0, index: 4)
        e.setBuffer(offsets, offset: 0, index: 5)
        return e
    }
    func detect(_ cb: MTLCommandBuffer) {
        let e = scene(cb)
        e.setBuffer(bodies, offset: 0, index: 6)
        e.setBuffer(probes, offset: 0, index: 7)
        e.setBuffer(hits, offset: 0, index: 8)
        e.setBytes(&params, length: 16, index: 9)
        e.setComputePipelineState(trace)
        e.dispatchThreadgroups(
            MTLSize(width: count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
        e.endEncoding()
    }
    func drag(_ cb: MTLCommandBuffer, _ eye: V, _ aim: V, _ held: Bool) {
        let e = scene(cb)
        e.setBuffer(bodies, offset: 0, index: 2)
        e.setBuffer(pick, offset: 0, index: 3)
        var input = (F(eye, held ? 1 : 0), F(aim, params.dt))
        e.setBytes(&input, length: 32, index: 4)
        e.dispatch(grab, 1)
        e.endEncoding()
    }
    func step(_ cb: MTLCommandBuffer) {
        detect(cb)
        let e = cb.makeComputeCommandEncoder()!
        e.setBuffer(bodies, offset: 0, index: 0)
        e.setBuffer(delta, offset: 0, index: 2)
        e.setBytes(&params, length: 16, index: 4)
        for pass in 0..<8 {
            e.setBuffer(hits, offset: 0, index: 1)
            e.setBytes(&params, length: 16, index: 3)
            e.dispatch(solve, count * 8)
            e.setBuffer(mobile, offset: 0, index: 1)
            e.setBuffer(hits, offset: 0, index: 3)
            var last: UInt32 = pass == 7 ? 1 : 0
            e.setBytes(&last, length: 4, index: 5)
            e.dispatch(advance, count)
        }
        e.endEncoding()
        refit(cb)
    }
    func render(_ cb: MTLCommandBuffer, _ image: MTLTexture, _ camera: Camera) {
        let e = scene(cb)
        var c = camera
        e.setBytes(&c, length: 64, index: 6)
        e.setTexture(image, index: 0)
        e.setComputePipelineState(draw)
        e.dispatchThreads(
            MTLSize(width: image.width, height: image.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        e.endEncoding()
    }
}
