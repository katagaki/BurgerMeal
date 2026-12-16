import Foundation
import CoreGraphics
import CoreText
import ImageIO
import simd

public enum Tex {
    static func png(_ image: CGImage) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    static func image(_ w: Int, _ h: Int, _ px: [UInt8]) -> CGImage {
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    static func bake(_ w: Int, _ h: Int, _ f: @escaping (Float, Float) -> V3) -> Data {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        px.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let v = 1 - (Float(y) + 0.5) / Float(h)
                for x in 0..<w {
                    let c = f((Float(x) + 0.5) / Float(w), v)
                    let o = (y * w + x) * 4
                    p[o] = UInt8(clamp01(c.x) * 255)
                    p[o + 1] = UInt8(clamp01(c.y) * 255)
                    p[o + 2] = UInt8(clamp01(c.z) * 255)
                }
            }
        }
        return png(image(w, h, px))
    }

    static func bakeNormal(_ w: Int, _ h: Int, strength: Float, _ height: @escaping (Float, Float) -> Float) -> Data {
        var hs = [Float](repeating: 0, count: w * h)
        hs.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let v = 1 - (Float(y) + 0.5) / Float(h)
                for x in 0..<w { p[y * w + x] = height((Float(x) + 0.5) / Float(w), v) }
            }
        }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let l = hs[y * w + (x + w - 1) % w], r = hs[y * w + (x + 1) % w]
                let up = hs[((y + h - 1) % h) * w + x], dn = hs[((y + 1) % h) * w + x]
                let n = simd_normalize(V3(-(r - l) * strength, -(up - dn) * strength, 1))
                let o = (y * w + x) * 4
                px[o] = UInt8(clamp01(n.x * 0.5 + 0.5) * 255)
                px[o + 1] = UInt8(clamp01(n.y * 0.5 + 0.5) * 255)
                px[o + 2] = UInt8(clamp01(n.z * 0.5 + 0.5) * 255)
            }
        }
        return png(image(w, h, px))
    }

    static func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        body(ctx)
        return png(ctx.makeImage()!)
    }

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func text(_ ctx: CGContext, _ s: String, font: String, size: CGFloat, color: CGColor, center: CGPoint,
                     tracking: CGFloat = 0, alignLeft: Bool = false, alignRight: Bool = false) {
        let f = CTFontCreateWithName(font as CFString, size, nil)
        let attr = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let b = CTLineGetBoundsWithOptions(line, [])
        var x = center.x - b.midX
        if alignLeft { x = center.x - b.minX }
        if alignRight { x = center.x - b.maxX }
        ctx.textPosition = CGPoint(x: x, y: center.y - b.midY)
        CTLineDraw(line, ctx)
    }

    static func star(_ ctx: CGContext, center: CGPoint, outer: CGFloat, inner: CGFloat, points: Int) {
        ctx.beginPath()
        for i in 0..<(points * 2) {
            let r = i % 2 == 0 ? outer : inner
            let a = CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(points)
            let p = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
            if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
        }
        ctx.closePath()
        ctx.fillPath()
    }

    static func tnoise(_ x: Float, _ y: Float, _ period: Int32, _ seed: Int32) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let ix = Int32(fx), iy = Int32(fy)
        var tx = x - fx, ty = y - fy
        tx = tx * tx * (3 - 2 * tx); ty = ty * ty * (3 - 2 * ty)
        func w(_ a: Int32) -> Int32 { ((a % period) + period) % period }
        let a = hash3(w(ix), w(iy), seed), b = hash3(w(ix + 1), w(iy), seed)
        let c = hash3(w(ix), w(iy + 1), seed), d = hash3(w(ix + 1), w(iy + 1), seed)
        return lerp(lerp(a, b, tx), lerp(c, d, tx), ty)
    }

    static func tfbm(_ u: Float, _ v: Float, _ base: Int32, _ octaves: Int, _ seed: Int32 = 7) -> Float {
        var amp: Float = 0.5, sum: Float = 0, p = base
        for o in 0..<octaves {
            sum += amp * (tnoise(u * Float(p), v * Float(p), p, seed + Int32(o)) * 2 - 1)
            p *= 2; amp *= 0.5
        }
        return sum
    }

    public static func make(_ name: String) -> Data {
        switch name {
        case "bun": return bun()
        case "patty": return patty()
        case "patty_n": return bakeNormal(1024, 1024, strength: 9) { u, v in 0.45 * (1 - worley(V3(u * 42, v * 42, 0.5)).0) + 0.6 * fbm(V3(u * 60, v * 60, 4), 3) + 0.4 * fbm(V3(u * 17, v * 17, 9), 2) }
        case "bun_n": return bakeNormal(1024, 512, strength: 5) { u, v in
            let a = u * 2 * Float.pi
            let p = V3(cos(a) * 2.2, sin(a) * 2.2, v * 5)
            if v < 0.26 { let q = V3(u * 5.5, v * 22, 1.3); return 0.6 * fbm(q * 30, 3) - 0.5 * sstep(0.1, 0.4, fbm(q * 16, 4) + 0.6 * (0.25 - worley(q * 26).0)) }
            let t = clamp01((v - 0.30) / 0.70)
            let crease = (1 - sstep(0.03, 0.34, t)) * fbm(V3(cos(a) * 16, sin(a) * 16, v * 1.2), 2)
            return 0.25 * fbm(p * 45, 2) + 0.9 * crease + 0.35 * fbm(p * 9, 3) - 0.25 * sstep(0.3, 0.5, fbm(p * 60, 2)) - 0.5 * (1 - sstep(0.0, 0.22, worley(p * 34).0))
        }
        case "label_k", "label_m":
            let isK = name == "label_k"
            return draw(1024, 256) { ctx in
                ctx.setFillColor(rgb(0.93, 0.90, 0.82)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 256))
                ctx.setFillColor(isK ? rgb(0.70, 0.08, 0.07) : rgb(0.55, 0.36, 0.05))
                ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 34)); ctx.fill(CGRect(x: 0, y: 222, width: 1024, height: 34))
                for cx in [CGFloat(256), 768] {
                    text(ctx, isK ? "KETCHUP" : "MUSTARD", font: "Futura-Bold", size: 60, color: isK ? rgb(0.70, 0.08, 0.07) : rgb(0.45, 0.28, 0.04), center: CGPoint(x: cx, y: 138), tracking: 5)
                    text(ctx, "CLASSIC DINER STYLE", font: "Futura-Medium", size: 20, color: rgb(0.25, 0.22, 0.18), center: CGPoint(x: cx, y: 78), tracking: 3)
                }
            }
        case "tomato_n": return tomatoNormal()
        case "lettuce_n": return bakeNormal(1024, 512, strength: 6) { u, v in
            let a = u * 2 * Float.pi
            let p = V3(cos(a) * 3, sin(a) * 3, v * 4)
            let w = leafVein(u, v)
            return 0.8 * pow(1 - w, 6) * (1 - sstep(0.45, 0.95, v)) + 0.5 * fbm(p * 7, 3) + 0.25 * abs(fbm(p * 18, 2))
        }
        case "cheese": return bake(512, 512) { u, v in
            let p = V3(u * 6, v * 6, 3)
            let edge = 1 - sstep(0.0, 0.16, min(min(u, 1 - u), min(v, 1 - v)))
            var c = lerp(V3(1.0, 0.84, 0.36), V3(0.99, 0.78, 0.28), sstep(-0.25, 0.3, fbm(p, 3)))
            c = lerp(c, V3(0.97, 0.70, 0.20), edge * 0.3)
            c = lerp(c, V3(1.0, 0.88, 0.52), sstep(0.25, 0.55, fbm(p * 3 + V3(4, 4, 4), 3)) * 0.22)
            c *= 1 - 0.10 * sstep(0.36, 0.5, fbm(p * 22, 2))
            return c * (1 + 0.04 * fbm(p * 9, 2))
        }
        case "cheese_r": return bake(256, 256) { u, v in
            let p = V3(u * 6, v * 6, 3)
            return V3(repeating: 0.26 - 0.14 * sstep(0.1, 0.5, fbm(p * 2.5 + V3(7, 1, 2), 3)) + 0.08 * fbm(p * 14, 2))
        }
        case "grain_n": return bakeNormal(512, 512, strength: 5) { u, v in tfbm(u, v, 40, 3) }
        case "pebble_n": return bakeNormal(256, 256, strength: 4) { u, v in tfbm(u, v, 32, 2) }
        case "bun_r": return bake(512, 256) { u, v in
            let a = u * 2 * Float.pi
            let p = V3(cos(a) * 2.2, sin(a) * 2.2, v * 5)
            if v < 0.26 { return V3(repeating: 0.9) }
            let t = clamp01((v - 0.30) / 0.70)
            return V3(repeating: lerp(0.54, 0.225, sstep(0.015, 0.46, t)) + 0.07 * fbm(p * 9, 3))
        }
        case "patty_r": return bake(512, 512) { u, v in
            let p = V3(u * 9, v * 9, 0)
            let nod = 1 - sstep(0.15, 0.62, worley(V3(u * 42, v * 42, 0.5)).0)
            return V3(repeating: lerp(0.70, 0.22, nod) - 0.2 * sstep(0.0, 0.4, fbm(p * 2 + V3(8, 8, 8), 3)))
        }
        case "dressing": return bake(512, 512) { u, v in
            let p = V3(u * 60, v * 60, 4)
            let spice = 1 - sstep(0.04, 0.18, worley(p).0)
            let base = lerp(V3(0.98, 0.76, 0.46), V3(0.89, 0.48, 0.20), 0.35 + 0.64 * fbm(p * 0.12, 3))
            return lerp(base, V3(0.29, 0.13, 0.04), spice)
        }
        case "fries_n": return bakeNormal(1024, 1024, strength: 1.7) { u, v in
            let p = V3(u * 80, v * 80, 2)
            let pore = 1 - sstep(0.07, 0.42, worley(p).0)
            return 0.45 * pore + 0.26 * fbm(p * 2, 2)
        }
        case "fries_r": return bake(256, 256) { u, v in
            if abs(u - 0.125) < 0.008 && abs(v - 0.5) < 0.014 { return V3(repeating: 0.25) }
            let a = u * 8 * Float.pi
            let p = V3(cos(a) * 1.5, sin(a) * 1.5, v * 26 + (u * 4).rounded(.down) * 5)
            return V3(repeating: 0.34 + 0.18 * fbm(p * 0.5, 3) - 0.2 * sstep(0.2, 0.5, fbm(p * 1.4, 2)))
        }
        case "wood_r": return bake(1024, 1024) { u, v in
            let plank = (v * 5).rounded(.down)
            let tone = hash3(Int32(plank), 3, 9)
            let g = fbm(V3((u + tone * 7) * 3, v * 42, plank), 5)
            let fv = v * 5 - plank
            return V3(repeating: lerp(0.75, 0.26 + 0.26 * woodWear(u, v) + 0.14 * g + 0.05 * fbm(V3(u * 60, v * 60, 2), 2), sstep(0.0, 0.012, min(fv, 1 - fv))))
        }
        case "floor_r": return bake(512, 512) { u, v in
            let cu = u * 2, cv = v * 2
            let fu = cu - cu.rounded(.down), fv = cv - cv.rounded(.down)
            let edge = min(min(fu, 1 - fu), min(fv, 1 - fv))
            return V3(repeating: lerp(0.85, 0.16 + 0.10 * (tfbm(u, v, 12, 3, 9) + 0.5), sstep(0.006, 0.012, edge)))
        }
        case "walltile_r": return bake(512, 512) { u, v in
            V3(repeating: lerp(0.9, 0.13 + 0.05 * tfbm(u, v, 16, 2, 2), sstep(0.0, 0.035, tileCoords(u, v).z)))
        }
        case "lettuce": return lettuce()
        case "tomato": return tomato()
        case "pickle": return pickle()
        case "onion": return bake(64, 64) { _, v in
            let band = sstep(0.36, 0.47, v) * (1 - sstep(0.53, 0.64, v))
            return lerp(V3(0.97, 0.94, 0.95), V3(0.58, 0.22, 0.48), band)
        }
        case "fries": return fries()
        case "carton": return carton()
        case "straw": return bake(64, 512) { u, v in
            let s = u + v * 9
            return (s - s.rounded(.down)) < 0.5 ? V3(0.86, 0.08, 0.10) : V3(0.97, 0.97, 0.96)
        }
        case "liner": return liner()
        case "gingham": return bake(256, 256) { u, v in
            let a = (u * 8 - (u * 8).rounded(.down)) < 0.5, b = (v * 8 - (v * 8).rounded(.down)) < 0.5
            let weave = 1 + 0.04 * sin(u * 800) * sin(v * 800)
            if a && b { return V3(0.80, 0.10, 0.10) * weave }
            if a || b { return V3(0.91, 0.55, 0.52) * weave }
            return V3(0.97, 0.96, 0.93) * weave
        }
        case "wood": return wood()
        case "floor": return bake(512, 512) { u, v in
            let cu = u * 2, cv = v * 2
            let dark = (Int(cu) + Int(cv)) % 2 == 0
            let fu = cu - cu.rounded(.down), fv = cv - cv.rounded(.down)
            let edge = min(min(fu, 1 - fu), min(fv, 1 - fv))
            let marble = tfbm(u, v, 6, 4, 3)
            var c = dark ? V3(0.07, 0.07, 0.08) + V3(repeating: 0.05 * marble) : V3(0.90, 0.87, 0.80) * (1 + 0.08 * marble)
            c = lerp(V3(0.22, 0.21, 0.20), c, sstep(0.006, 0.012, edge))
            return c
        }
        case "walltile": return bake(512, 512) { u, v in
            let t = tileCoords(u, v)
            let glaze = 1 - 0.05 * (1 - t.y) + 0.02 * tfbm(u, v, 8, 2, 5)
            return lerp(V3(0.43, 0.41, 0.37) * (1 + 0.36 * tfbm(u, v, 26, 3)), V3(0.86, 0.86, 0.83) * glaze * (1 + 0.04 * tfbm(u, v, 6, 3)), sstep(0.0, 0.035, t.z))
        }
        case "walltile_n": return bakeNormal(512, 512, strength: 3.5) { u, v in sstep(0, 0.07, tileCoords(u, v).z) }
        case "checker": return bake(512, 512) { u, v in
            let black = (Int(u * 2) + Int(v * 2)) % 2 == 0
            let glaze = black ? V3(0.062, 0.057, 0.061) : V3(0.89, 0.86, 0.79)
            let grout = V3(0.39, 0.35, 0.31) * (1 + 0.24 * tfbm(u, v, 34, 3))
            return lerp(grout, glaze, sstep(0.005, 0.011, checkerEdge(u, v)))
        }
        case "checker_n": return bakeNormal(512, 512, strength: 1.3) { u, v in
            sstep(0.004, 0.023, checkerEdge(u, v)) + 0.085 * tfbm(u, v, 12, 3)
        }
        case "vinyl": return bake(256, 1024) { u, v in
            let d = min(u, 1 - u)
            let p = V3(u * 3, v * 17, 8)
            let wear = 0.13 * fbm(p, 4) + 0.16 * sstep(0.8, 1, v)
            let red = V3(0.51, 0.058, 0.049) * (1 + wear - 0.42 * exp(-d * 28))
            let thread = sstep(0.55, 0.83, sin(v * 2 * .pi * 68)) * (1 - sstep(0.002, 0.009, abs(d - 0.043)))
            return lerp(red, V3(0.85, 0.57, 0.35), thread)
        }
        case "vinyl_n": return bakeNormal(256, 1024, strength: 1.9) { u, v in
            let d = min(u, 1 - u)
            let p = V3(u * 5, v * 28, 8)
            let wrinkle = sin(v * 163 + 14 * d + 4 * fbm(p, 2)) * exp(-d * 8)
            return 0.12 * noise(p * 6) + 0.55 * wrinkle - 0.46 * exp(-abs(d - 0.043) * 95)
        }
        case "window": return windowView()
        case "menu": return menu()
        default: fatalError("unknown texture \(name)")
        }
    }

    static func checkerEdge(_ u: Float, _ v: Float) -> Float {
        min(abs(u - (u * 2).rounded() / 2), abs(v - (v * 2).rounded() / 2))
    }

    static func tileCoords(_ u: Float, _ v: Float) -> V3 {
        let row = (v * 2).rounded(.down)
        let x = u + row * 0.5
        let fu = x - x.rounded(.down)
        let fv = v * 2 - row
        let edge = min(min(fu, 1 - fu), min(fv, 1 - fv) * 0.5)
        return V3(fu, fv, edge)
    }

    static func bun() -> Data {
        bake(1024, 512) { u, v in
            let a = u * 2 * Float.pi
            var p = V3(cos(a) * 2.2, sin(a) * 2.2, v * 5)
            if v < 0.26 {
                p = V3(u * 5.5, v * 22, 1.3)
                var c = V3(0.98, 0.92, 0.77)
                let pores = fbm(p * 16, 4) + 0.6 * (0.25 - worley(p * 26).0)
                c *= 1 - 0.33 * max(0, pores * 1.8)
                c *= 1 - 0.52 * (1 - sstep(0.06, 0.23, worley(p * 12).0))
                let rr = 2 * sqrt((u - 0.5) * (u - 0.5) + (v * 4 - 0.5) * (v * 4 - 0.5))
                let toast = sstep(0.25, 0.9, fbm(p * 3 + V3(5, 5, 5), 3) * 0.6 + 0.2 + rr * 0.55)
                return lerp(c, V3(0.80, 0.56, 0.30) * (1 - 0.15 * max(0, pores * 2)), toast * 0.7)
            }
            let blot = fbm(p * 1.6 + V3(1, 7, 3), 3)
            let t = clamp01((v - 0.30) / 0.70 + 0.11 * blot)
            var c = lerp(V3(0.86, 0.73, 0.52), V3(0.74, 0.50, 0.25), sstep(0.0, 0.24, t))
            c = lerp(c, V3(0.43, 0.185, 0.055), sstep(0.12, 0.58, t) * 0.95)
            c *= 1 + (0.11 + 0.14 * (1 - sstep(0.1, 0.5, t))) * fbm(p * 5, 3)
            c *= 1 - 0.13 * sstep(0.28, 0.5, fbm(p * 60, 2))
            c *= 1 - 0.22 * (1 - sstep(0.02, 0.2, worley(p * 34).0)) * (1 - sstep(0.2, 0.6, t))
            c = lerp(c, c * 1.22 + V3(repeating: 0.02), sstep(0.3, 0.6, fbm(p * 23 + V3(3, 3, 3), 2)) * 0.28)
            c *= 1 - 0.12 * (1 - sstep(0.04, 0.3, t)) * sstep(0.15, 0.55, fbm(V3(cos(a) * 14, sin(a) * 14, v * 1.5), 2))
            return c
        }
    }

    static func patty() -> Data {
        bake(1024, 1024) { u, v in
            let p = V3(u * 9, v * 9, 0)
            let (w, id) = worley(V3(u * 42, v * 42, 0.5))
            let nod = 1 - sstep(0.15, 0.62, w)
            var c = lerp(V3(0.17, 0.105, 0.07), V3(0.33, 0.215, 0.15), id)
            c = lerp(c, V3(0.36, 0.27, 0.21), sstep(0.05, 0.4, fbm(p * 2.4 + V3(1, 2, 6), 3)) * 0.5)
            c = lerp(V3(0.12, 0.08, 0.055), c, 0.55 + 0.45 * nod) * 1.15
            c = lerp(c, V3(0.06, 0.04, 0.03), sstep(0.15, 0.5, fbm(p * 5 + V3(7, 2, 4), 3)) * 0.6)
            c = lerp(c, c * 0.5, sstep(0.02, 0.38, fbm(p * 1.3 + V3(3, 8, 1), 3)))
            if id > 0.94 { c = lerp(c, V3(0.42, 0.30, 0.21), 0.35 * nod) }
            c = c * V3(1.12, 0.98, 0.86)
            return c * 1.05 * (1 + 0.16 * fbm(p * 25, 2))
        }
    }

    static func leafVein(_ u: Float, _ v: Float) -> Float {
        let d = abs(2 * u - 1)
        let branches = abs(sin(21 * v - 6 * d - 3 * d * d + 0.5 * sin(13 * v)))
        return min(d * (3 + 9 * v), branches * 0.55 + d * 0.24)
    }

    static func lettuce() -> Data {
        bake(1024, 512) { u, v in
            let a = u * 2 * Float.pi
            let p = V3(cos(a) * 3, sin(a) * 3, v * 4)
            var c = lerp(V3(0.74, 0.80, 0.57), V3(0.33, 0.49, 0.17), sstep(0.1, 0.68, v))
            c = lerp(c, V3(0.17, 0.31, 0.10), sstep(0.72, 1.0, v) * 0.7)
            let w = leafVein(u, v)
            c = lerp(c, V3(0.60, 0.70, 0.30), sstep(0.1, 0.5, fbm(p * 1.3 + V3(8, 2, 1), 3)) * 0.35)
            let vein = pow(1 - w, 12) * (1 - 0.6 * sstep(0.6, 1.0, v))
            c = lerp(c, V3(0.93, 0.96, 0.76), vein * 0.8)
            let fine = pow(1 - abs(sin(a * 41 + fbm(p * 5, 2) * 4 + v * 30)), 10)
            c = lerp(c, c * 1.18, fine * 0.5)
            c *= 1 + 0.14 * fbm(p * 6, 3)
            return c
        }
    }

    static let tomatoSeeds: [(V2, V2)] = {
        var seeds: [(V2, V2)] = []
        var rng = RNG(77)
        for k in 0..<6 {
            let ac = (Float.pi / 2 - 0.4 + Float(k) * .pi) / 3
            for r in [Float(0.34), 0.47, 0.60, 0.52, 0.40] {
                let a = ac + rng.range(-0.24, 0.24)
                let rr = r + rng.range(-0.03, 0.03)
                seeds.append((V2(cos(a), sin(a)) * rr, V2(cos(a), sin(a))))
            }
        }
        return seeds
    }()

    static func tomatoNormal() -> Data {
        let seeds = tomatoSeeds
        return bakeNormal(512, 512, strength: 4) { u, v in
            let q = V2(u * 2 - 1, v * 2 - 1)
            let r = simd_length(q), th = atan2(q.y, q.x)
            let n = fbm(V3(u * 10, v * 10, 2), 3)
            var h = 0.25 * fbm(V3(u * 46, v * 46, 5), 3) + 0.12 * sin(th * 46 + 6 * n) * sstep(0.7, 0.86, r)
            if r < 0.82 {
                let spoke = abs(sin(th * 3 + 0.4))
                let chamber = sstep(0.30, 0.48, spoke) * sstep(0.20, 0.30, r + 0.03 * n) * (1 - sstep(0.68, 0.78, r + 0.04 * n))
                h -= 0.7 * chamber - 0.3 * chamber * fbm(V3(u * 24, v * 24, 9), 2)
                for (center, dir) in seeds {
                    let d = q - center
                    let along = simd_dot(d, dir), across = dir.x * d.y - dir.y * d.x
                    let e = (along * along) / (0.043 * 0.043) + (across * across) / (0.022 * 0.022)
                    if e < 1.3 { h += 0.8 * (1 - sstep(0.0, 1.3, e)) }
                }
            }
            return h
        }
    }

    static func tomato() -> Data {
        let seeds = tomatoSeeds
        return bake(512, 512) { u, v in
            let q = V2(u * 2 - 1, v * 2 - 1)
            let r = simd_length(q), th = atan2(q.y, q.x)
            let n = fbm(V3(u * 10, v * 10, 2), 3)
            var c = V3(0.87, 0.16, 0.09)
            if r > 0.9 {
                c = lerp(c, V3(0.70, 0.05, 0.04), sstep(0.9, 0.95, r))
            } else if r < 0.82 {
                let spoke = abs(sin(th * 3 + 0.4))
                let chamber = sstep(0.30, 0.48, spoke) * sstep(0.20, 0.30, r + 0.03 * n) * (1 - sstep(0.68, 0.78, r + 0.04 * n))
                c = lerp(V3(0.94, 0.23, 0.16), V3(0.61, 0.075, 0.035), chamber)
                c = lerp(V3(0.95, 0.55, 0.40), c, sstep(0.08, 0.22, r))
                for (center, dir) in seeds {
                    let d = q - center
                    let along = simd_dot(d, dir), across = dir.x * d.y - dir.y * d.x
                    let e = (along * along) / (0.043 * 0.043) + (across * across) / (0.022 * 0.022)
                    if e < 1.3 { c = lerp(V3(0.97, 0.88, 0.58), c, sstep(0.6, 1.3, e)) }
                }
            }
            return c * (1 + 0.07 * n)
        }
    }

    static func pickle() -> Data {
        var seeds: [(V2, V2)] = []
        for k in 0..<11 {
            let a = Float(k) / 11 * 2 * .pi + 0.2
            seeds.append((V2(cos(a), sin(a)) * 0.38, V2(cos(a), sin(a))))
        }
        return bake(256, 256) { u, v in
            let q = V2(u * 2 - 1, v * 2 - 1)
            let r = simd_length(q)
            let n = fbm(V3(u * 12, v * 12, 5), 3)
            var c = lerp(V3(0.78, 0.80, 0.42), V3(0.64, 0.70, 0.26), sstep(0.3, 0.7, r))
            c = lerp(c, V3(0.27, 0.37, 0.09), sstep(0.80, 0.90, r))
            for (center, dir) in seeds {
                let d = q - center
                let along = simd_dot(d, dir), across = dir.x * d.y - dir.y * d.x
                let e = (along * along) / (0.10 * 0.10) + (across * across) / (0.05 * 0.05)
                if e < 1.3 { c = lerp(V3(0.90, 0.89, 0.66), c, sstep(0.5, 1.3, e)) }
            }
            return c * (1 + 0.10 * n)
        }
    }

    static func fries() -> Data {
        bake(1024, 1024) { u, v in
            if abs(u - 0.125) < 0.006 && abs(v - 0.5) < 0.012 { return V3(0.86, 0.86, 0.84) }
            let k = min(3, Int(u * 4))
            let bk = [Float(0.12), 0.38, 0.62, 0.95][k]
            let a = (u * 4 - Float(k)) * 2 * Float.pi
            let p = V3(cos(a) * 1.5, sin(a) * 1.5, v * 26 + Float(k) * 13)
            let pl = V3(u * 30, v * 28, 7 + Float(k))
            var c = lerp(V3(0.90, 0.72, 0.34), V3(0.84, 0.59, 0.20), sstep(-0.3, 0.3, fbm(pl * 1.1, 3)) * (0.6 + 0.4 * bk))
            c *= 1 + 0.08 * fbm(pl * 2 + V3(4, 1, 2), 3)
            c = lerp(c, V3(0.70, 0.43, 0.13), sstep(0.34 - 0.25 * bk, 0.66, fbm(pl * 1.7 + V3(9, 9, 9), 3)) * (0.25 + 0.4 * bk))
            let corner = pow(abs(sin(a * 2)), 8) * sstep(-0.05, 0.4, fbm(p * 0.5 + V3(2, 5, 1), 3))
            c = lerp(c, V3(0.60, 0.33, 0.10), clamp01(corner) * (0.05 + 0.1 * bk))
            let end = sstep(0.72, 1.0, abs(2 * v - 1) + 0.08 * fbm(p * 1.2, 2))
            c = lerp(c, V3(0.50, 0.27, 0.09), end * (0.6 + 0.4 * bk))
            let blister = 1 - sstep(0.05, 0.3, worley(p * 1.5).0)
            c = lerp(c, c * 1.15 + V3(repeating: 0.03), blister * 0.5)
            c *= 1 - 0.10 * sstep(0.3, 0.5, fbm(p * 8, 2))
            return c * (1 + 0.05 * fbm(p * 3, 2))
        }
    }

    static func carton() -> Data {
        draw(1024, 1024) { ctx in
            ctx.setFillColor(rgb(0.94, 0.91, 0.85)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            ctx.setFillColor(rgb(0.76, 0.07, 0.08)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 514))
            ctx.setFillColor(rgb(0.99, 0.80, 0.12))
            ctx.fill(CGRect(x: 0, y: 44, width: 1024, height: 22))
            ctx.fill(CGRect(x: 0, y: 78, width: 1024, height: 7))
            for (cx, back) in [(CGFloat(768), false), (CGFloat(256), true)] {
                ctx.saveGState()
                ctx.translateBy(x: cx, y: back ? 250 : 285)
                ctx.scaleBy(x: 1, y: 1.55)
                if back {
                    text(ctx, "HOT & CRISPY", font: "Futura-Bold", size: 40, color: rgb(0.99, 0.80, 0.12), center: CGPoint(x: 0, y: 12), tracking: 3)
                    text(ctx, "GOLDEN FRIES", font: "Futura-Medium", size: 26, color: rgb(1, 1, 1), center: CGPoint(x: 0, y: -30), tracking: 5)
                } else {
                    ctx.setFillColor(rgb(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: -98, y: -70, width: 196, height: 196))
                    ctx.setFillColor(rgb(0.99, 0.80, 0.12)); ctx.fillEllipse(in: CGRect(x: -88, y: -60, width: 176, height: 176))
                    ctx.setFillColor(rgb(0.84, 0.07, 0.08))
                    star(ctx, center: CGPoint(x: 0, y: 52), outer: 40, inner: 17, points: 5)
                    text(ctx, "FRIES", font: "Futura-Bold", size: 44, color: rgb(0.84, 0.07, 0.08), center: CGPoint(x: 0, y: -18), tracking: 2)
                    text(ctx, "CRISPY · GOLDEN", font: "Futura-Bold", size: 22, color: rgb(1, 1, 1), center: CGPoint(x: 0, y: -100), tracking: 3)
                }
                ctx.restoreGState()
            }
        }
    }

    static func liner() -> Data {
        draw(1024, 704) { ctx in
            ctx.setFillColor(rgb(0.78, 0.765, 0.72)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 704))
            var k = 0
            for row in 0..<11 {
                for col in 0..<16 {
                    let x = CGFloat(col) * 64 + (row % 2 == 0 ? 32 : 64), y = CGFloat(row) * 64 + 32
                    switch k % 3 {
                    case 0:
                        ctx.setFillColor(rgb(0.86, 0.12, 0.10, 0.50)); star(ctx, center: CGPoint(x: x, y: y), outer: 11, inner: 4, points: 4)
                    case 1:
                        ctx.setFillColor(rgb(0.98, 0.76, 0.12, 0.75)); ctx.fillEllipse(in: CGRect(x: x - 6, y: y - 6, width: 12, height: 12))
                    default:
                        ctx.setStrokeColor(rgb(0.86, 0.12, 0.10, 0.40)); ctx.setLineWidth(2.5)
                        ctx.strokeEllipse(in: CGRect(x: x - 8, y: y - 8, width: 16, height: 16))
                    }
                    k += 1
                }
            }
            // Thin oil wicks into the paper around the burger wrapper and loose fries.
            var oil = RNG(92)
            for (x, y) in [(265, 280), (481, 108), (626, 71), (806, 495)] {
                for _ in 0..<18 {
                    let r = CGFloat(oil.range(12, 51))
                    let cx = CGFloat(x) + CGFloat(oil.range(-78, 78))
                    let cy = CGFloat(y) + CGFloat(oil.range(-31, 31))
                    ctx.setFillColor(rgb(0.39, 0.29, 0.13, CGFloat(oil.range(0.055, 0.1))))
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r * 0.72, width: 2 * r, height: r * 1.44))
                }
            }
            var grng = RNG(19)
            for _ in 0..<26 {
                let gx = CGFloat(grng.range(60, 964)), gy = CGFloat(grng.range(60, 644)), gr = CGFloat(grng.range(5, 26))
                ctx.setFillColor(rgb(0.52, 0.50, 0.44, CGFloat(grng.range(0.06, 0.14))))
                ctx.fillEllipse(in: CGRect(x: gx - gr, y: gy - gr * 0.8, width: gr * 2, height: gr * 1.6))
            }
            ctx.setStrokeColor(rgb(0.84, 0.10, 0.10, 0.9)); ctx.setLineWidth(5)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 26, y: 26, width: 972, height: 652), cornerWidth: 26, cornerHeight: 26, transform: nil)); ctx.strokePath()
            ctx.setLineWidth(1.5)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 38, y: 38, width: 948, height: 628), cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.strokePath()
            ctx.setFillColor(rgb(0.78, 0.765, 0.72)); ctx.fill(CGRect(x: 262, y: 44, width: 500, height: 46))
            text(ctx, "FRESH  ·  HOT  ·  MADE TO ORDER", font: "Futura-Bold", size: 24, color: rgb(0.84, 0.10, 0.10), center: CGPoint(x: 512, y: 66), tracking: 3)
        }
    }

    // Broken cup rings and fine scuffs in the finish, shared by colour and roughness.
    static func woodWear(_ u: Float, _ v: Float) -> Float {
        let p = V2(u, v)
        let r = min(abs(simd_length(p - V2(0.797, 0.432)) - 0.036),
                    abs(simd_length(p - V2(0.229, 0.636)) - 0.032))
        let patch = fbm(V3(u * 44, v * 44, 9), 3)
        let ring = (1 - sstep(0.0005, 0.003, r)) * sstep(-0.35, 0.34, patch)
        let scratch = sstep(0.62, 0.83, noise(V3(u * 24, v * 740 + u * 96, 4)))
        return ring + 0.42 * scratch
    }

    static func wood() -> Data {
        bake(1024, 1024) { u, v in
            let plank = (v * 5).rounded(.down)
            let tone = hash3(Int32(plank), 3, 9)
            let uu = u + tone * 7
            let g = fbm(V3(uu * 3, v * 42, plank), 5)
            let rings = sin(v * 150 + fbm(V3(uu * 2.5, v * 7, plank + 3), 4) * 9)
            var c = lerp(V3(0.44, 0.27, 0.16), V3(0.30, 0.17, 0.10), sstep(-0.4, 0.4, g))
            c = lerp(c, V3(0.22, 0.12, 0.07), sstep(0.55, 1, rings) * 0.22)
            c *= 1 - 0.10 * sstep(0.62, 0.9, noise(V3(uu * 60, v * 900, plank)))
            c *= 0.88 + 0.24 * tone
            let fv = v * 5 - plank
            c = lerp(V3(0.16, 0.08, 0.04), c, sstep(0.0, 0.012, min(fv, 1 - fv)))
            return c * (1 + 0.18 * woodWear(u, v) + 0.05 * fbm(V3(u * 220, v * 220, 1), 2))
        }
    }

    static func windowView() -> Data {
        let sharp = CGContext(data: nil, width: 1024, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        do {
            let ctx = sharp
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let colors = [rgb(0.05, 0.04, 0.07), rgb(0.98, 0.50, 0.22), rgb(0.55, 0.22, 0.42), rgb(0.10, 0.10, 0.30), rgb(0.02, 0.03, 0.12)] as CFArray
            let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.24, 0.40, 0.68, 1.0])!
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 512), options: [])
            var rng = RNG(11)
            for _ in 0..<60 {
                ctx.setFillColor(rgb(1, 1, 1, CGFloat(rng.range(0.3, 0.9))))
                let s = CGFloat(rng.range(1, 2.6))
                ctx.fillEllipse(in: CGRect(x: CGFloat(rng.range(0, 1024)), y: CGFloat(rng.range(300, 512)), width: s, height: s))
            }
            var x: CGFloat = -10
            while x < 1024 {
                let w = CGFloat(rng.range(40, 110)), h = CGFloat(rng.range(70, 290))
                ctx.setFillColor(rgb(0.035, 0.035, 0.07)); ctx.fill(CGRect(x: x, y: 96, width: w, height: h))
                var wy: CGFloat = 110
                while wy < 96 + h - 14 {
                    var wx = x + 7
                    while wx < x + w - 9 {
                        if rng.unit() < 0.42 {
                            ctx.setFillColor(rng.unit() < 0.8 ? rgb(1.0, 0.82, 0.45, 0.95) : rgb(0.55, 0.85, 1.0, 0.9))
                            ctx.fill(CGRect(x: wx, y: wy, width: 6, height: 8))
                        }
                        wx += 12
                    }
                    wy += 16
                }
                x += w + CGFloat(rng.range(-6, 14))
            }
            ctx.setFillColor(rgb(0.03, 0.03, 0.05)); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 100))
        }
        let small = CGContext(data: nil, width: 150, height: 75, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        small.interpolationQuality = .high
        small.draw(sharp.makeImage()!, in: CGRect(x: 0, y: 0, width: 150, height: 75))
        return draw(1024, 512) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(small.makeImage()!, in: CGRect(x: 0, y: 0, width: 1024, height: 512))
            var rng = RNG(23)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            ctx.setBlendMode(.plusLighter)
            let palette: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.75, 0.35), (1.0, 0.25, 0.20), (0.3, 0.8, 1.0), (1.0, 0.45, 0.75), (1.0, 0.9, 0.7)]
            for _ in 0..<16 {
                let c = palette[Int(rng.next() % UInt64(palette.count))]
                let r = CGFloat(rng.range(7, 26))
                let alpha = CGFloat(rng.range(0.18, 0.5))
                let center = CGPoint(x: CGFloat(rng.range(0, 1024)), y: CGFloat(rng.range(40, 170)))
                let g = CGGradient(colorsSpace: space, colors: [rgb(c.0, c.1, c.2, alpha * 0.8), rgb(c.0, c.1, c.2, alpha), rgb(c.0, c.1, c.2, 0)] as CFArray, locations: [0, 0.45, 1])!
                ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
            }
        }
    }

    static func menu() -> Data {
        draw(512, 768) { ctx in
            ctx.setFillColor(rgb(0.98, 0.95, 0.87)); ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 768))
            ctx.setFillColor(rgb(0.80, 0.10, 0.10)); ctx.fill(CGRect(x: 0, y: 600, width: 512, height: 168))
            text(ctx, "MENU", font: "Futura-Bold", size: 96, color: rgb(1, 0.97, 0.9), center: CGPoint(x: 256, y: 690), tracking: 8)
            ctx.setFillColor(rgb(0.99, 0.80, 0.12)); ctx.fill(CGRect(x: 0, y: 588, width: 512, height: 12))
            let items = [("DOUBLE CHEESEBURGER", "8.50"), ("CLASSIC BURGER", "6.25"), ("FRENCH FRIES", "3.25"), ("ONION RINGS", "3.75"), ("COLA", "2.00"), ("MILKSHAKE", "4.50")]
            for (i, item) in items.enumerated() {
                let y = CGFloat(520 - i * 62)
                text(ctx, item.0, font: "Futura-Medium", size: 26, color: rgb(0.16, 0.10, 0.08), center: CGPoint(x: 40, y: y), alignLeft: true)
                text(ctx, item.1, font: "Futura-Bold", size: 26, color: rgb(0.80, 0.10, 0.10), center: CGPoint(x: 472, y: y), alignRight: true)
                ctx.setStrokeColor(rgb(0.16, 0.10, 0.08, 0.3)); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [3, 5])
                ctx.move(to: CGPoint(x: 40, y: y - 24)); ctx.addLine(to: CGPoint(x: 472, y: y - 24)); ctx.strokePath()
            }
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(rgb(0.99, 0.80, 0.12))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 40, y: 40, width: 432, height: 96), cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.fillPath()
            text(ctx, "COMBO MEAL", font: "Futura-Bold", size: 34, color: rgb(0.80, 0.10, 0.10), center: CGPoint(x: 64, y: 88), alignLeft: true)
            text(ctx, "11.90", font: "Futura-Bold", size: 40, color: rgb(0.16, 0.10, 0.08), center: CGPoint(x: 448, y: 88), alignRight: true)
        }
    }
}
