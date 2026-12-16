import simd

// A new interpretation of the Dubrovnik atrium. Metres, +Y up, the long
// axis along Z. All mouldings, soffits and furnishings are ray geometry.
private let ashlar = V(0.52, 0.42, 0.304)
private let ivory = V(0.68, 0.567, 0.407)
private let porphyry = V(0.245, 0.139, 0.087)
private let bronze = V(2.42, 0.234, 0.094)
private let gilt = V(2.89, 0.54, 0.15)
private let iron = V(2.132, 0.105, 0.081)
private let oak = V(0.13, 0.049, 2.017)  // Timber tag in blue.
private let X = V(1, 0, 0)
private let Z = V(0, 0, 1)

extension Mesh {
    // Positive integer tags in the spare vertex channel: alloy and a
    // 10+10 bit octahedral shading normal. The ray triangles stay unchanged.
    private mutating func polish(_ begin: Int, _ tint: V, _ normal: (V) -> V) {
        guard tint.x > 2 else { return }
        let kind = tint == iron ? 1 : (tint == bronze ? 2 : 3)
        for i in begin..<vertices.count {
            let v = vertices[i]
            let a = normal(V(v.x, v.y, v.z))
            let b = a / (abs(a.x) + abs(a.y) + abs(a.z))
            let x = b.z >= 0 ? b.x : (1 - abs(b.y)) * (b.x < 0 ? -1 : 1)
            let y = b.z >= 0 ? b.y : (1 - abs(b.x)) * (b.y < 0 ? -1 : 1)
            let code = (kind << 20) | (Int(x * 511.5 + 512) << 10) | Int(y * 511.5 + 512)
            vertices[i].w = Float(code)
        }
    }

    // Surface of revolution about the vertical. Profiles may turn back
    // inside themselves to give pots a wall, lip and hollow interior.
    private mutating func lathe(
        _ p: V, _ profile: [(Float, Float)], _ tint: V, _ count: Int = 32, ribs: Float = 0
    ) {
        for i in 0..<count {
            func point(_ j: Int, _ k: Int) -> V {
                let t = tau * Float(j % count) / Float(count)
                let (r, h) = profile[k]
                return p + V(cos(t), 0, sin(t)) * (r + ribs * cos(t * 16)) + up * h
            }
            for k in 1..<profile.count {
                let start = vertices.count
                quad(point(i, k - 1), point(i, k), point(i + 1, k), point(i + 1, k - 1), tint)
                if tint.x > 2 {
                    func slope(_ j: Int) -> SIMD2<Float> {
                        let (r, h) = profile[j]
                        let (a, b) = profile[j - 1]
                        return normalize(SIMD2(h - b, a - r))
                    }
                    let face = slope(k)
                    func corner(_ j: Int) -> SIMD2<Float> {
                        guard j > 0 && j < profile.count else { return face }
                        let other = slope(j)
                        return dot(face, other) > 0.77 ? face + other : face
                    }
                    let lower = corner(k - 1)
                    let upper = corner(k + 1)
                    let a = point(i, k - 1)
                    let b = point(i, k)
                    polish(start, tint) { pos in
                        let d = pos - p
                        let radial = unit(V(d.x, 0, d.z))
                        let v = abs(pos.y - a.y) < abs(pos.y - b.y) ? lower : upper
                        return radial * v.x + up * v.y
                    }
                }
            }
        }
    }

    private mutating func oval(_ p: V, _ a: V, _ b: V, _ c: V, _ tint: V, _ n: Int = 12) {
        let start = vertices.count
        func v(_ i: Int, _ k: Int) -> V {
            let t = tau * Float(i % n) / Float(n)
            let h = Float.pi * (Float(k) / Float(n / 2) - 0.5)
            return p + (a * cos(t) + c * sin(t)) * cos(h) + b * sin(h)
        }
        for i in 0..<n {
            for j in 0..<(n / 2) {
                if j > 0 { face(v(i, j), v(i, j + 1), v(i + 1, j), tint) }
                if j + 1 < n / 2 { face(v(i + 1, j), v(i, j + 1), v(i + 1, j + 1), tint) }
            }
        }
        let x = a / simd_length_squared(a)
        let y = b / simd_length_squared(b)
        let z = c / simd_length_squared(c)
        polish(start, tint) { pos in
            let d = pos - p
            return x * dot(x, d) + y * dot(y, d) + z * dot(z, d)
        }
    }

