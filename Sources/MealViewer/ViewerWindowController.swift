import AppKit
import SceneKit

extension NSToolbarItem.Identifier {
    static let focus = NSToolbarItem.Identifier("focus")
    static let explode = NSToolbarItem.Identifier("explode")
    static let explodeToggle = NSToolbarItem.Identifier("explodeToggle")
    static let rotate = NSToolbarItem.Identifier("rotate")
    static let backdrop = NSToolbarItem.Identifier("backdrop")
    static let lifelike = NSToolbarItem.Identifier("lifelike")
}

final class ViewerWindowController: NSWindowController, NSToolbarDelegate {
    let stage: MealStage
    private let stageView = StageView()
    private let focusControl = NSSegmentedControl(labels: MealStage.focusNames, trackingMode: .selectOne, target: nil, action: nil)
    private let backdropControl = NSSegmentedControl(labels: ["Diner", "Studio"], trackingMode: .selectOne, target: nil, action: nil)
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let hud = NSVisualEffectView()
    private let hudLabel = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private var lifelike: LifelikeRenderer!
    private let hint = NSTextField(labelWithString: "Drag to orbit  ·  Pinch or ⌘-scroll to zoom  ·  ⇧-drag to pan  ·  Double-click a part to focus")

    init(stage: MealStage) {
        self.stage = stage
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Meal Viewer"
        window.minSize = NSSize(width: 860, height: 560)
        window.center()
        window.setFrameAutosaveName("MealViewerWindow")
        super.init(window: window)

        stageView.scene = stage.scene
        stageView.pointOfView = stage.cameraNode
        stageView.delegate = stage
        stageView.stage = stage
        stageView.isPlaying = true
        stageView.antialiasingMode = .multisampling4X
        stageView.backgroundColor = .black
        stageView.preferredFramesPerSecond = 60
        stageView.onHover = { [weak self] part in self?.show(part) }
        stageView.onActivate = { [weak self] part in
            guard let self, MealStage.focusNames.contains(part.group) else { return }
            self.selectFocus(part.group)
        }
        window.contentView = stageView

        lifelike = LifelikeRenderer(stage: stage, view: stageView)
        stageView.addSubview(lifelike.overlay)
        lifelike.onStatus = { [weak self] text in self?.status.stringValue = text ?? "" }
        lifelike.enabled = ProcessInfo.processInfo.environment["MV_LIFELIKE"] != "0"
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        status.textColor = NSColor(white: 1, alpha: 0.7)
        status.translatesAutoresizingMaskIntoConstraints = false
        stageView.addSubview(status)

        hud.material = .hudWindow
        hud.blendingMode = .withinWindow
        hud.state = .active
        hud.wantsLayer = true
        hud.layer?.cornerRadius = 17
        hud.layer?.masksToBounds = true
        hud.translatesAutoresizingMaskIntoConstraints = false
        hud.isHidden = true
        hudLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        hudLabel.textColor = .white
        hudLabel.translatesAutoresizingMaskIntoConstraints = false
        hud.addSubview(hudLabel)
        stageView.addSubview(hud)
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = NSColor(white: 1, alpha: 0.55)
        hint.translatesAutoresizingMaskIntoConstraints = false
        stageView.addSubview(hint)
        NSLayoutConstraint.activate([
            hud.centerXAnchor.constraint(equalTo: stageView.centerXAnchor),
            hud.bottomAnchor.constraint(equalTo: stageView.bottomAnchor, constant: -44),
            hud.heightAnchor.constraint(equalToConstant: 34),
            hudLabel.leadingAnchor.constraint(equalTo: hud.leadingAnchor, constant: 16),
            hudLabel.trailingAnchor.constraint(equalTo: hud.trailingAnchor, constant: -16),
            hudLabel.centerYAnchor.constraint(equalTo: hud.centerYAnchor),
            status.trailingAnchor.constraint(equalTo: stageView.trailingAnchor, constant: -16),
            status.bottomAnchor.constraint(equalTo: stageView.bottomAnchor, constant: -14),
            hint.centerXAnchor.constraint(equalTo: stageView.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: stageView.bottomAnchor, constant: -14)
        ])

        focusControl.selectedSegment = 0
        focusControl.target = self; focusControl.action = #selector(focusChanged)
        backdropControl.selectedSegment = 0
        backdropControl.target = self; backdropControl.action = #selector(backdropChanged)
        slider.target = self; slider.action = #selector(sliderChanged)
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 170).isActive = true

