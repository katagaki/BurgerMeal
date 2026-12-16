import Foundation
import simd

let Y = V3(0, 1, 0)

func seg(_ pts: [V2], _ v0: Float, _ v1: Float, per: Int = 4) -> [V3] {
    let lo = pts.map { $0.y }.min()!, hi = pts.map { $0.y }.max()!
    let c = catmullRom(pts, per: per).map { V2(max($0.x, 0), min(max($0.y, lo), hi)) }
    return autoV(c).map { V3($0.x, $0.y, lerp(v0, v1, $0.z)) }
}

func planarUV(_ size: Float) -> (V3, Float, Float) -> V2 {
    { p, _, _ in V2(p.x / size + 0.5, p.z / size + 0.5) }
}

public enum Meal {
    static let baseY: Float = 0.0046

    static let linerY: Float = 0.0041
    static let linerRotation = quat(Y, 1.2)
    static func paperHeight(_ u: Float, _ v: Float) -> Float {
        0.00025 * abs(fbm(V3(u * 9, v * 6, 3), 3))
    }

    public static func build() -> Model {
        let model = Model(name: "Meal")
        model.root.add(tray(model))
        model.root.add(burger(model))
        model.root.add(fries(model))
        model.root.add(cola(model))
        return model
    }

    // MARK: Burger