    private mutating func link(_ p: V, _ a: V, _ b: V, _ r: Float, _ tint: V, _ n: Int = 16) {
        let segments = r > 0.014 ? 10 : 6
        let start = vertices.count
        let w = unit(cross(a, b))
        func v(_ i: Int, _ j: Int) -> V {
            let t = tau * Float(i % n) / Float(n)
            let u = tau * Float(j % segments) / Float(segments)
            let radial = unit(a * cos(t) + b * sin(t))
            return p + a * cos(t) + b * sin(t) + (radial * cos(u) + w * sin(u)) * r
        }
        for i in 0..<n {
            for j in 0..<segments { quad(v(i, j), v(i + 1, j), v(i + 1, j + 1), v(i, j + 1), tint) }
        }
        let x = unit(a)
        let y = unit(b)
        polish(start, tint) { pos in
            let d = pos - p
            let radial = x * dot(d, x) + y * dot(d, y)
            let onRing = radial / length(SIMD2(dot(d, x) / length(a), dot(d, y) / length(b)))
            return d - onRing
        }
    }

    private mutating func column(_ base: V, _ high: Bool) {
        let s: Float = high ? 0.58 : 1
        let h: Float = high ? 2.45 : 3.58
        block(base + up * (0.14 * s), V(0.51, 0.14, 0.51) * s, ashlar)
        let foot: [(Float, Float)] = [
            (0.48, 0.25), (0.48, 0.31), (0.405, 0.35), (0.41, 0.42), (0.365, 0.48), (0.345, 0.53),
        ]
        lathe(base, foot.map { ($0.0 * s, $0.1 * s) }, ivory)
        lathe(base, [(0.352 * s, 0.52 * s), (0.337 * s, h - 0.58 * s)], ashlar, 48)
        let capital: [(Float, Float)] = [
            (0.355, -0.6), (0.38, -0.545), (0.36, -0.51), (0.358, -0.47), (0.44, -0.265), (0.47, -0.24),
            (0.47, -0.18), (0.52, -0.155),
        ]
        let top = base + up * h
        lathe(top, capital.map { ($0.0 * s, $0.1 * s) }, ivory)
        for j in 0..<16 {
            let t = tau * Float(j) / 16
            let out = V(cos(t), 0, sin(t))
            let side = cross(out, up)
            oval(
                top + (out * 0.398 - up * 0.356) * s, side * (0.056 * s), (up + out * 0.47) * (0.108 * s),
                out * (0.032 * s), ivory, 8)
        }
        block(top - up * (0.086 * s), V(0.525, 0.086, 0.525) * s, ivory)
        block(top - up * (0.018 * s), V(0.555, 0.025, 0.555) * s, ashlar)
    }

