import Foundation
import Metal
import simd

final class GPUTracer {
    typealias F4 = SIMD4<Float>
    struct Uni {
        var camPos = F4(), camF = F4(), camR = F4(), camU = F4(), envTop = F4(), envBottom = F4(), params = F4(), sigma = F4()
        var dims = SIMD4<UInt32>()
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLComputePipelineState
    let accel: MTLAccelerationStructure
    let verts: MTLBuffer, tris: MTLBuffer, mats: MTLBuffer, lights: MTLBuffer, uni: MTLBuffer
    let outC: MTLBuffer, outN: MTLBuffer, outA: MTLBuffer
    var textures: [MTLTexture] = []
    let width: Int, height: Int
    static let slots = 64

    init?(_ t: PathTracer) {
        guard let dev = MTLCreateSystemDefaultDevice(), dev.supportsRaytracing, dev.supports32BitFloatFiltering,
              let q = dev.makeCommandQueue(), t.triCount > 0, t.textures.count < GPUTracer.slots, t.lights.count <= 24 else { return nil }
        device = dev; queue = q
        width = t.opt.width; height = t.opt.height
        do {
            let lib = try dev.makeLibrary(source: gpuKernelSource, options: nil)
            guard let fn = lib.makeFunction(name: "tracePass") else { return nil }
            pipeline = try dev.makeComputePipelineState(function: fn)
        } catch {
            FileHandle.standardError.write("gpu: \(error)\n".data(using: .utf8)!)
            return nil
        }
        let n = t.triCount
        func f4(_ v: V3, _ w: Float = 0) -> F4 { F4(v.x, v.y, v.z, w) }
        guard let vb = dev.makeBuffer(length: n * 3 * 16, options: .storageModeShared),
              let tb = dev.makeBuffer(length: n * 7 * 16, options: .storageModeShared) else { return nil }
        let vp = vb.contents().bindMemory(to: F4.self, capacity: n * 3)
        let tp = tb.contents().bindMemory(to: F4.self, capacity: n * 7)
        for k in 0..<n {
            vp[k * 3] = f4(t.v0[k]); vp[k * 3 + 1] = f4(t.v0[k] + t.e1[k]); vp[k * 3 + 2] = f4(t.v0[k] + t.e2[k])
            let b = k * 7
            tp[b] = f4(t.n0[k]); tp[b + 1] = f4(t.n1[k]); tp[b + 2] = f4(t.n2[k]); tp[b + 3] = f4(t.tg[k]); tp[b + 4] = f4(t.bt[k])
            tp[b + 5] = F4(t.t0[k].x, t.t0[k].y, t.t1[k].x, t.t1[k].y)
            tp[b + 6] = F4(t.t2[k].x, t.t2[k].y, Float(t.tm[k]), 0)
        }
        verts = vb; tris = tb

        var md: [F4] = []
        for m in t.mats {
            md.append(f4(m.color, m.rough)); md.append(f4(m.emit, m.metal)); md.append(f4(m.tint, m.transmit))
            md.append(F4(m.coat, m.coatRough, m.ior, m.nscale)); md.append(F4(m.sss, m.scale, m.fog, m.wet))
            md.append(F4(Float(m.tex), Float(m.rtex), Float(m.ntex), Float(m.etex)))
            md.append(F4(Float(m.kind), m.displaces ? 1 : 0, 0, 0))
        }
        var ld: [F4] = []
        for l in t.lights {
            ld.append(f4(l.c, l.r)); ld.append(f4(l.u, l.rect ? 1 : 0)); ld.append(f4(l.v, l.visible ? 1 : 0))
            ld.append(f4(l.n, l.power)); ld.append(f4(l.L))
        }
        if ld.isEmpty { ld.append(F4()) }
        let px = width * height * 16
        guard let mb = dev.makeBuffer(bytes: md, length: md.count * 16, options: .storageModeShared),
              let lb = dev.makeBuffer(bytes: ld, length: ld.count * 16, options: .storageModeShared),
              let ub = dev.makeBuffer(length: MemoryLayout<Uni>.stride, options: .storageModeShared),
              let c = dev.makeBuffer(length: px, options: .storageModeShared),
              let nb = dev.makeBuffer(length: px, options: .storageModeShared),
              let ab = dev.makeBuffer(length: px, options: .storageModeShared) else { return nil }
        mats = mb; lights = lb; uni = ub; outC = c; outN = nb; outA = ab
        memset(c.contents(), 0, px); memset(nb.contents(), 0, px); memset(ab.contents(), 0, px)

        func texture(_ w: Int, _ h: Int, _ bytes: UnsafeRawPointer) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead
            guard let tex = dev.makeTexture(descriptor: d) else { return nil }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 16)
            return tex
        }
        for s in t.textures {
            guard let tex = texture(s.w, s.h, UnsafeRawPointer(s.px)) else { return nil }
            textures.append(tex)
        }
        var one = F4(1, 1, 1, 1)
        guard let dummy = texture(1, 1, &one) else { return nil }
        while textures.count < GPUTracer.slots { textures.append(dummy) }

