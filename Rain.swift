import simd

enum Rain {
    // Drop a flexible strand of five luminous globes after the upper rings.
    static let spacing = 2.04 * atriumScale
    static let joints = (0..<4).map { i in
        Joint(a: F(spacing / 2, 0, 0, Float(i)), b: F(-spacing / 2, 0, 0, Float(i + 1)))
    }

    static let tour = [
        Shot(
            10, V(-1.88, 9.76, -5.52), V(-0.55, 7.75, -6.53), V(1.29, 4.39, -5.51), V(1.17, 2.49, -3.83),
            V(0, 3.19, 3.32), V(0, 0.46, 3.29), 1.65, bend: V(0, -2.34, 0)),
        Shot(
            22, V(1.79, 1.42, 9.78), V(0.94, 0.96, 9.14), V(-1.35, 1.01, 8.61), V(-2.12, 1.56, 7.41),
            V(0.65, 0.64, 3.75), V(-0.83, 0.49, 3.03), 2.11),
        Shot(
            32, V(-1.55, 2.52, 8.41), V(-0.81, 3.8, 9.2), V(0.87, 7.65, 8.34), V(1.32, 10.64, 6.58),
            V(-0.68, 0.53, 3.72), V(0.22, 0.48, 2.46), 1.73),
    ]
    static func toss(_ frame: Int) -> ThrowKind? {
        switch frame {
        case 7 * 30, 11 * 30, 15 * 30, 20 * 30: return .metal
        case 13 * 30, 18 * 30: return .jade
        case 16 * 30: return .pail
        case 24 * 30: return .mirrorCube
        default: return nil
        }
    }
    static func drop(_ count: Int) -> [Body] {
        var seed = Seed()
        var items = (0..<5).map { i in
            Body(position: F((Float(i) - 2) * spacing, 3.42 + Float((count - 1) / 48) * 0.70, 3.85, 1))
        }
        for i in 0..<count {
            let x = (Float(i % 6) - 2.5) * 0.71
            let z = (Float(i / 6 % 8) - 3.5) * 0.71
            let y = 2.4 + Float(i / 48) * 0.70
            let axis = unit(V(seed.next() - 0.5, seed.next() - 0.5, seed.next() - 0.5))
            var b = Body(position: F(x, y, z + 3.1, 0))
            b.orientation = simd_quatf(angle: seed.next() * tau, axis: axis).vector
            b.velocity = F(-0.74 * x, -seed.next(), -0.64 * z + 0.4, 0)
            b.spin = F(axis * (seed.next() * 8), 0)
            items.append(b)
        }
        return items
    }
}
