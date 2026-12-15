import Foundation
import simd
import zlib

public enum USDWriter {
    static func put(_ x: Float, _ out: inout [UInt8]) {
        guard x.isFinite else { out.append(48); return }
        var v = Int((Double(x) * 100000).rounded())
        if v < 0 { out.append(45); v = -v }
        out.append(contentsOf: String(v / 100000).utf8)
        var f = v % 100000
        if f != 0 {
            out.append(46)
            var digits = [UInt8](repeating: 48, count: 5)
            for k in (0..<5).reversed() { digits[k] = UInt8(48 + f % 10); f /= 10 }
            while digits.last == 48 { digits.removeLast() }
            out.append(contentsOf: digits)
        }
    }

    static func puts(_ s: String, _ out: inout [UInt8]) { out.append(contentsOf: s.utf8) }

    static func vec3Array(_ a: [V3], _ out: inout [UInt8]) {
        out.append(91)
        for (i, p) in a.enumerated() {
            if i > 0 { out.append(44) }
            out.append(40); put(p.x, &out); out.append(44); put(p.y, &out); out.append(44); put(p.z, &out); out.append(41)
        }
        out.append(93)
    }

    static func srgbToLinear(_ c: V3) -> V3 {
        func f(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return V3(f(c.x), f(c.y), f(c.z))
    }

    static func tuple(_ c: V3) -> String { "(\(c.x), \(c.y), \(c.z))" }

    static func writeNode(_ node: Node, root: String, indent: String, _ out: inout [UInt8]) {
        let m = translate(node.position) * simd_float4x4(node.rotation)
        func xform(_ ind: String) {
            let c = m.columns
            puts("\(ind)matrix4d xformOp:transform = ( (\(c.0.x), \(c.0.y), \(c.0.z), 0), (\(c.1.x), \(c.1.y), \(c.1.z), 0), (\(c.2.x), \(c.2.y), \(c.2.z), 0), (\(c.3.x), \(c.3.y), \(c.3.z), 1) )\n", &out)
            puts("\(ind)uniform token[] xformOpOrder = [\"xformOp:transform\"]\n", &out)
        }
        let inner = indent + "    "
        if let mesh = node.mesh {
            puts("\(indent)def Mesh \"\(node.name)\" (\n\(inner)prepend apiSchemas = [\"MaterialBindingAPI\"]\n\(indent))\n\(indent){\n", &out)
            xform(inner)
            puts("\(inner)uniform bool doubleSided = \(node.doubleSided ? 1 : 0)\n", &out)
            puts("\(inner)uniform token subdivisionScheme = \"none\"\n", &out)
            var lo = V3(repeating: .greatestFiniteMagnitude), hi = V3(repeating: -.greatestFiniteMagnitude)
            for p in mesh.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            puts("\(inner)float3[] extent = [\(tuple(lo)), \(tuple(hi))]\n", &out)
            puts("\(inner)int[] faceVertexCounts = [", &out)
            let tri = mesh.triangleCount
            for i in 0..<tri { if i > 0 { out.append(44) }; out.append(51) }
            puts("]\n\(inner)int[] faceVertexIndices = [", &out)
            for (i, x) in mesh.indices.enumerated() { if i > 0 { out.append(44) }; puts(String(x), &out) }
            puts("]\n\(inner)point3f[] points = ", &out)
            vec3Array(mesh.positions, &out)
            puts("\n\(inner)normal3f[] normals = ", &out)
            vec3Array(mesh.normals, &out)
            puts(" (\n\(inner)    interpolation = \"vertex\"\n\(inner))\n", &out)
            puts("\(inner)texCoord2f[] primvars:st = [", &out)
            for (i, t) in mesh.uvs.enumerated() {
                if i > 0 { out.append(44) }
                out.append(40); put(t.x, &out); out.append(44); put(t.y, &out); out.append(41)
            }
            puts("] (\n\(inner)    interpolation = \"vertex\"\n\(inner))\n", &out)
            if !mesh.colors.isEmpty {
                puts("\(inner)color3f[] primvars:displayColor = ", &out)
                vec3Array(mesh.colors, &out)
                puts(" (\n\(inner)    interpolation = \"vertex\"\n\(inner))\n", &out)
            }
            if let mat = node.material {
                puts("\(inner)rel material:binding = </\(root)/Materials/\(mat)>\n", &out)
            }
            puts("\(indent)}\n", &out)
        } else {
            puts("\(indent)def Xform \"\(node.name)\"\n\(indent){\n", &out)
            xform(inner)
            for c in node.children { writeNode(c, root: root, indent: inner, &out) }
            puts("\(indent)}\n", &out)
        }
    }

    static func writeMaterial(_ m: Material, root: String, _ out: inout [UInt8]) {
        let path = "/\(root)/Materials/\(m.name)"
        var s = "        def Material \"\(m.name)\"\n        {\n"
        s += "            token outputs:surface.connect = <\(path)/PBR.outputs:surface>\n"
        s += "            def Shader \"PBR\"\n            {\n"
        s += "                uniform token info:id = \"UsdPreviewSurface\"\n"
        if m.texture != nil {
            s += "                color3f inputs:diffuseColor.connect = <\(path)/Diffuse.outputs:rgb>\n"
        } else {
            s += "                color3f inputs:diffuseColor = \(tuple(srgbToLinear(m.color)))\n"
        }
        if m.emissiveTexture != nil {
            s += "                color3f inputs:emissiveColor.connect = <\(path)/Emissive.outputs:rgb>\n"
        } else if m.emissive != .zero {
            s += "                color3f inputs:emissiveColor = \(tuple(m.emissive))\n"
        }
        if m.normalMap != nil {
            s += "                normal3f inputs:normal.connect = <\(path)/Normal.outputs:rgb>\n"
        }
        if m.roughnessMap != nil {
            s += "                float inputs:roughness.connect = <\(path)/Roughness.outputs:r>\n"
        } else {
            s += "                float inputs:roughness = \(m.roughness)\n"
        }
        s += "                float inputs:metallic = \(m.metallic)\n"
        s += "                float inputs:opacity = \(m.opacity)\n"
        s += "                float inputs:ior = \(m.ior)\n"
        if m.clearcoat > 0 {
            s += "                float inputs:clearcoat = \(m.clearcoat)\n"
            s += "                float inputs:clearcoatRoughness = 0.05\n"
        }
        s += "                token outputs:surface\n            }\n"
        if m.texture != nil || m.normalMap != nil || m.emissiveTexture != nil || m.roughnessMap != nil {
            s += "            def Shader \"UV\"\n            {\n"
            s += "                uniform token info:id = \"UsdPrimvarReader_float2\"\n"
            s += "                string inputs:varname = \"st\"\n"
            s += "                float2 outputs:result\n            }\n"
        }
        func tex(_ prim: String, _ file: String, raw: Bool, normal: Bool = true) {
            s += "            def Shader \"\(prim)\"\n            {\n"
            s += "                uniform token info:id = \"UsdUVTexture\"\n"
            s += "                asset inputs:file = @textures/\(file).png@\n"
            s += "                token inputs:sourceColorSpace = \"\(raw ? "raw" : "sRGB")\"\n"
            s += "                float2 inputs:st.connect = <\(path)/UV.outputs:result>\n"
            s += "                token inputs:wrapS = \"repeat\"\n"
            s += "                token inputs:wrapT = \"repeat\"\n"
            if raw && normal {
                s += "                float4 inputs:scale = (2, 2, 2, 1)\n"
                s += "                float4 inputs:bias = (-1, -1, -1, 0)\n"
            }
            s += raw && !normal ? "                float outputs:r\n            }\n" : "                float3 outputs:rgb\n            }\n"
        }
        if let t = m.texture { tex("Diffuse", t, raw: false) }
        if let t = m.emissiveTexture { tex("Emissive", t, raw: false) }
        if let t = m.normalMap { tex("Normal", t, raw: true) }
        if let t = m.roughnessMap { tex("Roughness", t, raw: true, normal: false) }
        s += "        }\n"
        puts(s, &out)
    }

    public static func usda(_ model: Model) -> Data {
        var out: [UInt8] = []
        out.reserveCapacity(64 << 20)
        let root = model.root.name
        puts("#usda 1.0\n(\n    defaultPrim = \"\(root)\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n)\n\n", &out)
        puts("def Xform \"\(root)\" (\n    kind = \"component\"\n)\n{\n", &out)
        for c in model.root.children { writeNode(c, root: root, indent: "    ", &out) }
        puts("    def Scope \"Materials\"\n    {\n", &out)
        for m in model.materials { writeMaterial(m, root: root, &out) }
        puts("    }\n}\n", &out)
        return Data(out)
    }

    public static func usdz(files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
        for f in files {
            let name = Array(f.name.utf8)
            let crc = f.data.withUnsafeBytes { Int(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(f.data.count))) }
            let offset = out.count
            var pad = (64 - (offset + 30 + name.count + 4) % 64) % 64
            if pad == 0 { pad = 0 }
            let extra: [UInt8] = [0x86, 0x19] + le16(pad) + [UInt8](repeating: 0, count: pad)
            var h: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
            h += le16(10) + le16(0) + le16(0) + le16(0) + le16(0x21)
            h += le32(crc) + le32(f.data.count) + le32(f.data.count)
            h += le16(name.count) + le16(extra.count)
            out.append(contentsOf: h + name + extra)
            out.append(f.data)
            var c: [UInt8] = [0x50, 0x4B, 0x01, 0x02]
            c += le16(10) + le16(10) + le16(0) + le16(0) + le16(0) + le16(0x21)
            c += le32(crc) + le32(f.data.count) + le32(f.data.count)
            c += le16(name.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset)
            central.append(contentsOf: c + name)
        }
        let cdOffset = out.count
        out.append(central)
        var e: [UInt8] = [0x50, 0x4B, 0x05, 0x06]
        e += le16(0) + le16(0) + le16(files.count) + le16(files.count)
        e += le32(central.count) + le32(cdOffset) + le16(0)
        out.append(contentsOf: e)
        return out
    }

