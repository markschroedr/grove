import Metal
import simd

// A stackless index over static surface bounds. Terrain and masonry get
// local leaves. Repeated scenery shares one conservative bound per instance.
// None of these bounds ever supplies a contact, depth or normal.
private struct Region {
    var lo = F(repeating: Float.infinity)
    var hi = F(repeating: -Float.infinity)
    mutating func add(_ v: F) {
        lo = min(lo, v)
        hi = max(hi, v)
    }
    init() {}
    init(_ vertices: ArraySlice<F>) {
        for v in vertices { add(v) }
    }
    func placed(_ ins: Instance) -> Region {
        let x = F(ins.a.x, ins.a.y, ins.a.z, 0)
        let y = F(ins.a.w, ins.b.x, ins.b.y, 0)
        let z = F(ins.b.z, ins.b.w, ins.c.x, 0)
        let p = F(ins.c.y, ins.c.z, ins.c.w, 0)
        let a = (lo + hi) * 0.5
        let b = (hi - lo) * 0.5
        let c = p + x * a.x + y * a.y + z * a.z
        let d = abs(x) * b.x + abs(y) * b.y + abs(z) * b.z
        var result = Region()
        result.lo = c - d
        result.hi = c + d
        return result
    }
}

private func scenery(_ jungle: Jungle) -> [Region] {
    var leaves = [Region]()
    let fixed = jungle.meshes.count - jungle.rigidCount
    let shapeBounds = jungle.meshes.prefix(fixed).map { Region($0.vertices[...]) }
    for ins in jungle.instances {
        let id = Int(ins.mesh)
        if id == 0 {
            let v = jungle.meshes[id].vertices
            // Adjacent triangles form a quad for paving and large walls.
            // Keep each plane thin; a box around a building is useless here.
            for k in stride(from: 0, to: v.count, by: 6) {
                let stop = min(k + 6, v.count)
                func same(_ a: F, _ b: F) -> Bool { a.x == b.x && a.y == b.y && a.z == b.z }
                if stop == k + 6 && (!same(v[k], v[k + 3]) || !same(v[k + 2], v[k + 4])) {
                    leaves.append(Region(v[k..<(k + 3)]).placed(ins))
                    leaves.append(Region(v[(k + 3)..<stop]).placed(ins))
                } else {
                    leaves.append(Region(v[k..<stop]).placed(ins))
                }
            }
        } else if jungle.curtains != nil && id == 1 {
            let v = jungle.meshes[id].vertices
            let length = v.count / 6
            for k in stride(from: 0, to: v.count, by: length) {
                var r = Region(v[k..<(k + length)])
                // Enclose the complete range allowed by Drapery.metal.
                let travel = F(1.16, 0.44, 0.38, 0)
                r.lo -= travel
                r.hi += travel
                leaves.append(r.placed(ins))
            }
        } else {
            leaves.append(shapeBounds[id].placed(ins))
        }
    }
    var tree = [Region]()
    func emit(_ begin: Int, _ end: Int) {
        var box = Region()
        for i in begin..<end {
            box.add(leaves[i].lo)
            box.add(leaves[i].hi)
        }
        let index = tree.count
        tree.append(box)
        let d = box.hi - box.lo
        let axis = d.x > d.y ? (d.x > d.z ? 0 : 2) : (d.y > d.z ? 1 : 2)
        // Split at the spatial midpoint, with a balanced split for coincident centres.
        if end - begin > 1 && d[axis] > 0.25 {
            let pivot = box.hi[axis] + box.lo[axis]
            var mid = begin
            for i in begin..<end where leaves[i].lo[axis] + leaves[i].hi[axis] < pivot {
                leaves.swapAt(i, mid)
                mid += 1
            }
            if min(mid - begin, end - mid) < (end - begin + 15) / 16 { mid = (begin + end) / 2 }
            emit(begin, mid)
            emit(mid, end)
        }
        tree[index].lo.w = Float(bitPattern: UInt32(tree.count))
        tree[index].hi.w = 0
    }
    emit(0, leaves.count)
    return tree
}

