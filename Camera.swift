import simd

// A cubic dolly rail and an independent quadratic look-at path. Keep some
// velocity through an edit instead of stopping and restarting at every cut.
struct Shot {
    let end: Float
    let a, b, c, d, focus, guide, last: V
    let lens: Float

    init(
        _ end: Float, _ a: V, _ b: V, _ c: V, _ d: V, _ focus: V, _ last: V, _ lens: Float, bend: V = .zero
    ) {
        self.end = end
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.focus = focus
        guide = (focus + last) * 0.5 + bend
        self.last = last
        self.lens = lens
    }

    func camera(_ progress: Float) -> Camera {
        let t = min(1, max(0, progress))
        let u = t * (0.62 + 0.38 * t * (3 - 2 * t))
        let v = 1 - u
        let eye = (a * (v * v * v) + b * (3 * v * v * u)) + (c * (3 * v * u * u) + d * (u * u * u))
        let target = focus * (v * v) + guide * (2 * v * u) + last * (u * u)
        return Camera(from: eye, to: target, lens: lens)
    }
}

extension Array where Element == Shot {
    func camera(_ time: Float) -> Camera {
        var start: Float = 0
        for shot in self {
            if time < shot.end { return shot.camera((time - start) / (shot.end - start)) }
            start = shot.end
        }
        return last!.camera(1)
    }
}

// Split a single flight across the loop point. Both sides see the same
// untouched canopy, with identical lens, heading and velocity at the join.
enum Valley {
    static let ridge = Shot(
        22,
        V(-62, 35, 63), V(-45, 30, 47), V(-20, 26, 36), V(1, 22, 23),
        V(-19, 13, -13), V(3, 10, -16), 2.02, bend: V(4, 0, 1))
    static let forest = Shot(
        10,
        V(-7.6, 1.52, 2.4), V(-8.57, 1.78, 4.54), V(-10.26, 3.52, 6.12), V(-11.25, 4.43, 6.7),
        V(-16, 2.95, 6.28), V(-19, 11.23, 10.6), 1.89)
    static let cascade = [
        Shot(
            7, V(-4.3, 1.97, 8.5), V(-2.41, 1.41, 7.36), V(0.7, 1.31, 7.82), V(3.43, 2.45, 8.14),
            V(-1.83, 1.2, 4.2), V(1.48, 1.36, 3.93), 1.99),
        Shot(
            18, V(6.91, 4.38, 9.64), V(3.62, 4.82, 11.21), V(-4.37, 7.11, 10.77), V(-8.57, 8.14, 6.71),
            V(0, 5.18, 0), V(0, 1.4, 0), 1.54, bend: V(0, -3.72, 0)),
    ]
    static let approach = Shot(
        9, V(29, 37, 42), V(11, 28, 40), V(4, 11, 21), V(6, 4.7, 9),
        V(0, 9, -15), V(0, 2.3, 0), 1.89)
}
