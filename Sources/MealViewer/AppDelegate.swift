import AppKit
import SceneKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: ViewerWindowController?

    static func modelsDirectory() -> URL {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--models"), i + 1 < args.count { return URL(fileURLWithPath: args[i + 1]) }
        if let res = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: res.appendingPathComponent("Meal.usdz").path) { return res }
        return URL(fileURLWithPath: "Models")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.build()
        do {
            let stage = try MealStage(models: Self.modelsDirectory())
            let controller = ViewerWindowController(stage: stage)
            self.controller = controller
            controller.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            if ProcessInfo.processInfo.environment["MV_AUTOTEST"] != nil {
                let steps: [(Double, () -> Void)] = [
                    (3, { controller.simulatePointer(at: CGPoint(x: 0.42, y: 0.5), doubleClick: false) }),
                    (7, { controller.simulatePointer(at: CGPoint(x: 0.42, y: 0.5), doubleClick: true) }),
                    (11, { controller.toggleExplode(nil) }),
                    (17, { controller.toggleBackdrop(nil) }),
                    (23, { controller.toggleExplode(nil); controller.selectFocus("Meal") })
                ]
                for (t, action) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: action) }
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "The meal models could not be loaded."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Snapshot {
    static func value(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func run(to path: String) throws {
        let stage = try MealStage(models: AppDelegate.modelsDirectory())
        if CommandLine.arguments.contains("--dump") { stage.dumpHierarchy() }
        if CommandLine.arguments.contains("--studio") { stage.setBackdrop(.studio) }
        if let f = value("--focus") { stage.setFocus(f) }
        stage.setExplode(Float(value("--explode") ?? "0") ?? 0, immediate: true)
        stage.setView(azimuth: (Float(value("--az") ?? "24") ?? 24) * .pi / 180, elevation: (Float(value("--el") ?? "24") ?? 24) * .pi / 180,
                      zoom: Float(value("--zoom") ?? "1") ?? 1)
        if CommandLine.arguments.contains("--sphere") {
            let ball = SCNSphere(radius: 0.07)
            ball.segmentCount = 64
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = NSColor.white
            m.metalness.contents = 1.0
            m.roughness.contents = 0.02
            ball.materials = [m]
            let node = SCNNode(geometry: ball)
            node.position = SCNVector3(0, 0.26, 0.05)
            stage.scene.rootNode.addChildNode(node)
        }
        if CommandLine.arguments.contains("--print-state") {
            let r = stage.renderState()
            var line = "--target \(r.target.x),\(r.target.y),\(r.target.z) --distance \(r.distance) --az \(r.azimuth * 180 / .pi) --el \(r.elevation * 180 / .pi)"
            line += " --explode " + r.amounts.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            if r.studio { line += " --studio" }
            print(line)
            return
        }
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.cameraNode
        let size = CGSize(width: 1600, height: 1000)
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: path))
    }
}
