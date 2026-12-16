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
            let metal = color.x > 2
            quad(
                a + p * r, a + q * r, b + q * s, b + p * s,
                metal ? color : color * (0.87 + 0.13 * sin(t * 3)))
            face(b + p * s, b + q * s, b, metal ? color : color * 1.6)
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
// Lay alternate leaf pairs along the shoot, each with a folded midrib.
// Gaps between blades are real openings for light, reflections and contact.
extension Mesh {
    mutating func shoot(_ a: V, _ b: V, _ color: V, _ rng: inout Seed, _ scale: Float) {
        let d = unit(b - a)
        let side = unit(cross(d, up))
        let rise = cross(side, d)
        let curl = 0.21 * scale
        let mid = blend(a, b, 0.5) + up * curl
        log(a, mid, 0.014 * scale, 0.009 * scale, bark, 3)
        log(mid, b, 0.009 * scale, 0.003 * scale, bark, 3)
        for i in 0..<16 {
            let t = (Float(i) + 0.4 + 0.5 * rng.next()) / 16
            let root = t < 0.5 ? blend(a, mid, t * 2) : blend(mid, b, t * 2 - 1)
            let sign: Float = i % 2 == 0 ? 1 : -1
            let slope = rng.next() * 1.25 - 0.58 - 0.52 * t
            let blade = unit(d * (0.23 + 0.6 * t) + sign * side + slope * rise)
            let size = (0.21 + 0.16 * rng.next()) * (1.12 - 0.31 * t) * scale
            let wing = unit(cross(blade, up) + up * (0.6 * rng.next() - 0.3)) * (size * 0.177)
            let tip = root + blade * size - up * (0.18 * size)
            let lo = root + blade * (0.30 * size)
            let hi = root + blade * (0.66 * size) - up * (0.059 * size)
            let ridge = root + blade * (0.48 * size) + up * (0.044 * size)
            let tint = color * (0.67 + 0.63 * rng.next())
            for sign: Float in [-1, 1] {
                let v = wing * sign
                let color = sign > 0 ? tint : tint * 0.84
                quad(root, lo + v, hi + v * 0.78, ridge, color)
                face(ridge, hi + v * 0.78, tip, color * 0.95)
            }
        }
    }
}

func tree(_ seed: UInt64) -> Mesh {
    var m = Mesh()
    var rng = Seed(state: seed)
    let height = 7.2 + 5.2 * rng.next()
    let spread = 0.85 + 0.4 * rng.next()
    let tilt = V(rng.next() - 0.5, 0, rng.next() - 0.5) * 2
    let tint = blend(V(0.068, 0.22, 0.057), V(0.26, 0.41, 0.059), rng.next())
    var trunk = [-up * 0.6]
    for i in 1...8 {
        let t = Float(i) / 8
        let p = tilt * t + V(sin(5 * t), 0, sin(7 * t)) * 0.24 + up * (height * t)
        let r = 0.045 + 0.20 * (1 - t)
        m.log(trunk.last!, p, r + (i == 1 ? 0.18 : 0.038), r, bark, 10)
        trunk.append(p)
    }
    for i in 0..<7 {
        let a = Float(i) * 2.39996
        let root = V(cos(a), 0, sin(a)) * (1 + rng.next())
        let knee = root * 0.32 + up * 0.42
        m.log(trunk[1], knee, 0.19, 0.24, bark)
        m.log(knee, root - up * 0.16, 0.24, 0.11, bark)
    }
    let arms = 13 + Int(seed % 4)
    let crownStart = 1.65 + 2.8 * rng.next()
    for i in 0..<arms {
        let a = Float(i) * 2.39996 + 0.42 * rng.next()
        let axis = V(cos(a), 0, sin(a))
        let side = cross(axis, up)
        let t = (Float(i) + 0.86 * rng.next()) / Float(arms)
        let joint = crownStart + (8 - crownStart) * t
        let j = Int(joint)
        let root = blend(trunk[j], trunk[j + 1], joint - Float(j))
        let run = (2.9 - 1.6 * t) * spread * (0.65 + 0.68 * rng.next())
        let end = root + axis * run + up * (0.48 + 2.25 * rng.next())
        let elbow = blend(root, end, 0.56) + side * (rng.next() - 0.5) + up * (0.81 * rng.next() - 0.38)
        let bend = blend(root, elbow, 0.44) + up * (0.4 * rng.next() - 0.15)
        let radius = (0.105 - 0.055 * t) * (0.71 + 0.55 * rng.next())
        m.log(root, bend, radius, radius * 0.83, bark, 7)
        m.log(bend, elbow, radius * 0.83, radius * 0.69, bark, 7)
        m.log(elbow, end, radius * 0.69, 0.026, bark)
        for j in 0..<6 {
            let f = Float(j) / 6
            let base = blend(elbow, end, f)
            let sign: Float = j % 2 == 0 ? 1 : -1
            let s = side * sign
            let tip =
                base + axis * (0.25 + 0.95 * f) + s * (1.24 - 0.59 * f) + up * (rng.next() * 1.5 - 0.35)
            m.log(base, tip, 0.034, 0.012, bark, 4)
            let c = tint * (0.55 + 0.48 * rng.next() + 0.36 * t)
            for k in 0..<3 {
                let p = blend(base, tip, 0.3 + Float(k) * 0.34)
                let angle = Float(k) * 1.61 + a + rng.next() * 0.7
                let v = V(cos(angle), 0, sin(angle)) + axis * 0.41 + s * 0.22
                let q = p + v * (0.5 + rng.next() * 0.41) + up * (1.05 * rng.next() - 0.6)
                m.shoot(p, q, c, &rng, 0.94)
            }
        }
    }
    return m
}

