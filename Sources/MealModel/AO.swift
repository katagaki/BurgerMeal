import Foundation
import simd

struct BVH {
    struct Node { var lo: V3; var hi: V3; var a: Int32; var b: Int32 }
    var nodes: [Node] = []
    var v0: [V3] = [], e1: [V3] = [], e2: [V3] = []

    init(_ tris: [(V3, V3, V3)]) {
        var idx = Array(0..<tris.count)
        let cent = tris.map { ($0.0 + $0.1 + $0.2) / 3 }
        var order: [Int] = []
        var out: [Node] = []
        func build(_ lo: Int, _ hi: Int) -> Int32 {
            var bl = V3(repeating: .greatestFiniteMagnitude), bh = -bl
            for i in lo..<hi {
                let t = tris[idx[i]]
                bl = simd_min(bl, simd_min(t.0, simd_min(t.1, t.2)))
                bh = simd_max(bh, simd_max(t.0, simd_max(t.1, t.2)))
            }
            let me = out.count
            out.append(Node(lo: bl, hi: bh, a: 0, b: 0))
            if hi - lo <= 4 {
                out[me].a = Int32(order.count); out[me].b = -Int32(hi - lo)
                for i in lo..<hi { order.append(idx[i]) }
                return Int32(me)
            }
            let ext = bh - bl
            let axis = ext.x > ext.y ? (ext.x > ext.z ? 0 : 2) : (ext.y > ext.z ? 1 : 2)
            idx[lo..<hi].sort { cent[$0][axis] < cent[$1][axis] }
            let mid = (lo + hi) / 2
            let l = build(lo, mid), r = build(mid, hi)
            out[me].a = l; out[me].b = r
            return Int32(me)
        }
        if !tris.isEmpty { _ = build(0, tris.count) }
        nodes = out
        v0 = order.map { tris[$0].0 }
        e1 = order.map { tris[$0].1 - tris[$0].0 }
        e2 = order.map { tris[$0].2 - tris[$0].0 }
    }

    func hit(_ o: V3, _ d: V3, _ tMax: Float) -> Float {
        if nodes.isEmpty { return tMax }
        var best = tMax
        let inv = V3(1 / (abs(d.x) < 1e-9 ? 1e-9 : d.x), 1 / (abs(d.y) < 1e-9 ? 1e-9 : d.y), 1 / (abs(d.z) < 1e-9 ? 1e-9 : d.z))
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: 96) { stack in
            var sp = 0
            stack[0] = 0; sp = 1
            while sp > 0 {
                sp -= 1
                let n = nodes[Int(stack[sp])]
                let t1 = (n.lo - o) * inv, t2 = (n.hi - o) * inv
                let tn = simd_reduce_max(simd_min(t1, t2)), tf = simd_reduce_min(simd_max(t1, t2))
                if tf < max(tn, 0) || tn > best { continue }
                if n.b < 0 {
                    for k in Int(n.a)..<Int(n.a - n.b) {
                        let p = simd_cross(d, e2[k])
                        let det = simd_dot(e1[k], p)
                        if abs(det) < 1e-14 { continue }
                        let f = 1 / det
                        let s = o - v0[k]
                        let u = f * simd_dot(s, p)
                        if u < 0 || u > 1 { continue }
                        let q = simd_cross(s, e1[k])
                        let v = f * simd_dot(d, q)
                        if v < 0 || u + v > 1 { continue }
                        let t = f * simd_dot(e2[k], q)
                        if t > 1e-5 && t < best { best = t }
                    }
                } else if sp < 94 {
                    stack[sp] = n.a; stack[sp + 1] = n.b; sp += 2
                }
            }
        }
        return best
    }
}

