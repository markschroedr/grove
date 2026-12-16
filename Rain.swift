import simd

enum Rain {
    // Drop a flexible strand of five luminous globes after the upper rings.
    static let spacing = 2.04 * atriumScale
    static let joints = (0..<4).map { i in
        Joint(a: F(spacing / 2, 0, 0, Float(i)), b: F(-spacing / 2, 0, 0, Float(i + 1)))
    }

    static func camera(_ t: Float) -> Camera {
        let a = smooth(0, 4, t)
        let b = smooth(4, 10, t)
        let c = smooth(10, 15, t)
        let eye = V(
            2.07 - 3.5 * a + 2.6 * b, 4.25 - 2.92 * a + 1.12 * b + 5 * c, 12.6 - 3.54 * a + 0.65 * b - 4 * c
        )
        let focus = V(0.77 * sin(t * 2) * b, 0.84 + 3.4 * (1 - smooth(0, 1.45, t)) + 0.38 * c, 3.36)
        return Camera(from: eye, to: focus, lens: 1.48 + 0.51 * a - 0.38 * c)
    }
    static func toss(_ frame: Int) -> ThrowKind? {
        switch frame {
        case 137, 169, 207: return .metal
        case 184, 234: return .jade
        case 251: return .pail
        case 274: return .mirrorCube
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