    public static func partTable(_ model: Model) -> PartTable {
        var groups: [GroupInfo] = []
        var parts: [PartInfo] = []
        func bounds(_ node: Node, _ parent: simd_float4x4, exploded: Bool, _ lo: inout V3, _ hi: inout V3) {
            let m = parent * translate(node.position + (exploded ? node.explode : .zero)) * simd_float4x4(node.rotation)
            if let mesh = node.mesh {
                for p in mesh.positions {
                    let q = m * SIMD4<Float>(p.x, p.y, p.z, 1)
                    lo = simd_min(lo, V3(q.x, q.y, q.z)); hi = simd_max(hi, V3(q.x, q.y, q.z))
                }
            }
            for c in node.children { bounds(c, m, exploded: exploded, &lo, &hi) }
        }
        func collect(_ node: Node, group: String) {
            if let t = node.title {
                parts.append(PartInfo(name: node.name, title: t, group: group, explode: [node.explode.x, node.explode.y, node.explode.z]))
            }
            for c in node.children { collect(c, group: group) }
        }
        for g in model.root.children {
            guard let title = g.title else { continue }
            var lo = V3(repeating: .greatestFiniteMagnitude), hi = V3(repeating: -.greatestFiniteMagnitude)
            bounds(g, matrix_identity_float4x4, exploded: false, &lo, &hi)
            var elo = V3(repeating: .greatestFiniteMagnitude), ehi = V3(repeating: -.greatestFiniteMagnitude)
            bounds(g, matrix_identity_float4x4, exploded: true, &elo, &ehi)
            let c = (lo + hi) / 2, ec = (elo + ehi) / 2
            groups.append(GroupInfo(name: g.name, title: title, center: [c.x, c.y, c.z], radius: simd_length(hi - lo) / 2,
                                    explode: [g.explode.x, g.explode.y, g.explode.z],
                                    explodedCenter: [ec.x, ec.y, ec.z], explodedRadius: simd_length(ehi - elo) / 2))
            for c in g.children { collect(c, group: g.name) }
        }
        return PartTable(groups: groups, parts: parts)
    }
}
