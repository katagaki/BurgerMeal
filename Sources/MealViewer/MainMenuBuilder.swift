import AppKit

enum MainMenuBuilder {
    static func build() -> NSMenu {
        let main = NSMenu()
        let name = "Meal Viewer"

        let app = NSMenu()
        app.addItem(withTitle: "About \(name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app, title: name, to: main)

        let view = NSMenu(title: "View")
        for (i, focus) in MealStage.focusNames.enumerated() {
            let item = view.addItem(withTitle: "Focus on \(focus)", action: #selector(ViewerWindowController.focusMenu(_:)), keyEquivalent: "\(i + 1)")
            item.tag = i
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Explode", action: #selector(ViewerWindowController.toggleExplode(_:)), keyEquivalent: "e")
        view.addItem(withTitle: "Auto-Rotate", action: #selector(ViewerWindowController.toggleRotate(_:)), keyEquivalent: "r")
        view.addItem(.separator())
        view.addItem(withTitle: "Show Studio Backdrop", action: #selector(ViewerWindowController.toggleBackdrop(_:)), keyEquivalent: "d")
        view.addItem(withTitle: "Lifelike Render at Rest", action: #selector(ViewerWindowController.toggleLifelike(_:)), keyEquivalent: "l")
        view.addItem(withTitle: "Depth of Field", action: #selector(ViewerWindowController.toggleDepthOfField(_:)), keyEquivalent: "f")
        view.addItem(withTitle: "Reset Camera", action: #selector(ViewerWindowController.resetCamera(_:)), keyEquivalent: "0")
        view.addItem(.separator())
        let full = view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        add(view, title: "View", to: main)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(window, title: "Window", to: main)
        NSApp.windowsMenu = window
        return main
    }

    private static func add(_ menu: NSMenu, title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}
