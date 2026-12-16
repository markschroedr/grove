import simd

let atriumScale: Float = 0.21
enum Atrium {
    static let frames = 81 * 30
    static let basinX: Float = 6.28
    static let globeRadius: Float = 0.28
    static var release: [Body] {
        // Seven coals in the cup. Three more fall into the gaps.
        var result = [Body(position: F(basinX, 1.04, -5, 4))]
        for i in 0..<6 {
            let a = Float(i) * tau / 6
            result.append(Body(position: F(basinX + 0.568 * cos(a), 1.05, -5 + 0.568 * sin(a), 4)))
        }
        for i in 0..<3 {
            let a = (Float(i) + 0.25) * tau / 3
            let p = V(basinX + 0.38 * cos(a), 2.02 + 1.12 * Float(i), -5 + 0.38 * sin(a))
            result.append(Body(position: F(p, 4)))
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
            for dz: Float in [-0.223, 0.223] {
                result.append(Body(position: F(s * 2.49, 2.30, s * 7.5 + dz, 1)))
            }
        }
        // Each ring is free. Only the metal bar keeps it in the gallery.
        for i in 0..<10 {
            var ring = Body(position: F(-2.95 + 0.168 * Float(i), 9.68, 0, 0))
            ring.orientation = simd_quatf(angle: .pi * 0.5, axis: V(0, 0, 1)).vector
            result.append(ring)
        }
        return result
    }

    static func camera(_ time: Float) -> Camera {
        func cam(_ eye: V, _ target: V, _ lens: Float = 1.9) -> Camera {
            Camera(from: eye, to: target, lens: lens)
        }
        // A low view against the stone shows the air above the falling lights.
        if time < 8 {
            let a = smooth(0, 6, time)
            let eye = V(3.76 + 0.93 * a, 1.83 + 0.085 * a, -3.04 - 1.845 * a)
            return cam(eye, V(basinX, 1.75 - 0.085 * a, -5), 1.88 + 0.075 * a)
        }
        let t = time - 13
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
        if t < 20 {
            let a = smooth(13, 20, t)
            return cam(
                V(-0.20 + 1.69 * a, 1.62 + 1.29 * a, 5.07 + 1.76 * a),
                V(2.98 - 0.49 * a, 2.24, 5.12 + 2.38 * a), 1.98 + 0.10 * a)
        }
        // Leave time after each impact to see the returning wave.
        if t < 29 {
            let a = smooth(20, 29, t)
            return cam(
                V(-0.72 + 0.83 * a, 1.94 + 0.38 * a, 1.63 - 2.43 * a),
                V(3.24, 2.14 + 0.35 * cos(1.4 * t), 0.50 * sin(1.67 * t)), 1.54)
        }
        if t < 38 {
            let a = smooth(29, 38, t)
            return cam(
                V(1.64 + 0.43 * a, 1.04 + 1.44 * a, -2.61 + 2.22 * a),
                V(3.24, 1.11 + 1.36 * a, -0.42 + 0.67 * a), 1.76)
        }
        if t < 45 {
            let a = smooth(38, 45, t)
            return cam(
                V(4.12 + 1.94 * a, 2.52 + 0.86 * a, -6.84 + 0.29 * a), V(basinX, 1.34, -5), 2.08 + 0.26 * a)
        }
        if t < 49 {
            let a = smooth(45, 49, t)
            return cam(V(4.42 + 0.27 * a, 1.62 + 0.34 * a, -4.58 - 0.80 * a), V(basinX, 1.69, -5.05), 2.13)
        }
        let u = t - 19
        if u < 36 {
            let a = smooth(30, 36, u)
            return cam(
                V(-2.05 + 3.45 * a, 0.65 + 1.2 * a, 6.6 + 3.47 * a), V(-0.24, 0.27, 4.69 + 0.77 * a), 1.88)
        }
        if u < 41 {
            let a = smooth(36, 41, u)
            return cam(V(-2.6 + 3.26 * a, 9.42 + 0.68 * a, 2.88 - 1.6 * a), V(-2.1, 9.65, 0), 2.21)
        }
        if u < 45 {
            let a = smooth(41, 45, u)
            return cam(
                V(-1.85 + 1.5 * a, 1.52 - 0.58 * a, -0.75 - 1.42 * a),
                V(-1.33 + 1.4 * a, 1.45 - 0.62 * a, -5.35), 1.76)
        }
        let a = smooth(45, 49, u)
        return cam(V(0.83 - 1.7 * a, 1.31 + 2.55 * a, -5.7 - 5 * a), V(0.18, 1.44 + 1.56 * a, 6.8), 1.66)
    }
    static func toss(_ frame: Int) -> ThrowKind? {
        switch frame {
        case 34 * 30, 39 * 30, 44 * 30: return .metal
        case 36 * 30 + 15, 41 * 30, 47 * 30: return .jade
        case 49 * 30: return .glassRing
        case 54 * 30: return .crystal
        case 56 * 30: return .metal
        case 974 + 960, 1005 + 960: return .metal
        case 1030 + 960: return .jade
        case 1154 + 960: return .metal
        case 1183 + 960: return .jade
        case 1239 + 960: return .pail
        case 1266 + 960, 1280 + 960: return .mirrorCube
        case 1306 + 960: return .metal
        default: return nil
        }
    }
}
