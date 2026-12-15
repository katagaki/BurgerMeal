import AppKit
import SceneKit
import simd

struct GroupInfo: Decodable {
    var name: String
    var title: String
    var center: [Float]
    var radius: Float
    var explode: [Float]
    var explodedCenter: [Float]
    var explodedRadius: Float
}

struct PartInfo: Decodable {
    var name: String
    var title: String
    var group: String
    var explode: [Float]
}

struct PartTable: Decodable {
    var groups: [GroupInfo]
    var parts: [PartInfo]
}

struct Part {
    let node: SCNNode
    let base: simd_float3
    let explode: simd_float3
    let group: String
    let title: String
    let groupTitle: String
    let order: Float
}

struct Rig {
    var target = simd_float3(0, 0.06, 0)
    var distance: Float = 0.8
    var azimuth: Float = 0.42
    var elevation: Float = 0.42
}

enum Backdrop { case diner, studio }

func tune(_ key: String, _ value: CGFloat) -> CGFloat {
    guard let raw = ProcessInfo.processInfo.environment["MV_TUNE"] else { return value }
    for pair in raw.split(separator: ",") {
        let kv = pair.split(separator: "=")
        if kv.count == 2, kv[0] == key, let d = Double(kv[1]) { return CGFloat(d) }
    }
    return value
}

final class MealStage: NSObject, SCNSceneRendererDelegate {
    static let focusNames = ["Meal", "Burger", "Fries", "Cola"]

    let scene = SCNScene()
    let cameraNode = SCNNode()
    let mealRoot = SCNNode()
    let dinerRoot = SCNNode()
    let studioRoot = SCNNode()
    private(set) var parts: [String: Part] = [:]
    private(set) var groups: [String: GroupInfo] = [:]

    private let lock = NSLock()
    private var rig = Rig()
    private var goal = Rig()
    private var zoom: Float = 1
    private var amounts: [String: Float] = [:]
    private var goalAmounts: [String: Float] = [:]
    private var lastTime: TimeInterval = 0
    private var highlighted: SCNNode?
    private var dinerLights: [SCNNode] = []
    private var studioLights: [SCNNode] = []
    private lazy var dinerEnvironment = EnvironmentMap.write("diner", EnvironmentMap.diner)
    private lazy var studioEnvironment = EnvironmentMap.write("studio", EnvironmentMap.studio)

    var autoRotate = false { didSet { revision += 1 } }
    private(set) var revision = 0

    struct RenderState {
        var target: simd_float3
        var distance: Float
        var azimuth: Float
        var elevation: Float
        var amounts: [String: Float]
        var studio: Bool
    }

    var isSettled: Bool {
        lock.lock(); defer { lock.unlock() }
        if autoRotate { return false }
        if simd_length(rig.target - goal.target) > 0.0004 || abs(rig.distance - goal.distance * zoom) > 0.0006 { return false }
        if abs(rig.azimuth - goal.azimuth) > 0.0008 || abs(rig.elevation - goal.elevation) > 0.0008 { return false }
        for (g, t) in goalAmounts where abs((amounts[g] ?? 0) - t) > 0.0005 { return false }
        return true
    }

    func renderState() -> RenderState {
        lock.lock(); defer { lock.unlock() }
        return RenderState(target: rig.target, distance: rig.distance, azimuth: rig.azimuth, elevation: rig.elevation,
                           amounts: amounts, studio: backdrop == .studio)
    }
    private var rotateDirection: Float = 1
    private(set) var focus = "Meal"
    private(set) var explodeAmount: Float = 0
    private(set) var backdrop: Backdrop = .diner

