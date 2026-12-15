import Foundation
import simd
import CoreGraphics
import ImageIO

public struct RenderOptions {
    public var width = 1280
    public var height = 800
    public var target = V3(0, 0.06, 0)
    public var distance: Float = 0.8
    public var azimuth: Float = 0.42
    public var elevation: Float = 0.42
    public var fov: Float = 36
    public var lens: Float = 0.0028
    public var studio = false
    public var amounts: [String: Float] = [:]
    public var exposure: Float = 1
    public var gpu = true
    public init() {}
}

struct RTMat {
    var color = V3(0.8, 0.8, 0.8)
    var tex: Int32 = -1
    var rtex: Int32 = -1
    var ntex: Int32 = -1
    var etex: Int32 = -1
    var rough: Float = 0.5
    var metal: Float = 0
    var coat: Float = 0
    var emit = V3.zero
    var kind: UInt8 = 0
    var transmit: Float = 0
    var ior: Float = 1.5
    var tint = V3(1, 1, 1)
    var nscale: Float = 1
    var displaces = false
    var sss: Float = 0
    var scale: Float = 1
    var coatRough: Float = 0.07
    var fog: Float = -1
    var wet: Float = 0
}

struct RTLight {
    var rect = false
    var c = V3.zero
    var r: Float = 0
    var u = V3.zero
    var v = V3.zero
    var n = V3.zero
    var L = V3.zero
    var visible = true
    var power: Float = 0
}

final class RTTexture {
    let w: Int, h: Int
    let px: UnsafeMutablePointer<V3>

    init(_ data: Data, linearize: Bool) {
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let iw = img.width, ih = img.height
        w = iw; h = ih
        var bytes = [UInt8](repeating: 0, count: iw * ih * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: iw, height: ih, bitsPerComponent: 8, bytesPerRow: iw * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: iw, height: ih))
        }
        px = UnsafeMutablePointer<V3>.allocate(capacity: iw * ih)
        var lut = [Float](repeating: 0, count: 256)
        for i in 0..<256 {
            let c = Float(i) / 255
            lut[i] = linearize ? (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)) : c
        }
        for i in 0..<(w * h) { px[i] = V3(lut[Int(bytes[i * 4])], lut[Int(bytes[i * 4 + 1])], lut[Int(bytes[i * 4 + 2])]) }
    }

    @inline(__always) func sample(_ uv: V2) -> V3 {
        var fu = uv.x - uv.x.rounded(.down), fv = 1 - (uv.y - uv.y.rounded(.down))
        fu = fu * Float(w) - 0.5; fv = fv * Float(h) - 0.5
        let x0 = Int(fu.rounded(.down)), y0 = Int(fv.rounded(.down))
        let tx = fu - Float(x0), ty = fv - Float(y0)
        let xa = (x0 % w + w) % w, xb = ((x0 + 1) % w + w) % w
        let ya = (y0 % h + h) % h, yb = ((y0 + 1) % h + h) % h
        let a = px[ya * w + xa], b = px[ya * w + xb], c = px[yb * w + xa], d = px[yb * w + xb]
        return (a + (b - a) * tx) * (1 - ty) + (c + (d - c) * tx) * ty
    }
}

struct Rand {
    var s: UInt32
    @inline(__always) mutating func f() -> Float {
        s = s &* 747796405 &+ 2891336453
        var w = ((s >> ((s >> 28) &+ 4)) ^ s) &* 277803737
        w = (w >> 22) ^ w
        return Float(w >> 8) * (1.0 / 16777216.0)
    }
}

struct RTHit {
    var t: Float = .greatestFiniteMagnitude
    var tri: Int32 = -1
    var u: Float = 0
    var v: Float = 0
}

public final class PathTracer {
    struct BNode { var lo: V3; var hi: V3; var a: Int32; var b: Int32; var axis: Int32; var pad: Int32 = 0 }

    var nodes: UnsafeMutablePointer<BNode>!
    var nodeCount = 0
    var triCount = 0
    var v0: UnsafeMutablePointer<V3>!, e1: UnsafeMutablePointer<V3>!, e2: UnsafeMutablePointer<V3>!
    var n0: UnsafeMutablePointer<V3>!, n1: UnsafeMutablePointer<V3>!, n2: UnsafeMutablePointer<V3>!
    var tg: UnsafeMutablePointer<V3>!, bt: UnsafeMutablePointer<V3>!
    var t0: UnsafeMutablePointer<V2>!, t1: UnsafeMutablePointer<V2>!, t2: UnsafeMutablePointer<V2>!
    var tm: UnsafeMutablePointer<Int32>!
    var mats: [RTMat] = []
    var textures: [RTTexture] = []
    var lights: [RTLight] = []
    var envTop = V3(0.02, 0.02, 0.02), envBottom = V3(0.02, 0.02, 0.02)
    let opt: RenderOptions
    var sum: UnsafeMutablePointer<V3>
    var featN: UnsafeMutablePointer<V3>
    var featA: UnsafeMutablePointer<V3>
    var featZ: UnsafeMutablePointer<Float>
    public var denoise = true
    public private(set) var passes = 0
    var autoScale: Float = 0
    let camPos: V3, camF: V3, camR: V3, camU: V3
    let sigma = V3(60, 160, 340)
    var gpu: GPUTracer?
    var gpuDirty = false
    public var usingGPU: Bool { gpu != nil }

    public init(_ options: RenderOptions) {
        opt = options
        let dir = V3(sin(opt.azimuth) * cos(opt.elevation), sin(opt.elevation), cos(opt.azimuth) * cos(opt.elevation))
        camPos = opt.target + dir * opt.distance
        camF = simd_normalize(opt.target - camPos)
        camR = simd_normalize(simd_cross(camF, V3(0, 1, 0)))
        camU = simd_cross(camR, camF)
        sum = UnsafeMutablePointer<V3>.allocate(capacity: opt.width * opt.height)
        sum.initialize(repeating: .zero, count: opt.width * opt.height)
        featN = UnsafeMutablePointer<V3>.allocate(capacity: opt.width * opt.height)
        featN.initialize(repeating: .zero, count: opt.width * opt.height)
        featA = UnsafeMutablePointer<V3>.allocate(capacity: opt.width * opt.height)
        featA.initialize(repeating: .zero, count: opt.width * opt.height)
        featZ = UnsafeMutablePointer<Float>.allocate(capacity: opt.width * opt.height)
        featZ.initialize(repeating: 0, count: opt.width * opt.height)
        build()
        if opt.gpu { gpu = GPUTracer(self) }
    }

    private func syncGPU() {
        guard let gpu, gpuDirty else { return }
        gpu.read(into: sum, featN, featA, featZ)
        gpuDirty = false
    }

    // MARK: Scene

