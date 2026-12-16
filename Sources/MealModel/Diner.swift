import Foundation
import simd

public enum Diner {
    static let floorY: Float = -0.75
    static let wallZ: Float = -0.40
    static let ceilingY: Float = 1.75

    public static func build() -> Model {
        let model = Model(name: "Diner")
        let r = model.root
        r.add(room(model))
        for (i, x) in [Float(0), -2.3, 2.3].enumerated() {
            let b = booth(model, index: i)
            b.position = V3(x, 0, 0)
            r.add(b)
        }
        r.add(tabletop(model))
        r.add(neon(model))
        return model
    }

    static func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, uv: [V2]) -> Mesh {
        var m = Mesh()
        m.positions = [a, b, c, d]
        m.uvs = uv
        m.indices = [0, 1, 2, 0, 2, 3]
        m.computeNormals()
        return m
    }

    static func wall(from a: V3, to b: V3, y0: Float, y1: Float, uvScale: V2, step: Float = 0.12) -> Mesh {
        let len = simd_length(b - a)
        let nx = max(1, Int(len / step)), ny = max(1, Int((y1 - y0) / step))
        var rings: [[V3]] = []
        for j in 0...ny {
            let y = y0 + (y1 - y0) * Float(j) / Float(ny)
            rings.append((0...nx).map { i in
                let p = a + (b - a) * (Float(i) / Float(nx))
                return V3(p.x, y, p.z)
            })
        }
        let dir = (b - a) / len
        return Mesh.loft(rings, closed: false, flip: true, uv: { p, _, _ in V2(simd_dot(p - a, dir) * uvScale.x, p.y * uvScale.y) })
    }

    static func grid(x0: Float, x1: Float, z0: Float, z1: Float, y: Float, step: Float, up: Bool, uvScale: Float) -> Mesh {
        let nx = max(1, Int((x1 - x0) / step)), nz = max(1, Int((z1 - z0) / step))
        var rings: [[V3]] = []
        for j in 0...nz {
            let z = z0 + (z1 - z0) * Float(j) / Float(nz)
            rings.append((0...nx).map { V3(x0 + (x1 - x0) * Float($0) / Float(nx), y, z) })
        }
        return Mesh.loft(rings, closed: false, flip: !up, uv: { p, _, _ in V2(p.x * uvScale, -p.z * uvScale) })
    }

    static func room(_ model: Model) -> Node {
        let g = Node("Room")
        let floorM = model.use(Material("FloorTile", texture: "floor", roughnessMap: "floor_r"))
        let tileM = model.use(Material("WallTile", texture: "walltile", normalMap: "walltile_n", roughnessMap: "walltile_r"))
        let checkM = model.use(Material("CheckerBand", texture: "checker", normalMap: "checker_n", roughness: 0.22))
        let paintM = model.use(Material("WallPaint", V3(0.22, 0.42, 0.41), roughness: 0.8))
        let ceilM = model.use(Material("Ceiling", V3(0.16, 0.15, 0.15), roughness: 0.95))
        let chromeM = model.use(Material("Chrome", V3(0.86, 0.87, 0.89), roughness: 0.16, metallic: 1))

        let x0: Float = -4.0, x1: Float = 4.0, z0 = wallZ, z1: Float = 3.4
        g.add(Node("Floor", mesh: grid(x0: x0, x1: x1, z0: z0, z1: z1, y: floorY, step: 0.09, up: true, uvScale: 1 / 0.6), material: floorM))
        g.add(Node("CeilingPlane", mesh: quad(V3(x0, ceilingY, z0), V3(x1, ceilingY, z0), V3(x1, ceilingY, z1), V3(x0, ceilingY, z1),
                                              uv: [V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1)]), material: ceilM))
        let corners: [V3] = [V3(x0, 0, z0), V3(x1, 0, z0), V3(x1, 0, z1), V3(x0, 0, z1)]
        var tiles = Mesh(), band = Mesh(), paint = Mesh()
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            tiles.append(wall(from: a, to: b, y0: floorY, y1: 0.105, uvScale: V2(1 / 0.15, 1 / 0.15)))
            band.append(wall(from: a, to: b, y0: 0.105, y1: 0.225, uvScale: V2(1 / 0.12, 1 / 0.12)))
            paint.append(wall(from: a, to: b, y0: 0.225, y1: ceilingY, uvScale: V2(1, 1)))
        }
        g.add(Node("WallTiles", mesh: tiles, material: tileM))
        g.add(Node("WallBand", mesh: band, material: checkM))
        g.add(Node("WallPaint", mesh: paint, material: paintM))
        var rails = Mesh()
        for y in [Float(0.099), 0.219] {
            rails.append(Mesh.box(x1 - x0, 0.012, 0.012, bevel: 0.003).transformed(translate(V3(0, y, z0 + 0.006))))
        }
        rails.append(Mesh.box(x1 - x0, 0.09, 0.014, bevel: 0.003).transformed(translate(V3(0, floorY, z0 + 0.007))))
        g.add(Node("WallRails", mesh: rails, material: chromeM))
        return g
    }

    static func booth(_ model: Model, index: Int) -> Node {
        let g = Node("Booth_\(index + 1)")
        let woodM = model.use(Material("TableWood", texture: "wood", roughnessMap: "wood_r", clearcoat: 0.35))
        let chromeM = model.use(Material("Chrome", V3(0.86, 0.87, 0.89), roughness: 0.16, metallic: 1))
        let vinylM = model.use(Material("Vinyl", V3(0.50, 0.045, 0.055), normalMap: "pebble_n", roughness: 0.34, clearcoat: 0.25))
        let backM = model.use(Material("BackVinyl", texture: "vinyl", normalMap: "vinyl_n", roughness: 0.38, clearcoat: 0.28))
        let pipingM = model.use(Material("Piping", V3(0.95, 0.93, 0.88), roughness: 0.4))
        let plinthM = model.use(Material("Plinth", V3(0.07, 0.07, 0.08), roughness: 0.5))
        let frameM = model.use(Material("WindowFrame", V3(0.90, 0.89, 0.85), roughness: 0.4))
        let glassM = model.use(Material("WindowView", V3(0.01, 0.01, 0.02), roughness: 0.05, emissiveTexture: "window"))
        let shadeM = model.use(Material("LampShade", V3(0.70, 0.07, 0.06), roughness: 0.25, clearcoat: 0.6))
        let shadeInM = model.use(Material("LampInner", V3(1.0, 0.95, 0.85), roughness: 0.6, emissive: V3(1.2, 0.95, 0.65)))
        let bulbM = model.use(Material("LampBulb", V3(1, 1, 1), roughness: 0.3, emissive: V3(9, 7.5, 5)))
        let cordM = model.use(Material("Cord", V3(0.04, 0.04, 0.04), roughness: 0.6))

        // Table
        let top = Mesh.roundedBox(w: 1.1, d: 0.7, corner: 0.06, profile: [(0.004, -0.036), (0, -0.032), (0, -0.003), (0.003, 0)], k: 8,
                                  uv: { p, _, _ in V2(p.x / 1.1 + 0.5, p.z / 1.1 + 0.5) })
        g.add(Node("TableTop_\(index + 1)", mesh: top, material: woodM))
        var band = Mesh.roundedBox(w: 1.108, d: 0.708, corner: 0.064, profile: [(0.002, -0.034), (0, -0.030), (-0.0012, -0.018), (0, -0.006), (0.002, -0.002)], k: 8, caps: false)
        var ped = Mesh.lathe(autoV([V2(0, floorY), V2(0.27, floorY), V2(0.28, floorY + 0.008), V2(0.26, floorY + 0.02), V2(0.09, floorY + 0.045),
                                    V2(0.05, floorY + 0.07), V2(0.045, -0.10), V2(0.11, -0.05), V2(0.12, -0.036), V2(0, -0.036)]), segments: 48)
        ped = ped.transformed(translate(V3(0, 0, 0.02)))
        band.append(ped)
        g.add(Node("TableChrome_\(index + 1)", mesh: band, material: chromeM))

        // Benches
        for side in [Float(-1), 1] {
            let tag = side < 0 ? "L" : "R"
            let bench = Node("Bench\(tag)_\(index + 1)", at: V3(side * 0.86, 0, 0.30), rot: quat(Y, side < 0 ? 0 : 180))
            let length: Float = 1.36
            let plinth = Mesh.box(0.46, 0.33, length - 0.02, bevel: 0.004).transformed(translate(V3(-0.02, floorY, 0)))
            bench.add(Node("Plinth\(tag)_\(index + 1)", mesh: plinth, material: plinthM))
            let seat = Mesh.roundedBox(w: 0.50, d: length, corner: 0.05, profile: [(0.03, floorY + 0.33), (0.006, floorY + 0.345), (0, floorY + 0.38), (0.004, floorY + 0.43), (0.03, floorY + 0.46), (0.08, floorY + 0.468)], k: 6, hard: false,
                                       uv: { p, _, _ in V2(p.x * 22, p.z * 22) })
            bench.add(Node("Seat\(tag)_\(index + 1)", mesh: seat, material: vinylM))
            let hgt: Float = 0.70, thick: Float = 0.12
            var rings: [[V3]] = []
            let steps = 264
            for j in 0...steps {
                let l = (Float(j) / Float(steps) - 0.5) * length
                let bulge = 0.016 * pow(abs(sin(.pi * (l + length / 2) / (length / 11))), 0.55)
                let endFade = sstep(0, 0.03, length / 2 - abs(l))
                rings.append(roundedRect(hw: thick / 2, hd: hgt / 2, r: 0.045, k: 6, y: l).map { p in
                    let front = sstep(-0.01, 0.03, p.x)
                    let tuck = (1 - bulge / 0.016) * sin(l * 130 + p.z * 24)
                    let cushion = bulge + 0.003 * tuck + 0.002 * noise(p * 16)
                    return V3(p.x * endFade * 0.5 + p.x * 0.5 + front * cushion * endFade, p.y, p.z * (0.96 + 0.04 * endFade))
                })
            }
            let n = rings[0].count
            rings.insert([V3](repeating: V3(0, -length / 2, 0), count: n), at: 0)
            rings.append([V3](repeating: V3(0, length / 2, 0), count: n))
            var back = Mesh.loft(rings, uv: { p, _, _ in V2((p.y / length + 0.5) * 11, p.z / hgt + 0.5) })
            back = back.transformed(translate(V3(-0.22, floorY + 0.40 + hgt / 2, 0)) * rotate(V3(1, 0, 0), .pi / 2))
            bench.add(Node("Back\(tag)_\(index + 1)", mesh: back, material: backM))
            let pipePath = subdividePath([V3(-0.19, floorY + 0.40 + hgt - 0.006, -length / 2 + 0.03), V3(-0.19, floorY + 0.40 + hgt - 0.006, length / 2 - 0.03)], maxLen: 0.2)
            bench.add(Node("Piping\(tag)_\(index + 1)", mesh: Mesh.tube(pipePath, radius: 0.007, segments: 10), material: pipingM))
            g.add(bench)
        }

        // Window
        let wz = wallZ, wy0: Float = 0.33, wy1: Float = 1.25, ww: Float = 1.5
        var frame = Mesh()
        frame.append(Mesh.box(ww + 0.08, 0.04, 0.05, bevel: 0.004).transformed(translate(V3(0, wy1, wz + 0.025))))
        frame.append(Mesh.box(ww + 0.14, 0.035, 0.09, bevel: 0.004).transformed(translate(V3(0, wy0 - 0.035, wz + 0.045))))
        for x in [-ww / 2 - 0.02, 0, ww / 2 + 0.02] {
            frame.append(Mesh.box(x == 0 ? 0.028 : 0.04, wy1 - wy0, 0.05, bevel: 0.004).transformed(translate(V3(x, wy0, wz + 0.025))))
        }
        g.add(Node("WindowFrame_\(index + 1)", mesh: frame, material: frameM))
        let shift = Float(index) * 0.31
        let glass = quad(V3(-ww / 2, wy0, wz + 0.006), V3(ww / 2, wy0, wz + 0.006), V3(ww / 2, wy1, wz + 0.006), V3(-ww / 2, wy1, wz + 0.006),
                         uv: [V2(shift, 0.05), V2(shift + 0.85, 0.05), V2(shift + 0.85, 1), V2(shift, 1)])
        g.add(Node("WindowGlass_\(index + 1)", mesh: glass, material: glassM))

        // Pendant lamp
        let lampY: Float = 0.80
        let shadeOuter = seg([V2(0.018, 0.14), V2(0.03, 0.13), V2(0.075, 0.095), V2(0.135, 0.04), V2(0.165, 0.005), V2(0.168, 0)], 0, 1, per: 4)
        let shade = Mesh.lathe(shadeOuter, segments: 64, flip: true).transformed(translate(V3(0, lampY, 0)))
        g.add(Node("LampShade_\(index + 1)", mesh: shade, material: shadeM))
        let inner = Mesh.lathe(shadeOuter.map { V3($0.x * 0.985, $0.y - 0.001, $0.z) }, segments: 64).transformed(translate(V3(0, lampY, 0)))
        g.add(Node("LampInner_\(index + 1)", mesh: inner, material: shadeInM))
        let bulb = Mesh.ellipsoid(V3(0.03, 0.036, 0.03), segments: 20, rings: 10).transformed(translate(V3(0, lampY + 0.055, 0)))
        g.add(Node("LampBulb_\(index + 1)", mesh: bulb, material: bulbM))
        var cord = Mesh.tube([V3(0, lampY + 0.13, 0), V3(0, ceilingY, 0)], radius: 0.004, segments: 8)
        cord.append(Mesh.lathe(autoV([V2(0, 0.13), V2(0.022, 0.13), V2(0.022, 0.16), V2(0.008, 0.175), V2(0, 0.175)]), segments: 20).transformed(translate(V3(0, lampY, 0))))
        g.add(Node("LampCord_\(index + 1)", mesh: cord, material: cordM))
        return g
    }

    static func tabletop(_ model: Model) -> Node {
        let g = Node("TableSetting")
        let chromeM = model.use(Material("Chrome", V3(0.86, 0.87, 0.89), roughness: 0.16, metallic: 1))
        let darkM = model.use(Material("Plinth", V3(0.07, 0.07, 0.08), roughness: 0.5))
        let napkinM = model.use(Material("DinerNapkin", V3(0.97, 0.97, 0.95), roughness: 0.95))
        let redM = model.use(Material("BottleRed", V3(0.78, 0.06, 0.05), roughness: 0.38, clearcoat: 0.42))
        let yellowM = model.use(Material("BottleYellow", V3(0.96, 0.76, 0.08), roughness: 0.38, clearcoat: 0.42))
        let glassM = model.use(Material("ShakerGlass", V3(0.95, 0.97, 1), roughness: 0.05, opacity: 0.28))
        let saltM = model.use(Material("Salt", V3(0.96, 0.96, 0.95), roughness: 0.9))
        let pepperM = model.use(Material("Pepper", V3(0.14, 0.11, 0.09), roughness: 0.9))
        let menuM = model.use(Material("MenuCard", texture: "menu", roughness: 0.35, clearcoat: 0.6))

        // Napkin dispenser
        let disp = Node("NapkinDispenser", at: V3(-0.36, 0, -0.235), rot: quat(Y, 24))
        let body = Mesh.roundedBox(w: 0.105, d: 0.15, corner: 0.012, profile: [(0.005, 0), (0, 0.005), (0, 0.082), (0.004, 0.094), (0.016, 0.103), (0.034, 0.107)], k: 5, hard: false)
        disp.add(Node("DispenserBody", mesh: body, material: chromeM))
        var slots = Mesh(), naps = Mesh()
        for s in [Float(-1), 1] {
            slots.append(Mesh.box(0.003, 0.06, 0.115, bevel: 0.001).transformed(translate(V3(s * 0.0525, 0.018, 0))))
            naps.append(Mesh.box(0.012, 0.045, 0.10, bevel: 0.002).transformed(translate(V3(s * 0.054, 0.024, 0)) * rotate(V3(0, 0, 1), s * -0.12)))
        }
        disp.add(Node("DispenserSlots", mesh: slots, material: darkM))
        disp.add(Node("DispenserNapkins", mesh: naps, material: napkinM))
        g.add(disp)

        // Squeeze bottles
        func bottle(_ name: String, _ mat: String, _ at: V3) {
            let prof = seg([V2(0, 0), V2(0.024, 0), V2(0.0285, 0.004), V2(0.029, 0.05), V2(0.029, 0.108), V2(0.0255, 0.128), V2(0.0155, 0.141),
                            V2(0.015, 0.150), V2(0.0165, 0.152), V2(0.0165, 0.158), V2(0.008, 0.180), V2(0.0042, 0.198), V2(0.0038, 0.203), V2(0.0022, 0.203), V2(0.002, 0.198), V2(0, 0.198)], 0, 1, per: 3)
            let seed: Float = name.hasPrefix("K") ? 1.7 : 5.3
            let body = Mesh.lathe(prof, segments: 180, warp: { p, th in
                let mid = sstep(0.012, 0.03, p.y) * (1 - sstep(0.10, 0.125, p.y))
                let k = 1 + mid * (0.012 * sin(p.y * 520) + 0.035 * fbm(V3(cos(th) * 1.2 + seed, p.y * 14, sin(th) * 1.2), 2))
                let cap = sstep(0.150, 0.153, p.y) * (1 - sstep(0.157, 0.160, p.y))
                let seam = exp(-pow((p.y - 0.151) / 0.00065, 2))
                let c = 1 + cap * 0.035 * sin(th * 36) - seam * 0.042
                return V3(p.x * k * c, p.y, p.z * k * c)
            })
            g.add(Node(name, mesh: body, material: mat, at: at))
            let residue = model.use(Material(name + "Residue", name.hasPrefix("K") ?
                V3(0.38, 0.032, 0.016) : V3(0.62, 0.38, 0.045), roughness: 0.21))
            let bead = Mesh.ellipsoid(V3(0.0014, 0.0025, 0.0009))
            g.add(Node(name + "Tip", mesh: bead, material: residue, at: at + V3(0.001, 0.201, 0.0036)))
            // The lathe advances from +X to +Z, right to left on the front face.
            let lab = Mesh.lathe(autoV([V2(0.0297, 0.040), V2(0.0300, 0.041), V2(0.0300, 0.094), V2(0.0297, 0.095)]),
                                 segments: 64, uv: { _, u, v in V2(1 - u, v) })
            let lm = model.use(Material(name + "LabelPaper", texture: name.hasPrefix("K") ? "label_k" : "label_m", roughness: 0.55))
            let labelAngle: Float = name.hasPrefix("K") ? 35 : 28
            g.add(Node(name + "Label", mesh: lab, material: lm, at: at, rot: quat(Y, labelAngle)))
        }
        bottle("KetchupBottle", redM, V3(-0.46, 0, -0.185))
        bottle("MustardBottle", yellowM, V3(-0.475, 0, -0.262))

        // Shakers
        func shaker(_ name: String, _ fillM: String, _ at: V3) {
            let n = Node(name, at: at)
            let glass = Mesh.lathe(seg([V2(0, 0), V2(0.017, 0), V2(0.0205, 0.003), V2(0.0195, 0.03), V2(0.0165, 0.052), V2(0.014, 0.060), V2(0.014, 0.064)], 0, 1, per: 3), segments: 10)
            n.add(Node("\(name)Glass", mesh: glass, material: glassM))
            let fill = Mesh.lathe(seg([V2(0, 0.003), V2(0.0165, 0.003), V2(0.0185, 0.006), V2(0.0178, 0.03), V2(0.016, 0.042), V2(0, 0.043)], 0, 1, per: 2), segments: 10)
            n.add(Node("\(name)Fill", mesh: fill, material: fillM))
            let cap = Mesh.lathe(seg([V2(0.0152, 0.061), V2(0.0155, 0.07), V2(0.0135, 0.077), V2(0.008, 0.082), V2(0, 0.083)], 0, 1, per: 3), segments: 32)
            n.add(Node("\(name)Cap", mesh: cap, material: chromeM))
            g.add(n)
        }
        shaker("SaltShaker", saltM, V3(0.38, 0, -0.25))
        shaker("PepperShaker", pepperM, V3(0.435, 0, -0.225))

        // Menu stand
        let menu = Node("MenuStand", at: V3(0.40, 0, -0.10), rot: quat(Y, -32))
        menu.add(Node("MenuBase", mesh: Mesh.box(0.13, 0.012, 0.05, bevel: 0.003), material: chromeM))
        var card = Mesh.box(0.12, 0.18, 0.004, bevel: 0.001, uv: { p, _, _ in V2(p.x / 0.12 + 0.5, p.y / 0.18) })
        card = card.transformed(translate(V3(0, 0.008, 0)) * rotate(V3(1, 0, 0), -0.2))
        menu.add(Node("MenuCard", mesh: card, material: menuM))
        g.add(menu)
        return g
    }

    static func neon(_ model: Model) -> Node {
        let g = Node("NeonSign", at: V3(0.30, 0.50, wallZ + 0.07))
        let pinkM = model.use(Material("NeonPink", V3(1, 0.5, 0.7), roughness: 0.3, emissive: V3(6, 0.9, 2.6)))
        let cyanM = model.use(Material("NeonCyan", V3(0.5, 0.95, 1), roughness: 0.3, emissive: V3(0.5, 4.2, 5.5)))
        let mountM = model.use(Material("Plinth", V3(0.07, 0.07, 0.08), roughness: 0.5))
        let h: Float = 0.17, r: Float = 0.0065
        func stroke(_ pts: [V2], x: Float, closed: Bool = false) -> Mesh {
            let p3 = pts.map { V3(x + $0.x * h, $0.y * h, 0) }
            let path = subdividePath(roundCorners(p3, radius: 0.016, steps: 4, closed: closed), maxLen: 0.012)
            return Mesh.tube(path, radius: r, segments: 10, closed: closed)
        }
        var pink = Mesh()
        let oPts: [V2] = (0..<28).map { let a = Float($0) / 28 * 2 * .pi; return V2(0.32 + 0.32 * cos(a), 0.5 + 0.5 * sin(a)) }
        var x: Float = -0.30
        pink.append(Mesh.tube(oPts.map { V3(x + $0.x * h, $0.y * h, 0) }, radius: r, segments: 10, closed: true))
        x += 0.80 * h
        pink.append(stroke([V2(0, 0), V2(0, 1), V2(0.40, 1), V2(0.62, 0.86), V2(0.62, 0.60), V2(0.40, 0.46), V2(0.06, 0.46)], x: x))
        x += 0.82 * h
        pink.append(stroke([V2(0.58, 1), V2(0, 1), V2(0, 0), V2(0.58, 0)], x: x))
        pink.append(stroke([V2(0.06, 0.5), V2(0.46, 0.5)], x: x))
        x += 0.78 * h
        pink.append(stroke([V2(0, 0), V2(0, 1), V2(0.62, 0), V2(0.62, 1)], x: x))
        let width = x + 0.62 * h + 0.30
        pink = pink.transformed(translate(V3(-(width / 2 - 0.30), 0, 0)))
        g.add(Node("NeonLetters", mesh: pink, material: pinkM))
        let hw = width / 2 + 0.045, hh = h / 2 + 0.045
        let borderPath = roundedRect(hw: hw, hd: hh, r: 0.04, k: 6).map { V3($0.x, $0.z + h / 2, 0) }
        g.add(Node("NeonBorder", mesh: Mesh.tube(subdividePath(borderPath + [borderPath[0]], maxLen: 0.02).dropLast(), radius: r, segments: 10, closed: true), material: cyanM))
        var mounts = Mesh()
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                mounts.append(Mesh.tube([V3(sx * hw * 0.8, h / 2 + sy * hh, -0.062), V3(sx * hw * 0.8, h / 2 + sy * hh, 0)], radius: 0.004, segments: 8))
            }
        }
        g.add(Node("NeonMounts", mesh: mounts, material: mountM))
        return g
    }
}
