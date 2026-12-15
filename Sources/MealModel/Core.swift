import Foundation
import simd

public typealias V3 = SIMD3<Float>
public typealias V2 = SIMD2<Float>

public struct RNG {
    var s: UInt64
    public init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 &+ 0x1234567 }
    public mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    public mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    public mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * unit() }
}

@inline(__always) func hash3(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
    var h = UInt32(bitPattern: x) &* 374761393 &+ UInt32(bitPattern: y) &* 668265263 &+ UInt32(bitPattern: z) &* 2246822519
    h = (h ^ (h >> 13)) &* 1274126177
    h ^= h >> 16
    return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
}

public func noise(_ p: V3) -> Float {
    let f = V3(p.x.rounded(.down), p.y.rounded(.down), p.z.rounded(.down))
    let ix = Int32(f.x), iy = Int32(f.y), iz = Int32(f.z)
    var t = p - f
    t = t * t * (V3(repeating: 3) - 2 * t)
    func l(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b - a) * k }
    let x00 = l(hash3(ix, iy, iz), hash3(ix + 1, iy, iz), t.x)
    let x10 = l(hash3(ix, iy + 1, iz), hash3(ix + 1, iy + 1, iz), t.x)
    let x01 = l(hash3(ix, iy, iz + 1), hash3(ix + 1, iy, iz + 1), t.x)
    let x11 = l(hash3(ix, iy + 1, iz + 1), hash3(ix + 1, iy + 1, iz + 1), t.x)
    return l(l(x00, x10, t.y), l(x01, x11, t.y), t.z)
}

public func fbm(_ p: V3, _ octaves: Int = 4) -> Float {
    var a: Float = 0.5, sum: Float = 0, q = p
    for _ in 0..<octaves {
        sum += a * (noise(q) * 2 - 1)
        q = q * 2.03 + V3(17.1, 3.7, 9.2)
        a *= 0.5
    }
    return sum
}

public func worley(_ p: V3) -> (Float, Float) {
    let f = V3(p.x.rounded(.down), p.y.rounded(.down), p.z.rounded(.down))
    let ix = Int32(f.x), iy = Int32(f.y), iz = Int32(f.z)
    var best: Float = 9, id: Float = 0
    for dz in Int32(-1)...1 {
        for dy in Int32(-1)...1 {
            for dx in Int32(-1)...1 {
                let cx = ix + dx, cy = iy + dy, cz = iz + dz
                let q = V3(Float(cx) + hash3(cx, cy, cz), Float(cy) + hash3(cy, cz, cx &+ 7), Float(cz) + hash3(cz, cx, cy &+ 13))
                let d = simd_length_squared(q - p)
                if d < best { best = d; id = hash3(cx &+ 31, cy &+ 17, cz &+ 5) }
            }
        }
    }
    return (min(sqrt(best), 1), id)
}

public func ringNoise(_ theta: Float, _ freq: Float, _ seed: Float, _ octaves: Int = 3) -> Float {
    fbm(V3(cos(theta) * freq, sin(theta) * freq, seed), octaves)
}

public func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
public func lerp(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
public func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }
public func sstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = clamp01((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}
func safeNormalize(_ v: V3) -> V3 {
    let l = simd_length(v)
    return l > 1e-12 ? v / l : V3(0, 1, 0)
}

public func translate(_ t: V3) -> simd_float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
    return m
}
public func rotate(_ axis: V3, _ angle: Float) -> simd_float4x4 {
    simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
}
public func scaleM(_ s: V3) -> simd_float4x4 {
    simd_float4x4(diagonal: SIMD4<Float>(s.x, s.y, s.z, 1))
}
public func quat(_ axis: V3, _ degrees: Float) -> simd_quatf {
    simd_quatf(angle: degrees * .pi / 180, axis: simd_normalize(axis))
}

