import simd

let atriumScale: Float = 0.21
enum Atrium {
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

    static let tour = [
        // Leave the shadow of the colonnade. Curve inward before descending
        // to the first group of objects, always travelling down the long axis.
        Shot(
            17, V(5.73, 1.52, 10.76), V(3.43, 1.54, 10.88), V(-0.88, 2.38, 11.50), V(-1.09, 1.10, 9.78),
            V(-2.44, 2.74, 5.5), V(0.58, 1.53, -3.93), 1.68, bend: V(0, 2.52, 0)),
        Shot(
            29, V(-1.44, 0.88, 10.39), V(-0.85, 0.41, 9.37), V(0.6, 0.34, 9.04), V(1.47, 0.62, 8.85),
            V(-0.64, 0.13, 7.53), V(0.76, 0.18, 7.32), 2.24),
        Shot(
            41, V(0.85, 1.78, 6.12), V(1.60, 1.97, 6.55), V(1.57, 2.68, 7.41), V(1.12, 2.87, 8.31),
            V(2.49, 2.14, 7.28), V(2.49, 2.23, 7.62), 2.15),
        // Move from the wood grain on the pail to its mirrored neighbour.
        Shot(
            55, V(-2.12, 0.76, 5.72), V(-1.48, 0.73, 5.92), V(-1.04, 0.73, 6.79), V(-0.63, 0.70, 7.34),
            V(-1.74, 0.51, 3.8), V(-0.05, 0.29, 4.87), 2.26, bend: V(-0.14, 0.04, 0)),
        Shot(
            68, V(1.78, 0.88, 7.61), V(1.26, 1.09, 8.6), V(-1.06, 1.46, 8.61), V(-1.87, 1.80, 7.49),
            V(0.38, 0.28, 4.76), V(-0.42, 0.3, 4.84), 2.04),
        // Let each impact read against a stable focal point on the red silk.
        Shot(
            83, V(-0.94, 1.72, 2.49), V(-0.16, 1.93, 2.02), V(0.22, 2.43, 0.1), V(0.06, 2.21, -1.24),
            V(3.24, 2.06, 0.52), V(3.24, 2.32, -0.46), 1.78, bend: V(0, 0.58, 0)),
        Shot(
            94, V(1.46, 1.10, -2.16), V(1.98, 1.34, -1.69), V(2.12, 2.31, -0.62), V(1.58, 2.78, 0.37),
            V(3.24, 1.37, -0.52), V(3.24, 2.56, 0.29), 2.02),
        // Round the rim to see the rising air first against the pierced metal,
        // then against the door. Hold a low sight line across the globes.
        Shot(
            108, V(4.09, 1.69, -3.12), V(4.16, 1.65, -4.16), V(4.75, 2.16, -5.43), V(4.87, 2.54, -6.14),
            V(6.28, 1.79, -4.81), V(6.28, 1.51, -5.03), 2.01),
        Shot(
            120, V(5.62, 3.51, -6.73), V(5.13, 3.34, -6.99), V(4.28, 2.82, -6.61), V(3.91, 2.31, -5.52),
            V(6.28, 1.40, -5.14), V(6.28, 1.27, -4.75), 2.08),
        Shot(
            132, V(-2.78, 9.36, 2.91), V(-2.19, 9.5, 2.34), V(-0.74, 9.97, 1.79), V(0.27, 10.17, 1.05),
            V(-2.39, 9.64, 0), V(-1.72, 9.64, 0), 2.36),
        Shot(
            145, V(-1.74, 1.35, -1.06), V(-1.27, 0.69, -1.57), V(0.45, 0.91, -2.25), V(1.50, 1.73, -2.84),
            V(-1.61, 0.39, -4.71), V(-0.17, 0.62, -5.64), 1.92),
        Shot(
            158, V(1.56, 2.58, -9.41), V(1.21, 4.12, -10.51), V(-1.13, 8.65, -8.32), V(-1.84, 10.50, -5.06),
            V(-0.43, 1.92, 5.8), V(0.12, 2.61, 4.21), 1.71),
    ]

    static func toss(_ frame: Int) -> ThrowKind? {
        // Cue time in the 30 Hz edit, not a physics tick or a render frame.
        switch frame {
        case 56 * 30, 60 * 30, 70 * 30, 78 * 30, 88 * 30, 115 * 30, 135 * 30: return .metal
        case 58 * 30 + 12, 73 * 30, 81 * 30, 85 * 30, 127 * 30, 137 * 30: return .jade
        case 63 * 30, 92 * 30, 124 * 30: return .glassRing
        case 66 * 30, 110 * 30, 118 * 30: return .crystal
        case 139 * 30, 143 * 30: return .pail
        case 141 * 30, 141 * 30 + 13: return .mirrorCube
        default: return nil
        }
    }
}