    static func burger(_ model: Model) -> Node {
        let g = Node("Burger", title: "Double Cheeseburger", at: V3(-0.095, baseY, 0.03), rot: quat(Y, 25), explode: V3(-0.03, 0, 0.01))
        let bun = model.use(Material("Bun", texture: "bun", normalMap: "bun_n", roughnessMap: "bun_r"))
        let seedM = model.use(Material("Sesame", V3(0.95, 0.86, 0.64), roughness: 0.45))
        let pattyM = model.use(Material("Patty", texture: "patty", normalMap: "patty_n", roughnessMap: "patty_r", clearcoat: 1.0))
        let cheeseM = model.use(Material("Cheese", texture: "cheese", roughnessMap: "cheese_r", clearcoat: 1.0))
        let pickleM = model.use(Material("Pickle", texture: "pickle", roughness: 0.28, clearcoat: 0.5))
        let onionM = model.use(Material("Onion", texture: "onion", roughness: 0.3, clearcoat: 0.3))
        let tomatoM = model.use(Material("Tomato", texture: "tomato", normalMap: "tomato_n", roughness: 0.2, clearcoat: 1.0))
        let lettuceM = model.use(Material("Lettuce", texture: "lettuce", normalMap: "lettuce_n", roughness: 0.36, clearcoat: 0.45))
        let sauceM = model.use(Material("Sauce", texture: "dressing", roughness: 0.13, clearcoat: 1.0))
        let wrapM = model.use(Material("Wrapper", texture: "gingham", roughness: 0.8))

        let wrap = Mesh.sheet(nx: 60, nz: 60) { u, v in
            let x = (u - 0.5) * 0.165, z = (v - 0.5) * 0.165
            let r = sqrt(x * x + z * z)
            let m = sstep(0.05, 0.068, r)
            let edge = sstep(0.058, 0.0825, max(abs(x), abs(z)))
            var y: Float = 0.0004 + m * 0.004 * abs(fbm(V3(x * 42, z * 42, 1), 3))
            y += edge * edge * (0.003 + 0.011 * (fbm(V3(x * 11, z * 11, 4), 2) + 0.4))
            return V3(x, max(y, 0.0003), z)
        }
        g.add(Node("Wrapper", title: "Greaseproof Wrapper", mesh: wrap, material: wrapM, rot: quat(Y, 18), doubleSided: true))

        let b0: Float = 0.0014

        // Heel
        var heelProfile: [V3] = [V3(0, 0, 0.62), V3(0.03, 0, 0.61)]
        heelProfile += seg([V2(0.047, 0), V2(0.0525, 0.0022), V2(0.0555, 0.007), V2(0.0572, 0.013), V2(0.058, 0.0186)], 0.60, 0.32, per: 5)
        heelProfile += [V3(0.0572, 0.019, 0.22), V3(0.03, 0.019, 0.13), V3(0, 0.019, 0)]
        let cutUV: (V3, Float, Float) -> V2 = { p, u, v in v < 0.26 ? V2(p.x / 0.12 + 0.5, (p.z / 0.12 + 0.5) * 0.25) : V2(u, v) }
        let heel = Mesh.lathe(heelProfile, segments: 224, warp: { p, th in
            let k = 1 + 0.046 * ringNoise(th, 0.9, 3.3) + 0.012 * ringNoise(th, 6, 2)
            var q = V3(p.x * k, p.y, p.z * k)
            q.y += sstep(0.046, 0.057, simd_length(V2(p.x, p.z))) * p.y * 0.16 * ringNoise(th, 4, 8)
            let mask = sstep(0.0005, 0.004, p.y) * (1 - sstep(0.014, 0.0185, p.y))
            let lump = (fbm(q * 22 + V3(2, 0, 0), 2) * 0.0006 + fbm(q * 7 + V3(4, 1, 0), 2) * 0.0024) * mask
            q += safeNormalize(V3(p.x, 0, p.z)) * (lump - 0.0009 * pow(abs(sin(p.y * 430 + 4 * fbm(q * 9, 2))), 8) * mask)
            return q
        }, uv: cutUV)
        g.add(Node("BunHeel", title: "Bottom Bun", mesh: heel, material: bun, at: V3(0, b0, 0)))

        // Patties
        func patty(_ seed: Float) -> Mesh {
            let R: Float = 0.0505, H: Float = 0.0125
            let prof = smoothProfile([V2(0, 0), V2(0.018, 0), V2(0.036, 0), V2(R - 0.004, 0.0001), V2(R - 0.0006, 0.0016), V2(R, H * 0.3), V2(R, H * 0.7),
                                      V2(R - 0.0006, H - 0.0016), V2(R - 0.004, H - 0.0001), V2(0.036, H), V2(0.018, H), V2(0, H)], per: 6)
            return Mesh.lathe(prof, segments: 320, warp: { p, th in
                let k = 1 + 0.026 * ringNoise(th, 1.6, seed) + 0.018 * ringNoise(th, 5, seed + 5) + 0.012 * ringNoise(th, 14, seed + 2)
                var q = V3(p.x * k, p.y, p.z * k)
                let r = sqrt(p.x * p.x + p.z * p.z)
                let side = sstep(R - 0.009, R - 0.001, r)
                let patch = 0.35 + 0.65 * sstep(-0.25, 0.3, fbm(q * 34 + V3(seed, 0, seed), 2))
                let d = (0.5 - worley(q * 190 + V3(seed, seed, 0)).0) * 0.0009 * patch + fbm(q * 60 + V3(0, seed, 0), 2) * 0.0009 + fbm(q * 22 + V3(seed, 3, 0), 2) * 0.0016
                q.y += (d + 0.0013 * fbm(V3(q.x * 13, seed, q.z * 13), 2)) * (1 - side) * (p.y > H / 2 ? 1 : -1)
                q.y += 0.0012 * ringNoise(th, 3, seed + 8) * side
                let crag = 0.003 * fbm(q * 45 + V3(0, seed, 0), 3) + 0.0011 * sin((p.y / H - 0.5) * 3.1) * fbm(q * 16 + V3(seed, 1, 0), 2) + 0.0018 * (1 - sstep(0.1, 0.5, worley(q * 120 + V3(0, seed, 0)).0)) - 0.0016 * sstep(0.25, 0.6, fbm(q * 28 + V3(seed, 0, 4), 2))
                q += safeNormalize(V3(p.x, 0, p.z)) * (d * 1.5 + 0.002 * fbm(q * 11 + V3(seed, seed, 2), 3) + crag) * side
                return q
            }, uv: { p, u, _ in
                sqrt(p.x * p.x + p.z * p.z) > R - 0.004 ? V2(u * 2.83, p.y / 0.12 + 0.31 + seed) : V2(p.x / 0.12 + 0.5, p.z / 0.12 + 0.5)
            })
        }
        let lower = patty(1.7), upper = patty(8.2)
        let p1y = b0 + 0.0195
        g.add(Node("Patty_1", title: "Beef Patty", mesh: lower, material: pattyM, at: V3(0, p1y, 0), explode: V3(0, 0.028, 0)))
        let p2y = p1y + 0.0157
        g.add(Node("Patty_2", title: "Beef Patty", mesh: upper, material: pattyM, at: V3(0.0018, p2y, -0.0012), rot: quat(V3(1, 0, 0.3), 1.4) * quat(Y, 140), explode: V3(0, 0.078, 0)))

        // Cheese
        func cheese(_ seed: Float, over meat: Mesh, relativeYaw: Float) -> Mesh {
            // Sample the cooked silhouette in slice space. Smooth over several
            // degrees so the melt bridges small crevices in the seared edge.
            let rotation = quat(Y, relativeYaw)
            let bins = 180
            func angleIndex(_ x: Float, _ z: Float) -> Float {
                (atan2(z, x) / (2 * .pi) + 1) * Float(bins)
            }
            var edge = [Float](repeating: 0.050, count: bins)
            for vertex in meat.positions {
                let p = rotation.act(vertex)
                let i = Int(angleIndex(p.x, p.z)) % bins
                let radius = simd_length(V2(p.x, p.z))
                for j in -4...4 {
                    let k = (i + bins + j) % bins
                    edge[k] = max(edge[k], radius - 0.00012 * Float(j * j))
                }
            }
            return Mesh.sheet(nx: 110, nz: 110, thickness: 0.00115) { u, v in
                let s: Float = 0.105 * (1 + 0.035 * fbm(V3(u * 4, v * 4, seed + 11), 2))
                let round = 1 - 0.17 * pow(abs(2 * u - 1) * abs(2 * v - 1), 1.6)
                var x = (u - 0.5) * s * round, z = (v - 0.5) * s * round
                let d = max(sqrt(x * x + z * z), 1e-6)
                // The warm edge follows the uneven shoulder of each patty.
                let rim = fbm(V3(x * 58, z * 58, seed + 9), 3)
                let r1: Float = 0.0498 + 0.0028 * rim
                var y = 0.0003 * fbm(V3(x * 60, z * 60, seed), 2) + 0.0013 * fbm(V3(x * 21, z * 21, seed + 7), 2)
                if d > r1 {
                    let e = d - r1
                    let n = fbm(V3(x * 30, z * 30, seed + 2), 2)
                    let fold = 0.0011 * fbm(V3(atan2(z, x) * 7, seed, e * 60), 2) * sstep(0.002, 0.008, e)
                    let a = angleIndex(x, z)
                    let i = Int(a) % bins
                    let shoulder = lerp(edge[i], edge[(i + 1) % bins], a - floor(a))
                    let reach = max(0.0054, shoulder + 0.0028 - r1)
                    let dn = r1 + reach * (1 - exp(-e / 0.0025)) + 0.06 * e + fold
                    x *= dn / d; z *= dn / d
                    y -= (0.0095 + 0.007 * n + 0.003 * fbm(V3(x * 80, z * 80, seed + 5), 2) + 0.48 * max(e - 0.006, 0)) * (1 - exp(-max(e - 0.0003, 0) / 0.0052))
                }
                return V3(x, y, z)
            }
        }
        let c1y = p1y + 0.0125 + 0.0030
        g.add(Node("Cheese_1", title: "Cheddar Slice", mesh: cheese(1, over: lower, relativeYaw: -8), material: cheeseM, at: V3(0, c1y, 0), rot: quat(Y, 8), explode: V3(0, 0.05, 0)))
        let c2y = p2y + 0.0125 + 0.0022
        g.add(Node("Cheese_2", title: "Cheddar Slice", mesh: cheese(6, over: upper, relativeYaw: 87), material: cheeseM, at: V3(0.0018, c2y + 0.0003, -0.0012), rot: quat(V3(1, 0, 0.3), 1.4) * quat(Y, 53), explode: V3(0, 0.10, 0)))

        // Pickles
        let pickleProfile = smoothProfile([V2(0, 0), V2(0.008, 0), V2(0.0135, 0), V2(0.0165, 0.0004), V2(0.0175, 0.0016),
                                           V2(0.0165, 0.0028), V2(0.0135, 0.0032), V2(0.008, 0.0032), V2(0, 0.0032)], per: 3)
        let pickle = Mesh.lathe(pickleProfile, segments: 96, warp: { p, th in
            let r = sqrt(p.x * p.x + p.z * p.z)
            let k = 1 + 0.035 * sin(th * 16) * sstep(0.009, 0.015, r)
            return V3(p.x * k, p.y + 0.0003 * sin(r * 2400) * sstep(0.004, 0.012, r) * (p.y > 0.0016 ? 1 : -1), p.z * k)
        }, uv: planarUV(0.0365))
        let pky = c2y + 0.0004
        var rng = RNG(5)
        for i in 0..<4 {
            let a = Float(i) * .pi / 2 + 0.5
            let dir = V3(cos(a), 0, sin(a))
            let rot = quat(V3(-dir.z, 0, dir.x), rng.range(-3, 3)) * quat(Y, rng.range(0, 360))
            g.add(Node("Pickle_\(i + 1)", title: "Pickle Slice", mesh: pickle, material: pickleM,
                       at: dir * 0.031 + V3(0, pky, 0), rot: rot, explode: V3(0, 0.125, 0) + dir * 0.022))
        }

        // Onion rings
        func onion(_ R: Float, _ seed: Float) -> Mesh {
            let prof: [V3] = (0...14).map { i in
                let phi = -Float.pi + 2 * .pi * Float(i) / 14
                return V3(R + 0.0019 * cos(phi), 0.0023 * sin(phi), Float(i) / 14)
            }
            return Mesh.lathe(prof, segments: 72, warp: { p, th in
                let k = 1 + 0.03 * ringNoise(th, 1.2, seed)
                return V3(p.x * k, p.y + 0.0006 * ringNoise(th, 2, seed + 1), p.z * k * 0.94)
            })
        }
        let oy = pky + 0.0032 + 0.0022
        let onions: [(Float, V3, Float)] = [(0.037, V3(0.002, 0, -0.003), 0), (0.024, V3(-0.014, 0.0006, 0.010), 40), (0.020, V3(0.017, 0.0009, -0.010), 110), (0.0135, V3(0.004, 0.0002, 0.016), 200)]
        for (i, o) in onions.enumerated() {
            g.add(Node("Onion_\(i + 1)", title: "Red Onion Ring", mesh: onion(o.0, Float(i) * 3.1), material: onionM,
                       at: V3(o.1.x, oy + o.1.y, o.1.z), rot: quat(Y, o.2), explode: V3(o.1.x * 0.8, 0.15 + Float(i) * 0.009, o.1.z * 0.8)))
        }

        // Tomatoes
        let tomatoProfile = smoothProfile([V2(0, -0.003), V2(0.012, -0.003), V2(0.022, -0.003), V2(0.0262, -0.0024), V2(0.0273, 0),
                                           V2(0.0262, 0.0024), V2(0.022, 0.003), V2(0.012, 0.003), V2(0, 0.003)], per: 8)
        let ty = oy + 0.0023 + 0.0040
        for i in 0..<3 {
            let a = Float(i) * 2 * .pi / 3 + 1.1
            let dir = V3(cos(a), 0, sin(a))
            let mesh = Mesh.lathe(tomatoProfile, segments: 128, warp: { p, th in
                let k = 1 + 0.05 * ringNoise(th, 1.1, Float(i) * 2.3) + 0.012 * ringNoise(th, 6, Float(i) + 4)
                let radius = simd_length(V2(p.x, p.z)) / 0.02825
                let pocket = sstep(0.22, 0.34, radius) * (1 - sstep(0.63, 0.77, radius)) * sstep(0.25, 0.58, abs(sin(th * 3 + 0.4)))
                return V3(p.x * k, p.y * (1 - 0.28 * pocket) + 0.0011 * fbm(V3(p.x * 55, p.z * 55, Float(i) * 3), 2), p.z * k)
            }, uv: planarUV(0.0565))
            g.add(Node("Tomato_\(i + 1)", title: "Tomato Slice", mesh: mesh, material: tomatoM,
                       at: dir * 0.0235 + V3(0, ty, 0), rot: quat(dir, 3.5) * quat(Y, Float(i) * 77), explode: V3(0, 0.185, 0) + dir * 0.02))
        }

        // Each leaf runs from a compressed stem to a free, curled margin.
        let ly = ty + 0.0038
        for (i, degrees) in [Float(35), 207, 128, 297].enumerated() {
            let seed = Float(i) * 3.41
            let leaf = Mesh.sheet(nx: 124, nz: 90) { u, v in
                let x = 2 * u - 1
                let width = 0.037 * pow(max(0.002, sin(v * .pi)), 0.42) * (0.65 + v * 0.55)
                let p = V3(x * 3, v * 5, seed)
                let edge = sstep(0.62, 1, max(abs(x), v))
                let rib = exp(-90 * x * x) * (1 - v)
                let bend = sin(12 * x + seed + 4 * v) + 0.55 * sin(27 * x - 8 * v + seed)
                let dx = width * x * (1 + 0.14 * fbm(p, 3)) + 0.004 * sin(5 * v + seed)
                let z = -0.018 + 0.080 * v + edge * 0.006 * fbm(p * 2, 3)
                let free = sstep(0.042, 0.061, sqrt(dx * dx + z * z))
                let fold = 0.0032 * bend + 0.005 * fbm(p * 1.4, 3)
                let y = 0.001 * rib + 0.0007 * fbm(p * 3, 3) + free * (fold + 0.001)
                return V3(dx, y, z)
            }
            let rot = quat(Y, degrees)
            let spread = rot.act(V3(0, 0, 0.014))
            g.add(Node("Lettuce_\(i + 1)", title: "Lettuce Leaf", mesh: leaf, material: lettuceM,
                       at: V3(0, ly + Float(i) * 0.00065, 0), rot: rot,
                       explode: spread + V3(0, 0.214 + Float(i) * 0.007, 0), doubleSided: true))
        }

        // A squeeze bottle passes back and forth across the bun. Compress the
        // ribbon where it touches bread and let the front turn spill over.
        var path = [V3]()
        for i in 0...320 {
            let t = Float(i) / 320
            let phase = 5 * Float.pi * t - 1.1 + 0.24 * sin(9 * t)
            let x = 0.081 * t - 0.041 - 0.0023 * sin(2 * phase)
            let reach = sqrt(1 - 0.81 * pow(2 * t - 1, 2))
            let wave = -tanh(1.8 * sin(phase)) / tanh(Float(1.8))
            let z = reach * (0.037 * wave + 0.003 * sin(23 * t))
            path.append(V3(x, 0, z))
        }
        var sauce = Mesh.tube(path, segments: 36, normalHint: Y) { angle, t in
            let end = sqrt(sstep(0, 0.045, t) * sstep(1, 0.965, t))
            let width = 0.0067 + 0.002 * sin(t * 44) + 0.0011 * sin(t * 81)
            return V2(0.0031 * cos(angle), width * sin(angle)) * end
        }
        for i in sauce.positions.indices {
            var q = sauce.positions[i]
            let n = fbm(V3(q.x * 125, q.z * 125, 1), 3)
            // Flatten the squeeze against the bread, leaving raised swirls below.
            q.y *= 0.64 + 0.23 * sin(162 * q.x + 80 * q.z + n)
            q.y += 0.0009 + 0.0017 * n
            sauce.positions[i] = q
        }
        // Gravity draws a narrow trail down over the outer lettuce fold.
        let dripProfile = smoothProfile([V2(0, -0.0086), V2(0.0018, -0.008),
            V2(0.00225, -0.0068), V2(0.00185, -0.0053), V2(0.0032, -0.002),
            V2(0.008, 0.0006), V2(0.006, 0.0024), V2(0, 0.003)], per: 9)
        let drip = Mesh.lathe(dripProfile, segments: 56, warp: { p, _ in
            let fall = sstep(0.003, -0.004, p.y)
            return V3(-0.012 + p.x + 0.003 * fall - 0.0008 * sstep(-0.004, -0.008, p.y), p.y, 0.043 + 0.013 * fall + p.z * (1.45 - 0.55 * fall))
        })
        sauce.append(drip)
        for i in sauce.positions.indices {
            let q = sauce.positions[i]
            sauce.uvs[i] = V2(q.x, q.z) / 0.122 + V2(repeating: 0.5)
        }
        sauce.computeNormals()
        let sy = ly + 0.0024
        g.add(Node("Sauce", title: "Burger Sauce", mesh: sauce, material: sauceM, at: V3(0, sy, 0), explode: V3(0, 0.258, 0)))

        // Crown
        let crust = seg([V2(0.0495, 0), V2(0.0545, 0.0034), V2(0.0563, 0.0102), V2(0.0542, 0.0185), V2(0.0472, 0.0266),
                         V2(0.035, 0.0326), V2(0.018, 0.0359), V2(0, 0.0368)], 0.30, 1.0, per: 6)
        let crownProfile: [V3] = [V3(0, 0, 0), V3(0.03, 0, 0.13), V3(0.0495, 0, 0.22)] + crust
        let crownWarp: (V3, Float) -> V3 = { p, th in
            let k = 1 + 0.028 * ringNoise(th, 0.9, 6.1)
            var q = V3(p.x * k, p.y * (1 + 0.04 * ringNoise(th, 0.7, 1.5)), p.z * k)
            let mask = sstep(0.0, 0.004, p.y)
            q += safeNormalize(V3(p.x, p.y * 1.5 + 0.001, p.z)) * (fbm(q * 34, 2) * 0.00014 + fbm(q * 8, 2) * 0.0017 + fbm(q * 17 + V3(3, 0, 5), 2) * 0.0006) * mask
            return q
        }
        let crown = Mesh.lathe(crownProfile, segments: 112, warp: crownWarp, uv: cutUV)
        let cy = sy + 0.0028
        let crownRot = quat(V3(0.5, 0, 1), 2.6)
        let crownAt = V3(-0.0018, cy + 0.0012, 0.0012)
        g.add(Node("BunCrown", title: "Sesame Bun Crown", mesh: crown, material: bun, at: crownAt, rot: crownRot, explode: V3(0, 0.29, 0)))

        // Sesame seeds
        var unit = Mesh.ellipsoid(V3(1, 1, 1), segments: 10, rings: 6)
        for i in 0..<unit.positions.count {
            let p = unit.positions[i]
            let taper = 1 - 0.38 * p.x
            unit.positions[i] = V3(p.x * 0.0018, p.y * 0.00075 * taper, p.z * 0.00105 * taper)
        }
        unit.computeNormals()
        var seeds = Mesh()
        var placed: [V3] = []
        var srng = RNG(99)
        var attempts = 0
        while placed.count < 175 && attempts < 20000 {
            attempts += 1
            let k = 1 + Int(srng.unit() * Float(crust.count - 2))
            let c = crust[k]
            if c.y < 0.013 || srng.unit() > c.x / 0.055 + 0.08 { continue }
            let th = srng.range(0, 2 * .pi)
            let p = crownWarp(V3(c.x * cos(th), c.y, c.x * sin(th)), th)
            if placed.contains(where: { simd_length($0 - p) < 0.0035 }) { continue }
            placed.append(p)
            let tan2 = V2(crust[k + 1].x - crust[k - 1].x, crust[k + 1].y - crust[k - 1].y)
            let n2 = simd_normalize(V2(tan2.y, -tan2.x))
            let n = simd_normalize(V3(n2.x * cos(th), n2.y, n2.x * sin(th)))
            var t = simd_cross(n, V3(cos(th + 1.3), 0.3, sin(th + 1.3)))
            t = simd_normalize(t)
            let spin = simd_quatf(angle: srng.range(0, 2 * .pi), axis: n)
            t = spin.act(t)
            let b = simd_cross(t, n)
            let o = p + n * 0.00015
            let m = simd_float4x4(SIMD4<Float>(t.x, t.y, t.z, 0), SIMD4<Float>(n.x, n.y, n.z, 0), SIMD4<Float>(b.x, b.y, b.z, 0), SIMD4<Float>(o.x, o.y, o.z, 1))
            let s = srng.range(0.7, 1.3)
            seeds.append(unit.transformed(m * scaleM(V3(repeating: s))))
        }
        g.add(Node("SesameSeeds", title: "Sesame Seeds", mesh: seeds, material: seedM, at: crownAt, rot: crownRot, explode: V3(0, 0.335, 0)))
        return g
    }