    // One bay: solid spandrel behind separately coursed wedge stones.
    private mutating func arch(
        _ origin: V, _ normal: V, _ half: Float, _ top: Float, _ pointed: Bool = false
    ) {
        let axis = cross(up, normal)
        let r = half * (pointed ? 0.806 : 0.855)
        let border = half - r
        func pt(_ angle: Float, _ t: Float, _ depth: Float) -> V {
            let u = sin(angle)
            let h = cos(angle)
            let lift: Float = pointed ? (1 - abs(u)) * 0.31 : 0
            return origin + axis * ((r + border * t) * u) + up * ((r + border * t) * (h + lift)) + normal
                * depth
        }
        let num = pointed ? 20 : 32
        let thick: Float = pointed ? 0.21 : 0.35
        for i in 0..<num {
            let a = Float.pi * (Float(i) / Float(num) - 0.5)
            let b = Float.pi * (Float(i + 1) / Float(num) - 0.5)
            let color = ivory * (i % 3 == 0 ? 0.83 : 0.98)
            let fillets: [(Float, Float)] = [
                (0, 0), (0, 0.038), (0.10, 0.053), (0.15, 0.071), (0.21, 0.067), (0.25, 0.02), (0.8, 0.02),
                (0.83, 0.062), (0.96, 0.076), (1, 0),
            ]
            quad(pt(a, 0, -thick), pt(b, 0, -thick), pt(b, 0, thick), pt(a, 0, thick), color)
            for s: Float in [-1, 1] {
                for j in 1..<fillets.count {
                    let (u, d) = fillets[j - 1]
                    let (v, e) = fillets[j]
                    let f = s * (thick + d)
                    let g = s * (thick + e)
                    quad(
                        pt(a + 0.0015, u, f), pt(b - 0.0015, u, f), pt(b - 0.0015, v, g),
                        pt(a + 0.0015, v, g), color)
                }
                let p = pt(a, 1, s * thick)
                let q = pt(b, 1, s * thick)
                quad(p, q, V(q.x, top, q.z), V(p.x, top, p.z), ashlar)
                quad(
                    pt(a, 0, s * (thick - 0.003)), pt(b, 0, s * (thick - 0.003)),
                    pt(b, 1, s * (thick - 0.003)), pt(a, 1, s * (thick - 0.003)), porphyry)
            }
        }
    }

    private mutating func planter(_ p: V, _ rng: inout Seed) {
        block(p + up * 0.053, V(0.35, 0.053, 0.35), porphyry)
        lathe(
            p,
            [
                (0.33, 0.10), (0.34, 0.15), (0.26, 0.19), (0.21, 0.21), (0.16, 0.3), (0.17, 0.38),
                (0.23, 0.42), (0.24, 0.47),
            ], porphyry)
        lathe(p, [(0.2, 0.44), (0.34, 0.5), (0.418, 0.61), (0.45, 0.76)], porphyry, 64, ribs: 0.018)
        lathe(p, [(0.46, 0.75), (0.49, 0.78), (0.465, 0.834), (0.39, 0.84), (0.36, 0.71)], ivory)
        lathe(p, [(0.45, 0.71), (0.46, 0.74)], bronze)
        log(p + up * 0.7, p + up * 0.785, 0.39, 0.4, V(0.06, 0.025, 0.018), 24)
        for i in 0..<40 {
            let a = Float(i) * 2.39996
            let dir = V(cos(a), 0, sin(a))
            let u = p + up * 0.8 + dir * (0.24 * rng.next())
            let v = p + up * (0.85 + 0.35 * rng.next()) + dir * (0.27 + 0.25 * rng.next())
            shoot(u, v, blend(V(0.032, 0.12, 0.037), V(0.19, 0.36, 0.051), rng.next()), &rng, 0.43)
            if i % 3 == 0 {
                let flower = i % 2 == 0 ? V(0.82, 0.14, 0.045) : V(0.91, 0.73, 0.40)
                for k in 0..<5 {
                    let t = Float(k) * tau / 5
                    let b = V(sin(t), 0, cos(t))
                    quad(
                        v, v + b * 0.025 + cross(up, b) * 0.023, v + b * 0.065 + up * 0.035,
                        v + b * 0.025 - cross(up, b) * 0.023, flower)
                }
            }
        }
    }

