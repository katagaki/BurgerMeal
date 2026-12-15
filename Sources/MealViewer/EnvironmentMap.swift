import Foundation
import simd

enum EnvironmentMap {
    static func write(_ name: String, size n: Int = 256, _ f: @escaping (simd_float3) -> simd_float3) -> URL {
        let w = n * 6
        var bytes = [UInt8](repeating: 0, count: w * n * 4)
        bytes.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { y in
                let v = 2 * (Float(y) + 0.5) / Float(n) - 1
                for face in 0..<6 {
                    for x in 0..<n {
                        let u = 2 * (Float(x) + 0.5) / Float(n) - 1
                        let d: simd_float3
                        switch face {
                        case 0: d = simd_float3(1, -v, -u)
                        case 1: d = simd_float3(-1, -v, u)
                        case 2: d = simd_float3(u, 1, v)
                        case 3: d = simd_float3(u, -1, -v)
                        case 4: d = simd_float3(u, -v, 1)
                        default: d = simd_float3(-u, -v, -1)
                        }
                        let c = simd_max(f(simd_normalize(simd_float3(d.x, d.y, -d.z))), simd_float3(repeating: 0))
                        let o = (y * w + face * n + x) * 4
                        let m = max(c.x, max(c.y, c.z))
                        if m > 1e-30 {
                            let fe = frexp(m)
                            let s = fe.0 * 256 / m
                            p[o] = UInt8(min(c.x * s, 255)); p[o + 1] = UInt8(min(c.y * s, 255)); p[o + 2] = UInt8(min(c.z * s, 255))
                            p[o + 3] = UInt8(max(min(fe.1 + 128, 255), 0))
                            if x == 0, p[o] == 2, p[o + 1] == 2 { p[o] = 3 }
                        }
                    }
                }
            }
        }
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(n) +X \(w)\n".utf8)
        data.append(contentsOf: bytes)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MealViewer-\(name)-\(ProcessInfo.processInfo.processIdentifier).hdr")
        try? data.write(to: url)
        return url
    }

    static func hash(_ i: Int, _ k: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: i &* 374761393 &+ k &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65535
    }

    static func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func diner(_ d: simd_float3) -> simd_float3 {
        let el = asin(min(max(d.y, -1), 1)) * 180 / .pi
        let az = atan2(d.x, -d.z) * 180 / .pi
        var c = dinerBase(d)
        for (center, half, power) in [(Float(112), Float(9), Float(5.5)), (Float(-128), Float(5), Float(3))] {
            let strip = (1 - sstep(half, half + 4, abs(az - center))) * sstep(3, 9, el) * (1 - sstep(42, 52, el))
            c += simd_float3(1, 0.93, 0.82) * power * strip
        }
        return c
    }

    static func dinerBase(_ d: simd_float3) -> simd_float3 {
        let el = asin(min(max(d.y, -1), 1)) * 180 / .pi
        let az = atan2(d.x, -d.z) * 180 / .pi
        if d.y > 0.55 {
            let lamp = sstep(0.955, 0.985, d.y)
            let halo = sstep(0.80, 0.97, d.y)
            return simd_float3(0.035, 0.03, 0.028) + simd_float3(1.0, 0.80, 0.56) * (lamp * 26 + halo * 0.5)
        }
        if el < -14 {
            let wood = simd_float3(0.30, 0.17, 0.09) * (0.55 + 0.5 * sstep(-90, -30, el))
            return el < -42 ? wood : simd_mix(wood, simd_float3(0.10, 0.09, 0.09), simd_float3(repeating: sstep(-30, -14, el)))
        }
        let a = abs(az)
        if a < 62 {
            if el < 7 { return simd_float3(0.50, 0.44, 0.38) * 0.75 }
            if el < 14 {
                let cell = (Int((az + 90) / 3.2) + Int(el / 3.5)) % 2
                return cell == 0 ? simd_float3(0.03, 0.03, 0.03) : simd_float3(0.5, 0.46, 0.42)
            }
            if el > 50 { return simd_float3(0.05, 0.10, 0.10) }
            if el < 17 { return simd_float3(0.42, 0.40, 0.36) * 0.5 }
            var c = simd_mix(simd_float3(0.55, 0.22, 0.10), simd_float3(0.02, 0.03, 0.10), simd_float3(repeating: sstep(17, 34, el)))
            for i in 0..<34 {
                let ba = hash(i, 1) * 120 - 60, be = 18 + hash(i, 2) * 12, br = 1.2 + hash(i, 3) * 2.6
                let dist = hypot(az - ba, el - be)
                if dist < br {
                    let hue = hash(i, 4)
                    let col = hue < 0.4 ? simd_float3(1, 0.75, 0.4) : (hue < 0.6 ? simd_float3(1, 0.3, 0.5) : (hue < 0.8 ? simd_float3(0.3, 0.8, 1) : simd_float3(1, 0.9, 0.75)))
                    c += col * (1.5 + 4 * hash(i, 5))
                }
            }
            let nx = az - 21, ny = el - 27
            let boxDist = max(abs(nx) - 17, abs(ny) - 8.5)
            if abs(boxDist) < 0.9 { c += simd_float3(0.3, 4.5, 6.0) * 2.2 }
            if abs(nx) < 13.5 && abs(ny) < 5 {
                let stripe = abs(sin(nx * 0.55)) > 0.45 ? Float(1) : 0.25
                c += simd_float3(6.0, 0.8, 2.6) * 1.6 * stripe
            }
            return c
        }
        if a < 118 {
            if el < 20 { return simd_float3(0.34, 0.03, 0.035) * (0.5 + 0.4 * sstep(-14, 20, el)) }
            return simd_float3(0.05, 0.10, 0.10)
        }
        var c = simd_float3(0.045, 0.04, 0.035) + simd_float3(0.22, 0.16, 0.10) * sstep(30, 0, abs(el - 6))
        for (la, le) in [(Float(138), Float(26)), (-150, 24), (172, 30)] {
            let dist = hypot(a - abs(la), el - le) + (az * la < 0 ? 400 : 0)
            c += simd_float3(1, 0.82, 0.6) * 16 * sstep(5.5, 3.5, dist)
        }
        return c
    }

    static func studio(_ d: simd_float3) -> simd_float3 {
        let el = asin(min(max(d.y, -1), 1)) * 180 / .pi
        let az = atan2(d.x, -d.z) * 180 / .pi
        var c = simd_mix(simd_float3(0.035, 0.033, 0.032), simd_float3(0.10, 0.10, 0.105), simd_float3(repeating: sstep(-30, 60, el)))
        if d.y > 0.80 && abs(d.x) < 0.42 && abs(d.z) < 0.42 { c += simd_float3(1, 0.98, 0.95) * 9 }
        let kx = abs(az - 140), ky = abs(el - 32)
        if kx < 20 && ky < 13 { c += simd_float3(1, 0.96, 0.9) * 11 }
        if abs(az + 115) < 7 && abs(el - 25) < 28 { c += simd_float3(0.85, 0.92, 1) * 6 }
        if abs(abs(az) - 35) < 9 && abs(el - 40) < 9 { c += simd_float3(1, 1, 1) * 3 }
        return c
    }
}