// A cell contains a projection interval enclosing every triangle that
// enters the cell or its halo. The projection axis can be arbitrary;
// area-weighted normals give tight slabs even on an inclined surface.
private func atlas(_ mesh: Mesh, _ r: Float) -> [F] {
    let count = 32 * 32 * 32
    var slab = [F](repeating: .zero, count: count)
    var lo = [Float](repeating: .infinity, count: count)
    var hi = [Float](repeating: -.infinity, count: count)
    let v = mesh.vertices
    func first(_ x: Float) -> Int { max(0, Int(floor((x / r + 1) * 16)) - 1) }
    func last(_ x: Float) -> Int { min(31, Int(floor((x / r + 1) * 16)) + 1) }
    for pass in 0...1 {
        for i in stride(from: 0, to: v.count, by: 3) {
            func vertex(_ j: Int) -> V {
                let p = v[i + j]
                return V(p.x, p.y, p.z)
            }
            let a = vertex(0)
            let b = vertex(1)
            let c = vertex(2)
            let n = F(cross(b - a, c - a), 0)
            let low = min(a, min(b, c))
            let high = max(a, max(b, c))
            for z in first(low.z)...last(high.z) {
                for y in first(low.y)...last(high.y) {
                    for x in first(low.x)...last(high.x) {
                        let j = x + 32 * (y + 32 * z)
                        if pass == 0 {
                            slab[j] += n
                            continue
                        }
                        let d = slab[j]
                        let p = dot(d, v[i])
                        let q = dot(d, v[i + 1])
                        let s = dot(d, v[i + 2])
                        lo[j] = min(lo[j], min(p, min(q, s)))
                        hi[j] = max(hi[j], max(p, max(q, s)))
                    }
                }
            }
        }
        if pass == 0 {
            for j in slab.indices {
                slab[j] = length_squared(slab[j]) > 1e-18 ? normalize(slab[j]) : F(0, 1, 0, 0)
            }
        }
    }
    for j in slab.indices {
        if lo[j] > hi[j] {
            slab[j] = F(0, 0, 0, 2)
            continue
        }
        slab[j].w = -(lo[j] + hi[j]) * 0.5
        slab[j] /= (hi[j] - lo[j]) * 0.5 + 0.00003
    }
    return slab
}

private struct Segment {
    var mid, half: F
    var box: Region {
        var b = Region()
        b.lo = mid - abs(half)
        b.hi = mid + abs(half)
        return b
    }
}
private func cluster(_ items: inout [Segment], _ begin: Int, _ end: Int, _ output: inout [Region]) {
    var b = Region()
    var centres = Region()
    for k in begin..<end {
        let s = items[k]
        b.add(s.box.lo)
        b.add(s.box.hi)
        centres.add(s.mid)
    }
    if end - begin <= 32 {
        b.lo.w = Float(bitPattern: UInt32(begin))
        b.hi.w = Float(bitPattern: UInt32(end))
        output.append(b)
        return
    }
    let d = centres.hi - centres.lo
    let axis = d.x > d.y ? (d.x > d.z ? 0 : 2) : (d.y > d.z ? 1 : 2)
    var mid = begin
    let pivot = centres.lo[axis] + centres.hi[axis]
    for k in begin..<end where items[k].mid[axis] * 2 < pivot {
        items.swapAt(k, mid)
        mid += 1
    }
    if min(mid - begin, end - mid) < (end - begin + 15) / 16 { mid = (begin + end) / 2 }
    cluster(&items, begin, mid, &output)
    cluster(&items, mid, end, &output)
}