    private mutating func brazier(_ p: V) {
        lathe(
            p,
            [
                (0.01, -0.29), (0.17, -0.27), (0.32, -0.20), (0.45, -0.09), (0.52, 0.045),
                (0.56, 0.115), (0.56, 0.15), (0.50, 0.15), (0.465, 0.055), (0.40, -0.07),
                (0.29, -0.145), (0.005, -0.18),
            ], iron, 112)
        for (r, h): (Float, Float) in [(0.32, -0.196), (0.52, 0.036), (0.55, 0.106), (0.565, 0.148)] {
            link(p + up * h, X * r, Z * r, 0.016, bronze, 112)
        }
        for i in 0..<36 {
            let a = tau * Float(i) / 36
            let out = V(cos(a), 0, sin(a))
            let tangent = cross(up, out)
            let leaf = out * 0.066 + up * 0.108
            oval(
                p + out * 0.437 - up * 0.107, tangent * 0.025, leaf, unit(cross(tangent, leaf)) * 0.013,
                bronze, 12)
            oval(p + out * 0.54 + up * 0.074, cross(up, out) * 0.024, up * 0.023, out * 0.021, gilt, 16)
        }
        for j in 0..<3 {
            let t = Float(j) * tau / 3
            let out = V(cos(t), 0, sin(t))
            let tangent = cross(up, out)
            link(p + out * 0.59 + up * 0.058, out * 0.137, up * 0.136, 0.028, iron, 36)
            let a = p + out * 0.60 + up * 0.194
            let b = p + up * 1.79
            let d = unit(b - a)
            for i in 0..<28 {
                let axis = i % 2 == 0 ? tangent : cross(d, tangent)
                link(blend(a, b, Float(i) / 27), axis * 0.024, d * 0.041, 0.008, bronze, 10)
            }
        }
        log(p + up * 1.78, p + up * 3.48, 0.018, 0.015, iron, 8)
        lathe(p, [(0.01, 1.66), (0.11, 1.75), (0.09, 1.83), (0.03, 1.97)], bronze)
    }

    // Pierced metalwork against lit stone. The fine silhouettes make the
    // refractive wake visible, even with the camera at rest.
    private mutating func wallRose(_ p: V) {
        for r: Float in [0.225, 0.295, 0.81, 0.93, 1.01] {
            link(p, up * r, Z * r, r == 0.93 ? 0.031 : 0.016, iron, 72)
        }
        for i in 0..<16 {
            let a = tau * Float(i) / 16
            let ray = up * cos(a) + Z * sin(a)
            let side = cross(X, ray)
            let mid = p + ray * 0.55
            link(mid, ray * 0.269, side * 0.091, 0.016, bronze, 24)
            link(p + ray * 0.866, ray * 0.053, side * 0.078, 0.013, iron)
            oval(mid - X * 0.022, side * 0.032, ray * 0.117, X * 0.023, gilt, 24)
            log(p + ray * 0.93, p + ray * 1.012, 0.013, 0.019, bronze)
        }
        oval(p, up * 0.214, Z * 0.214, X * 0.088, bronze, 72)
        oval(p - X * 0.073, up * 0.088, Z * 0.088, X * 0.046, gilt, 48)
    }

    // Carved mask with a radial mane on the blind ends of the court.
    private mutating func relief(_ p: V, _ n: V) {
        let u = cross(up, n)
        let color = V(0.405, 0.302, 0.193)
        log(p - n * 0.1, p + n * 0.09, 1.45, 1.42, ashlar, 64)
        for r: Float in [1.32, 1.45] { link(p + n * 0.09, u * r, up * r, 0.046, ivory, 64) }
        for i in 0..<44 {
            let a = tau * Float(i) / 44
            let d = u * cos(a) + up * sin(a)
            let side = cross(n, d)
            let r: Float = i % 2 == 0 ? 1 : 0.85
            oval(
                p + d * (0.845 * r) + n * 0.225, side * 0.116, (d + side * 0.26) * 0.432, n * 0.177, color,
                12)
        }
        let q = p + n * 0.36
        oval(q, u * 0.69, up * 0.81, n * 0.36, ashlar, 32)
        for s: Float in [-1, 1] {
            oval(q + u * (0.51 * s) + up * 0.51, u * 0.188, up * 0.2, n * 0.12, ashlar)
            oval(q + u * (0.29 * s) + up * 0.18 + n * 0.325, u * 0.14, up * 0.065, n * 0.059, porphyry)
            oval(
                q + u * (0.325 * s) + up * 0.315 + n * 0.33, u * 0.28 + up * (0.088 * s), up * 0.105,
                n * 0.11, ivory)
            oval(q + u * (0.195 * s) - up * 0.28 + n * 0.365, u * 0.22, up * 0.214, n * 0.19, ivory, 18)
        }
        oval(q + n * 0.45, u * 0.183, up * 0.34, n * 0.145, ashlar)
        oval(q + n * 0.58 - up * 0.14, u * 0.173, up * 0.099, n * 0.08, porphyry)
        link(q + n * 0.45 - up * 0.67, u * 0.233, up * 0.25, 0.034, bronze, 32)
    }