    init(models: URL) throws {
        super.init()
        let table = try JSONDecoder().decode(PartTable.self, from: Data(contentsOf: models.appendingPathComponent("Meal.parts.json")))
        try load(models.appendingPathComponent("Meal.usdz"), into: mealRoot)
        try load(models.appendingPathComponent("Diner.usdz"), into: dinerRoot)
        mealRoot.simdPosition = simd_float3(0, 0.0004, 0)
        scene.rootNode.addChildNode(dinerRoot)
        scene.rootNode.addChildNode(studioRoot)
        scene.rootNode.addChildNode(mealRoot)
        applyOcclusion(models.appendingPathComponent("Meal.ao"), in: mealRoot)
        applyOcclusion(models.appendingPathComponent("Diner.ao"), in: dinerRoot)
        tuneMaterials()
        index(table)
        buildStudio()
        buildLights()
        buildCamera()
        setBackdrop(.diner)
        frame(immediate: true)
    }

    private func load(_ url: URL, into container: SCNNode) throws {
        let loaded = try SCNScene(url: url, options: [.checkConsistency: false])
        for child in loaded.rootNode.childNodes {
            child.removeFromParentNode()
            container.addChildNode(child)
        }
    }

    // MARK: Baked occlusion

    private func applyOcclusion(_ url: URL, in root: SCNNode) {
        guard let data = try? Data(contentsOf: url) else { return }
        func key(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Int32> {
            SIMD3<Int32>(Int32((x * 1e5).rounded()), Int32((y * 1e5).rounded()), Int32((z * 1e5).rounded()))
        }
        data.withUnsafeBytes { raw in
            var o = 0
            func read<T>(_ type: T.Type) -> T { defer { o += MemoryLayout<T>.size }; return raw.loadUnaligned(fromByteOffset: o, as: T.self) }
            let nodeCount = Int(read(UInt32.self))
            for _ in 0..<nodeCount {
                let len = Int(read(UInt16.self))
                let name = String(decoding: raw[o..<(o + len)], as: UTF8.self)
                o += len
                let count = Int(read(UInt32.self))
                let start = o
                o += count * 24
                guard let node = root.childNode(withName: name, recursively: true), let geometry = node.geometry,
                      let src = geometry.sources(for: .vertex).first, src.usesFloatComponents, src.bytesPerComponent == 4 else { continue }
                var table: [SIMD3<Int32>: SIMD3<Float>] = [:]
                table.reserveCapacity(count)
                for i in 0..<count {
                    let b = start + i * 24
                    let x = raw.loadUnaligned(fromByteOffset: b, as: Float.self), y = raw.loadUnaligned(fromByteOffset: b + 4, as: Float.self)
                    let z = raw.loadUnaligned(fromByteOffset: b + 8, as: Float.self)
                    table[key(x, y, z)] = SIMD3<Float>(raw.loadUnaligned(fromByteOffset: b + 12, as: Float.self), raw.loadUnaligned(fromByteOffset: b + 16, as: Float.self), raw.loadUnaligned(fromByteOffset: b + 20, as: Float.self))
                }
                var colors = [Float](repeating: 1, count: src.vectorCount * 4)
                var missed = 0
                src.data.withUnsafeBytes { v in
                    for i in 0..<src.vectorCount {
                        let b = src.dataOffset + i * src.dataStride
                        let x = v.loadUnaligned(fromByteOffset: b, as: Float.self), y = v.loadUnaligned(fromByteOffset: b + 4, as: Float.self)
                        let z = v.loadUnaligned(fromByteOffset: b + 8, as: Float.self)
                        if let ao = table[key(x, y, z)] { colors[i * 4] = ao.x; colors[i * 4 + 1] = ao.y; colors[i * 4 + 2] = ao.z } else { missed += 1 }
                    }
                }
                if missed > src.vectorCount / 20 { print("AO: \(name) missed \(missed)/\(src.vectorCount)") }
                let colorSource = SCNGeometrySource(data: colors.withUnsafeBytes { Data($0) }, semantic: .color, vectorCount: src.vectorCount,
                                                    usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
                let rebuilt = SCNGeometry(sources: geometry.sources + [colorSource], elements: geometry.elements)
                rebuilt.materials = geometry.materials
                rebuilt.name = geometry.name
                node.geometry = rebuilt
            }
        }
    }

    // MARK: Materials

    private func tuneMaterials() {
        let doubleSided: Set<String> = ["Lettuce", "Wrapper", "Liner", "LidPlastic", "LampShade", "LampInner"]
        let glass: [String: (CGFloat, Int)] = ["ColaLiquid": (1.0, 1), "Ice": (0.42, 2), "CupPlastic": (0.22, 4), "Condensation": (0.62, 5),
                                               "LidPlastic": (0.32, 6), "ShakerGlass": (0.3, 4)]
        let translucent: [String: (SCNVector3, Float, Float)] = [
            "Lettuce": (SCNVector3(0.75, 1.0, 0.35), 0.9, 0.05), "Cheese": (SCNVector3(1.0, 0.72, 0.28), 0.5, 3),
            "Fry": (SCNVector3(1.0, 0.85, 0.5), 0.42, 4), "Tomato": (SCNVector3(1.0, 0.35, 0.25), 0.45, 5),
            "Onion": (SCNVector3(1.0, 0.9, 0.95), 0.5, 5), "Pickle": (SCNVector3(0.85, 1.0, 0.5), 0.4, 6),
            "Bun": (SCNVector3(1.0, 0.8, 0.55), 0.16, 6), "Sauce": (SCNVector3(1.0, 0.6, 0.4), 0.25, 6),
            "Ketchup": (SCNVector3(1.0, 0.25, 0.15), 0.3, 6), "Ice": (SCNVector3(0.85, 0.95, 1.0), 0.45, 2),
            "ColaLiquid": (SCNVector3(1.0, 0.30, 0.05), 0.22, 5), "Wrapper": (SCNVector3(1.0, 0.95, 0.9), 0.25, 0.1),
            "Sesame": (SCNVector3(1.0, 0.9, 0.7), 0.2, 4), "Crumbs": (SCNVector3(1.0, 0.8, 0.55), 0.2, 4)
        ]
        let colaShader = """
        float ndv = abs(dot(normalize(_surface.view), normalize(_surface.normal)));
        float f = pow(1.0 - ndv, 2.2);
        _surface.diffuse.rgb = mix(float3(0.004, 0.0012, 0.0005), float3(0.10, 0.026, 0.004), f);
        _surface.emission.rgb = float3(0.42, 0.10, 0.010) * f * f;
        _surface.roughness = 0.05;
        """
        let aoGeometry = """
        #pragma arguments
        float explodeMix;
        #pragma varyings
        float bakedAO;
        float bakedThick;
        #pragma body
        out.bakedAO = mix(_geometry.color.r, _geometry.color.g, explodeMix);
        out.bakedThick = _geometry.color.b;
        _geometry.color = float4(1.0);
        """
        let aoSurface = """
        #pragma arguments
        float3 sssColor;
        float sssStrength;
        float sssDensity;
        float3 keyLightWorld;
        #pragma varyings
        float bakedAO;
        float bakedThick;
        #pragma body
        float bao = clamp(in.bakedAO, 0.0, 1.0);
        float3 sssAlbedo = _surface.diffuse.rgb;
        _surface.ambientOcclusion *= bao;
        _surface.diffuse.rgb *= mix(1.0, bao, \(Float(tune("aod", 0.8))));
        if (sssStrength > 0.0) {
            float3 sssLp = (scn_frame.viewTransform * float4(keyLightWorld, 1.0)).xyz;
            float3 sssL = normalize(sssLp - _surface.position);
            float3 sssN = normalize(_surface.normal);
            float ndl = dot(sssN, sssL);
            float through = saturate(0.5 - 0.5 * ndl) * exp(-clamp(in.bakedThick, 0.0, 1.0) * sssDensity);
            float wrap = saturate((ndl + 0.6) / 1.6) - saturate(ndl);
            _surface.emission.rgb += sssAlbedo * sssColor * sssStrength * (through * 1.6 + wrap * 0.7) * mix(1.0, bao, 0.75);
        }

        """
        let emissive: [String: CGFloat] = ["NeonPink": 5, "NeonCyan": 5, "LampBulb": 8, "LampInner": 1.3, "WindowView": 1.6]
        for root in [mealRoot, dinerRoot] {
            root.enumerateHierarchy { node, _ in
                guard let geometry = node.geometry else { return }
                node.castsShadow = true
                for m in geometry.materials {
                    let name = m.name ?? ""
                    m.lightingModel = .physicallyBased
                    if doubleSided.contains(name) { m.isDoubleSided = true }
                    for p in [m.diffuse, m.normal, m.emission] {
                        p.wrapS = .repeat; p.wrapT = .repeat
                        p.mipFilter = .linear
                        p.maxAnisotropy = 8
                    }
                    if let (alpha, order) = glass[name] {
                        m.transparency = alpha
                        m.transparencyMode = .dualLayer
                        m.blendMode = .alpha
                        m.writesToDepthBuffer = name == "ColaLiquid" || name == "Ice"
                        m.isDoubleSided = name != "ColaLiquid"
                        node.renderingOrder = order
                        node.castsShadow = name == "ColaLiquid" || name == "Ice"
                    }
                    if let k = emissive[name] {
                        m.emission.intensity = k * tune("emit", 1)
                        node.castsShadow = false
                    }
                    if !geometry.sources(for: .color).isEmpty {
                        m.shaderModifiers = [.geometry: aoGeometry, .surface: aoSurface + (name == "ColaLiquid" ? colaShader : "")]
                        m.setValue(Float(0), forKey: "explodeMix")
                        let sss = translucent[name]
                        m.setValue(sss?.0 ?? SCNVector3(1, 1, 1), forKey: "sssColor")
                        m.setValue((sss?.1 ?? 0) * Float(tune("sss", 1)), forKey: "sssStrength")
                        m.setValue(sss?.2 ?? 1, forKey: "sssDensity")
                        m.setValue(SCNVector3(0, 0.79, 0), forKey: "keyLightWorld")
                    } else if name == "ColaLiquid" {
                        m.shaderModifiers = [.surface: colaShader]
                    }
                    if name == "Ice" || name == "CupPlastic" { m.fresnelExponent = 2.5 }
                    if name == "ColaLiquid" {
                        m.transparent.contents = NSColor.white
                        m.transparency = 1
                        m.blendMode = .replace
                        node.renderingOrder = 0
                    }
                    if name == "CupPlastic" { m.diffuse.contents = NSColor(white: 0.03, alpha: 1) }
                    if name == "Condensation" { m.diffuse.contents = NSColor(white: 0.55, alpha: 1) }
                    if name == "Tomato" { m.normal.intensity = 0.6 }
                    if name == "Bun" { m.normal.intensity = 0.2 }
                    if name == "Liner" || name == "Wrapper" { m.diffuse.intensity = 0.66 }
                    if name == "Napkin" { m.normal.intensity = 0.3 }
                    if name == "Fry" { m.normal.intensity = 0.14 }
                    if name == "TrayPlastic" { m.normal.intensity = 0.25 }
                    if name == "Vinyl" { m.normal.intensity = 0.12 }
                }
            }
        }
    }

    private func index(_ table: PartTable) {
        for g in table.groups { groups[g.name] = g; amounts[g.name] = 0; goalAmounts[g.name] = 0 }
        var maxExplode: [String: Float] = [:]
        for p in table.parts { maxExplode[p.group] = max(maxExplode[p.group] ?? 0, simd_length(simd_float3(p.explode))) }
        func register(name: String, title: String, group: String, explode: simd_float3) {
            guard let node = mealRoot.childNode(withName: name, recursively: true) else { return }
            if let geometry = node.geometry?.copy() as? SCNGeometry {
                geometry.materials = geometry.materials.map { $0.copy() as! SCNMaterial }
                node.geometry = geometry
            }
            let m = maxExplode[group] ?? 0
            parts[name] = Part(node: node, base: node.simdPosition, explode: explode, group: group, title: title,
                               groupTitle: groups[group]?.title ?? "", order: m > 0 ? simd_length(explode) / m : 0)
        }
        for g in table.groups { register(name: g.name, title: g.title, group: g.name, explode: simd_float3(g.explode)) }
        for p in table.parts { register(name: p.name, title: p.title, group: p.group, explode: simd_float3(p.explode)) }
    }

    // MARK: Environment

    private func gradientImage(top: NSColor, bottom: NSColor) -> CGImage {
        let ctx = CGContext(data: nil, width: 16, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [bottom.cgColor, top.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 512), options: [])
        return ctx.makeImage()!
    }

    private func buildStudio() {
        let top = SCNCylinder(radius: 0.62, height: 0.035)
        top.radialSegmentCount = 128
        var wood: SCNMaterial?
        dinerRoot.enumerateHierarchy { node, stop in
            if let m = node.geometry?.materials.first(where: { $0.name == "TableWood" }) { wood = m.copy() as? SCNMaterial; stop.pointee = true }
        }
        let m = wood ?? SCNMaterial()
        m.lightingModel = .physicallyBased
        m.shaderModifiers = nil
        for prop in [m.diffuse, m.roughness] {
            prop.contentsTransform = SCNMatrix4MakeScale(1.3, 1.3, 1)
            prop.wrapS = .repeat; prop.wrapT = .repeat
        }
        let edge = SCNMaterial()
        edge.lightingModel = .physicallyBased
        edge.diffuse.contents = NSColor(srgbRed: 0.10, green: 0.065, blue: 0.045, alpha: 1)
        edge.roughness.contents = 0.45
        top.materials = [edge, m, edge]
        let node = SCNNode(geometry: top)
        node.position = SCNVector3(0, -0.0176, 0)
        studioRoot.addChildNode(node)

        let sweep = SCNSphere(radius: 6)
        sweep.segmentCount = 48
        let paper = SCNMaterial()
        paper.lightingModel = .constant
        paper.isDoubleSided = true
        paper.diffuse.contents = gradientImage(top: NSColor(srgbRed: 0.035, green: 0.035, blue: 0.04, alpha: 1), bottom: NSColor(srgbRed: 0.30, green: 0.27, blue: 0.25, alpha: 1))
        sweep.materials = [paper]
        let sweepNode = SCNNode(geometry: sweep)
        sweepNode.castsShadow = false
        studioRoot.addChildNode(sweepNode)
    }

    private func light(_ type: SCNLight.LightType, intensity: CGFloat, temperature: CGFloat = 6500, color: NSColor = .white,
                       at p: simd_float3, lookAt t: simd_float3? = nil) -> SCNNode {
        let l = SCNLight()
        l.type = type
        l.intensity = intensity
        l.temperature = temperature
        l.color = color
        let n = SCNNode()
        n.light = l
        n.simdPosition = p
        if let t { n.simdLook(at: t, up: simd_float3(0, 0, -1), localFront: simd_float3(0, 0, -1)) }
        scene.rootNode.addChildNode(n)
        return n
    }

    private func buildLights() {

        let key = light(.spot, intensity: tune("key", 6.3), temperature: 4200, at: simd_float3(0, 0.79, 0), lookAt: simd_float3(0, 0, 0))
        let k = key.light!
        k.spotInnerAngle = 40; k.spotOuterAngle = 105
        k.castsShadow = true
        k.shadowMapSize = CGSize(width: 2048, height: 2048)
        k.shadowSampleCount = 32
        k.shadowRadius = 10
        k.shadowBias = 2
        k.shadowColor = NSColor(white: 0, alpha: 0.9)
        k.zNear = 0.2; k.zFar = 2.4
        dinerLights.append(key)

        let neon = light(.omni, intensity: tune("neon", 0.5), color: NSColor(srgbRed: 1, green: 0.25, blue: 0.6, alpha: 1), at: simd_float3(0.30, 0.60, -0.22))
        _ = neon
        dinerLights.append(neon)
        dinerLights.append(light(.directional, intensity: tune("win", 14), temperature: 11000, at: simd_float3(0, 1.2, -0.3), lookAt: simd_float3(0, 0, 0.5)))
        dinerLights.append(light(.omni, intensity: tune("fill", 3), temperature: 4600, at: simd_float3(0.5, 0.7, 1.4)))
        for x in [Float(-2.3), 2.3] {
            let n = light(.omni, intensity: tune("side", 10), temperature: 3400, at: simd_float3(x, 0.74, 0))
            dinerLights.append(n)
        }

        let sKey = light(.spot, intensity: tune("skey", 30), temperature: 5600, at: simd_float3(0.7, 1.3, 0.8), lookAt: simd_float3(0, 0.05, 0))
        let s = sKey.light!
        s.spotInnerAngle = 30; s.spotOuterAngle = 70
        s.castsShadow = true
        s.shadowMapSize = CGSize(width: 2048, height: 2048)
        s.shadowSampleCount = 24
        s.shadowRadius = 9
        s.shadowBias = 2
        s.shadowColor = NSColor(white: 0, alpha: 0.88)
        s.zNear = 0.3; s.zFar = 4
        studioLights.append(sKey)
        studioLights.append(light(.directional, intensity: tune("sfill", 5), temperature: 7500, at: simd_float3(-1, 1, -1), lookAt: .zero))
    }

    private func buildCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = 36
        cam.zNear = 0.02
        cam.zFar = 30
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = tune("exp", 0.05)
        cam.whitePoint = tune("wp", 3.1)
        cam.averageGray = tune("gray", 0.18)
        cam.saturation = tune("sat", 1.04)
        cam.contrast = tune("con", 0.2)
        cam.bloomIntensity = tune("bloom", 0)
        cam.bloomThreshold = tune("bloomt", 1.35)
        cam.bloomBlurRadius = 16
        cam.screenSpaceAmbientOcclusionIntensity = tune("ao", 1.3)
        cam.screenSpaceAmbientOcclusionRadius = 0.03
        cam.screenSpaceAmbientOcclusionBias = 0.004
        cam.screenSpaceAmbientOcclusionDepthThreshold = 0.02
        cam.screenSpaceAmbientOcclusionNormalThreshold = 0.3
        cam.vignettingIntensity = 0.12
        cam.vignettingPower = 1.1
        cam.grainIntensity = tune("grain", 0.03)
        cam.grainScale = 1.2
        cam.colorFringeStrength = 0
        cam.wantsDepthOfField = tune("dof", 1) > 0
        cam.fStop = tune("fstop", 2.8)
        cam.apertureBladeCount = 7
        cam.focalBlurSampleCount = 48
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)
    }