    private func build() {
        let meal = Meal.build()
        let diner = Diner.build()
        var texIndex: [String: Int32] = [:]
        var matIndex: [String: Int32] = [:]
        let lock = NSLock()
        var wanted: [(String, Bool)] = []
        for m in meal.materials + diner.materials {
            if let t = m.texture { wanted.append((t, true)) }
            if let t = m.emissiveTexture { wanted.append((t, true)) }
            if let t = m.roughnessMap { wanted.append((t, false)) }
            if let t = m.normalMap { wanted.append((t, false)) }
        }
        var unique: [(String, Bool)] = []
        for w in wanted where !unique.contains(where: { $0.0 == w.0 }) { unique.append(w) }
        var loaded = [RTTexture?](repeating: nil, count: unique.count)
        DispatchQueue.concurrentPerform(iterations: unique.count) { i in
            let t = RTTexture(Tex.make(unique[i].0), linearize: unique[i].1)
            lock.lock(); loaded[i] = t; lock.unlock()
        }
        for (i, u) in unique.enumerated() { texIndex[u.0] = Int32(i); textures.append(loaded[i]!) }

        for m in meal.materials + diner.materials where matIndex[m.name] == nil {
            var r = RTMat()
            r.color = V3(pow(m.color.x, 2.2), pow(m.color.y, 2.2), pow(m.color.z, 2.2))
            r.rough = m.roughness; r.metal = m.metallic; r.coat = m.clearcoat; r.ior = m.ior
            r.emit = m.emissive
            if let t = m.texture { r.tex = texIndex[t] ?? -1 }
            if let t = m.roughnessMap { r.rtex = texIndex[t] ?? -1 }
            if let t = m.normalMap { r.ntex = texIndex[t] ?? -1 }
            if let t = m.emissiveTexture { r.etex = texIndex[t] ?? -1; r.emit = V3(repeating: 1.6) }
            switch m.name {
            case "CupPlastic": r.fog = 0.118; r.kind = 1; r.transmit = 0.985; r.tint = V3(0.975, 0.985, 0.99); r.rough = 0.03; r.color = V3(0.8, 0.82, 0.85)
            case "LidPlastic": r.kind = 1; r.transmit = 0.9; r.tint = V3(0.96, 0.975, 0.985); r.color = V3(0.80, 0.83, 0.87); r.rough = 0.2
            case "ShakerGlass": r.kind = 1; r.transmit = 0.94; r.tint = V3(0.97, 0.98, 0.98); r.rough = 0.03
            case "Condensation": r.kind = 2; r.ior = 1.33
            case "Ice": r.kind = 2; r.ior = 1.31; r.displaces = true
            case "ColaLiquid": r.kind = 3; r.ior = 1.33
            case "Lettuce": r.kind = 4; r.transmit = 0.5; r.tint = V3(0.5, 0.8, 0.2); r.nscale = 0.6; r.coatRough = 0.15; r.wet = 0.35
            case "Wrapper": r.kind = 4; r.transmit = 0.14; r.tint = V3(1, 0.9, 0.85); r.scale = 0.85
            case "Onion": r.kind = 4; r.transmit = 0.2; r.tint = V3(1, 0.85, 0.95)
            case "LampShade": r.kind = 0
            case "Bun": r.nscale = 0.7; r.sss = 0.05; r.coat = 0.6; r.coatRough = 0.17; r.wet = 0.25
            case "Fry": r.nscale = 0.2; r.sss = 0.25; r.coatRough = 0.15; r.wet = 0.5
            case "Liner": r.scale = 0.7
            case "Vinyl2": r.scale = 1
            case "Cheese": r.sss = 0.3; r.coat = 0.5; r.coatRough = 0.16; r.wet = 0.3
            case "Patty": r.nscale = 0.6; r.coatRough = 0.13; r.wet = 0.7
            case "Ketchup", "BottleRed", "BottleYellow": r.coatRough = 0.13; if m.name == "Ketchup" { r.wet = 0.12 }
            case "Sauce": r.coatRough = 0.2
            case "Tomato": r.nscale = 0.6; r.sss = 0.25; r.coatRough = 0.13; r.wet = 0.25
            case "Pickle": r.sss = 0.2; r.coatRough = 0.13; r.wet = 0.3
            case "Napkin": r.nscale = 0.3
            case "TrayPlastic": r.nscale = 0.4
            case "Vinyl": r.nscale = 0.15
            case "NeonPink", "NeonCyan": r.emit = m.emissive * 1.4
            default: break
            }
            matIndex[m.name] = Int32(mats.count)
            mats.append(r)
        }

        var P: [V3] = [], N: [V3] = [], UV: [V2] = [], M: [Int32] = []
        var lo = V3(repeating: .greatestFiniteMagnitude), hi = -lo
        func emit(_ mesh: Mesh, _ m: simd_float4x4, _ mat: Int32) {
            let nm = simd_float3x3(V3(m.columns.0.x, m.columns.0.y, m.columns.0.z), V3(m.columns.1.x, m.columns.1.y, m.columns.1.z), V3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
            let hasN = mesh.normals.count == mesh.positions.count, hasUV = mesh.uvs.count == mesh.positions.count
            for i in mesh.indices {
                let k = Int(i)
                let p = m * SIMD4<Float>(mesh.positions[k].x, mesh.positions[k].y, mesh.positions[k].z, 1)
                let q = V3(p.x, p.y, p.z)
                P.append(q); lo = simd_min(lo, q); hi = simd_max(hi, q)
                N.append(hasN ? simd_normalize(nm * mesh.normals[k]) : .zero)
                UV.append(hasUV ? mesh.uvs[k] : .zero)
            }
            for _ in 0..<(mesh.indices.count / 3) { M.append(mat) }
        }

        let table = USDWriter.partTable(meal)
        var maxExplode: [String: Float] = [:]
        for p in table.parts { maxExplode[p.group] = max(maxExplode[p.group] ?? 0, simd_length(V3(p.explode[0], p.explode[1], p.explode[2]))) }
        var info: [String: (String, V3)] = [:]
        for g in table.groups { info[g.name] = (g.name, V3(g.explode[0], g.explode[1], g.explode[2])) }
        for p in table.parts { info[p.name] = (p.group, V3(p.explode[0], p.explode[1], p.explode[2])) }

        var bulbs: [V3] = []
        func visit(_ node: Node, _ parent: simd_float4x4, exploding: Bool) {
            var offset = V3.zero
            if exploding, let (group, e) = info[node.name] {
                let a = opt.amounts[group] ?? 0
                let mx = maxExplode[group] ?? 0
                let order = mx > 0 ? simd_length(e) / mx : 0
                let t = min(max(a * 1.35 - order * 0.35, 0), 1)
                offset = e * (t * t * (3 - 2 * t))
            }
            let m = parent * translate(node.position + offset) * simd_float4x4(node.rotation)
            if let mesh = node.mesh, let name = node.material, let mi = matIndex[name] {
                if node.name.hasPrefix("LampBulb") {
                    var c = V3.zero
                    for p in mesh.positions { c += p }
                    c /= Float(max(mesh.positions.count, 1))
                    let w = m * SIMD4<Float>(c.x, c.y, c.z, 1)
                    bulbs.append(V3(w.x, w.y, w.z))
                } else {
                    emit(mesh, m, mi)
                }
            }
            for c in node.children { visit(c, m, exploding: exploding) }
        }
        visit(meal.root, translate(V3(0, 0.0004, 0)), exploding: true)

        if opt.studio {
            let prof = autoV([V2(0, -0.0001), V2(0.60, -0.0001), V2(0.615, -0.002), V2(0.62, -0.008), V2(0.62, -0.03), V2(0.60, -0.035), V2(0, -0.035)])
            let top = Mesh.lathe(prof, segments: 128, uv: { p, _, _ in V2(p.x * 1.3, p.z * 1.3) })
            emit(top, matrix_identity_float4x4, matIndex["TableWood"] ?? 0)
            var floorM = RTMat(); floorM.color = V3(0.13, 0.128, 0.125); floorM.rough = 0.7
            mats.append(floorM)
            var floor = Mesh()
            floor.positions = [V3(-8, -0.75, -8), V3(8, -0.75, -8), V3(8, -0.75, 8), V3(-8, -0.75, 8)]
            floor.normals = [V3](repeating: V3(0, 1, 0), count: 4)
            floor.uvs = [V2](repeating: .zero, count: 4)
            floor.indices = [0, 2, 1, 0, 3, 2]
            emit(floor, matrix_identity_float4x4, Int32(mats.count - 1))
            envTop = V3(0.10, 0.10, 0.105); envBottom = V3(0.07, 0.068, 0.066)
            func rect(_ c: V3, toward: V3, hu: Float, hv: Float, L: V3) {
                let n = simd_normalize(toward - c)
                let u = simd_normalize(simd_cross(n, abs(n.y) > 0.95 ? V3(1, 0, 0) : V3(0, 1, 0)))
                let v = simd_cross(n, u)
                lights.append(RTLight(rect: true, c: c, u: u * hu, v: v * hv, n: n, L: L, visible: true))
            }
            rect(V3(0.75, 1.15, 0.85), toward: V3(0, 0.05, 0), hu: 0.42, hv: 0.42, L: V3(1, 0.96, 0.9) * 34)
            rect(V3(-1.2, 0.7, 0.5), toward: V3(0, 0.05, 0), hu: 0.5, hv: 0.6, L: V3(0.85, 0.92, 1) * 2.2)
            rect(V3(-0.5, 0.9, -1.1), toward: V3(0, 0.08, 0), hu: 0.16, hv: 0.6, L: V3(1, 0.97, 0.94) * 16)
        } else {
            visit(diner.root, matrix_identity_float4x4, exploding: false)
            for b in bulbs {
                lights.append(RTLight(c: b, r: 0.03, L: V3(1, 0.80, 0.54) * 900, visible: true))
            }
            lights.append(RTLight(c: V3(0.30, 0.60, -0.22), r: 0.06, L: V3(6, 0.9, 2.6) * 2.4, visible: false))
            let bc = V3(-0.08, 0.52, -0.27)
            let bn = simd_normalize(V3(0, 0.05, 0.02) - bc)
            let bu = simd_normalize(simd_cross(bn, V3(0, 1, 0)))
            lights.append(RTLight(rect: true, c: bc, u: bu * 0.36, v: simd_cross(bn, bu) * 0.13, n: bn, L: V3(1, 0.95, 0.88) * 8, visible: false))
            let fc = V3(0.18, 0.30, 0.62)
            let fn = simd_normalize(V3(0, 0.06, 0.02) - fc)
            let fu = simd_normalize(simd_cross(fn, V3(0, 1, 0)))
            lights.append(RTLight(rect: true, c: fc, u: fu * 0.30, v: simd_cross(fn, fu) * 0.18, n: fn, L: V3(1, 0.93, 0.84) * 2.2, visible: false))
            let cy = hi.y - 0.02
            for x in [Float(-1.2), 1.2] {
                lights.append(RTLight(rect: true, c: V3(x, cy, 1.25), u: V3(0.55, 0, 0), v: V3(0, 0, 0.28), n: V3(0, -1, 0), L: V3(1, 0.88, 0.74) * 0.7, visible: true))
            }
            lights.append(RTLight(rect: true, c: V3(0, cy, -0.05), u: V3(0.9, 0, 0), v: V3(0, 0, 0.10), n: V3(0, -1, 0), L: V3(1, 0.90, 0.78) * 0.4, visible: true))
        }
        for i in lights.indices {
            let l = lights[i]
            let area = l.rect ? 4 * simd_length(l.u) * simd_length(l.v) : 4 * Float.pi * l.r * l.r
            lights[i].power = (l.L.x + l.L.y + l.L.z) / 3 * area
        }
        buildBVH(P, N, UV, M)
    }

    private func buildBVH(_ P: [V3], _ N: [V3], _ UV: [V2], _ M: [Int32]) {
        let n = M.count
        triCount = n
        var cent = [V3](repeating: .zero, count: n)
        var tlo = [V3](repeating: .zero, count: n), thi = [V3](repeating: .zero, count: n)
        for i in 0..<n {
            let a = P[i * 3], b = P[i * 3 + 1], c = P[i * 3 + 2]
            tlo[i] = simd_min(a, simd_min(b, c)); thi[i] = simd_max(a, simd_max(b, c))
            cent[i] = (tlo[i] + thi[i]) * 0.5
        }
        var idx = [Int32](repeating: 0, count: n)
        for i in 0..<n { idx[i] = Int32(i) }
        var out: [BNode] = []
        out.reserveCapacity(n)
        var order: [Int32] = []
        order.reserveCapacity(n)
        func rec(_ lo: Int, _ hi: Int) -> Int32 {
            var bl = V3(repeating: .greatestFiniteMagnitude), bh = -bl
            var cl = bl, ch = bh
            for i in lo..<hi {
                let k = Int(idx[i])
                bl = simd_min(bl, tlo[k]); bh = simd_max(bh, thi[k])
                cl = simd_min(cl, cent[k]); ch = simd_max(ch, cent[k])
            }
            let me = out.count
            out.append(BNode(lo: bl, hi: bh, a: 0, b: 0, axis: 0))
            if hi - lo <= 4 {
                out[me].a = Int32(order.count); out[me].b = -Int32(hi - lo)
                for i in lo..<hi { order.append(idx[i]) }
                return Int32(me)
            }
            let ext = ch - cl
            let axis = ext.x > ext.y ? (ext.x > ext.z ? 0 : 2) : (ext.y > ext.z ? 1 : 2)
            let split = (cl[axis] + ch[axis]) * 0.5
            var i = lo, j = hi - 1
            while i <= j {
                if cent[Int(idx[i])][axis] < split { i += 1 } else { idx.swapAt(i, j); j -= 1 }
            }
            var mid = i
            if mid == lo || mid == hi {
                idx[lo..<hi].sort { cent[Int($0)][axis] < cent[Int($1)][axis] }
                mid = (lo + hi) / 2
            }
            let l = rec(lo, mid), r = rec(mid, hi)
            out[me].a = l; out[me].b = r; out[me].axis = Int32(axis)
            return Int32(me)
        }
        if n > 0 { _ = rec(0, n) }
        nodeCount = out.count
        nodes = UnsafeMutablePointer<BNode>.allocate(capacity: max(out.count, 1))
        for i in 0..<out.count { nodes[i] = out[i] }
        func alloc3() -> UnsafeMutablePointer<V3> { UnsafeMutablePointer<V3>.allocate(capacity: max(n, 1)) }
        func alloc2() -> UnsafeMutablePointer<V2> { UnsafeMutablePointer<V2>.allocate(capacity: max(n, 1)) }
        v0 = alloc3(); e1 = alloc3(); e2 = alloc3(); n0 = alloc3(); n1 = alloc3(); n2 = alloc3(); tg = alloc3(); bt = alloc3()
        t0 = alloc2(); t1 = alloc2(); t2 = alloc2()
        tm = UnsafeMutablePointer<Int32>.allocate(capacity: max(n, 1))
        for (k, src32) in order.enumerated() {
            let s = Int(src32) * 3
            let a = P[s], b = P[s + 1], c = P[s + 2]
            v0[k] = a; e1[k] = b - a; e2[k] = c - a
            let g = safeNormalize(simd_cross(b - a, c - a))
            n0[k] = simd_length_squared(N[s]) > 0.5 ? N[s] : g
            n1[k] = simd_length_squared(N[s + 1]) > 0.5 ? N[s + 1] : g
            n2[k] = simd_length_squared(N[s + 2]) > 0.5 ? N[s + 2] : g
            t0[k] = UV[s]; t1[k] = UV[s + 1]; t2[k] = UV[s + 2]
            tm[k] = M[Int(src32)]
            let d1 = UV[s + 1] - UV[s], d2 = UV[s + 2] - UV[s]
            let det = d1.x * d2.y - d2.x * d1.y
            if abs(det) > 1e-12 {
                tg[k] = safeNormalize((e1[k] * d2.y - e2[k] * d1.y) / det)
                bt[k] = safeNormalize((e2[k] * d1.x - e1[k] * d2.x) / det)
            } else {
                tg[k] = .zero; bt[k] = .zero
            }
        }
    }

    // MARK: Intersection

    @inline(__always) func intersect(_ o: V3, _ d: V3, _ tMax: Float, _ stack: UnsafeMutablePointer<Int32>) -> RTHit {
        var best = RTHit()
        best.t = tMax
        if nodeCount == 0 { return best }
        let inv = V3(1 / (abs(d.x) < 1e-9 ? 1e-9 : d.x), 1 / (abs(d.y) < 1e-9 ? 1e-9 : d.y), 1 / (abs(d.z) < 1e-9 ? 1e-9 : d.z))
        var sp = 1
        stack[0] = 0
        while sp > 0 {
            sp -= 1
            let n = nodes[Int(stack[sp])]
            let a1 = (n.lo - o) * inv, a2 = (n.hi - o) * inv
            let tn = simd_reduce_max(simd_min(a1, a2)), tf = simd_reduce_min(simd_max(a1, a2))
            if tf < max(tn, 0) || tn > best.t { continue }
            if n.b < 0 {
                var k = Int(n.a)
                let end = Int(n.a - n.b)
                while k < end {
                    let p = simd_cross(d, e2[k])
                    let det = simd_dot(e1[k], p)
                    if abs(det) > 1e-16 {
                        let f = 1 / det
                        let s = o - v0[k]
                        let u = f * simd_dot(s, p)
                        if u >= 0 && u <= 1 {
                            let q = simd_cross(s, e1[k])
                            let v = f * simd_dot(d, q)
                            if v >= 0 && u + v <= 1 {
                                let t = f * simd_dot(e2[k], q)
                                if t > 1e-6 && t < best.t { best.t = t; best.tri = Int32(k); best.u = u; best.v = v }
                            }
                        }
                    }
                    k += 1
                }
            } else if sp < 60 {
                if d[Int(n.axis)] > 0 { stack[sp] = n.b; stack[sp + 1] = n.a } else { stack[sp] = n.a; stack[sp + 1] = n.b }
                sp += 2
            }
        }
        return best
    }

    @inline(__always) func lightHit(_ o: V3, _ d: V3, _ tMax: Float) -> (Float, Int) {
        var bt = tMax, bi = -1
        for (i, l) in lights.enumerated() where l.visible {
            if l.rect {
                let dn = simd_dot(d, l.n)
                if dn >= -1e-6 { continue }
                let t = simd_dot(l.c - o, l.n) / dn
                if t <= 1e-5 || t >= bt { continue }
                let p = o + d * t - l.c
                let lu = simd_length_squared(l.u), lv = simd_length_squared(l.v)
                if abs(simd_dot(p, l.u)) <= lu && abs(simd_dot(p, l.v)) <= lv { bt = t; bi = i }
            } else {
                let oc = o - l.c
                let b = simd_dot(oc, d), c = simd_dot(oc, oc) - l.r * l.r
                let disc = b * b - c
                if disc <= 0 { continue }
                let t = -b - sqrt(disc)
                if t > 1e-5 && t < bt { bt = t; bi = i }
            }
        }
        return (bt, bi)
    }

    func transmittance(_ o: V3, _ d: V3, _ dist: Float, _ stack: UnsafeMutablePointer<Int32>, liquid: Bool = false, ice: Bool = false) -> V3 {
        var tr = V3(1, 1, 1)
        var origin = o, remaining = dist
        var inLiquid = liquid, inIce = ice
        for _ in 0..<12 {
            let h = intersect(origin, d, remaining, stack)
            if inLiquid && !inIce {
                let seg = min(h.t, remaining)
                tr *= V3(exp(-sigma.x * seg), exp(-sigma.y * seg), exp(-sigma.z * seg))
            }
            if h.tri < 0 { return tr }
            let m = mats[Int(tm[Int(h.tri)])]
            switch m.kind {
            case 1: tr *= m.tint * m.transmit
            case 2:
                tr *= 0.9
                if m.displaces { inIce = simd_dot(simd_cross(e1[Int(h.tri)], e2[Int(h.tri)]), d) < 0 }
            case 3:
                let g = simd_cross(e1[Int(h.tri)], e2[Int(h.tri)])
                inLiquid = simd_dot(g, d) < 0
                tr *= 0.95
            case 4: tr *= m.tint * m.transmit * 0.45
            default: return .zero
            }
            if tr.x + tr.y + tr.z < 0.003 { return .zero }
            origin += d * (h.t + 2e-5)
            remaining -= h.t + 2e-5
            if remaining <= 0 { return tr }
        }
        return .zero
    }

    // MARK: Shading

    @inline(__always) func basis(_ n: V3) -> (V3, V3) {
        let s: Float = n.z < 0 ? -1 : 1
        let a = -1 / (s + n.z)
        let b = n.x * n.y * a
        return (V3(1 + s * n.x * n.x * a, s * b, -s * n.x), V3(b, s + n.y * n.y * a, -n.y))
    }

    @inline(__always) func schlick(_ f0: Float, _ c: Float) -> Float {
        let m = 1 - min(max(c, 0), 1)
        let m2 = m * m
        return f0 + (1 - f0) * m2 * m2 * m
    }

    @inline(__always) func g1(_ nx: Float, _ a2: Float) -> Float { 2 * nx / (nx + sqrt(a2 + (1 - a2) * nx * nx)) }

    func lightPdf(_ li: Int, _ from: V3, _ d: V3, _ t: Float) -> Float {
        var total: Float = 0, mine: Float = 0
        for (i, l) in lights.enumerated() {
            let w = l.power / max(simd_length_squared(l.c - from), 0.01)
            total += w
            if i == li { mine = w }
        }
        if total <= 0 { return 0 }
        let l = lights[li]
        if l.rect {
            let cl = -simd_dot(d, l.n)
            if cl <= 1e-5 { return 0 }
            return mine / total * t * t / (cl * 4 * simd_length(l.u) * simd_length(l.v))
        }
        let sn = (from + d * t - l.c) / l.r
        let cl = -simd_dot(d, sn)
        if cl <= 1e-5 { return 0 }
        return mine / total * t * t / (cl * 2 * Float.pi * l.r * l.r)
    }

    func sampleLight(_ p: V3, _ rnd: inout Rand) -> (V3, Float, V3, Float)? {
        if lights.isEmpty { return nil }
        var total: Float = 0
        var w = [Float](repeating: 0, count: lights.count)
        for (i, l) in lights.enumerated() {
            let d2 = max(simd_length_squared(l.c - p), 0.01)
            w[i] = l.power / d2
            total += w[i]
        }
        if total <= 0 { return nil }
        var x = rnd.f() * total
        var pick = lights.count - 1
        for i in 0..<lights.count { if x < w[i] { pick = i; break }; x -= w[i] }
        let l = lights[pick]
        let prob = w[pick] / total
        if l.rect {
            let q = l.c + l.u * (2 * rnd.f() - 1) + l.v * (2 * rnd.f() - 1)
            let to = q - p
            let d2 = simd_length_squared(to)
            let dist = sqrt(d2)
            let wi = to / dist
            let cl = -simd_dot(wi, l.n)
            if cl <= 0 { return nil }
            let area = 4 * simd_length(l.u) * simd_length(l.v)
            return (wi, dist, l.L * (cl * area / d2 / prob), l.visible ? prob * d2 / (cl * area) : 1e9)
        }
        let z = 2 * rnd.f() - 1, phi = 2 * Float.pi * rnd.f()
        let r = sqrt(max(0, 1 - z * z))
        var sn = V3(r * cos(phi), z, r * sin(phi))
        if simd_dot(sn, p - l.c) < 0 { sn = -sn }
        let q = l.c + sn * l.r
        let to = q - p
        let d2 = simd_length_squared(to)
        let dist = sqrt(d2)
        let wi = to / dist
        let cl = -simd_dot(wi, sn)
        if cl <= 0 { return nil }
        let area = 2 * Float.pi * l.r * l.r
        return (wi, dist - 1e-4, l.L * (cl * area / d2 / prob), prob * d2 / (cl * area))
    }

    func radiance(_ o0: V3, _ d0: V3, _ rnd: inout Rand, _ stack: UnsafeMutablePointer<Int32>, _ fn: inout V3, _ fa: inout V3, _ fz: inout Float) -> V3 {
        var o = o0, d = d0
        var thr = V3(1, 1, 1), rad = V3.zero
        var spec = true
        var diffused = false
        var inLiquid = false, inIce = false
        var lastThin = V3(repeating: 1e9)
        var misPdf: Float = 0
        var misFrom = V3.zero
        var iceTravel: Float = 0
        var depth = 0, steps = 0
        while depth < 9 && steps < 40 {
            steps += 1
            var h = intersect(o, d, .greatestFiniteMagnitude, stack)
            let (lt, li) = lightHit(o, d, h.t)
            if inLiquid && !inIce {
                let seg = min(min(h.t, lt), 1)
                thr *= V3(exp(-sigma.x * seg), exp(-sigma.y * seg), exp(-sigma.z * seg))
            }
            if steps == 1 { fz = min(min(h.t, lt), 20); fa = V3(1, 1, 1) }
            if inIce {
                let s = max(0.004 - iceTravel, 0) - log(max(rnd.f(), 1e-6)) * 0.2
                iceTravel += min(min(h.t, lt), s)
                if s < min(h.t, lt) {
                    let q = o + d * s
                    thr *= V3(0.97, 0.975, 0.98)
                    if let (wi, dist, Li, _) = sampleLight(q, &rnd) {
                        let tr = transmittance(q, wi, dist, stack, liquid: inLiquid, ice: true)
                        rad += thr * Li * tr * (0.25 / Float.pi)
                    }
                    let z = 2 * rnd.f() - 1, phi = 2 * Float.pi * rnd.f()
                    let r = sqrt(max(0, 1 - z * z))
                    d = V3(r * cos(phi), z, r * sin(phi))
                    o = q
                    spec = false; diffused = true; misPdf = 0
                    depth += 1
                    continue
                }
            }
            if li >= 0 {
                if spec && !diffused {
                    rad += thr * lights[li].L
                } else if misPdf > 0 {
                    let pl = lightPdf(li, misFrom, d, simd_length(o + d * lt - misFrom))
                    rad += thr * lights[li].L * (misPdf * misPdf / (misPdf * misPdf + pl * pl))
                }
                break
            }
            if h.tri < 0 {
                let e = envBottom + (envTop - envBottom) * min(max(d.y * 0.5 + 0.5, 0), 1)
                rad += thr * e
                break
            }
            let k = Int(h.tri)
            let m = mats[Int(tm[k])]
            let w0 = 1 - h.u - h.v
            let p = o + d * h.t
            let uv = t0[k] * w0 + t1[k] * h.u + t2[k] * h.v
            var ng = safeNormalize(simd_cross(e1[k], e2[k]))
            var ns = safeNormalize(n0[k] * w0 + n1[k] * h.u + n2[k] * h.v)
            let front = simd_dot(ng, d) < 0
            if simd_dot(ng, ns) < 0 { ns = -ns }
            let nsGeo = ns
            if m.ntex >= 0 && simd_length_squared(tg[k]) > 0.5 {
                let c = textures[Int(m.ntex)].sample(uv) * 2 - V3(1, 1, 1)
                ns = safeNormalize(ns * max(c.z, 0.05) + (tg[k] * c.x + bt[k] * c.y) * m.nscale)
            }
            if !front { ng = -ng; ns = -ns }
            if simd_dot(ns, d) > -1e-4 { ns = ng }
            h.t = 0
            if steps == 1 { fn = nsGeo }

            if m.kind == 2 || m.kind == 3 {
                let entering = front
                var outside: Float = 1
                if m.kind == 2 && m.displaces && inLiquid { outside = 1.33 }
                let eta = entering ? outside / m.ior : m.ior / outside
                let cosi = min(-simd_dot(d, ns), 1)
                let sin2t = eta * eta * (1 - cosi * cosi)
                var F: Float = 1
                var cost: Float = 0
                if sin2t < 1 {
                    cost = sqrt(1 - sin2t)
                    let rs = (eta * cosi - cost) / (eta * cosi + cost), rp = (eta * cost - cosi) / (eta * cost + cosi)
                    F = 0.5 * (rs * rs + rp * rp)
                    if m.kind == 3 && simd_length_squared(p - lastThin) < 4e-6 { F *= 0.08 }
                }
                if rnd.f() < F {
                    d = simd_normalize(d + ns * (2 * cosi))
                    o = p + ng * 2e-5
                } else {
                    d = simd_normalize(d * eta + ns * (eta * cosi - cost))
                    o = p - ng * 2e-5
                    if m.kind == 3 { inLiquid = entering } else if m.displaces { inIce = entering; iceTravel = 0 }
                }
                spec = true; misPdf = 0
                depth += (steps > 12 ? 1 : 0)
                continue
            }

            var albedo = m.color
            if m.tex >= 0 { albedo = textures[Int(m.tex)].sample(uv) }
            albedo *= m.scale
            var rough = m.rough
            if m.rtex >= 0 { rough = textures[Int(m.rtex)].sample(uv).x }
            rough = min(max(rough, 0.02), 1)
            if m.emit.x + m.emit.y + m.emit.z > 0 {
                var e = m.emit
                if m.etex >= 0 { e *= textures[Int(m.etex)].sample(uv) }
                let em = max(e.x, max(e.y, e.z))
                if diffused && em > 2 { e *= 2 / em }
                rad += thr * e
            }
            let nv = max(-simd_dot(d, ns), 1e-4)
            if steps == 1 && (m.kind == 0 || m.kind == 4) && m.metal < 0.5 { fa = albedo }

            if m.kind == 1 {
                let F = inLiquid ? 0 : schlick(0.04, nv)
                lastThin = p
                var tmit = m.transmit
                if m.fog > 0 && !inLiquid && p.y < m.fog && p.y > 0.012 { tmit = 0.972 }
                let x = rnd.f()
                if x < F {
                    d = simd_normalize(d + ns * (2 * nv))
                    o = p + ng * 2e-5
                    spec = true; misPdf = 0
                    depth += 1
                    continue
                }
                if x < F + (1 - F) * tmit {
                    thr *= m.tint
                    o = p - ng * 2e-5
                    continue
                }
            }

            var side = ng, nrm = ns
            if m.kind == 4 && rnd.f() < m.transmit {
                side = -ng; nrm = -ns
                thr *= m.tint
            } else {
                var coatPick = false
                if m.coat > 0 && !diffused && m.coatRough > 0.12 {
                    coatPick = rnd.f() < m.coat * schlick(0.14, nv)
                    if coatPick {
                        rough = m.coatRough
                        if m.wet > 0 {
                            let q = p * 2400
                            let b = safeNormalize(ns + V3(noise(q) - 0.5, noise(q + V3(17, 5, 3)) - 0.5, noise(q + V3(3, 31, 11)) - 0.5) * m.wet)
                            if simd_dot(b, d) < -0.02 { ns = b }
                        }
                    }
                } else if m.coat > 0 && !diffused && rnd.f() < m.coat * schlick(0.04, nv) {
                    let wi = sampleGGX(d, ns, m.coatRough, &rnd)
                    if simd_dot(wi, ng) <= 0 { break }
                    d = wi; o = p + ng * 2e-5; spec = true; misPdf = 0; depth += 1
                    continue
                }
                let isMetal = rnd.f() < m.metal
                if coatPick || isMetal || rnd.f() < schlick(0.04, nv) {
                    if diffused { rough = max(rough, 0.4) }
                    let a = rough * rough, a2 = a * a
                    if rough > 0.12, let (wi, dist, Li, pl) = sampleLight(p, &rnd) {
                        let nl = simd_dot(wi, ns)
                        if nl > 0 && simd_dot(wi, ng) > 0 {
                            let hv = simd_normalize(wi - d)
                            let nh = max(simd_dot(ns, hv), 0)
                            let dd = nh * nh * (a2 - 1) + 1
                            let D = a2 / (Float.pi * dd * dd)
                            let G = g1(nl, a2) * g1(nv, a2)
                            var f = D * G / (4 * nv)
                            let pb = D * nh / (4 * max(-simd_dot(d, hv), 1e-4))
                            f = min(f, 40) * (pl * pl / (pl * pl + pb * pb))
                            let tr = transmittance(p + ng * 2e-5, wi, dist, stack)
                            if tr.x + tr.y + tr.z > 0 { rad += thr * (isMetal ? albedo : V3(1, 1, 1)) * Li * tr * f }
                        }
                    }
                    let wi = sampleGGX(d, ns, rough, &rnd)
                    let nl = simd_dot(wi, ns)
                    if nl <= 0 || simd_dot(wi, ng) <= 0 { break }
                    let hv = simd_normalize(wi - d)
                    let vh = max(-simd_dot(d, hv), 1e-4), nh = max(simd_dot(ns, hv), 1e-4)
                    let wgt = min(g1(nl, a2) * g1(nv, a2) * vh / (nv * nh), 2.5)
                    thr *= (isMetal ? albedo + (V3(1, 1, 1) - albedo) * schlick(0, vh) : V3(1, 1, 1)) * wgt
                    let dd2 = nh * nh * (a2 - 1) + 1
                    misPdf = a2 / (Float.pi * dd2 * dd2) * nh / (4 * vh)
                    misFrom = p
                    d = wi; o = p + ng * 2e-5
                    spec = rough <= 0.12
                    depth += 1
                    continue
                }
                if m.sss > 0 && rnd.f() < m.sss {
                    side = -ng; nrm = -ns
                    o = p - ng * 2e-5
                    var q = o
                    var dir = cosineDir(nrm, &rnd)
                    var out = false
                    for _ in 0..<24 {
                        let free = -log(max(rnd.f(), 1e-6)) * 0.0022
                        let hh = intersect(q, dir, free, stack)
                        if hh.tri >= 0 {
                            let kk = Int(hh.tri)
                            let gg = safeNormalize(simd_cross(e1[kk], e2[kk]))
                            let exitN = simd_dot(gg, dir) > 0 ? gg : -gg
                            q = q + dir * hh.t + exitN * 2e-5
                            side = exitN; nrm = exitN
                            out = true
                            break
                        }
                        q += dir * free
                        thr *= V3(0.985, 0.93, 0.78)
                        let z = 2 * rnd.f() - 1, phi = 2 * Float.pi * rnd.f()
                        let r = sqrt(max(0, 1 - z * z))
                        dir = V3(r * cos(phi), z, r * sin(phi))
                    }
                    if !out { break }
                    thr *= albedo
                    misPdf = 0
                    if let (wi, dist, Li, _) = sampleLight(q, &rnd) {
                        let nl = simd_dot(wi, nrm)
                        if nl > 0 {
                            let tr = transmittance(q, wi, dist, stack)
                            rad += thr * Li * tr * (nl / Float.pi)
                        }
                    }
                    d = cosineDir(nrm, &rnd)
                    o = q
                    spec = false
                    diffused = true
                    depth += 1
                    continue
                }
            }

            thr *= albedo
            let origin = p + side * 2e-5
            misPdf = 0
            if let (wi, dist, Li, _) = sampleLight(origin, &rnd) {
                let nl = simd_dot(wi, nrm)
                if nl > 0 && simd_dot(wi, side) > 0 {
                    let tr = transmittance(origin, wi, dist, stack)
                    if tr.x + tr.y + tr.z > 0 { rad += thr * Li * tr * (nl / Float.pi) }
                }
            }
            d = cosineDir(nrm, &rnd)
            if simd_dot(d, side) <= 0 { break }
            o = origin
            spec = false
            diffused = true
            depth += 1
            if depth > 3 {
                let q = min(max(thr.x, max(thr.y, thr.z)), 0.95)
                if rnd.f() > q { break }
                thr /= q
            }
        }
        return rad
    }

    @inline(__always) func cosineDir(_ n: V3, _ rnd: inout Rand) -> V3 {
        let (t, b) = basis(n)
        let u = rnd.f(), phi = 2 * Float.pi * rnd.f()
        let r = sqrt(u)
        return simd_normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0, 1 - u)))
    }

    @inline(__always) func sampleGGX(_ d: V3, _ n: V3, _ rough: Float, _ rnd: inout Rand) -> V3 {
        let a = rough * rough
        let u = rnd.f(), phi = 2 * Float.pi * rnd.f()
        let ct = sqrt((1 - u) / (1 + (a * a - 1) * u))
        let st = sqrt(max(0, 1 - ct * ct))
        let (t, b) = basis(n)
        let hv = simd_normalize(t * (st * cos(phi)) + b * (st * sin(phi)) + n * ct)
        return simd_normalize(d - hv * (2 * simd_dot(d, hv)))
    }

    // MARK: Rendering

    public func renderPass() {
        let w = opt.width, h = opt.height
        let tanH = tan(opt.fov * .pi / 360)
        let aspect = Float(w) / Float(h)
        let focus = opt.distance * 0.97
        let pass = UInt32(passes)
        let clampLevel: Float = autoScale > 0 ? 2 / autoScale : 60
        if let g = gpu {
            if g.render(pass: pass, clamp: clampLevel) {
                gpuDirty = true
                passes += 1
                if passes == 1 { syncGPU(); measureExposure() }
                return
            }
            gpu = nil
        }
        DispatchQueue.concurrentPerform(iterations: h) { y in
            let stack = UnsafeMutablePointer<Int32>.allocate(capacity: 64)
            defer { stack.deallocate() }
            for x in 0..<w {
                var rnd = Rand(s: (UInt32(y * w + x) &* 9781 &+ pass &* 6271) ^ 0x9E3779B9)
                _ = rnd.f(); _ = rnd.f()
                let px = ((Float(x) + rnd.f()) / Float(w) * 2 - 1) * tanH * aspect
                let py = (1 - (Float(y) + rnd.f()) / Float(h) * 2) * tanH
                let fp = camPos + (camF + camR * px + camU * py) * focus
                let la = 2 * Float.pi * rnd.f(), lr = 0 * sqrt(rnd.f())
                let origin = camPos + camR * (lr * cos(la)) + camU * (lr * sin(la))
                var fn = V3.zero, fa = V3(1, 1, 1), fz: Float = 20
                var c = radiance(origin, simd_normalize(fp - origin), &rnd, stack, &fn, &fa, &fz)
                featN[y * w + x] += fn; featA[y * w + x] += fa; featZ[y * w + x] += fz
                if !(c.x.isFinite && c.y.isFinite && c.z.isFinite) { c = .zero }
                let mx = max(c.x, max(c.y, c.z))
                if mx > clampLevel { c *= clampLevel / mx }
                sum[y * w + x] += c
            }
        }
        passes += 1
        if passes == 1 { measureExposure() }
    }

    private func measureExposure() {
        var acc: Double = 0
        var count = 0
        for i in stride(from: 0, to: opt.width * opt.height, by: 3) {
            let c = sum[i]
            let l = min(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 50)
            acc += Double(log(max(l, 1e-3))); count += 1
        }
        autoScale = 0.037 / Float(exp(acc / Double(max(count, 1))))
    }

    private func filtered(_ input: [V3]) -> [V3] {
        let w = opt.width, h = opt.height
        let inv = 1 / Float(max(passes, 1))
        var cur = [V3](repeating: .zero, count: w * h)
        cur = input
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                var mx: Float = 0, mx2: Float = 0, mn = Float.greatestFiniteMagnitude
                var avg = V3.zero
                for j in [i - 1, i + 1, i - w, i + w, i - w - 1, i - w + 1, i + w - 1, i + w + 1] {
                    let v = input[j].x + input[j].y + input[j].z
                    if v > mx { mx2 = mx; mx = v } else if v > mx2 { mx2 = v }
                    mn = min(mn, v); avg += input[j]
                }
                let c = input[i]
                let l = c.x + c.y + c.z
                mx = mx2
                if l > mx * 1.5 + 1e-4 { cur[i] = c * (mx * 1.5 / l) } else if l < mn * 0.6 { cur[i] = avg / 8 } else { cur[i] = c }
            }
        }
        for i in 0..<(w * h) { cur[i] = cur[i] / (featA[i] * inv + V3(repeating: 0.02)) }
        let sigmaC = min(max(9 / Float(passes).squareRoot(), 0.4), 3)
        let kernel: [Float] = [1.0 / 16, 1.0 / 4, 3.0 / 8, 1.0 / 4, 1.0 / 16]
        let steps = passes < 24 ? [1, 2, 4, 8] : [1, 2, 4]
        let focus = opt.distance * 0.97
        let cocK = opt.lens * Float(h) / (focus * tan(opt.fov * .pi / 360))
        for step in steps {
            var next = [V3](repeating: .zero, count: w * h)
            let src = cur
            next.withUnsafeMutableBufferPointer { dst in
                let out = dst.baseAddress!
                src.withUnsafeBufferPointer { sp in
                    let s = sp.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: h) { y in
                        for x in 0..<w {
                            let i = y * w + x
                            let cn = safeNormalize(featN[i]), cz = featZ[i] * inv, cc = s[i]
                            let lum = (cc.x + cc.y + cc.z) / 3 + 0.03
                            let sharp: Float = 1 + 0 * cocK * focus
                            let np = 48 * sharp * sharp
                            var acc = V3.zero
                            var wsum: Float = 0
                            for dy in -2...2 {
                                let yy = y + dy * step
                                if yy < 0 || yy >= h { continue }
                                for dx in -2...2 {
                                    let xx = x + dx * step
                                    if xx < 0 || xx >= w { continue }
                                    let j = yy * w + xx
                                    let q = s[j]
                                    let dn = max(simd_dot(cn, safeNormalize(featN[j])), 0)
                                    let dz = abs(featZ[j] * inv - cz) / (cz * 0.02 + 1e-4)
                                    let dc = simd_length(q - cc) / (lum * sigmaC)
                                    let wgt = kernel[dy + 2] * kernel[dx + 2] * pow(dn, np) * exp(-dz * sharp * sharp - dc * dc)
                                    acc += q * wgt; wsum += wgt
                                }
                            }
                            out[i] = wsum > 1e-6 ? acc / wsum : cc
                        }
                    }
                }
            }
            cur = next
        }
        for i in 0..<(w * h) { cur[i] *= featA[i] * inv + V3(repeating: 0.02) }
        return cur
    }

    private func depthOfField(_ input: [V3]) -> [V3] {
        let w = opt.width, h = opt.height
        let inv = 1 / Float(max(passes, 1))
        let focus = opt.distance * 0.97
        let cocK = opt.lens * Float(h) / (2 * focus * tan(opt.fov * .pi / 360))
        let cap = max(Float(h) / 40, 2)
        var coc = [Float](repeating: 0, count: w * h)
        var zb = [Float](repeating: 0, count: w * h)
        var maxC: Float = 0
        for i in 0..<(w * h) {
            var z = max(featZ[i] * inv, 1e-3)
            let x = i % w, y = i / w
            for yy in max(y - 1, 0)...min(y + 1, h - 1) {
                for xx in max(x - 1, 0)...min(x + 1, w - 1) {
                    let q = featZ[yy * w + xx] * inv
                    if q > 1e-3 { z = min(z, q) }
                }
            }
            zb[i] = z
            coc[i] = min(max(cocK * abs(z - focus) / z, 0.5), cap)
            maxC = max(maxC, coc[i])
        }
        let R = Int(maxC.rounded(.up))
        if R < 1 { return input }
        var out = [V3](repeating: .zero, count: w * h)
        out.withUnsafeMutableBufferPointer { dst in
            let o = dst.baseAddress!
            input.withUnsafeBufferPointer { ip in
                let s = ip.baseAddress!
                coc.withUnsafeBufferPointer { cp in
                    zb.withUnsafeBufferPointer { zp in
                        let c = cp.baseAddress!, z = zp.baseAddress!
                        DispatchQueue.concurrentPerform(iterations: h) { y in
                            for x in 0..<w {
                                let i = y * w + x
                                let ci2 = c[i] * c[i], zi = z[i] * 1.03
                                var acc = V3.zero
                                var ws: Float = 0
                                let y0 = max(y - R, 0), y1 = min(y + R, h - 1), x0 = max(x - R, 0), x1 = min(x + R, w - 1)
                                var yy = y0
                                while yy <= y1 {
                                    let dy = Float(yy - y)
                                    var j = yy * w + x0
                                    var xx = x0
                                    while xx <= x1 {
                                        let dx = Float(xx - x)
                                        let d2 = dx * dx + dy * dy
                                        let cj2 = c[j] * c[j]
                                        if d2 <= cj2 && (z[j] <= zi || d2 <= ci2) {
                                            let wt = 1 / cj2
                                            acc += s[j] * wt; ws += wt
                                        }
                                        j += 1; xx += 1
                                    }
                                    yy += 1
                                }
                                o[i] = ws > 0 ? acc / ws : s[i]
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    public func png() -> Data {
        syncGPU()
        let w = opt.width, h = opt.height
        let inv = 1 / Float(max(passes, 1))
        let k = autoScale * opt.exposure
        var px = [UInt8](repeating: 255, count: w * h * 4)
        @inline(__always) func tone(_ x: Float) -> UInt8 {
            let v = max(x, 0)
            var t = v * (2.51 * v + 0.03) / (v * (2.43 * v + 0.59) + 0.14)
            t = min(max(t, 0), 1)
            t = t <= 0.0031308 ? t * 12.92 : 1.055 * pow(t, 1 / 2.4) - 0.055
            return UInt8(min(max(t * 255 + 0.5, 0), 255))
        }
        var img = [V3](repeating: .zero, count: w * h)
        for i in 0..<(w * h) { img[i] = sum[i] * inv }
        if denoise && passes < 2000 { img = filtered(img) }
        if opt.lens > 0 { img = depthOfField(img) }
        var glow = [V3](repeating: .zero, count: w * h)
        for i in 0..<(w * h) { let c = img[i] * k; glow[i] = simd_clamp(c - V3(repeating: 2.5), .zero, V3(repeating: 4)) }
        let rad = max(w / 110, 2)
        for _ in 0..<3 {
            var tmp = glow
            for y in 0..<h {
                var acc = V3.zero
                for x in -rad...rad { acc += glow[y * w + min(max(x, 0), w - 1)] }
                for x in 0..<w {
                    tmp[y * w + x] = acc / Float(2 * rad + 1)
                    acc += glow[y * w + min(x + rad + 1, w - 1)] - glow[y * w + max(x - rad, 0)]
                }
            }
            for x in 0..<w {
                var acc = V3.zero
                for y in -rad...rad { acc += tmp[min(max(y, 0), h - 1) * w + x] }
                for y in 0..<h {
                    glow[y * w + x] = acc / Float(2 * rad + 1)
                    acc += tmp[min(y + rad + 1, h - 1) * w + x] - tmp[max(y - rad, 0) * w + x]
                }
            }
        }
        var lin = [V3](repeating: .zero, count: w * h)
        for i in 0..<(w * h) { lin[i] = img[i] * k + glow[i] * 0.05 }
        let soft = lin
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let b = (soft[i - 1] + soft[i + 1] + soft[i - w] + soft[i + w]) * 0.125 + (soft[i - w - 1] + soft[i - w + 1] + soft[i + w - 1] + soft[i + w + 1]) * 0.0625 + soft[i] * 0.25
                var lo = soft[i], hi = soft[i]
                for j in [i - 1, i + 1, i - w, i + w] { lo = simd_min(lo, soft[j]); hi = simd_max(hi, soft[j]) }
                lin[i] = simd_clamp(soft[i] + (soft[i] - b) * 0.3, lo, hi)
            }
        }
        for i in 0..<(w * h) {
            let vx = (Float(i % w) + 0.5) / Float(w) * 2 - 1, vy = (Float(i / w) + 0.5) / Float(h) * 2 - 1
            var gr = UInt32(truncatingIfNeeded: i) &* 2654435761
            gr ^= gr >> 15; gr = gr &* 2246822519; gr ^= gr >> 13
            let grain = 1 + (Float(gr & 0xFFFF) / 65535 - 0.5) * 0.045
            var c = lin[i] * (1 - 0.14 * (vx * vx + vy * vy)) * grain
            let cl = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
            c = V3(repeating: cl) + (c - V3(repeating: cl)) * 0.87
            px[i * 4] = tone(c.x); px[i * 4 + 1] = tone(c.y); px[i * 4 + 2] = tone(c.z)
        }
        return Tex.png(Tex.image(w, h, px))
    }
}