public enum AOBaker {
    static let samples: [V3] = (0..<64).map { i in
        var bits = UInt32(i)
        bits = (bits << 16) | (bits >> 16)
        bits = ((bits & 0x55555555) << 1) | ((bits & 0xAAAAAAAA) >> 1)
        bits = ((bits & 0x33333333) << 2) | ((bits & 0xCCCCCCCC) >> 2)
        bits = ((bits & 0x0F0F0F0F) << 4) | ((bits & 0xF0F0F0F0) >> 4)
        bits = ((bits & 0x00FF00FF) << 8) | ((bits & 0xFF00FF00) >> 8)
        let u = (Float(i) + 0.5) / 64, v = Float(bits) * 2.3283064365386963e-10
        let r = sqrt(u), phi = 2 * Float.pi * v
        return V3(r * cos(phi), sqrt(max(0, 1 - u)), r * sin(phi))
    }

    static func occlusion(_ bvh: BVH, _ p: V3, _ n: V3, _ maxD: Float) -> Float {
        let s: Float = n.y < 0 ? -1 : 1
        let a = -1 / (s + n.y)
        let b = n.x * n.z * a
        let t = V3(b, -n.x, s + n.z * n.z * a), bt = V3(1 + s * n.x * n.x * a, -s * n.x, s * b)
        let o = p + n * max(0.0004, maxD * 0.004)
        var occ: Float = 0
        for d in samples {
            let dir = bt * d.x + n * d.y + t * d.z
            let h = bvh.hit(o, dir, maxD)
            if h < maxD { occ += 1 - h / maxD }
        }
        return 1 - occ / Float(samples.count)
    }

    static func thickness(_ bvh: BVH, _ p: V3, _ n: V3, _ maxD: Float) -> Float {
        let m = -n
        let s: Float = m.y < 0 ? -1 : 1
        let a = -1 / (s + m.y)
        let b = m.x * m.z * a
        let t = V3(b, -m.x, s + m.z * m.z * a), bt = V3(1 + s * m.x * m.x * a, -s * m.x, s * b)
        let o = p + m * 0.0003
        var sum: Float = 0
        for k in stride(from: 0, to: samples.count, by: 3) {
            let d = samples[k]
            sum += bvh.hit(o, bt * d.x + m * d.y + t * d.z, maxD)
        }
        return sum / Float((samples.count + 2) / 3) / maxD
    }

    static func smooth(_ mesh: Mesh, _ values: [Float]) -> [Float] {
        var ids = [Int](repeating: 0, count: mesh.positions.count)
        var map: [SIMD3<Int32>: Int] = [:]
        for (i, p) in mesh.positions.enumerated() {
            let key = SIMD3<Int32>(Int32((p.x * 2e5).rounded()), Int32((p.y * 2e5).rounded()), Int32((p.z * 2e5).rounded()))
            if let g = map[key] { ids[i] = g } else { ids[i] = map.count; map[key] = map.count }
        }
        var sum = [Float](repeating: 0, count: map.count), cnt = [Float](repeating: 0, count: map.count)
        for i in 0..<values.count { sum[ids[i]] += values[i]; cnt[ids[i]] += 1 }
        let base = (0..<map.count).map { sum[$0] / max(cnt[$0], 1) }
        var nsum = base, ncnt = [Float](repeating: 1, count: map.count)
        var t = 0
        while t < mesh.indices.count {
            let g = [ids[Int(mesh.indices[t])], ids[Int(mesh.indices[t + 1])], ids[Int(mesh.indices[t + 2])]]
            for a in 0..<3 { for b in 0..<3 where a != b { nsum[g[a]] += base[g[b]] * 0.5; ncnt[g[a]] += 0.5 } }
            t += 3
        }
        return ids.map { nsum[$0] / ncnt[$0] }
    }