        let toolbar = NSToolbar(identifier: "MealViewerToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func show(_ part: Part?) {
        if let part {
            hudLabel.stringValue = part.groupTitle.isEmpty || part.groupTitle == part.title ? part.title : "\(part.title)  ·  \(part.groupTitle)"
            hud.isHidden = false
        } else {
            hud.isHidden = true
        }
    }

    // MARK: Actions

    func selectFocus(_ name: String) {
        guard let i = MealStage.focusNames.firstIndex(of: name) else { return }
        focusControl.selectedSegment = i
        stage.setFocus(name)
    }

    @objc private func focusChanged() { stage.setFocus(MealStage.focusNames[focusControl.selectedSegment]) }
    @objc private func backdropChanged() { stage.setBackdrop(backdropControl.selectedSegment == 0 ? .diner : .studio) }
    @objc private func sliderChanged() { stage.setExplode(Float(slider.doubleValue)) }

    @objc func focusMenu(_ sender: NSMenuItem) { selectFocus(MealStage.focusNames[sender.tag]) }

    @objc func toggleExplode(_ sender: Any?) {
        let target: Float = stage.explodeAmount > 0.5 ? 0 : 1
        slider.doubleValue = Double(target)
        stage.setExplode(target)
    }

    @objc func toggleRotate(_ sender: Any?) { stage.autoRotate.toggle() }

    @objc func toggleBackdrop(_ sender: Any?) {
        backdropControl.selectedSegment = stage.backdrop == .diner ? 1 : 0
        backdropChanged()
    }

    @objc func toggleDepthOfField(_ sender: Any?) {
        guard let cam = stage.cameraNode.camera else { return }
        cam.wantsDepthOfField.toggle()
    }

    @objc func resetCamera(_ sender: Any?) { stage.resetCamera() }

    @objc func toggleLifelike(_ sender: Any?) { lifelike.enabled.toggle() }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleLifelike): item.state = lifelike.enabled ? .on : .off
        case #selector(toggleRotate): item.state = stage.autoRotate ? .on : .off
        case #selector(toggleDepthOfField): item.state = stage.cameraNode.camera?.wantsDepthOfField == true ? .on : .off
        case #selector(toggleExplode): item.title = stage.explodeAmount > 0.5 ? "Assemble" : "Explode"
        case #selector(toggleBackdrop): item.title = stage.backdrop == .diner ? "Show Studio Backdrop" : "Show Diner"
        case #selector(focusMenu): item.state = MealStage.focusNames[item.tag] == stage.focus ? .on : .off
        default: break
        }
        return true
    }

    func simulatePointer(at fraction: CGPoint, doubleClick: Bool) {
        guard let window else { return }
        let local = NSPoint(x: stageView.bounds.width * fraction.x, y: stageView.bounds.height * fraction.y)
        let p = stageView.convert(local, to: nil)
        func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 0)
        }
        if let move = event(.mouseMoved, clicks: 0) { stageView.mouseMoved(with: move) }
        if doubleClick, let down = event(.leftMouseDown, clicks: 2), let up = event(.leftMouseUp, clicks: 2) {
            stageView.mouseDown(with: down)
            stageView.mouseUp(with: up)
        }
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.focus, .flexibleSpace, .explodeToggle, .explode, .flexibleSpace, .lifelike, .rotate, .backdrop]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case .focus:
            item.view = focusControl; item.label = "Focus"
        case .backdrop:
            item.view = backdropControl; item.label = "Backdrop"
        case .explode:
            item.view = slider; item.label = "Explode"
        case .explodeToggle:
            item.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Explode")
            item.label = "Explode"; item.toolTip = "Explode or assemble"
            item.target = self; item.action = #selector(toggleExplode)
            item.isBordered = true
        case .lifelike:
            item.image = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: "Lifelike Render")
            item.label = "Lifelike"; item.toolTip = "Path-trace the view when the camera rests"
            item.target = self; item.action = #selector(toggleLifelike)
            item.isBordered = true
        case .rotate:
            item.image = NSImage(systemSymbolName: "rotate.3d", accessibilityDescription: "Auto-Rotate")
            item.label = "Auto-Rotate"; item.toolTip = "Auto-rotate"
            item.target = self; item.action = #selector(toggleRotate)
            item.isBordered = true
        default:
            return nil
        }
        return item
    }
}