final class Windows {
    let prepare, choose: MTLComputePipelineState
    let tree, bounds, field, anchors, heads, links, active, totals, packets, segments, ranges: MTLBuffer
    let layout: SIMD4<UInt32>
    init(
        _ device: MTLDevice, _ library: MTLLibrary, _ jungle: Jungle, _ capacity: Int,
        _ grid: Int, _ counts: MTLBuffer, _ probes: MTLBuffer
    ) throws {
        func pipe(_ name: String) throws -> MTLComputePipelineState {
            try device.makeComputePipelineState(function: library.makeFunction(name: name)!)
        }
        prepare = try pipe("binBodies")
        choose = try pipe("findWindows")
        let statics = scenery(jungle)
        tree = device.buffer(statics)
        var limits = [F]()
        var voxels = [F]()
        var blocks = [Region]()
        var items = [Segment]()
        var base = [UInt32(0)]
        let lengths = counts.contents().assumingMemoryBound(to: UInt32.self)
        let rays = probes.contents().assumingMemoryBound(to: F.self)
        for (i, m) in jungle.meshes.suffix(jungle.rigidCount).enumerated() {
            var ext = F.zero
            var r2: Float = 0
            for v in m.vertices {
                let p = F(v.x, v.y, v.z, 0)
                ext = max(ext, abs(p))
                r2 = max(r2, dot(p, p))
            }
            ext.w = sqrt(r2)
            limits.append(ext)
            voxels += atlas(m, ext.w)
            let first = items.count
            for j in 0..<Int(lengths[i]) {
                let at = 2 * (i * grid * grid * 12 + j)
                let a = rays[at]
                let d = rays[at + 1] * (a.w * 0.5)
                var mid = a + d
                mid.w = Float(bitPattern: UInt32(j))
                items.append(Segment(mid: mid, half: d))
            }
            if items.count > first { cluster(&items, first, items.count, &blocks) }
            base.append(UInt32(blocks.count))
        }
        segments = device.buffer(items.isEmpty ? [Segment(mid: .zero, half: .zero)] : items)
        packets = device.buffer(blocks.isEmpty ? [Region()] : blocks)
        ranges = device.buffer(base)
        field = device.buffer(voxels)
        bounds = device.buffer(limits)
        let cell = limits.map { $0.w }.max()! * 2.2
        precondition(choose.threadExecutionWidth == 32)
        let words = ((grid * grid * 12 + 4095) / 4096) * 128
        let buckets = max(256, capacity * 4)
        layout = SIMD4(UInt32(words), UInt32(buckets), cell.bitPattern, UInt32(statics.count))
        func storage(_ bytes: Int) -> MTLBuffer {
            device.makeBuffer(length: bytes, options: .storageModePrivate)!
        }
        anchors = device.makeBuffer(length: capacity * 48, options: .storageModeShared)!
        heads = storage(buckets * 4)
        links = storage(capacity * 4)
        active = storage(capacity * words * 4)
        totals = device.makeBuffer(length: capacity * 16, options: .storageModeShared)!
    }
    func encode(_ engine: Engine, _ cb: MTLCommandBuffer) {
        let clear = cb.makeBlitCommandEncoder()!
        clear.fill(buffer: heads, range: 0..<heads.length, value: 255)
        clear.fill(buffer: engine.participants, range: 0..<engine.count * 4, value: 0)
        clear.fill(buffer: engine.fabricHits, range: 0..<4, value: 0)
        clear.endEncoding()
        let e = cb.makeComputeCommandEncoder()!
        for (i, b) in [
            engine.bodies, bounds, anchors, heads, links, tree, field, active, totals, engine.counts,
        ].enumerated() {
            e.setBuffer(b, offset: 0, index: i)
        }
        var cfg = layout
        e.setBytes(&cfg, length: 16, index: 10)
        e.setBytes(&engine.params, length: 16, index: 11)
        e.setBuffer(packets, offset: 0, index: 12)
        e.setBuffer(segments, offset: 0, index: 13)
        e.setBuffer(ranges, offset: 0, index: 14)
        e.dispatch(prepare, engine.count)
        e.setComputePipelineState(choose)
        e.dispatchThreadgroups(
            MTLSize(width: engine.count, height: 1, depth: 1), threadsPerThreadgroup: engine.lanes)
        e.endEncoding()
    }
}