        let geo = MTLAccelerationStructureTriangleGeometryDescriptor()
        geo.vertexBuffer = vb; geo.vertexStride = 16; geo.vertexFormat = .float3; geo.triangleCount = n
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = [geo]
        let sizes = dev.accelerationStructureSizes(descriptor: desc)
        guard let a = dev.makeAccelerationStructure(size: sizes.accelerationStructureSize),
              let scratch = dev.makeBuffer(length: sizes.buildScratchBufferSize, options: .storageModePrivate),
              let cb = q.makeCommandBuffer(), let enc = cb.makeAccelerationStructureCommandEncoder() else { return nil }
        enc.build(accelerationStructure: a, descriptor: desc, scratchBuffer: scratch, scratchBufferOffset: 0)
        enc.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        accel = a

        var u = Uni()
        u.camPos = f4(t.camPos); u.camF = f4(t.camF); u.camR = f4(t.camR); u.camU = f4(t.camU)
        u.envTop = f4(t.envTop); u.envBottom = f4(t.envBottom); u.sigma = f4(t.sigma)
        u.params = F4(tan(t.opt.fov * .pi / 360), Float(width) / Float(height), t.opt.distance * 0.97, 60)
        u.dims = SIMD4<UInt32>(UInt32(width), UInt32(height), 0, UInt32(t.lights.count))
        ub.contents().storeBytes(of: u, as: Uni.self)
    }

    func render(pass: UInt32, clamp: Float) -> Bool {
        let u = uni.contents().bindMemory(to: Uni.self, capacity: 1)
        u.pointee.params.w = clamp
        u.pointee.dims.z = pass
        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return false }
        enc.setComputePipelineState(pipeline)
        enc.setAccelerationStructure(accel, bufferIndex: 0)
        for (i, b) in [verts, tris, mats, lights, uni, outC, outN, outA].enumerated() { enc.setBuffer(b, offset: 0, index: i + 1) }
        enc.setTextures(textures, range: 0..<GPUTracer.slots)
        enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        enc.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return cb.status == .completed
    }

    func read(into sum: UnsafeMutablePointer<V3>, _ featN: UnsafeMutablePointer<V3>, _ featA: UnsafeMutablePointer<V3>, _ featZ: UnsafeMutablePointer<Float>) {
        let count = width * height
        let c = outC.contents().bindMemory(to: F4.self, capacity: count)
        let n = outN.contents().bindMemory(to: F4.self, capacity: count)
        let a = outA.contents().bindMemory(to: F4.self, capacity: count)
        for i in 0..<count {
            sum[i] = V3(c[i].x, c[i].y, c[i].z)
            featN[i] = V3(n[i].x, n[i].y, n[i].z); featZ[i] = n[i].w
            featA[i] = V3(a[i].x, a[i].y, a[i].z)
        }
    }
}
