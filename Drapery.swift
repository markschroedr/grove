import Metal
import simd

private let side = 65

extension Mesh {
    // Pack the warp, weft and dye in the fourth vertex channel. The three
    // positions remain the same for shading, ray tracing and impulses.
    fileprivate mutating func textile(_ width: Int, _ height: Int, _ dye: Int, _ point: (Float, Float) -> V)
    {
        var nodes = [F]()
        nodes.reserveCapacity(width * height)
        for j in 0..<height {
            for i in 0..<width {
                let u = Float(i) / Float(width - 1)
                let v = Float(j) / Float(height - 1)
                let packed = (dye + 1) * 1_048_576 + Int(u * 1023 + 0.5) * 1024 + Int(v * 1023 + 0.5)
                nodes.append(F(point(u, v), -Float(packed)))
            }
        }
        for j in 0..<(height - 1) {
            for i in 0..<(width - 1) {
                let k = j * width + i
                vertices += [
                    nodes[k], nodes[k + 1], nodes[k + width + 1], nodes[k], nodes[k + width + 1],
                    nodes[k + width],
                ]
            }
        }
    }

    mutating func swag(_ base: V, _ out: V, _ dye: Int) {
        textile(81, 31, dye) { u, v in
            let a = sin(Float.pi * u)
            let fall = (0.12 + 1.21 * v) * a + 0.18 * v
            let folds = 0.043 * sin(2.6 * tau * v + 3.2 * a) + 0.029 * cos(7 * tau * u + v) * (1 - a)
            return base + V(0, -fall, (u - 0.5) * (4.83 - 0.22 * v)) + out * (0.17 + folds + 0.25 * a * v)
        }
    }
}

struct Curtains {
    var mesh = Mesh()
    var rest = [F]()
    init() {
        for s: Float in [-1, 1] {
            for i in -1...1 {
                let dye = 1 + i * Int(s)
                let anchor = V(s * 3.24, 4.86, 5 * Float(i))
                let panel: (Float, Float) -> V = { u, v in
                    let bias = sin(11 * u + 3.7 * v) + 0.54 * sin(26 * u - 4.6 * v)
                    let a = tau * (u * 7.5 + 0.096 * bias + 0.13 * v)
                    let fold = (0.08 + 0.04 * v + 0.031 * sin(18 * u + v)) * cos(a)
                    let depth =
                        fold + 0.016 * sin(2 * a + v) + 0.108 * v * bias + 0.025 * v * sin(29 * u + 9 * v)
                    let drape =
                        4.69 * v + 0.036 * sin(a) * v + 0.092 * sin(u * Float.pi) * v + 0.023 * v * bias
                    return anchor + V(depth * s, -drape, (u - 0.5) * (4.02 + 0.22 * v))
                }
                mesh.textile(side, side, dye, panel)
                for j in 0..<side {
                    for k in 0..<side {
                        let u = Float(k) / Float(side - 1)
                        let v = Float(j) / Float(side - 1)
                        rest.append(F(panel(u, v), v))
                    }
                }
            }
        }
    }
}

// One refittable mesh for the six curtains. The rigid masonry and the
// smaller balcony swags stay immutable.
final class Drapery {
    let move, weave: MTLComputePipelineState
    let nodes, state: MTLBuffer
    let mesh: MTLPrimitiveAccelerationStructureDescriptor
    let shape: MTLAccelerationStructure
    let scratch: MTLBuffer
    let count: Int
    var tick: UInt32 = 0
    init(
        _ device: MTLDevice, _ library: MTLLibrary, _ cloth: Curtains,
        _ geometry: MTLPrimitiveAccelerationStructureDescriptor, _ structure: MTLAccelerationStructure
    ) throws {
        count = cloth.rest.count
        mesh = geometry
        shape = structure
        nodes = device.buffer(cloth.rest)
        state = device.makeBuffer(
            length: count * 4 * MemoryLayout<F>.stride, options: .storageModeShared)!
        move = try device.makeComputePipelineState(function: library.makeFunction(name: "billow")!)
        weave = try device.makeComputePipelineState(function: library.makeFunction(name: "weave")!)
        scratch = device.makeBuffer(
            length: max(
                256, device.accelerationStructureSizes(descriptor: geometry).refitScratchBufferSize),
            options: .storageModePrivate)!
    }
    func reset() {
        tick = 0
        memset(state.contents(), 0, state.length)
    }
    func update(_ engine: Engine, _ cb: MTLCommandBuffer, reset: Bool = false) {
        let e = cb.makeComputeCommandEncoder()!
        let bytes = state.length / 2
        let dest = Int(tick & 1) * bytes
        var info = SIMD4<UInt32>(UInt32(side), engine.params.dt.bitPattern, tick, 0)
        e.setBytes(&info, length: 16, index: 0)
        e.setBuffer(nodes, offset: 0, index: 1)
        e.setBuffer(state, offset: bytes - dest, index: 2)
        e.setBuffer(state, offset: dest, index: 3)
        e.setBuffer(engine.hits, offset: 0, index: 4)
        e.setBuffer(engine.fabricHits, offset: 0, index: 5)
        e.setBuffer(engine.vertices, offset: 0, index: 6)
        e.setBuffer(engine.offsets, offset: 0, index: 7)
        if !reset {
            e.dispatch(move, count)
            tick &+= 1
        }
        e.dispatch(weave, (side - 1) * (side - 1) * (count / (side * side)))
        e.endEncoding()
        let enc = cb.makeAccelerationStructureCommandEncoder()!
        enc.refit(
            sourceAccelerationStructure: shape, descriptor: mesh, destinationAccelerationStructure: nil,
            scratchBuffer: scratch, scratchBufferOffset: 0)
        enc.endEncoding()
    }
}