public func catmullRom<T: SIMD>(_ pts: [T], per: Int, head: T? = nil, tail: T? = nil) -> [T] where T.Scalar == Float {
    guard pts.count > 1 else { return pts }
    var out: [T] = []
    for i in 0..<(pts.count - 1) {
        let p0 = i > 0 ? pts[i - 1] : (head ?? pts[0])
        let p1 = pts[i], p2 = pts[i + 1]
        let p3 = i + 2 < pts.count ? pts[i + 2] : (tail ?? pts[pts.count - 1])
        for s in 0..<per {
            let t = Float(s) / Float(per)
            let t2 = t * t, t3 = t2 * t
            let a = p1 * 2
            let b = (p2 - p0) * t
            let c = (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2
            let d = (p1 * 3 - p0 - p2 * 3 + p3) * t3
            out.append((a + b + c + d) * 0.5)
        }
    }
    out.append(pts[pts.count - 1])
    return out
}

public func roundCorners(_ path: [V3], radius: Float, steps: Int = 4, closed: Bool = false) -> [V3] {
    var out: [V3] = []
    let n = path.count
    for i in 0..<n {
        if !closed && (i == 0 || i == n - 1) { out.append(path[i]); continue }
        let p = path[i], a = path[(i + n - 1) % n], b = path[(i + 1) % n]
        let da = simd_length(a - p), db = simd_length(b - p)
        let r = min(radius, min(da, db) * 0.45)
        let s = p + (a - p) / da * r, e = p + (b - p) / db * r
        for k in 0...steps {
            let t = Float(k) / Float(steps)
            let q = s * ((1 - t) * (1 - t)) + p * (2 * t * (1 - t)) + e * (t * t)
            out.append(q)
        }
    }
    return out
}

public func subdividePath(_ path: [V3], maxLen: Float) -> [V3] {
    var out: [V3] = [path[0]]
    for i in 1..<path.count {
        let a = path[i - 1], b = path[i]
        let n = max(1, Int((simd_length(b - a) / maxLen).rounded(.up)))
        for k in 1...n { out.append(a + (b - a) * (Float(k) / Float(n))) }
    }
    return out
}

public func roundedRect(hw: Float, hd: Float, r: Float, k: Int = 5, y: Float = 0) -> [V3] {
    let rr = max(min(r, min(hw, hd)), 0.00001)
    let cx = hw - rr, cz = hd - rr
    let centers: [(Float, Float, Float)] = [(cx, cz, 0), (-cx, cz, .pi / 2), (-cx, -cz, .pi), (cx, -cz, 1.5 * .pi)]
    var out: [V3] = []
    for (x, z, a0) in centers {
        for s in 0...k {
            let a = a0 + .pi / 2 * Float(s) / Float(k)
            out.append(V3(x + rr * cos(a), y, z + rr * sin(a)))
        }
    }
    return out
}

public struct Mesh {
    public var positions: [V3] = []
    public var normals: [V3] = []
    public var uvs: [V2] = []
    public var colors: [V3] = []
    public var indices: [UInt32] = []
    public init() {}

    public var triangleCount: Int { indices.count / 3 }

    public mutating func append(_ o: Mesh) {
        let base = UInt32(positions.count)
        positions += o.positions
        normals += o.normals
        uvs += o.uvs
        indices += o.indices.map { $0 + base }
    }

    public func transformed(_ m: simd_float4x4) -> Mesh {
        var out = self
        let nm = simd_float3x3(
            V3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
            V3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
            V3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        ).inverse.transpose
        for i in 0..<positions.count {
            let p = m * SIMD4<Float>(positions[i].x, positions[i].y, positions[i].z, 1)
            out.positions[i] = V3(p.x, p.y, p.z)
        }
        for i in 0..<normals.count { out.normals[i] = safeNormalize(nm * normals[i]) }
        return out
    }

    public func scaledUV(_ s: V2) -> Mesh {
        var out = self
        for i in 0..<uvs.count { out.uvs[i] = uvs[i] * s }
        return out
    }

    public mutating func computeNormals(creaseCos: Float = 0.3) {
        var acc = [V3](repeating: .zero, count: positions.count)
        var t = 0
        while t < indices.count {
            let a = Int(indices[t]), b = Int(indices[t + 1]), c = Int(indices[t + 2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            acc[a] += n; acc[b] += n; acc[c] += n
            t += 3
        }
        var groups: [SIMD3<Int32>: [Int]] = [:]
        groups.reserveCapacity(positions.count)
        for (i, p) in positions.enumerated() {
            let key = SIMD3<Int32>(Int32((p.x * 2e5).rounded()), Int32((p.y * 2e5).rounded()), Int32((p.z * 2e5).rounded()))
            groups[key, default: []].append(i)
        }
        var out = acc
        for (_, g) in groups where g.count > 1 {
            let ns = g.map { safeNormalize(acc[$0]) }
            let zero = g.map { simd_length_squared(acc[$0]) < 1e-24 }
            for ai in 0..<g.count {
                var s = V3.zero
                for bi in 0..<g.count where zero[ai] || simd_dot(ns[ai], ns[bi]) > creaseCos { s += acc[g[bi]] }
                out[g[ai]] = s
            }
        }
        normals = out.map(safeNormalize)
    }

    public static func loft(_ rings: [[V3]], vs: [Float]? = nil, closed: Bool = true, flip: Bool = false,
                            uv: ((V3, Float, Float) -> V2)? = nil) -> Mesh {
        let n = rings[0].count
        let cols = closed ? n + 1 : n
        var vv = vs ?? []
        if vs == nil {
            var acc: Float = 0
            vv = [0]
            for j in 1..<rings.count {
                var d: Float = 0
                for i in 0..<n { d += simd_length(rings[j][i] - rings[j - 1][i]) }
                acc += d / Float(n)
                vv.append(acc)
            }
            if acc > 0 { vv = vv.map { $0 / acc } }
        }
        var m = Mesh()
        m.positions.reserveCapacity(rings.count * cols)
        for (j, ring) in rings.enumerated() {
            for i in 0..<cols {
                let p = ring[i % n]
                let u = Float(i) / Float(cols - 1)
                m.positions.append(p)
                m.uvs.append(uv?(p, u, vv[j]) ?? V2(u, vv[j]))
            }
        }
        for j in 0..<(rings.count - 1) {
            for i in 0..<(cols - 1) {
                let a = UInt32(j * cols + i), b = a + 1, c = a + UInt32(cols), d = c + 1
                let tris: [(UInt32, UInt32, UInt32)] = flip ? [(a, b, c), (b, d, c)] : [(a, c, b), (b, c, d)]
                for (x, y, z) in tris {
                    let px = m.positions[Int(x)], py = m.positions[Int(y)], pz = m.positions[Int(z)]
                    if px == py || py == pz || px == pz { continue }
                    m.indices += [x, y, z]
                }
            }
        }
        m.computeNormals()
        return m
    }

    /// Profile points are (radius, height, v).
    public static func lathe(_ profile: [V3], segments: Int = 64, flip: Bool = false,
                             warp: ((V3, Float) -> V3)? = nil, uv: ((V3, Float, Float) -> V2)? = nil) -> Mesh {
        let rings: [[V3]] = profile.map { p in
            (0..<segments).map { i in
                let th = 2 * Float.pi * Float(i) / Float(segments)
                let q = V3(max(p.x, 0) * cos(th), p.y, max(p.x, 0) * sin(th))
                return warp?(q, th) ?? q
            }
        }
        return loft(rings, vs: profile.map { $0.z }, flip: flip, uv: uv)
    }

    public static func roundedBox(w: Float, d: Float, corner: Float, profile: [(Float, Float)], k: Int = 5,
                                  caps: Bool = true, hard: Bool = true,
                                  uv: ((V3, Float, Float) -> V2)? = nil) -> Mesh {
        var rings: [[V3]] = profile.map { roundedRect(hw: w / 2 - $0.0, hd: d / 2 - $0.0, r: corner - $0.0, k: k, y: $0.1) }
        if caps {
            let n = rings[0].count
            let first = rings[0], last = rings[rings.count - 1]
            if hard { rings.insert(first, at: 0); rings.append(last) }
            rings.insert([V3](repeating: V3(0, profile[0].1, 0), count: n), at: 0)
            rings.append([V3](repeating: V3(0, profile[profile.count - 1].1, 0), count: n))
        }
        return loft(rings, uv: uv)
    }

    public static func box(_ w: Float, _ h: Float, _ d: Float, bevel: Float = 0.002,
                           uv: ((V3, Float, Float) -> V2)? = nil) -> Mesh {
        roundedBox(w: w, d: d, corner: bevel, profile: [(bevel, 0), (0, bevel), (0, h - bevel), (bevel, h)], k: 2, uv: uv)
    }

    public static func sheet(nx: Int, nz: Int, thickness: Float = 0, uv: ((V3, Float, Float) -> V2)? = nil,
                             _ f: (Float, Float) -> V3) -> Mesh {
        var rings: [[V3]] = []
        for j in 0...nz {
            rings.append((0...nx).map { f(Float($0) / Float(nx), Float(j) / Float(nz)) })
        }
        let vs = (0...nz).map { Float($0) / Float(nz) }
        var m = loft(rings, vs: vs, closed: false, uv: uv)
        guard thickness > 0 else { return m }
        let cols = nx + 1
        let topCount = m.positions.count
        for i in 0..<topCount {
            m.positions.append(m.positions[i] - m.normals[i] * thickness)
            m.uvs.append(m.uvs[i])
        }
        let topIdx = m.indices
        var t = 0
        while t < topIdx.count {
            m.indices += [topIdx[t] + UInt32(topCount), topIdx[t + 2] + UInt32(topCount), topIdx[t + 1] + UInt32(topCount)]
            t += 3
        }
        var loop: [Int] = []
        for i in 0..<nx { loop.append(i) }
        for j in 0..<nz { loop.append(j * cols + nx) }
        for i in stride(from: nx, to: 0, by: -1) { loop.append(nz * cols + i) }
        for j in stride(from: nz, to: 0, by: -1) { loop.append(j * cols) }
        for e in 0..<loop.count {
            let p = loop[e], q = loop[(e + 1) % loop.count]
            let base = UInt32(m.positions.count)
            m.positions += [m.positions[p], m.positions[q], m.positions[p + topCount], m.positions[q + topCount]]
            m.uvs += [m.uvs[p], m.uvs[q], m.uvs[p], m.uvs[q]]
            m.indices += [base, base + 1, base + 2, base + 1, base + 3, base + 2]
        }
        m.computeNormals()
        return m
    }

    public static func tube(_ path: [V3], segments: Int = 12, caps: Bool = true, twist: Float = 0, closed: Bool = false,
                            normalHint: V3 = V3(1, 0, 0), section: (Float, Float) -> V2) -> Mesh {
        let n = path.count
        var rings: [[V3]] = []
        var normal = normalHint
        func tangent(_ j: Int) -> V3 {
            if closed { return safeNormalize(path[(j + 1) % n] - path[(j + n - 1) % n]) }
            return safeNormalize(path[min(j + 1, n - 1)] - path[max(j - 1, 0)])
        }
        let t0 = tangent(0)
        if abs(simd_dot(normal, t0)) > 0.9 { normal = V3(0, 0, 1) }
        var lens: [Float] = [0]
        for j in 1..<n { lens.append(lens[j - 1] + simd_length(path[j] - path[j - 1])) }
        let total = max(lens[n - 1], 1e-9)
        for j in 0..<n {
            let tg = tangent(j)
            normal = safeNormalize(normal - tg * simd_dot(normal, tg))
            let bi = simd_cross(normal, tg)
            let t = lens[j] / total
            rings.append((0..<segments).map { i in
                let a = twist + 2 * Float.pi * Float(i) / Float(segments)
                let s = section(a, t)
                return path[j] + normal * s.x + bi * s.y
            })
        }
        var vs = lens.map { $0 / total }
        if closed {
            rings.append(rings[0]); vs.append(1)
        } else if caps {
            rings.insert(rings[0], at: 0); vs.insert(0, at: 0)
            rings.insert([V3](repeating: path[0], count: segments), at: 0); vs.insert(0, at: 0)
            rings.append(rings[rings.count - 1]); vs.append(1)
            rings.append([V3](repeating: path[n - 1], count: segments)); vs.append(1)
        }
        return loft(rings, vs: vs)
    }

    public static func tube(_ path: [V3], radius: Float, segments: Int = 12, caps: Bool = true, closed: Bool = false) -> Mesh {
        tube(path, segments: segments, caps: caps, closed: closed) { a, _ in V2(cos(a), sin(a)) * radius }
    }

    public static func ellipsoid(_ radii: V3, segments: Int = 12, rings: Int = 6) -> Mesh {
        let profile: [V3] = (0...rings).map { j in
            let a = -Float.pi / 2 + Float.pi * Float(j) / Float(rings)
            return V3(cos(a), sin(a), Float(j) / Float(rings))
        }
        var m = lathe(profile, segments: segments)
        for i in 0..<m.positions.count { m.positions[i] *= radii }
        m.computeNormals()
        return m
    }
}

public func autoV(_ pts: [V2]) -> [V3] {
    var acc: [Float] = [0]
    for i in 1..<pts.count { acc.append(acc[i - 1] + simd_length(pts[i] - pts[i - 1])) }
    let total = max(acc[pts.count - 1], 1e-9)
    return pts.enumerated().map { V3($1.x, $1.y, acc[$0] / total) }
}

public func smoothProfile(_ pts: [V2], per: Int = 4, flatEnds: Bool = true) -> [V3] {
    let lo = pts.map { $0.y }.min()!, hi = pts.map { $0.y }.max()!
    let head: V2? = flatEnds ? V2(-pts[1].x, pts[1].y) : nil
    let tail: V2? = flatEnds ? V2(-pts[pts.count - 2].x, pts[pts.count - 2].y) : nil
    let s = catmullRom(pts, per: per, head: head, tail: tail).map { V2(max($0.x, 0), min(max($0.y, lo), hi)) }
    return autoV(s)
}