func height(_ x: Float, _ z: Float) -> Float {
    let d = sqrt(x * x + z * z)
    let t = min(1, max(0, (d - 18) / 135))
    let hills =
        30 + 16 * sin(x * 0.031 + sin(z * 0.04)) + 15 * cos(z * 0.025) + 4 * sin(z * 0.1 + x * 0.07)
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
        m.block(
            V(0, 0.14 + t * 0.28, -2 - t * 0.28), V(2.4, 0.14, 0.16), stone * (0.8 + 0.2 * rng.next()))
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
    return m
}

// Lower storey: spreading sprays rather than the crown's branching habit.
func understory(_ seed: UInt64) -> Mesh {
    var m = Mesh()
    var rng = Seed(state: seed)
    let color = blend(V(0.055, 0.18, 0.032), V(0.235, 0.44, 0.053), rng.next())
    for i in 0..<14 {
        let a = Float(i) * 2.39996 + rng.next() * 0.22
        let t = Float(i) / 14
        let stem = V(cos(a), 0, sin(a)) * (1.0 - 0.64 * t)
        let end = stem + up * (0.24 + 0.76 * t + rng.next() * 0.28)
        m.shoot(-up * 0.06, end, color * (0.66 + t * 0.45), &rng, 0.84)
    }
    return m
}

// Matches MTLAccelerationStructureInstanceDescriptor (packed column-major 4x3).
struct Instance {
    var a, b, c: F
    var options: UInt32 = 4, mask: UInt32 = 1, table: UInt32 = 0, mesh: UInt32
    static func hidden(_ mesh: Int) -> Instance {
        var item = Instance(mesh)
        item.mask = 0
        return item
    }
    // Opaque 1, transmissive 2, luminous 4. Court scenes put all emitters first.
    static func mask(_ id: Int, _ body: Body, _ demo: Demo?) -> UInt32 {
        switch demo {
        case .atrium:
            if body.shape == 4 { return 4 }
            return id == 14 || id == 19 ? 2 : 1
        case .rain:
            if id < 5 { return 4 }
            return id == 9 || id == 14 ? 2 : 1
        default:
            return id == 2 || id % 10 == 0 ? 2 : 1
        }
    }
    static func rigid(_ mesh: Int, _ body: Body, _ id: Int, _ demo: Demo?) -> Instance {
        var item = Instance(mesh + body.shape, body.xyz)
        let q = simd_quatf(vector: body.orientation)
        let x = q.act(V(1, 0, 0))
        let y = q.act(up)
        let z = q.act(V(0, 0, 1))
        item.a = F(x, y.x)
        item.b = F(y.y, y.z, z.x, z.y)
        item.c.x = z.z
        item.mask = mask(id, body, demo)
        return item
    }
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
    let demo: Demo?
    let meshes: [Mesh]
    var curtains: Curtains?
    var joints = [Joint]()
    var rigidCount = 2
    var instances = [Instance(0)]
    init(count: Int, detail: Int, demo: Demo? = nil) {
        self.demo = demo
        if demo == .atrium || demo == .rain {
            if demo == .rain { joints = Rain.joints }
            let fabric = Curtains()
            curtains = fabric
            instances.append(Instance(1))
            var cube = Mesh()
            cube.block(.zero, V(repeating: 1), V(repeating: 0.9))
            var rigid = [hoop(detail), sphere(), cube, Mesh.pail()].map { src in
                var m = src
                for i in m.vertices.indices {
                    m.vertices[i] *= F(atriumScale, atriumScale, atriumScale, 1)
                }
                return m
            }
            if demo == .atrium {
                var globe = sphere()
                let r = Atrium.globeRadius
                for i in globe.vertices.indices { globe.vertices[i] *= F(r, r, r, 1) }
                rigid.append(globe)
            }
            rigidCount = rigid.count
            meshes = [.palace(), fabric.mesh] + rigid
            return
        }
        let trees = (1...6).map { tree(UInt64($0)) }
        let shrubs = (1...3).map { understory(UInt64($0 + 20)) }
        var terrain = valley()
        demo?.build(&terrain)
        meshes = [terrain] + trees + shrubs + [hoop(detail), sphere()]
        var rng = Seed()
        while instances.count <= count {
            let near = instances.count <= min(202, count)
            let x = (rng.next() - 0.5) * (near ? 92 : 1000)
            let z = (rng.next() - 0.5) * (near ? 92 : 1000)
            if abs(x) < 14 && z > -32 && z < 12 { continue }
            if demo != nil && x * x + (z - 4) * (z - 4) < 22 * 22 { continue }
            let scale = 0.48 + rng.next() * 1.17
            instances.append(
                Instance(1 + instances.count % trees.count, V(x, height(x, z), z), scale, tau * rng.next()))
        }
        for i in 0..<1450 {
            let a = rng.next() * tau
            let r = 5 + 23 * rng.next()
            let x = cos(a) * r
            let z = sin(a) * r
            if (abs(x) < 4.4 && z < 14) || (abs(x) < 12 && z < -8) { continue }
            let scale = 0.36 + 1.23 * rng.next()
            instances.append(
                Instance(1 + trees.count + i % shrubs.count, V(x, height(x, z), z), scale, rng.next() * tau)
            )
        }
    }
}
