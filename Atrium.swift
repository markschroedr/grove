import simd

let atriumScale: Float = 0.21
enum Atrium {
    static let frames = 1620
    static func mask(_ i: Int) -> UInt32 {
        if i < 5 { return 4 }
        return i == 9 || i == 14 ? 2 : 1
    }
    static var release: [Body] {
        var result = [Body]()
        // Lanterns in the octagonal basin, then polished cubes, glass and
        // wooden pail. The terrace itself is not a collider substitute.
        for i in 0..<5 {
            let a = Float(i) * tau / 5
            result.append(Body(position: F(6.6 + 0.415 * cos(a), 1.08, -5 + 0.415 * sin(a), 1)))
        }
        for i in 0..<3 {
            result.append(Body(position: F(0.56 * Float(i - 1), 0.22, 5 - 0.22 * Float(i % 2), 2)))
        }
        result += [
            Body(position: F(0.92, 0.22, 4.87, 1)), Body(position: F(-1.11, 0.22, 4.65, 1)),
            Body(position: F(-1.73, 0.36, 3.8, 3)),
        ]
        for i in 0..<8 {
            let x = Float(i % 4) * 0.74 - 1.11
            result.append(Body(position: F(x, 0.076, 7.25 + Float(i / 4) * 0.77, 0)))
        }
        for i in 0..<3 {
            result.append(Body(position: F(-2.2 + Float(i) * 0.48, 0.22, -4.7, 1)))
        }
        for s: Float in [-1, 1] {
            result.append(Body(position: F(s * 2.49, 2.26, s * 7.5, 1)))
        }
        // Each ring is free. Only the metal bar keeps it in the gallery.
        for i in 0..<10 {
            var ring = Body(position: F(-2.95 + 0.168 * Float(i), 9.68, 0, 0))
            ring.orientation = simd_quatf(angle: .pi * 0.5, axis: V(0, 0, 1)).vector
            result.append(ring)
        }
        return result
    }

    // Emerge from the arcade, then visit the galleries and individual props.
    static func camera(_ time: Float) -> Camera {
        let t = time - 5
        func cam(_ eye: V, _ target: V, _ lens: Float = 1.9) -> Camera {
            Camera(from: eye, to: target, lens: lens)
        }
        if t < 0 {
            let a = smooth(-5, 0, t)
            return cam(
                V(5.62 - 3.42 * a, 1.49 + 0.19 * a, 10.77 - 0.98 * a),
                V(-3.41 + 2.5 * a, 2.65 + 1.37 * a, 5.26 - 9 * a), 1.53)
        }
        if t < 7 {
            let a = smooth(0, 7, t)
            return cam(
                V(2.73 - 3.25 * a, 1.41 + 1.46 * a, 11.76 - 8.5 * a),
                V(-1.05, 2.82 + 2.25 * a, -2.95 - 4.55 * a),
                1.63)
        }
        if t < 13 {
            let a = smooth(7, 13, t)
            return cam(
                V(1.42 - 3.1 * a, 10.06 - 4.9 * a, 9.96 - 13.2 * a),
                V(-1.55 + 3 * a, 5.25 - 2.1 * a, -3 - 7 * a), 1.74)
        }
        if t < 18 {
            let a = smooth(13, 18, t)
            return cam(
                V(-0.54 + 1.88 * a, 1.86 + 0.78 * a, 5.64 + 1.84 * a),
                V(3.12 - 0.64 * a, 2.21 + 0.058 * a, 5.24 + 2.26 * a), 2.02 + 0.34 * a)
        }
        if t < 25 {
            let a = smooth(18, 25, t)
            return cam(
                V(0.29 + 0.42 * a, 1.76 + 0.93 * a, 0.91 - 2.52 * a),
                V(3.24, 2.32 + 0.7 * sin(t * 3), 0.8 * sin(t * 2.7)), 1.92)
        }
        if t < 30 {
            let a = smooth(25, 30, t)
            return cam(V(4.35 + 1.72 * a, 1.51 + 1.29 * a, -3.18 - 0.16 * a), V(6.63, 1.04, -5), 1.83)
        }
        if t < 36 {
            let a = smooth(30, 36, t)
            return cam(
                V(-2.05 + 3.45 * a, 0.65 + 1.2 * a, 6.6 + 3.47 * a), V(-0.24, 0.27, 4.69 + 0.77 * a), 1.88)
        }
        if t < 41 {
            let a = smooth(36, 41, t)
            return cam(V(-2.6 + 3.26 * a, 9.42 + 0.68 * a, 2.88 - 1.6 * a), V(-2.1, 9.65, 0), 2.21)
        }
        if t < 45 {
            let a = smooth(41, 45, t)
            return cam(
                V(-1.85 + 1.5 * a, 1.52 - 0.58 * a, -0.75 - 1.42 * a),
                V(-1.33 + 1.4 * a, 1.45 - 0.62 * a, -5.35), 1.76)
        }
        let a = smooth(45, 49, t)
        return cam(V(0.83 - 1.7 * a, 1.31 + 2.55 * a, -5.7 - 5 * a), V(0.18, 1.44 + 1.56 * a, 6.8), 1.66)
    }
    static func toss(_ frame: Int) -> ThrowKind? {
        switch frame - 150 {
        case 557, 597, 656: return .metal
        case 577, 623: return .jade
        case 681: return .glassRing
        case 710: return .crystal
        case 974, 1005: return .metal
        case 1030: return .jade
        case 1154: return .metal
        case 1183: return .jade
        case 1239: return .pail
        case 1266, 1280: return .mirrorCube
        case 1306: return .metal
        default: return nil
        }
    }
}