    // MARK: Fries

    static func fryPath(dir: V3, length: Float, bend: Float, twist: Float, sway: Float) -> (Float) -> V3 {
        var perp = simd_normalize(simd_cross(dir, dir.y == 0 ? Y : V3(0.2, 0.1, 1)))
        perp = simd_quatf(angle: twist, axis: dir).act(perp)
        let bi = simd_cross(perp, dir)
        return { s in dir * (length * s) + perp * (bend * length * 4 * s * (1 - s)) + bi * (sway * length * sin(2 * .pi * s)) }
    }

    static func insideCarton(_ p: V3, margin: Float) -> Bool {
        let fx = min(abs(p.x) / 0.046, 1), sz = p.z / 0.0215
        let arch = 1 - fx * fx
        let h = lerp(0.104 + 0.010 * arch, 0.080 - 0.014 * arch, sstep(-0.85, 0.85, sz))
        if p.y >= h + 0.002 { return true }
        if p.y < 0.0015 + margin * 0.5 { return false }
        let t = clamp01(p.y / h)
        let hw = lerp(0.031, 0.046, t) - margin, hd = lerp(0.0135, 0.0215, t) - margin
        let ax = abs(p.x), az = abs(p.z)
        if ax > hw || az > hd { return false }
        let r = max(lerp(0.008, 0.012, t) - margin, 0.001)
        if ax > hw - r && az > hd - r {
            let dx = ax - (hw - r), dz = az - (hd - r)
            return dx * dx + dz * dz <= r * r
        }
        return true
    }

