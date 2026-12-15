import Foundation
import MealModel

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
func value(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func float(_ flag: String, _ fallback: Float) -> Float { Float(value(flag) ?? "") ?? fallback }

var opt = RenderOptions()
opt.width = Int(value("--width") ?? "") ?? 1280
opt.height = Int(value("--height") ?? "") ?? 800
if let t = value("--target")?.split(separator: ",").compactMap({ Float($0) }), t.count == 3 { opt.target = V3(t[0], t[1], t[2]) }
opt.distance = float("--distance", 0.8)
opt.azimuth = float("--az", 24) * .pi / 180
opt.elevation = float("--el", 24) * .pi / 180
opt.lens = float("--lens", 0.0028)
opt.exposure = float("--exposure", 1)
opt.studio = args.contains("--studio")
opt.gpu = !args.contains("--cpu")
for pair in (value("--explode") ?? "").split(separator: ",") {
    let kv = pair.split(separator: "=")
    if kv.count == 2, let a = Float(kv[1]) { opt.amounts[String(kv[0])] = a }
}
let out = URL(fileURLWithPath: value("--out") ?? "render.png")
let maxSpp = Int(value("--spp") ?? "") ?? 256

let start = Date()
let tracer = PathTracer(opt)
print("ready \(String(format: "%.1f", Date().timeIntervalSince(start))) \(tracer.usingGPU ? "gpu" : "cpu")")
var next = 1
while tracer.passes < maxSpp {
    tracer.renderPass()
    if tracer.passes >= next || tracer.passes == maxSpp {
        let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(out.lastPathComponent).tmp")
        try tracer.png().write(to: tmp)
        _ = try? FileManager.default.replaceItemAt(out, withItemAt: tmp)
        print("spp \(tracer.passes) \(String(format: "%.1f", Date().timeIntervalSince(start)))")
        next = tracer.passes < 8 ? tracer.passes * 2 : tracer.passes + max(8, tracer.passes / 2)
    }
}