    // MARK: State

    func setBackdrop(_ b: Backdrop) {
        revision += 1
        backdrop = b
        dinerRoot.isHidden = b != .diner
        studioRoot.isHidden = b != .studio
        dinerLights.forEach { $0.isHidden = b != .diner }
        studioLights.forEach { $0.isHidden = b != .studio }
        if b == .diner {
            scene.background.contents = NSColor(srgbRed: 0.03, green: 0.03, blue: 0.04, alpha: 1)
            scene.lightingEnvironment.contents = dinerEnvironment
            scene.lightingEnvironment.intensity = tune("env", 0.95)
        } else {
            scene.background.contents = gradientImage(top: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1), bottom: NSColor(srgbRed: 0.42, green: 0.41, blue: 0.40, alpha: 1))
            scene.lightingEnvironment.contents = studioEnvironment
            scene.lightingEnvironment.intensity = tune("senv", 0.8)
        }
        let keyPosition = b == .diner ? SCNVector3(0, 0.79, 0) : SCNVector3(0.7, 1.3, 0.8)
        mealRoot.enumerateHierarchy { node, _ in
            node.geometry?.materials.forEach { if $0.shaderModifiers != nil { $0.setValue(keyPosition, forKey: "keyLightWorld") } }
        }
        lock.lock(); clampGoal(); lock.unlock()
    }

    func setFocus(_ name: String) {
        revision += 1
        focus = name
        applyExplodeGoals()
        frame(immediate: false)
    }

    func setExplode(_ amount: Float, immediate: Bool = false) {
        revision += 1
        explodeAmount = min(max(amount, 0), 1)
        applyExplodeGoals()
        if immediate {
            lock.lock(); amounts = goalAmounts; lock.unlock()
            applyParts()
        }
        frame(immediate: immediate)
    }

    private func applyExplodeGoals() {
        lock.lock()
        for g in groups.keys { goalAmounts[g] = (focus == "Meal" || focus == g) ? explodeAmount : 0 }
        lock.unlock()
    }

    private func framing() -> (simd_float3, Float) {
        let a = explodeAmount
        func sphere(_ g: GroupInfo, _ t: Float) -> (simd_float3, Float) {
            (simd_mix(simd_float3(g.center), simd_float3(g.explodedCenter), simd_float3(repeating: t)), g.radius + (g.explodedRadius - g.radius) * t)
        }
        if let g = groups[focus] {
            let (c, r) = sphere(g, a)
            return (c, r * 1.28)
        }
        var lo = simd_float3(repeating: .greatestFiniteMagnitude), hi = -lo
        for g in groups.values {
            let (c, r) = sphere(g, a)
            let e = simd_float3(repeating: r * 0.62)
            lo = simd_min(lo, c - e); hi = simd_max(hi, c + e)
        }
        return ((lo + hi) / 2, simd_length(hi - lo) / 2 * 0.95)
    }

    func frame(immediate: Bool) {
        let (c, r) = framing()
        lock.lock()
        goal.target = c
        goal.distance = r / tan(18 * .pi / 180) * 0.92
        clampGoal()
        if immediate { rig = goal; rig.distance = goal.distance * zoom }
        lock.unlock()
        if immediate { applyCamera() }
    }

    func resetCamera() {
        revision += 1
        lock.lock()
        zoom = 1
        goal.azimuth = 0.42; goal.elevation = 0.42
        lock.unlock()
        frame(immediate: false)
    }

    func setView(azimuth: Float, elevation: Float, zoom z: Float) {
        revision += 1
        lock.lock()
        goal.azimuth = azimuth; goal.elevation = elevation; zoom = z
        clampGoal()
        rig = goal; rig.distance = goal.distance * zoom
        lock.unlock()
        applyCamera()
    }

    private func clampGoal() {
        if backdrop == .diner {
            goal.azimuth = min(max(goal.azimuth, -1.25), 1.25)
            goal.elevation = min(max(goal.elevation, 0.07), 1.45)
            let maxZoom = 1.55 / max(goal.distance, 0.01)
            zoom = min(max(zoom, 0.25), max(maxZoom, 0.3))
        } else {
            goal.elevation = min(max(goal.elevation, 0.03), 1.5)
            zoom = min(max(zoom, 0.25), 4)
        }
    }

    func orbit(dx: Float, dy: Float) {
        revision += 1
        lock.lock()
        goal.azimuth -= dx * 0.008
        goal.elevation += dy * 0.008
        clampGoal()
        lock.unlock()
    }

    func zoom(by factor: Float) {
        revision += 1
        lock.lock()
        zoom *= factor
        clampGoal()
        lock.unlock()
    }

    func pan(dx: Float, dy: Float) {
        revision += 1
        lock.lock()
        let right = cameraNode.simdWorldRight, up = cameraNode.simdWorldUp
        let k = rig.distance * 0.0013
        var t = goal.target - right * dx * k + up * dy * k
        t = simd_clamp(t, simd_float3(-0.4, 0, -0.25), simd_float3(0.4, 0.7, 0.3))
        goal.target = t
        lock.unlock()
    }

    // MARK: Frame updates

    private func applyCamera() {
        let d = rig.distance
        let dir = simd_float3(sin(rig.azimuth) * cos(rig.elevation), sin(rig.elevation), cos(rig.azimuth) * cos(rig.elevation))
        cameraNode.simdPosition = rig.target + dir * d
        cameraNode.simdLook(at: rig.target, up: simd_float3(0, 1, 0), localFront: simd_float3(0, 0, -1))
        cameraNode.camera?.focusDistance = CGFloat(d) * 0.97
    }

    private func applyParts() {
        for p in parts.values {
            let a = amounts[p.group] ?? 0
            let t = min(max(a * 1.35 - p.order * 0.35, 0), 1)
            let eased = t * t * (3 - 2 * t)
            p.node.simdPosition = p.base + p.explode * eased
            if p.node.geometry != nil {
                let mix = min(max(a * 3, 0), 1)
                p.node.geometry?.materials.forEach { $0.setValue(mix, forKey: "explodeMix") }
            }
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = Float(min(max(time - lastTime, 0), 0.1))
        lastTime = time
        let k = 1 - exp(-dt * 7)
        lock.lock()
        if autoRotate {
            if backdrop == .diner, abs(goal.azimuth) > 1.15 { rotateDirection = goal.azimuth > 0 ? -1 : 1 }
            goal.azimuth += dt * 0.25 * rotateDirection
        }
        rig.target += (goal.target - rig.target) * k
        rig.distance += (goal.distance * zoom - rig.distance) * k
        rig.azimuth += (goal.azimuth - rig.azimuth) * k
        rig.elevation += (goal.elevation - rig.elevation) * k
        var changed = false
        let ke = 1 - exp(-dt * 4.5)
        for (g, target) in goalAmounts {
            let cur = amounts[g] ?? 0
            if abs(target - cur) > 0.0004 { amounts[g] = cur + (target - cur) * ke; changed = true }
            else if cur != target { amounts[g] = target; changed = true }
        }
        lock.unlock()
        applyCamera()
        if changed { applyParts() }
    }

    // MARK: Picking

    func part(for node: SCNNode?) -> Part? {
        var n = node
        while let cur = n {
            if cur === mealRoot { return nil }
            if let name = cur.name, let p = parts[name], p.node.geometry != nil { return p }
            n = cur.parent
        }
        return nil
    }

    func highlight(_ part: Part?) {
        if highlighted === part?.node { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.15
        highlighted?.geometry?.materials.forEach { $0.emission.contents = NSColor.black }
        highlighted = part?.node
        highlighted?.geometry?.materials.forEach { $0.emission.contents = NSColor(srgbRed: 0.30, green: 0.22, blue: 0.08, alpha: 1); $0.emission.intensity = 1 }
        SCNTransaction.commit()
    }

    func dumpHierarchy() {
        func walk(_ n: SCNNode, _ depth: Int) {
            let mats = n.geometry?.materials.map { $0.name ?? "?" }.joined(separator: ",") ?? ""
            print(String(repeating: "  ", count: depth) + (n.name ?? "<nil>") + (n.geometry != nil ? "  [geo \(mats) colors=\(n.geometry!.sources(for: .color).count)]" : ""))
            if depth < 3 { n.childNodes.forEach { walk($0, depth + 1) } }
        }
        walk(mealRoot, 0)
    }
}