    static func fryMesh(dir: V3, length: Float, half: V2, bend: Float, twist: Float, sway: Float, salt: Int, rng: inout RNG) -> Mesh {
        let variant = Float(Int(rng.range(0, 3.999)))
        var perp = simd_normalize(simd_cross(dir, dir.y == 0 ? Y : V3(0.2, 0.1, 1)))
        perp = simd_quatf(angle: twist, axis: dir).act(perp)
        let center = fryPath(dir: dir, length: length, bend: bend, twist: twist, sway: sway)
        let wobble = rng.range(0, 10)
        let ta: Float = rng.unit() < 0.5 ? 0.62 : 0.88, tb: Float = rng.unit() < 0.5 ? 0.62 : 0.88
        func section(_ a: Float, _ t: Float) -> V2 {
            let m = min(t, 1 - t)
            var e = lerp(t < 0.5 ? ta : tb, 1, sstep(0, 0.07, m)) * (1 + 0.07 * fbm(V3(t * 2.5, wobble, 0), 2)) * lerp(0.78, 1, sqrt(sstep(0, 0.009, m)))
            e *= 1 + 0.05 * fbm(V3(cos(a) * 1.4, sin(a) * 1.4 + wobble, t * length * 28), 1)
            let cx = cos(a), sx = sin(a)
            let x = (cx < 0 ? -1 : 1) * pow(abs(cx), 0.51), y = (sx < 0 ? -1 : 1) * pow(abs(sx), 0.51)
            // Offset the noise along each face so blisters do not form rings.
            let skin = V3(x * 4, y * 4 + wobble, t * length * 440 + 1.3 * x - 0.85 * y)
            let blister = 1 - sstep(0.05, 0.46, worley(skin * 0.54).0)
            e *= 1 + 0.046 * fbm(skin * 0.38, 2) + 0.036 * blister
            return V2(x * half.x * e, y * half.y * e)
        }
        let path: [V3] = [0, 0.008, 0.02, 0.045].map { center($0) } + (1...63).map { center(0.045 + 0.91 * Float($0) / 64) } + [0.955, 0.98, 0.992, 1].map { center($0) }
        var mesh = Mesh.tube(path, segments: 40, caps: true, normalHint: perp, section: section)
        // Shear the entire end cap and its bevel together for a slanted cut.
        for i in mesh.uvs.indices {
            let t = mesh.uvs[i].y
            let edge = sstep(0.93, 1, abs(2 * t - 1))
            let offset = simd_dot(mesh.positions[i] - center(t), perp)
            mesh.positions[i] += dir * (edge * offset * 0.32 * sin(wobble + t * 5))
            mesh.uvs[i].x = (variant + mesh.uvs[i].x) / 4
        }
        mesh.computeNormals()
        let grain = Mesh.box(1, 1, 1, bevel: 0.12).transformed(translate(V3(0, -0.5, 0)))
        // Sample the transported tube surface so salt stays attached on bent fries.
        let vertices = mesh.positions.count
        for _ in 0..<salt {
            let j = Int(rng.range(Float(vertices) * 0.12, Float(vertices) * 0.94))
            let pos = mesh.positions[j] + mesh.normals[j] * 0.00013
            let axis = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1) + 0.01)
            let size = rng.range(0.00036, 0.00078)
            var g = grain.transformed(translate(pos) * rotate(axis, rng.range(0, 6)) * scaleM(V3(repeating: size)))
            for i in g.uvs.indices { g.uvs[i] = V2(0.125, 0.5) }
            mesh.append(g)
        }
        return mesh
    }

    static func fries(_ model: Model) -> Node {
        let g = Node("Fries", title: "French Fries", at: V3(0.035, baseY, 0.07), rot: quat(Y, -14), explode: V3(0, 0, 0.035))
        let cartonM = model.use(Material("Carton", texture: "carton", roughness: 0.62))
        let fryM = model.use(Material("Fry", texture: "fries", normalMap: "fries_n", roughnessMap: "fries_r", clearcoat: 0.82))

        func ring(_ t: Float, _ inset: Float) -> [V3] {
            let hw = lerp(0.031, 0.046, t) - inset, hd = lerp(0.0135, 0.0215, t) - inset
            return roundedRect(hw: hw, hd: hd, r: lerp(0.008, 0.012, t) - inset, k: 7).map { p in
                let fx = p.x / hw, s = p.z / hd
                let arch = 1 - fx * fx
                let back = 0.104 + 0.010 * arch, front = 0.080 - 0.014 * arch
                let h = lerp(back, front, sstep(-0.85, 0.85, s))
                return V3(p.x, max(t * h, inset > 0 ? 0.0015 : 0), p.z)
            }
        }
        var rings: [[V3]] = []
        var vs: [Float] = []
        let n = ring(0, 0).count
        rings.append([V3](repeating: .zero, count: n)); vs.append(0)
        for j in 0...16 { let t = Float(j) / 16; rings.append(ring(t, 0)); vs.append(t * 0.5) }
        for j in 0...16 { let t = 1 - Float(j) / 16; rings.append(ring(t, 0.0009)); vs.append(0.75) }
        rings.append([V3](repeating: V3(0, 0.0015, 0), count: n)); vs.append(0.75)
        let mid = ring(0.6, 0)
        var arc: [Float] = [0]
        for i in 1...n { arc.append(arc[i - 1] + simd_length(mid[i % n] - mid[i - 1])) }
        let carton = Mesh.loft(rings, vs: vs, uv: { _, u, v in V2(1 - arc[Int((u * Float(n)).rounded())] / arc[n], v) })
        g.add(Node("FryCarton", title: "Fry Carton", mesh: carton, material: cartonM))

        var rng = RNG(42)
        for i in 0..<46 {
            let col = i % 7, row = (i / 7) % 3, layer = min(i / 21, 1)
            var x0: Float = 0, z0: Float = 0, y0: Float = 0, length: Float = 0, w: Float = 0, aspect: Float = 1
            var bend: Float = 0, twist: Float = 0, sway: Float = 0
            var dir = V3(0, 1, 0)
            for attempt in 0..<80 {
                let k = max(0, 1 - Float(attempt) / 60)
                x0 = ((Float(col) - 3) * 0.0070 + rng.range(-0.002, 0.002)) * (0.55 + 0.45 * k)
                z0 = ((Float(row) - 1) * 0.0066 + rng.range(-0.0015, 0.0015)) * k
                y0 = layer == 0 ? rng.range(0.005, 0.012) : rng.range(0.026, 0.046)
                let lean = V3((x0 / 0.022 * 0.36 + rng.range(-0.17, 0.17)) * k, 1, (rng.range(-0.17, 0.11) + (layer == 1 ? -0.02 : 0)) * k)
                dir = simd_normalize(lean)
                length = layer == 0 ? rng.range(0.088, 0.128) : rng.range(0.055, 0.085)
                w = rng.range(0.0031, 0.0043) * (0.85 + 0.15 * k)
                aspect = rng.range(0.78, 1.1)
                bend = rng.range(-0.2, 0.2) * k
                twist = rng.range(0, 1.5)
                sway = rng.range(-0.05, 0.05) * k
                let path = fryPath(dir: dir, length: length, bend: bend, twist: twist, sway: sway)
                let margin = w * 1.3 + 0.0011
                let origin = V3(x0, y0, z0)
                if (0...32).allSatisfy({ insideCarton(origin + path(Float($0) / 32), margin: margin) }) { break }
                if attempt == 79 { print("fry \(i) could not be fitted") }
            }
            let mesh = fryMesh(dir: dir, length: length, half: V2(w, w * aspect), bend: bend, twist: twist, sway: sway, salt: 13, rng: &rng)
            let name = String(format: "Fry_%02d", i + 1)
            g.add(Node(name, title: "French Fry", mesh: mesh, material: fryM, at: V3(x0, y0, z0),
                       explode: V3(x0 * 2.6, 0.135 + rng.range(0, 0.05), z0 * 4.5) + dir * 0.02))
        }
        let loose: [(V3, Float, Float)] = [(V3(-0.029, 0, 0.050), 10, 0.052), (V3(0.035, 0, 0.050), -34, 0.064), (V3(-0.064, 0, 0.020), 63, 0.052)]
        for (i, l) in loose.enumerated() {
            let a = l.1 * .pi / 180
            let direction = V3(cos(a), 0, sin(a))
            let mesh = fryMesh(dir: direction, length: l.2, half: V2(0.0036, 0.0034), bend: [-0.07, 0.05, -0.035][i], twist: 0, sway: 0, salt: 13, rng: &rng)
            // Rest the lowest point of the bent, salted fry on the paper.
            var lift = -Float.infinity
            for point in mesh.positions {
                let local = linerRotation.inverse.act(g.position + g.rotation.act(l.0 + point))
                let paper = paperHeight(local.x / 0.395 + 0.5, local.z / 0.272 + 0.5)
                lift = max(lift, linerY + paper - local.y)
            }
            g.add(Node("LooseFry_\(i + 1)", title: "French Fry", mesh: mesh, material: fryM, at: l.0 + V3(0, lift, 0)))
        }
        return g
    }

    // MARK: Cola

    static func cola(_ model: Model) -> Node {
        let g = Node("Cola", title: "Cola", at: V3(0.125, baseY, -0.055), explode: V3(0.03, 0, -0.01))
        let cupM = model.use(Material("CupPlastic", V3(0.55, 0.60, 0.66), roughness: 0.04, opacity: 0.14, ior: 1.46))
        let colaM = model.use(Material("ColaLiquid", V3(0.13, 0.04, 0.02), roughness: 0.04, opacity: 0.94, ior: 1.33))
        let iceM = model.use(Material("Ice", V3(0.62, 0.72, 0.82), roughness: 0.06, opacity: 0.4, ior: 1.31))
        let foamM = model.use(Material("ColaFoam", V3(0.86, 0.78, 0.66), roughness: 0.25))
        let lidM = model.use(Material("LidPlastic", V3(0.70, 0.73, 0.77), roughness: 0.22, opacity: 0.32, ior: 1.46))
        let strawM = model.use(Material("Straw", texture: "straw", roughness: 0.3, clearcoat: 0.4))
        let waterM = model.use(Material("Condensation", V3(0.75, 0.80, 0.86), roughness: 0.02, opacity: 0.28, ior: 1.33))

        func rOuter(_ y: Float) -> Float { 0.0305 + (y - 0.0012) * (0.0432 - 0.0305) / (0.134 - 0.0012) }
        func rInner(_ y: Float) -> Float { 0.0293 + (y - 0.0035) * (0.0420 - 0.0293) / 0.134 }

        var cupPts: [V2] = [V2(0, 0), V2(0.020, 0), V2(0.0293, 0), V2(0.0305, 0.0012), V2(rOuter(0.002), 0.002)]
        for j in 1...6 { let y = lerp(0.0012, 0.134, Float(j) / 6); cupPts.append(V2(rOuter(y), y)) }
        cupPts += [V2(0.0445, 0.1346), V2(0.0452, 0.136), V2(0.0445, 0.1374), V2(0.0432, 0.138), V2(0.0420, 0.1375)]
        for j in 1...6 { let y = lerp(0.1375, 0.0035, Float(j) / 6); cupPts.append(V2(rInner(y), y)) }
        cupPts += [V2(0.029, 0.0035), V2(0.015, 0.0035), V2(0, 0.0035)]
        let cup = Mesh.lathe(autoV(cupPts), segments: 96)
        g.add(Node("Cup", title: "Clear Cup", mesh: cup, material: cupM))

        var drops = Mesh()
        let drop = Mesh.ellipsoid(V3(1, 1, 1), segments: 8, rings: 5)
        var rng = RNG(321)
        for _ in 0..<300 {
            let y = rng.range(0.017, 0.122), th = rng.range(0, 2 * .pi)
            let u = rng.unit()
            let s = 0.00035 + 0.0016 * u * u * u * u
            let r = rOuter(y)
            let n = V3(cos(th), -0.095, sin(th)), t = V3(-sin(th), 0, cos(th))
            let o = V3(cos(th) * r, y, sin(th) * r)
            let m = simd_float4x4(SIMD4<Float>(t.x, t.y, t.z, 0), SIMD4<Float>(0.095 * n.x, 1, 0.095 * n.z, 0), SIMD4<Float>(n.x, n.y, n.z, 0), SIMD4<Float>(o.x, o.y, o.z, 1))
            drops.append(drop.transformed(m * scaleM(V3(s, s * (rng.unit() < 0.06 ? rng.range(5, 11) : rng.range(1.0, 1.6)), s * 0.35))))
        }
        g.add(Node("Condensation", title: "Condensation", mesh: drops, material: waterM))

        let fill: Float = 0.112
        var liquidPts: [V2] = [V2(0, 0.00355), V2(0.024, 0.00355), V2(0.027, 0.0038),
                              V2(0.029, 0.0046), V2(0.0301, 0.006), V2(rOuter(0.008) - 0.0003, 0.008),
                              V2(rOuter(0.010) - 0.0003, 0.010)]
        for j in 1...5 { let y = lerp(0.010, fill, Float(j) / 5); liquidPts.append(V2(rOuter(y) - 0.0003, y)) }
        liquidPts += [V2(rOuter(fill) - 0.0009, fill), V2(0.02, fill), V2(0, fill)]
        let liquid = Mesh.lathe(autoV(liquidPts), segments: 96)
        g.add(Node("ColaLiquid", title: "Cola", mesh: liquid, material: colaM, explode: V3(0, 0.15, 0)))

        var foam = Mesh()
        for _ in 0..<1200 {
            let nearWall = rng.unit() < 0.82
            let r = nearWall ? rInner(fill) - rng.range(0.0008, 0.004) : rng.range(0.004, 0.036)
            let th = rng.range(0, 2 * .pi)
            let s = 0.0002 + 0.0006 * pow(rng.unit(), 3)
            foam.append(drop.transformed(translate(V3(cos(th) * r, fill + s * 0.3, sin(th) * r)) * scaleM(V3(repeating: s))))
        }
        for _ in 0..<420 {
            let y = fill - 0.004 - 0.1 * pow(rng.unit(), 2.2)
            if y < 0.006 { continue }
            let th = rng.range(0, 2 * .pi), r = rOuter(y) - 0.0009
            let s = rng.range(0.00015, 0.00045)
            foam.append(drop.transformed(translate(V3(cos(th) * r, y, sin(th) * r)) * scaleM(V3(repeating: s))))
        }
        g.add(Node("Bubbles", title: "Fizz", mesh: foam, material: foamM, explode: V3(0, 0.15, 0)))
        let fr = rOuter(fill) - 0.0008
        let ringProf = autoV([V2(fr - 0.0045, fill - 0.0002), V2(fr - 0.003, fill + 0.0005), V2(fr - 0.001, fill + 0.001), V2(fr, fill + 0.0004), V2(fr, fill - 0.0002)])
        let foamRing = Mesh.lathe(ringProf, segments: 160, warp: { p, th in
            V3(p.x, p.y + (p.y > fill ? 0.0006 * fbm(V3(cos(th) * 22, sin(th) * 22, 3), 3) : 0), p.z)
        })
        g.add(Node("FizzRing", title: "Fizz", mesh: foamRing, material: foamM, explode: V3(0, 0.15, 0)))

        for i in 0..<16 {
            let top = i < 6, pile = i >= 11
            let a = top ? Float(i) / 6 * 2 * .pi + 0.4 : Float(i - 6) / 5 * 2 * .pi + (pile ? 0.3 : 1.0)
            let c: Float = 0.018
            let sc = V3(rng.range(0.72, 1.08), rng.range(0.66, 1.08), rng.range(0.72, 1.08))
            let hh = c / 2
            let prof: [(Float, Float)] = [(0.0045, -hh), (0.0013, -hh + 0.0013), (0, -hh + 0.0045), (0, hh - 0.0045), (0.0013, hh - 0.0013), (0.0045, hh)]
            var ice = Mesh.roundedBox(w: c, d: c, corner: 0.0045, profile: prof, k: 4, hard: false)
            for k in 0..<ice.positions.count {
                let p = ice.positions[k]
                ice.positions[k] = p * sc * (1 + 0.09 * fbm(p * 150 + V3(Float(i), 0, 0), 2))
            }
            ice.computeNormals()
            let rad: Float = top ? 0.0275 : (pile ? 0.026 : 0.0258)
            let pos = V3(cos(a) * rad, (top ? fill - 0.0035 : (pile ? fill + 0.0125 : fill - 0.024)) + rng.range(0, 0.003), sin(a) * rad)
            let rot = quat(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1) + 0.01), rng.range(-11, 11) * (pile ? 2 : 1)) * quat(Y, -a * 180 / .pi)
            g.add(Node("Ice_\(i + 1)", title: "Ice Cube", mesh: ice, material: iceM, at: pos, rot: rot,
                       explode: V3(cos(a) * 0.03, 0.215 + Float(i % 2) * 0.02, sin(a) * 0.03)))
        }

        let lidProfile = seg([V2(0.0462, 0.1315), V2(0.0466, 0.1372), V2(0.0457, 0.1394), V2(0.0436, 0.1400), V2(0.0412, 0.1392),
                              V2(0.0385, 0.1400), V2(0.030, 0.1408), V2(0.018, 0.1414), V2(0.0048, 0.1418), V2(0.0042, 0.1432)], 0, 1, per: 3)
        let lid = Mesh.lathe(lidProfile, segments: 96)
        g.add(Node("Lid", title: "Cup Lid", mesh: lid, material: lidM, explode: V3(0, 0.29, 0), doubleSided: true))

        let a = V3(-0.011, 0.007, -0.003), through = V3(0, 0.1425, 0)
        let d = simd_normalize(through - a)
        let strawPath = subdividePath([a, a + d * 0.232], maxLen: 0.03)
        let straw = Mesh.tube(strawPath, radius: 0.0033, segments: 16)
        g.add(Node("Straw", title: "Paper Straw", mesh: straw, material: strawM, explode: d * 0.34))
        return g
    }

    // MARK: Tray

    static func tray(_ model: Model) -> Node {
        let g = Node("Tray", title: "Tray & Sides")
        let trayM = model.use(Material("TrayPlastic", V3(0.13, 0.17, 0.16), normalMap: "pebble_n", roughness: 0.42))
        let linerM = model.use(Material("Liner", texture: "liner", roughness: 0.85))
        let napkinM = model.use(Material("Napkin", V3(0.86, 0.86, 0.84), normalMap: "grain_n", roughness: 0.95))
        let paperM = model.use(Material("PaperCup", V3(0.86, 0.85, 0.82), roughness: 0.8))
        let ketchupM = model.use(Material("Ketchup", V3(0.43, 0.018, 0.009), roughness: 0.12, clearcoat: 1.0))

        let profile: [(Float, Float)] = [(0.014, 0), (0.011, 0.0012), (0.002, 0.0165), (0, 0.0185), (0.0025, 0.0198), (0.0055, 0.0188), (0.016, 0.0048), (0.021, 0.0035)]
        let base = Mesh.roundedBox(w: 0.46, d: 0.34, corner: 0.036, profile: profile, k: 9, hard: false, uv: { p, _, _ in V2(p.x * 40, p.z * 40) })
        g.add(Node("TrayBase", title: "Serving Tray", mesh: base, material: trayM))

        let liner = Mesh.sheet(nx: 110, nz: 76, uv: { _, u, v in V2(u, 1 - v) }) { u, v in
            V3((u - 0.5) * 0.395, paperHeight(u, v), (v - 0.5) * 0.272)
        }
        g.add(Node("TrayLiner", title: "Paper Liner", mesh: liner, material: linerM, at: V3(0, linerY, 0), rot: linerRotation, doubleSided: true))

        let napProfile: [(Float, Float)] = [(0.0012, 0), (0, 0.0012), (0, 0.0034), (0.0012, 0.0046)]
        let nap = Mesh.roundedBox(w: 0.105, d: 0.105, corner: 0.003, profile: napProfile, k: 3, hard: false, uv: { p, _, _ in V2(p.x * 30, p.z * 30) })
        g.add(Node("Napkin_1", title: "Napkin", mesh: nap, material: napkinM, at: V3(-0.150, baseY, -0.098), rot: quat(Y, -9)))
        g.add(Node("Napkin_2", title: "Napkin", mesh: nap, material: napkinM, at: V3(-0.146, baseY + 0.0047, -0.095), rot: quat(Y, 6), explode: V3(0, 0.03, 0)))

        var cupPts: [V2] = [V2(0, 0), V2(0.012, 0), V2(0.0195, 0), V2(0.0215, 0.008), V2(0.0235, 0.016), V2(0.0255, 0.024),
                            V2(0.0262, 0.0246), V2(0.0256, 0.0252), V2(0.0248, 0.024), V2(0.0228, 0.016), V2(0.0208, 0.008)]
        cupPts += [V2(0.019, 0.0012), V2(0, 0.0012)]
        func pleat(_ th: Float, _ y: Float) -> Float {
            1 + 0.02 * sin(th * 44) * sstep(0.0005, 0.006, y)
        }
        let cup = Mesh.lathe(autoV(cupPts), segments: 176, warp: { p, th in
            let k = pleat(th, p.y)
            return V3(p.x * k, p.y, p.z * k)
        })
        let kp = V3(0.158, baseY, 0.085)
        g.add(Node("KetchupCup", title: "Sauce Cup", mesh: cup, material: paperM, at: kp))
        let kprof = smoothProfile([V2(0, 0.0014), V2(0.0186, 0.0014), V2(0.0212, 0.010), V2(0.0234, 0.0185), V2(0.0215, 0.0198), V2(0.012, 0.0208), V2(0, 0.0216)], per: 12, flatEnds: false)
        let ketchup = Mesh.lathe(kprof, segments: 176, warp: { p, th in
            let r = sqrt(p.x * p.x + p.z * p.z)
            let peak = exp(-simd_length_squared(V2(p.x - 0.004, p.z + 0.003)) / 0.000016)
            let swirl = pow(0.5 + 0.5 * sin(th + r * 820), 3) * sstep(0, 0.004, r)
            let lift = 0.004 * peak + 0.0016 * swirl + 0.0006 * fbm(p * 95, 2)
            // Catmull-Rom overshoots at the base. Constrain both the bottom and
            // the sides to the same angular samples as the pleated paper.
            let y = max(0.0014, p.y + lift * sstep(0.017, 0.019, p.y) * sstep(0.022, 0.016, r))
            let inner = y < 0.008 ? lerp(0.019, 0.0208, (y - 0.0012) / 0.0068) : 0.0208 + (y - 0.008) * 0.25
            let k = min(1, (inner - 0.00018) / max(r, 0.00001)) * lerp(1, pleat(th, y), sstep(0.017, 0.020, r))
            return V3(p.x * k, y, p.z * k)
        })
        g.add(Node("Ketchup", title: "Ketchup", mesh: ketchup, material: ketchupM, at: kp, explode: V3(0, 0.045, 0)))

        var rng = RNG(808)
        let saltM = model.use(Material("SaltGrains", V3(0.93, 0.93, 0.91), roughness: 0.3))
        let crumbM = model.use(Material("Crumbs", V3(0.78, 0.55, 0.28), roughness: 0.8))
        let seedM = model.use(Material("Sesame", V3(0.95, 0.86, 0.64), roughness: 0.45))
        let dropM = model.use(Material("Condensation", V3(0.75, 0.80, 0.86), roughness: 0.02, opacity: 0.28, ior: 1.33))
        let cube = Mesh.box(1, 1, 1, bevel: 0.2).transformed(translate(V3(0, -0.5, 0)))
        var salt = Mesh()
        for _ in 0..<150 {
            let a = rng.range(0, 2 * .pi), r = 0.012 + 0.075 * pow(rng.unit(), 1.6)
            let p = V3(0.035 + cos(a) * r * 1.2, baseY + 0.0003, 0.085 + sin(a) * r * 0.8)
            let axis = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1) + 0.01)
            salt.append(cube.transformed(translate(p) * rotate(axis, rng.range(0, 6)) * scaleM(V3(repeating: rng.range(0.00025, 0.00055)))))
        }
        g.add(Node("ScatteredSalt", title: "Salt", mesh: salt, material: saltM))
        let blob = Mesh.ellipsoid(V3(1, 1, 1), segments: 8, rings: 5)
        var crumbs = Mesh()
        for _ in 0..<46 {
            let a = rng.range(0, 2 * .pi), r = rng.range(0.058, 0.10)
            let p = V3(-0.095 + cos(a) * r, baseY + 0.0016, 0.03 + sin(a) * r * 0.85)
            let sz = rng.range(0.0005, 0.0015)
            var c = blob.transformed(translate(p) * rotate(V3(rng.range(-1, 1), 1, rng.range(-1, 1)), rng.range(0, 6)) * scaleM(V3(sz, sz * rng.range(0.5, 0.9), sz * rng.range(0.6, 1.3))))
            for i in 0..<c.positions.count { c.positions[i] += V3(repeating: 0.25 * sz) * fbm(c.positions[i] * 900, 2) }
            c.computeNormals()
            crumbs.append(c)
        }
        g.add(Node("Crumbs", title: "Bun Crumbs", mesh: crumbs, material: crumbM))
        var seeds = Mesh()
        for _ in 0..<9 {
            let a = rng.range(0, 2 * .pi), r = rng.range(0.060, 0.092)
            let p = V3(-0.095 + cos(a) * r, baseY + 0.0019, 0.03 + sin(a) * r * 0.85)
            seeds.append(blob.transformed(translate(p) * rotate(Y, rng.range(0, 6)) * scaleM(V3(0.0018, 0.0007, 0.00105))))
        }
        g.add(Node("FallenSeeds", title: "Sesame Seeds", mesh: seeds, material: seedM))
        var puddle = Mesh()
        for _ in 0..<26 {
            let a = rng.range(0, 2 * .pi), r = 0.0305 + rng.range(-0.002, 0.004) * rng.unit()
            let sz = rng.range(0.0012, 0.0045)
            puddle.append(blob.transformed(translate(V3(0.125 + cos(a) * r, baseY + 0.0002, -0.055 + sin(a) * r)) * scaleM(V3(sz, sz * 0.08, sz * rng.range(0.7, 1.3)))))
        }
        g.add(Node("WaterRing", title: "Condensation", mesh: puddle, material: dropM))
        return g
    }
}