    static func pail() -> Mesh {
        var m = Mesh()
        let wood = V(0.46, 0.233, 0.088)
        m.lathe(
            .zero,
            [(0.001, -1.69), (1.41, -1.69), (1.78, 1.58), (1.58, 1.58), (1.21, -1.42), (0.001, -1.42)],
            wood, 36)
        for h: Float in [-1.46, -1.26, 1.21, 1.52] {
            let r = 1.61 + h * 0.114
            m.lathe(
                .zero,
                [
                    (r - 0.05, h - 0.05), (r + 0.023, h - 0.05), (r + 0.039, h - 0.034),
                    (r + 0.039, h + 0.034), (r + 0.023, h + 0.05), (r - 0.05, h + 0.05),
                ],
                iron, 72)
            for i in 0..<18 {
                let a = tau * (Float(i) + 0.25) / 18
                let radial = V(cos(a), 0, sin(a))
                m.oval(
                    radial * (r + 0.035) + up * h, cross(up, radial) * 0.034, up * 0.034,
                    radial * 0.019, bronze, 10)
            }
        }
        for i in 0..<24 {
            func point(_ j: Int) -> V {
                let t = Float.pi * Float(j) / 24
                return X * (1.84 * cos(t)) + up * (1.13 + 1.94 * sin(t))
            }
            m.log(point(i), point(i + 1), 0.065, 0.065, bronze, 8)
        }
        for s: Float in [-1, 1] {
            m.log(X * (s * 1.6) + up * 1.13, X * (s * 1.93) + up * 1.13, 0.15, 0.15, iron, 14)
        }
        return m
    }

    private mutating func portal(_ p: V, _ s: Float) {
        let n = -s * X
        block(p + up * 1.52, V(0.074, 1.52, 1.06), porphyry)
        for k in -6...5 {
            let v = p + Z * ((Float(k) + 0.5) * 0.156) + n * 0.095
            block(v + up * 1.454, V(0.04, 1.45, 0.076), oak)
            for h: Float in [0.33, 1.38, 2.52] {
                log(v + n * 0.04 + up * h, v + n * 0.086 + up * h, 0.025, 0.019, gilt, 8)
            }
        }
        for h: Float in [0.33, 1.38, 2.52] {
            block(p + up * h + n * 0.143, V(0.016, 0.046, 0.94), iron)
        }
        for k: Float in [-1, 1] {
            block(p + up * 1.57 + Z * (k * 1.11), V(0.21, 1.57, 0.16), ivory)
            block(p + up * 0.165 + Z * (k * 1.11), V(0.27, 0.165, 0.205), ashlar)
            link(p + up * 1.27 + Z * (0.183 * k) + n * 0.21, up * 0.11, Z * 0.078, 0.019, gilt)
        }
        block(p + up * 3.13, V(0.26, 0.15, 1.4), ivory)
        block(p + up * 3.31, V(0.31, 0.058, 1.48), ashlar)
    }