    public static func bake(_ model: Model, maxDistance: Float, ground: Bool = true, selfPass: Bool = true) {
        var entries: [(Node, simd_float4x4)] = []
        func walk(_ n: Node, _ parent: simd_float4x4) {
            let m = parent * translate(n.position) * simd_float4x4(n.rotation)
            if n.mesh != nil { entries.append((n, m)) }
            for c in n.children { walk(c, m) }
        }
        for c in model.root.children { walk(c, matrix_identity_float4x4) }
        var world: [(V3, V3, V3)] = []
        let g: Float = 3
        if ground {
            world.append((V3(-g, -0.0003, -g), V3(-g, -0.0003, g), V3(g, -0.0003, g)))
            world.append((V3(-g, -0.0003, -g), V3(g, -0.0003, g), V3(g, -0.0003, -g)))
        }
        func xf(_ m: simd_float4x4, _ p: V3) -> V3 { let q = m * SIMD4<Float>(p.x, p.y, p.z, 1); return V3(q.x, q.y, q.z) }
        func xn(_ m: simd_float4x4, _ p: V3) -> V3 { let q = m * SIMD4<Float>(p.x, p.y, p.z, 0); return safeNormalize(V3(q.x, q.y, q.z)) }
        for (node, m) in entries {
            let opacity = model.materials.first { $0.name == node.material }?.opacity ?? 1
            if opacity < 0.6 || (node.material ?? "").hasPrefix("Neon") { continue }
            let mesh = node.mesh!
            var t = 0
            while t < mesh.indices.count {
                world.append((xf(m, mesh.positions[Int(mesh.indices[t])]), xf(m, mesh.positions[Int(mesh.indices[t + 1])]), xf(m, mesh.positions[Int(mesh.indices[t + 2])])))
                t += 3
            }
        }
        let scene = BVH(world)
        for (node, m) in entries {
            let mesh = node.mesh!
            var local: [(V3, V3, V3)] = []
            var t = 0
            while t < mesh.indices.count {
                local.append((mesh.positions[Int(mesh.indices[t])], mesh.positions[Int(mesh.indices[t + 1])], mesh.positions[Int(mesh.indices[t + 2])]))
                t += 3
            }
            let own = BVH(local)
            let count = mesh.positions.count
            var assembled = [Float](repeating: 1, count: count), alone = [Float](repeating: 1, count: count), thick = [Float](repeating: 1, count: count)
            assembled.withUnsafeMutableBufferPointer { ab in
                alone.withUnsafeMutableBufferPointer { sb in
                    let ap = ab.baseAddress!, sp = sb.baseAddress!
                    thick.withUnsafeMutableBufferPointer { tb in
                    let tp = tb.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: (count + 255) / 256) { chunk in
                        for i in (chunk * 256)..<min(count, chunk * 256 + 256) {
                            ap[i] = occlusion(scene, xf(m, mesh.positions[i]), xn(m, mesh.normals[i]), maxDistance)
                            sp[i] = selfPass ? occlusion(own, mesh.positions[i], mesh.normals[i], maxDistance) : ap[i]
                            if selfPass { tp[i] = thickness(own, mesh.positions[i], mesh.normals[i], 0.03) }
                        }
                    }
                    }
                }
            }
            let a = smooth(mesh, assembled), s = smooth(mesh, alone), th = smooth(mesh, thick)
            node.mesh!.colors = (0..<count).map { V3(a[$0], s[$0], th[$0]) }
        }
    }

    public static func sidecar(_ model: Model) -> Data {
        var nodes: [Node] = []
        func walk(_ n: Node) { if let m = n.mesh, !m.colors.isEmpty { nodes.append(n) }; n.children.forEach(walk) }
        walk(model.root)
        var data = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        put(UInt32(nodes.count))
        for n in nodes {
            let name = Array(n.name.utf8)
            put(UInt16(name.count)); data.append(contentsOf: name)
            let mesh = n.mesh!
            put(UInt32(mesh.positions.count))
            var floats: [Float] = []
            floats.reserveCapacity(mesh.positions.count * 6)
            for (i, p) in mesh.positions.enumerated() {
                floats += [p.x, p.y, p.z, mesh.colors[i].x, mesh.colors[i].y, mesh.colors[i].z]
            }
            floats.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }
}
