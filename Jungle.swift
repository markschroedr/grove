import Foundation
import simd

typealias V = SIMD3<Float>
typealias F = SIMD4<Float>
let up = V(0, 1, 0)
let tau = Float.pi * 2
func unit(_ a: V) -> V { simd_normalize(a) }
func blend(_ a: V, _ b: V, _ t: Float) -> V { a + (b - a) * t }
struct Seed {
    var state: UInt64 = 51679
    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(state >> 40) / 16_777_216
    }
}

// One flat colour per face in the spare vertex lanes. Metal traces xyz directly.
struct Mesh {
    var vertices = [F]()
    mutating func face(_ a: V, _ b: V, _ c: V, _ color: V) {
        vertices.append(F(a, color.x))
        vertices.append(F(b, color.y))
        vertices.append(F(c, color.z))
    }
    mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ color: V) {
        face(a, b, c, color)
        face(a, c, d, color)
    }
    mutating func log(_ a: V, _ b: V, _ r: Float, _ s: Float, _ color: V, _ n: Int = 6) {
        let w = unit(b - a)
        let u = unit(cross(w, V(0.7, 0, 0.3)))
        let v = cross(w, u)
        var p = u
        for i in 1...n {
            let t = Float(i) * tau / Float(n)
            let q = i == n ? u : u * cos(t) + v * sin(t)
            quad(a + p * r, a + q * r, b + q * s, b + p * s, color * (0.87 + 0.13 * sin(t * 3)))
            face(b + p * s, b + q * s, b, color * 1.6)
            face(a + q * r, a + p * r, a, color)
            p = q
        }
    }
    mutating func block(_ center: V, _ h: V, _ c: V) {
        let x = V(h.x, 0, 0)
        let y = V(0, h.y, 0)
        let z = V(0, 0, h.z)
        for (u, v, w) in [(x, y, z), (y, z, x), (z, x, y)] {
            let a = center + w
            let b = center - w
            quad(a - u - v, a + u - v, a + u + v, a - u + v, c)
            quad(b + u - v, b - u - v, b - u + v, b + u + v, c)
        }
    }
}

// A heavy stone arch closed at its base. Subdivision changes the render AND
// contact mesh, never the number of rays. All dimensions in metres.
func hoop(_ detail: Int) -> Mesh {
    var m = Mesh()
    let n = 64 * detail
    let k = 16 * detail
    func point(_ i: Int, _ j: Int) -> V {
        let a = Float(i % n) * tau / Float(n)
        let t = Float(j % k) * tau / Float(k)
        func bevel(_ x: Float) -> Float { copysign(pow(abs(x), 0.55), x) }
        let r = 1.12 + 0.34 * bevel(cos(t))
        return V(r * cos(a), 0.29 * bevel(sin(t)), r * sin(a))
    }
    for i in 0..<n {
        for j in 0..<k {
            let band = (j / detail) % 8
            var c = (band == 0 || band == 3) ? V(0.94, 0.49, 0.09) : V(0.57, 0.25, 0.095)
            if i % (detail * 4) == 0 { c *= 0.68 }
            m.quad(point(i, j), point(i, j + 1), point(i + 1, j + 1), point(i + 1, j), c)
        }
    }
    return m
}

// Smooth shading uses the radial normal. Visibility and contact both trace
// these same triangles, including on the polished metal spheres.
func sphere() -> Mesh {
    var m = Mesh()
    let n = 160
    let k = 80
    func point(_ i: Int, _ j: Int) -> V {
        if j == 0 { return -up }
        if j == k { return up }
        let a = Float(i % n) * tau / Float(n)
        let t = (Float(j) / Float(k) - 0.5) * Float.pi
        return V(cos(a) * cos(t), sin(t), sin(a) * cos(t))
    }
    let white = V(repeating: 1)
    for i in 0..<n {
        for j in 0..<k {
            let a = point(i, j)
            let b = point(i, j + 1)
            let c = point(i + 1, j + 1)
            let d = point(i + 1, j)
            if j < k - 1 { m.face(a, b, c, white) }
            if j > 0 { m.face(a, c, d, white) }
        }
    }
    return m
}

