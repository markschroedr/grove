import simd

enum ThrowKind: Int, CaseIterable {
    case metal, jade, crystal, glassRing, mirrorCube, pail
    var glass: Bool { self == .crystal || self == .glassRing }
    func body(_ camera: Camera, scale: Float) -> Body {
        let eye = V(camera.eye.x, camera.eye.y, camera.eye.z)
        let d = unit(V(camera.forward.x, camera.forward.y, camera.forward.z))
        let ring = self == .jade || self == .glassRing
        let shape: Float = self == .pail ? 3 : (self == .mirrorCube ? 2 : (ring ? 0 : 1))
        let distance: Float = self == .pail ? 4.5 : 2.15
        var b = Body(position: F(eye + d * (distance * scale), shape))
        b.velocity = F(d * (19 * sqrt(scale)), 0)
        b.spin = ring ? F(1.7, 4.3, -1.2, 0) : F(-2.8, 0.5, 1.3, 0)
        return b
    }
}

// These scenes supply only meshes, release states, camera paths and input.
// After release all motion, including every throw, comes from the same solver.
enum Demo: String {
    case breakshot, vortex, steps, atrium, rain

    func build(_ m: inout Mesh) {
        let stone = V(0.35, 0.265, 0.15)
        switch self {
        case .breakshot:
            m.block(V(0, 3.8, 4), V(9, 0.4, 10), stone)
            for x: Float in [-1, 1] {
                m.block(V(x * 9, 4.8, 4), V(0.32, 0.7, 10), stone)
                for z: Float in [-3, 11] {
                    m.log(V(x * 7, -0.5, z), V(x * 7, 3.75, z), 1.6, 1.1, stone, 10)
                }
            }
            m.block(V(0, 4.8, -6), V(9, 0.7, 0.35), stone)
        case .vortex:
            // Annular funnel with a real open throat and an outer return wall.
            let profile: [(Float, Float)] = [
                (2.6, 4.4), (2.6, 6), (9.8, 10.5), (10.6, 12), (10.6, 13),
                (11.1, 13), (11.1, 11.8), (10.2, 10.05), (3.1, 5.55), (3.1, 4.4),
            ]
            for i in 0..<112 {
                func point(_ angle: Int, _ j: Int) -> V {
                    let a = tau * Float(angle % 112) / 112
                    let (r, h) = profile[j]
                    return V(cos(a) * r, h, 5 + sin(a) * r)
                }
                for j in profile.indices {
                    let k = (j + 1) % profile.count
                    let color = j == 1 ? V(0.19, 0.125, 0.063) : stone
                    m.quad(point(i, j), point(i + 1, j), point(i + 1, k), point(i, k), color)
                }
            }
            for i in 0..<6 {
                let a = tau * Float(i) / 6
                let base = V(cos(a) * 9.4, -0.45, 5 + sin(a) * 9.4)
                m.log(base, base + up * 10.15, 1.03, 0.65, stone, 12)
            }
        case .steps, .atrium, .rain: break
        }
    }

    func release(count: Int?) -> [Body] {
        var bodies = [Body]()
        switch self {
        case .atrium: return Atrium.release
        case .rain: return Rain.drop(count ?? 384)
        case .breakshot:
            for row in 0..<6 {
                for col in 0...row {
                    let p = V((Float(col) - Float(row) * 0.5) * 2.035, 5.205, 6.2 - Float(row) * 1.77)
                    bodies.append(Body(position: F(p, 1)))
                }
            }
        case .vortex:
            for i in 0..<21 {
                let a = tau * Float(i) / 21
                let radial = V(cos(a), 0, sin(a))
                let p = V(0, 11.0, 5) + radial * 8.15
                var b = Body(position: F(p, 1))
                b.velocity = F(cross(up, radial) * 7.2, 0)
                bodies.append(b)
            }
        case .steps:
            for i in 0..<36 {
                let level = Float(i / 4)
                let x = (Float(i % 4) - 1.5) * 3.12
                var b = Body(
                    position: F(x, 16 + level * 3.1, -13 + 0.65 * sin(Float(i)), i % 3 == 0 ? 0 : 1))
                b.velocity = F(-0.15 * x, -0.5, 3.1 + 1.3 * cos(level), 0)
                b.spin = F(1.3, 0.6, 0.8, 0)
                bodies.append(b)
            }
        }
        return bodies
    }

    func camera(_ t: Float) -> Camera {
        switch self {
        case .atrium: return Atrium.camera(t)
        case .rain: return Rain.camera(t)
        case .breakshot:
            let a = smooth(1.35, 6.6, t)
            let b = smooth(6.6, 13.4, t)
            let angle = 1.38 * a - 2.8 * b
            let eye = V(sin(angle) * 14, 7.65 + a * 7.81 - b * 7.9, 3 + cos(angle) * 14)
            return Camera(
                from: eye, to: V(4 * sin(1.45 * t) * a, 5.85 - 0.31 * a, 4.2 + 2.25 * sin(t) * a),
                lens: 1.88)
        case .vortex:
            let a = smooth(0, 6.4, t)
            let b = smooth(6.4, 10.1, t)
            let c = smooth(9.8, 13, t)
            let r = 15 - 12 * a + 12 * b - 6 * smooth(13, 15, t)
            let angle = 5.21 * smooth(0, 10, t) + 1.07 * c
            let eye = V(sin(angle) * r, 17.1 + 6 * a - 7.7 * b - 13 * c, 5 + cos(angle) * r)
            let target = V(
                4.5 * sin(angle + 1.7) * (1 - c), 7.3 - 5.8 * c, 5 + 4.5 * cos(angle + 1.7) * (1 - c))
            return Camera(from: eye, to: target, lens: 1.63)
        case .steps:
            let a = smooth(0, 4.5, t)
            let b = smooth(4.5, 10, t)
            let c = smooth(10, 15, t)
            let eye = V(
                10 - 16 * a + 13 * b - 10 * c, 20 - 16.5 * a + 8 * b - 9 * c, 2 + 9 * a - 2 * b + 2 * c)
            return Camera(
                from: eye,
                to: V(1.8 * sin(t), 14 - 12 * a + 2.1 * b - 2.4 * c, -11 + 11 * a - 3 * b + 4 * c),
                lens: 1.82)
        }
    }

    func toss(at frame: Int) -> ThrowKind? {
        switch self {
        case .atrium: return Atrium.toss(frame)
        case .rain: return Rain.toss(frame)
        case .breakshot:
            if frame == 33 { return .metal }
            guard (108...339).contains(frame), frame % 21 == 3 else { return nil }
            return [.jade, .metal, .crystal, .metal][(frame / 21) % 4]
        case .vortex:
            if frame == 396 { return .metal }
            guard (22...275).contains(frame), frame % 19 == 9 else { return nil }
            return [.crystal, .metal, .metal, .jade, .glassRing][(frame / 19) % 5]
        case .steps:
            guard (105...362).contains(frame), frame % 17 == 4 else { return nil }
            return ThrowKind.allCases[(frame / 17) % 4]
        }
    }
}
