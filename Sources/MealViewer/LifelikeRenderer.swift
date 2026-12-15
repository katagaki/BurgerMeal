import AppKit
import simd

final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class LifelikeRenderer {
    let overlay = PassthroughImageView()
    var onStatus: ((String?) -> Void)?
    var enabled = true { didSet { if !enabled { cancel() }; lastChange = Date() } }

    private let stage: MealStage
    private weak var view: NSView?
    private var process: Process?
    private var timer: Timer?
    private var seenRevision = -1
    private var seenSize = CGSize.zero
    private var renderedRevision = -2
    private var lastChange = Date()
    private var generation = 0
    private let output: URL

    init(stage: MealStage, view: NSView) {
        self.stage = stage
        self.view = view
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MealViewer-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        output = dir.appendingPathComponent("frame.png")
        overlay.imageScaling = .scaleAxesIndependently
        overlay.imageFrameStyle = .none
        overlay.alphaValue = 0
        overlay.autoresizingMask = [.width, .height]
        overlay.frame = view.bounds
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }

    static var tool: URL? {
        guard let exe = Bundle.main.executableURL else { return nil }
        let url = exe.deletingLastPathComponent().appendingPathComponent("mealrender")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private func tick() {
        guard let view else { return }
        if stage.revision != seenRevision || view.bounds.size != seenSize {
            seenRevision = stage.revision
            seenSize = view.bounds.size
            lastChange = Date()
            cancel()
            return
        }
        guard enabled, process == nil, renderedRevision != seenRevision, Date().timeIntervalSince(lastChange) > 0.7, stage.isSettled else { return }
        start()
    }

    func cancel() {
        generation += 1
        process?.terminate()
        process = nil
        renderedRevision = -2
        if overlay.alphaValue > 0 {
            overlay.alphaValue = 0
            onStatus?(nil)
        }
    }

    private func start() {
        guard let tool = Self.tool, let view else { return }
        let s = stage.renderState()
        let size = view.bounds.size
        let width = min(Int(size.width), 1100) / 2 * 2
        let height = max(Int(CGFloat(width) * size.height / max(size.width, 1)) / 2 * 2, 2)
        let p = Process()
        p.executableURL = tool
        var args = ["--out", output.path, "--width", "\(width)", "--height", "\(height)",
                    "--target", "\(s.target.x),\(s.target.y),\(s.target.z)", "--distance", "\(s.distance)",
                    "--az", "\(s.azimuth * 180 / .pi)", "--el", "\(s.elevation * 180 / .pi)", "--spp", "400",
                    "--explode", s.amounts.map { "\($0.key)=\($0.value)" }.joined(separator: ",")]
        if s.studio { args.append("--studio") }
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        generation += 1
        let gen = generation
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: " ")
                guard parts.count >= 2, parts[0] == "spp", let spp = Int(parts[1]), spp >= 16 else { continue }
                DispatchQueue.main.async { self?.show(spp: spp, generation: gen) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { if self?.generation == gen { self?.process = nil } }
        }
        do {
            try p.run()
            process = p
            renderedRevision = seenRevision
            onStatus?("Tracing light…")
        } catch {
            process = nil
        }
    }

    private func show(spp: Int, generation gen: Int) {
        guard gen == generation, let data = try? Data(contentsOf: output), let image = NSImage(data: data) else { return }
        overlay.image = image
        if overlay.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.5
                overlay.animator().alphaValue = 1
            }
        }
        onStatus?("Path traced  ·  \(spp) samples")
    }

    deinit {
        process?.terminate()
        timer?.invalidate()
    }
}