let bark = V(0.20, 0.105, 0.052)
func tree(_ seed: UInt64) -> Mesh {
    var m = Mesh()
    var rng = Seed(state: seed)
    let crown = V(rng.next() - 0.5, 6 + 3 * rng.next(), rng.next() - 0.5)
    let tint = blend(V(0.04, 0.16, 0.06), V(0.23, 0.39, 0.055), rng.next())
    m.log(-up * 0.8, crown, 0.35, 0.16, bark, 9)
    for i in 0..<17 {
        let a = Float(i) * 2.39996
        let axis = V(cos(a), 0, sin(a))
        let t = Float(i) / 17
        let root = crown * (0.47 + 0.52 * t)
        let tip = root + axis * ((2.6 - 1.6 * t) * (0.65 + rng.next() * 0.5)) + up * (1.7 + rng.next())
        m.log(root, tip, 0.095, 0.035, bark)
        if i < 6 { m.log(crown * 0.25, axis * 1.0 - up * 0.4, 0.24, 0.08, bark) }
        for j in 0..<7 {
            let angle = a + Float(j) * 2.4
            let end = tip + V(cos(angle), rng.next() * 1.3 - 0.18, sin(angle)) * (0.65 + rng.next() * 0.65)
            m.log(tip, end, 0.04, 0.016, bark, 3)
            let color = tint * (0.57 + 0.7 * rng.next() + 0.35 * t)
            for l in 0..<10 {
                let b = Float(l) * 2.4 + angle
                let dir = V(cos(b), 0, sin(b))
                let side = V(-dir.z, 0, dir.x) * (0.12 + rng.next() * 0.16)
                let mid = end + dir * 0.43 + up * (0.12 + rng.next() * 0.25)
                let top = end + dir * (0.63 + 0.59 * rng.next()) + up * (rng.next() * 0.9 - 0.57)
                let c = color * (0.7 + 0.6 * rng.next())
                m.quad(end, mid + side, top, mid + up * 0.09, c)
                m.quad(end, mid + up * 0.09, top, mid - side, c * 0.83)
            }
        }
    }
    return m
}

func height(_ x: Float, _ z: Float) -> Float {
    let d = sqrt(x * x + z * z)
    let t = min(1, max(0, (d - 18) / 135))
    let hills = 30 + 16 * sin(x * 0.031 + sin(z * 0.04)) + 15 * cos(z * 0.025) + 4 * sin(z * 0.1 + x * 0.07)
    return -0.02 + t * t * hills
}

