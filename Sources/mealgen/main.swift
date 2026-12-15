import Foundation
import MealModel

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "Models")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func export(_ model: Model) throws {
    let start = Date()
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("mealgen-\(model.name)-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }
    let usda = work.appendingPathComponent("\(model.name).usda")
    try USDWriter.usda(model).write(to: usda)
    var layerName = "\(model.name).usdc"
    var layer = work.appendingPathComponent(layerName)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/usdcat")
    p.arguments = ["-o", layer.path, usda.path]
    try? p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 || !FileManager.default.fileExists(atPath: layer.path) {
        layerName = "\(model.name).usda"
        layer = usda
    }
    var files: [(name: String, data: Data)] = [(layerName, try Data(contentsOf: layer))]
    for t in model.textureNames { files.append(("textures/\(t).png", Tex.make(t))) }
    let out = outDir.appendingPathComponent("\(model.name).usdz")
    try USDWriter.usdz(files: files).write(to: out)
    let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
    print("\(model.name).usdz  \(model.root.triangleCount) triangles  \(model.materials.count) materials  \(files.count - 1) textures  \(size / 1024) KB  \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
}

let meal = Meal.build()
let bakeStart = Date()
AOBaker.bake(meal, maxDistance: 0.045)
print("AO baked in \(String(format: "%.1f", Date().timeIntervalSince(bakeStart)))s")
try export(meal)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(USDWriter.partTable(meal)).write(to: outDir.appendingPathComponent("Meal.parts.json"))
try AOBaker.sidecar(meal).write(to: outDir.appendingPathComponent("Meal.ao"))
let diner = Diner.build()
AOBaker.bake(diner, maxDistance: 0.8, ground: false, selfPass: false)
try AOBaker.sidecar(diner).write(to: outDir.appendingPathComponent("Diner.ao"))
try export(diner)
