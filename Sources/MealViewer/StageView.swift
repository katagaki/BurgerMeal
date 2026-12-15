import AppKit
import SceneKit

final class StageView: SCNView {
    var stage: MealStage?
    var onHover: ((Part?) -> Void)?
    var onActivate: ((Part) -> Void)?
    private var dragged = false
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    private func part(at event: NSEvent) -> Part? {
        let p = convert(event.locationInWindow, from: nil)
        let hits = hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
        for h in hits {
            if let part = stage?.part(for: h.node) { return part }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let p = part(at: event)
        stage?.highlight(p)
        onHover?(p)
    }

    override func mouseExited(with event: NSEvent) {
        stage?.highlight(nil)
        onHover?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        dragged = false
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with event: NSEvent) {
        dragged = true
        if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
            stage?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
        } else {
            stage?.orbit(dx: Float(event.deltaX), dy: Float(event.deltaY))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged, event.clickCount == 2, let p = part(at: event) { onActivate?(p) }
    }

    override func rightMouseDragged(with event: NSEvent) {
        stage?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
    }

    override func otherMouseDragged(with event: NSEvent) {
        stage?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            stage?.orbit(dx: Float(-event.scrollingDeltaX) * 0.6, dy: Float(-event.scrollingDeltaY) * 0.6)
        } else {
            stage?.zoom(by: exp(Float(-event.scrollingDeltaY) * 0.02))
        }
    }

    override func magnify(with event: NSEvent) {
        stage?.zoom(by: 1 / (1 + Float(event.magnification)))
    }
}