    static func palace() -> Mesh {
        var m = Mesh()
        var rng = Seed()
        m.wallRose(V(7.668, 2.26, -5))
        m.block(-up * 0.2, V(9, 0.2, 14), ashlar)
        m.log(V(-3.64, 9.76, 0), V(-0.86, 9.76, 0), 0.055, 0.055, bronze, 20)
        m.log(V(-3.67, 9.76, 0), V(-3.38, 9.76, 0), 0.22, 0.16, iron, 24)
        for s: Float in [-1, 1] {
            m.block(X * (8.1 * s) + up * 7, V(0.32, 7.2, 13.4), ashlar)
            m.block(Z * (13.15 * s) + up * 7, V(8.42, 7.2, 0.41), ashlar)
            m.relief(Z * (s * 12.73) + up * 2.83, -s * Z)
            m.arch(Z * (s * 12.44) + up * 3.58, -s * Z, 3.54, 8.35)
            for k in -1...1 {
                m.arch(Z * (s * 12.44) + up * 10.46 + X * (2.5 * Float(k)), -s * Z, 1.25, 13.99, true)
                for j in -5...5 {
                    let v = Z * (s * 12.67) + X * (2.5 * Float(k) + 0.17 * Float(j))
                    m.log(v + up * 8.46, v + up * 11.4, 0.023, 0.023, iron, 6)
                }
            }
            for i in 0...3 {
                let v = Z * (s * 12.44) + X * (Float(i) * 2.5 - 3.75)
                m.column(v + up * 8.01, true)
            }
            for h: Float in [8.14, 8.48, 10.06] {
                m.block(Z * (s * 12.56) + up * h, V(3.77, 0.052, 0.27), h < 9 ? ivory : bronze)
            }
            for i in -2...2 {
                let p = V(s * 7.75, 0, Float(i) * 5)
                m.portal(p + up * 6.37, s)
                if abs(i) < 2 { m.portal(p + Z * 2.35, s) }
            }
            for h: Float in [6.36, 10.96, 14.05] {
                m.block(Z * (s * 12.68) + up * h, V(8.46, 0.102, 0.33), ivory)
                m.block(Z * (s * 12.64) + up * (h + 0.124), V(8.46, 0.037, 0.39), ivory)
            }
            for i in 0...5 {
                let p = X * (s * 3.65) + Z * (Float(i) * 5 - 12.5)
                m.column(p, false)
                if i > 0 && i < 5 {
                    m.planter(p - X * (s * 0.58), &rng)
                    for k in 0..<15 {
                        let top = p + up * 3.64 - X * (s * 0.52) + Z * (rng.next() - 0.5)
                        let bottom = top - up * (0.32 + rng.next() * 1.04) + Z * (rng.next() - 0.5) * 0.37
                        m.shoot(top, bottom, V(0.062, 0.144, 0.027), &rng, 0.61)
                        if k < 5 {
                            m.shoot(
                                bottom, bottom - up * 0.57 + X * 0.13, V(0.075, 0.136, 0.025), &rng, 0.52)
                        }
                    }
                    m.brazier(p - X * (s * 1.16) + up * 2.14)
                    m.block(p - X * (s * 0.56) + up * 5.61, V(0.65, 0.042, 0.035), iron)
                    for k in 0..<4 {
                        let r = 0.225 - Float(k) * 0.034
                        let a = p - X * (s * (0.47 + Float(k) * 0.174)) + up * (5.55 - r)
                        m.link(a, up * r, X * 0.11, 0.017, bronze)
                    }
                }
            }
            for i in -2...2 {
                let p = X * (s * 3.65) + Z * Float(5 * i)
                m.arch(p + up * 3.58, -X * s, 2.5, 6.27)
                // Transverse arches continue into both side aisles.
                m.arch(p + up * 3.58 + Z * 2.5 + X * (s * 2.07), -Z, 2.07, 6.26)
                m.log(
                    p + up * 4.86 - Z * 2.16 - X * (s * 0.46), p + up * 4.86 + Z * 2.16 - X * (s * 0.46),
                    0.034, 0.034, bronze, 10)
                if abs(i) < 2 {
                    m.swag(p - X * (s * 0.58) + up * 7.24, -X * s, i + 1)
                }
            }
            for i in 0...10 {
                let p = X * (s * 3.65) + Z * (Float(i) * 2.5 - 12.5)
                m.column(p + up * 6.37, true)
                if i < 10 {
                    m.arch(p + up * 8.82 + Z * 1.25, -X * s, 1.25, 10.94, true)
                    for k in 0..<7 {
                        let base = p + up * 6.46 + Z * (0.35 + 0.3 * Float(k))
                        m.lathe(
                            base, [(0.085, 0), (0.052, 0.12), (0.092, 0.24), (0.041, 0.44), (0.073, 0.59)],
                            ivory, 12)
                    }
                }
            }
            m.block(X * (s * 3.65) + up * 7.1, V(0.184, 0.074, 12.5), ivory)
            for h: Float in [6.27, 10.97, 14.08] {
                m.block(X * (s * 5.7) + up * h, V(2.51, 0.106, 12.98), ashlar)
                for j in 0...2 {
                    m.block(
                        X * (s * (3.25 - 0.077 * Float(j))) + up * (h - 0.126 + 0.085 * Float(j)),
                        V(0.125, 0.049, 12.84), ivory)
                }
                for i in 0..<100 {
                    m.block(V(s * 3.29, h - 0.214, Float(i) * 0.25 - 12.35), V(0.13, 0.102, 0.061), ivory)
                }
            }
            for i in -2...2 {
                let p = V(s * 3.69, 11.09, Float(5 * i))
                m.block(p + up * 0.395, V(0.29, 0.4, 2.5), ashlar)
                m.block(p + up * 2.69, V(0.29, 0.36, 2.5), ashlar)
                for f: Float in [-1, 1] {
                    m.block(p + up * 1.55 + Z * (1.56 * f), V(0.29, 0.82, 0.94), ashlar)
                    m.block(p + up * 1.55 + Z * (0.66 * f) - X * (s * 0.33), V(0.073, 0.86, 0.072), ivory)
                    m.block(p + up * (1.55 + 0.815 * f) - X * (s * 0.33), V(0.101, 0.069, 0.77), ivory)
                }
                let q = V(Atrium.basinX * s, 0, Float(5 * i))
                m.lathe(
                    q,
                    [
                        (0.96, 0), (0.96, 0.12), (0.875, 0.18), (0.795, 0.51), (0.84, 0.61),
                        (1.17, 0.98), (1.30, 1.09), (1.30, 1.28), (1.27, 1.33), (1.135, 1.33),
                    ], ashlar, 8)
                m.lathe(
                    q, [(1.135, 1.33), (1.09, 1.29), (1.04, 1.0), (0.92, 0.8), (0.8, 0.75)], porphyry, 8)
                m.log(q + up * 0.69, q + up * 0.75, 0.89, 0.87, porphyry, 8)
                for h: Float in [0.18, 0.52, 1.095, 1.285] {
                    let r: Float = h < 0.6 ? 0.875 : 1.30
                    m.lathe(
                        q,
                        [
                            (r - 0.09, h - 0.04), (r + 0.026, h - 0.025), (r + 0.026, h + 0.025),
                            (r - 0.11, h + 0.043),
                        ], ivory, 8)
                }
                for j in 0..<8 {
                    let a = tau * (Float(j) + 0.5) / 8
                    let n = V(cos(a), 0, sin(a))
                    let side = cross(up, n)
                    let v = q + n * 1.204 + up * 1.19
                    m.log(v - side * 0.48 - up * 0.067, v + side * 0.48 - up * 0.067, 0.014, 0.014, bronze)
                    for k in -4...4 {
                        m.link(v + side * (Float(k) * 0.108), side * 0.052, up * 0.052, 0.012, gilt, 10)
                    }
                }
            }
        }
        return m
    }
}
