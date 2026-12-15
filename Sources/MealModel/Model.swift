import Foundation
import simd

public struct Material {
    public var name: String
    public var color: V3
    public var texture: String?
    public var normalMap: String?
    public var roughnessMap: String?
    public var roughness: Float
    public var metallic: Float
    public var opacity: Float
    public var clearcoat: Float
    public var emissive: V3
    public var emissiveTexture: String?
    public var ior: Float

    public init(_ name: String, _ color: V3 = V3(0.8, 0.8, 0.8), texture: String? = nil, normalMap: String? = nil, roughnessMap: String? = nil,
                roughness: Float = 0.5, metallic: Float = 0, opacity: Float = 1, clearcoat: Float = 0,
                emissive: V3 = .zero, emissiveTexture: String? = nil, ior: Float = 1.5) {
        self.name = name; self.color = color; self.texture = texture; self.normalMap = normalMap; self.roughnessMap = roughnessMap
        self.roughness = roughness; self.metallic = metallic; self.opacity = opacity; self.clearcoat = clearcoat
        self.emissive = emissive; self.emissiveTexture = emissiveTexture; self.ior = ior
    }
}

public final class Node {
    public var name: String
    public var title: String?
    public var mesh: Mesh?
    public var material: String?
    public var doubleSided = false
    public var position: V3
    public var rotation: simd_quatf
    public var explode: V3
    public var children: [Node] = []

    public init(_ name: String, title: String? = nil, mesh: Mesh? = nil, material: String? = nil,
                at position: V3 = .zero, rot: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
                explode: V3 = .zero, doubleSided: Bool = false) {
        self.name = name; self.title = title; self.mesh = mesh; self.material = material
        self.position = position; self.rotation = rot; self.explode = explode; self.doubleSided = doubleSided
    }

    @discardableResult public func add(_ child: Node) -> Node { children.append(child); return child }

    public var triangleCount: Int { (mesh?.triangleCount ?? 0) + children.reduce(0) { $0 + $1.triangleCount } }
}

public final class Model {
    public let name: String
    public let root: Node
    public var materials: [Material] = []

    public init(name: String) { self.name = name; self.root = Node(name) }

    public func use(_ m: Material) -> String {
        if !materials.contains(where: { $0.name == m.name }) { materials.append(m) }
        return m.name
    }

    public var textureNames: [String] {
        var seen: [String] = []
        for m in materials {
            for t in [m.texture, m.normalMap, m.roughnessMap, m.emissiveTexture] {
                if let t, !seen.contains(t) { seen.append(t) }
            }
        }
        return seen
    }
}

public struct PartInfo: Codable {
    public var name: String
    public var title: String
    public var group: String
    public var explode: [Float]
}

public struct GroupInfo: Codable {
    public var name: String
    public var title: String
    public var center: [Float]
    public var radius: Float
    public var explode: [Float]
    public var explodedCenter: [Float]
    public var explodedRadius: Float
}

public struct PartTable: Codable {
    public var groups: [GroupInfo]
    public var parts: [PartInfo]
}