func valley() -> Mesh {
    var m = Mesh()
    var rng = Seed()
    func p(_ x: Int, _ z: Int) -> V { V(Float(x), height(Float(x), Float(z)), Float(z)) }
    for x in stride(from: -520, to: 520, by: 4) {
        for z in stride(from: -520, to: 520, by: 4) {
            let c = V(0.24, 0.16, 0.08)
            m.quad(p(x, z), p(x, z + 4), p(x + 4, z + 4), p(x + 4, z), c)
        }
    }
    let stone = V(0.34, 0.30, 0.21)
    for i in 0..<13 {
        let w = 12 - Float(i) * 0.74
        let y = Float(i) * 1.12
        m.block(V(0, y + 0.54, -18), V(w, 0.56, w), stone * (0.62 + 0.37 * rng.next()))
        m.block(V(0, y + 1, -18), V(w + 0.12, 0.12, w + 0.12), stone)
    }
    for i in 0..<52 {
        let t = Float(i)
        m.block(V(0, 0.14 + t * 0.28, -2 - t * 0.28), V(2.4, 0.14, 0.16), stone * (0.8 + 0.2 * rng.next()))
    }
    for x in [-2, 2] {
        for z in [-20, -16] { m.block(V(Float(x), 16, Float(z)), V(0.46, 1.65, 0.46), stone) }
    }
    m.block(V(0, 18, -18), V(3.1, 0.45, 3.1), stone)
    // A broken upright and a fork beneath the opening. The same geometry
    // receives shadows, camera rays and contact queries.
    m.log(V(0, -0.5, 0), V(0, 3.6, 0), 0.42, 0.21, bark, 16)
    m.log(V(0, 0.52, 0), V(-1.85, 1.92, -0.36), 0.17, 0.065, bark, 10)
    m.log(V(0, 0.66, 0), V(1.34, 1.6, 0.63), 0.19, 0.08, bark, 10)
    // Uneven silhouettes catch grazing light along the edge of the clearing.
    for _ in 0..<440 {
        let a = rng.next() * tau
        let r = 6 + 12 * rng.next()
        let x = cos(a) * r
        let z = sin(a) * r
        if abs(x) < 4 { continue }
        let h = rng.next() * 0.65 + 0.1
        let c = stone * (0.35 + rng.next() * 0.4)
        let origin = V(x, -0.02, z)
        var foot = [V]()
        var rim = [V]()
        for j in 0..<8 {
            let angle = Float(j) * tau / 8 + a
            let side = V(cos(angle) * 1.3, 0, sin(angle)) * (0.85 + 0.38 * rng.next())
            foot.append(origin + (side - up * 0.23) * h)
            rim.append(origin + (side * 0.68 + up * (0.6 + rng.next() * 0.32)) * h)
        }
        for j in 0..<8 {
            let k = (j + 1) % 8
            m.quad(foot[j], rim[j], rim[k], foot[k], c)
            m.face(rim[j], origin + up * h, rim[k], c)
        }
    }
    // Understory in the sun gaps, with bent blades that transmit light.
    for _ in 0..<920 {
        let a = rng.next() * tau
        let r = 5 + 23 * rng.next()
        let x = cos(a) * r
        let z = sin(a) * r
        if abs(x) < 4 && z < 14 { continue }
        let base = V(x, height(x, z) - 0.07, z)
        let size = 0.25 + 1.15 * rng.next()
        let tint = blend(V(0.06, 0.18, 0.055), V(0.31, 0.52, 0.06), rng.next())
        for j in 0..<12 {
            let b = Float(j) * 2.39996 + a
            let d = V(cos(b), 0, sin(b))
            let side = cross(d, up) * (size * 0.085)
            let extent = size * (0.65 + 0.6 * rng.next())
            let sway = 0.2 + 0.78 * rng.next()
            let c = tint * (0.6 + 0.52 * rng.next())
            var l = base
            var e = base
            for k in 1...4 {
                let t = Float(k) * 0.25
                let center = base + (d * (sway * t) + up * (1.93 * t - 1.42 * t * t)) * extent
                let width = side * max(0, sin(t * Float.pi))
                if k == 1 {
                    m.face(base, center + width, center - width, c * 0.53)
                } else if k == 4 {
                    m.face(l, center, e, c)
                } else {
                    m.quad(l, center + width, center - width, e, c * (0.5 + 0.6 * t))
                }
                l = center + width
                e = center - width
            }
        }
    }
    return m
}

// Matches MTLAccelerationStructureInstanceDescriptor (packed column-major 4x3).
struct Instance {
    var a, b, c: F
    var options: UInt32 = 4, mask: UInt32 = 255, table: UInt32 = 0, mesh: UInt32
    init(_ index: Int, _ p: V = .zero, _ size: Float = 1, _ angle: Float = 0) {
        let x = size * cos(angle)
        let z = size * sin(angle)
        a = F(x, 0, -z, 0)
        b = F(size, 0, z, 0)
        c = F(x, p.x, p.y, p.z)
        mesh = UInt32(index)
    }
}
struct Jungle {
    let meshes: [Mesh]
    var instances = [Instance(0)]
    init(count: Int, detail: Int) {
        meshes = [valley()] + (1...6).map { tree(UInt64($0)) } + [hoop(detail), sphere()]
        var rng = Seed()
        while instances.count <= count {
            let near = instances.count <= min(264, count)
            let x = (rng.next() - 0.5) * (near ? 92 : 1000)
            let z = (rng.next() - 0.5) * (near ? 92 : 1000)
            if abs(x) < 14 && z > -32 && z < 12 { continue }
            let scale = 0.68 + rng.next() * 0.94
            instances.append(Instance(1 + instances.count % 6, V(x, height(x, z), z), scale, tau * rng.next()))
        }
    }
}
