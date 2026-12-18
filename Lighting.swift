import Metal
import simd

private struct Frame {
    var camera, previous: Camera
    var jitter, priorJitter: SIMD2<Float>
    var number, sphereMesh, spotlight: UInt32
    var time: Float
}

final class Lighting {
    let direct, pigment, air, current: MTLTexture
    let surface, light, color: [MTLTexture]
    let last: MTLBuffer
    var number: UInt32 = 0
    private var previous: Frame?

    init(_ device: MTLDevice, _ output: MTLTexture, _ bytes: Int) {
        func texture(_ format: MTLPixelFormat, _ scale: Int = 1) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format,
                width: (output.width + scale - 1) / scale, height: (output.height + scale - 1) / scale,
                mipmapped: false)
            d.storageMode = .private
            d.usage = [.shaderRead, .shaderWrite]
            return device.makeTexture(descriptor: d)!
        }
        direct = texture(.rgba16Float)
        current = texture(.rgba8Unorm)
        air = texture(.rgba16Float, 8)
        pigment = texture(.rgba8Unorm)
        surface = [texture(.rgba16Float), texture(.rgba16Float)]
        light = [texture(.rgba16Float, 2), texture(.rgba16Float, 2)]
        color = [texture(.rgba8Unorm), texture(.rgba8Unorm)]
        last = device.makeBuffer(length: bytes, options: .storageModePrivate)!
    }

    // Cache the procedurally cut limestone and embroidery once per scene.
    // The same filtered surface is available to primary, bounce and reflection rays.
    static func finishes(_ cb: MTLCommandBuffer, _ kernel: MTLComputePipelineState) -> MTLTexture {
        let side = 2048
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        d.textureType = .type2DArray
        d.arrayLength = 2
        d.storageMode = .private
        d.usage = [.shaderRead, .shaderWrite]
        let result = cb.device.makeTexture(descriptor: d)!
        let e = cb.makeComputeCommandEncoder()!
        e.setComputePipelineState(kernel)
        e.setTexture(result, index: 0)
        // Each group shares a one-texel halo for the relief gradients.
        let groups = (side + 13) / 14
        e.dispatchThreadgroups(
            MTLSize(width: groups, height: groups, depth: d.arrayLength),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        e.endEncoding()
        let blit = cb.makeBlitCommandEncoder()!
        blit.generateMipmaps(for: result)
        blit.endEncoding()
        return result
    }

    func encode(_ engine: Engine, _ cb: MTLCommandBuffer, _ image: MTLTexture, _ camera: Camera) {
        let i = Int(number & 1)
        let prev = 1 - i
        let seq = SIMD2<Float>(0.75487766, 0.5698403) * Float(number % 128)
        var frame = Frame(
            camera: camera, previous: previous?.camera ?? camera,
            jitter: seq - floor(seq) - 0.5, priorJitter: previous?.jitter ?? .zero, number: number,
            sphereMesh: UInt32(engine.mesh + 1), spotlight: engine.spotlight ? 1 : 0,
            time: Float(engine.cloth?.tick ?? 0) * engine.params.dt)
        let e = engine.scene(cb)
        e.setBytes(&frame, length: MemoryLayout<Frame>.stride, index: 6)
        e.setBuffer(last, offset: 0, index: 7)
        e.setTexture(direct, index: 0)
        e.setTexture(surface[i], index: 1)
        e.setTexture(pigment, index: 2)
        e.setTexture(surface[prev], index: 3)
        e.setTexture(light[prev], index: 4)
        e.setTexture(light[i], index: 5)
        e.setTexture(color[prev], index: 6)
        e.setTexture(color[i], index: 7)
        e.setTexture(image, index: 8)
        func dispatch(_ p: MTLComputePipelineState, _ target: MTLTexture) {
            e.setComputePipelineState(p)
            e.dispatchThreads(
                MTLSize(width: target.width, height: target.height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        }
        e.setTexture(air, index: 9)
        if let finishes = engine.finishes { e.setTexture(finishes, index: 10) }
        e.setTexture(current, index: 11)
        dispatch(engine.draw, image)
        dispatch(engine.mist, air)
        dispatch(engine.bounce, light[i])
        dispatch(engine.resolve, image)
        dispatch(engine.reconstruct, image)
        if let heat = engine.heat { dispatch(heat, image) }
        e.endEncoding()
        let copy = cb.makeBlitCommandEncoder()!
        copy.copy(
            from: engine.instances, sourceOffset: 0, to: last, destinationOffset: 0, size: last.length)
        copy.endEncoding()
        previous = frame
        number &+= 1
    }
}
