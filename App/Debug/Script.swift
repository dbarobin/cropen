#if DEBUG
import AppKit
import CropenCore
import CropenRender

/// `Cropen --script <file>` sends events to Cropen's own windows, which stay behind the others.
/// This checks the app without taking the pointer or the keyboard from whoever is using the Mac.
///
///     open <file>              key <code> [cmd|shift|option…]      drag <x> <y> <x> <y> [shift…]
///     click <x> <y>            menu <code> [cmd|shift…]            shot <file.png>
///     render <file.png>        the exported image
///     displays                 captures all of them and prints their sizes
///     window <backdrop> <file.png> [option]      captures the editor
///     set <appearance|language> <value>        wait <seconds>      state      scan (wait for smart redaction)
///
/// Positions are in image pixels of the front editor.
@MainActor
enum Script {
    static let isRunning = CommandLine.arguments.contains("--script")

    static func run(_ file: String, _ model: AppModel) async {
        let lines = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n")
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            await perform(words[0], Array(words.dropFirst()), model)
            try? await Task.sleep(for: .milliseconds(60))
        }
        exit(0)
    }

    private static func perform(_ command: String, _ words: [String], _ model: AppModel) async {
        let numbers = words.compactMap(Double.init)
        let flags = words.reduce(into: NSEvent.ModifierFlags()) { flags, word in
            switch word {
            case "cmd": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "option": flags.insert(.option)
            default: break
            }
        }
        let window = model.frontEditor?.window
        switch command {
        case "open": model.open(URL(filePath: words[0]))
        case "render":
            guard let editor = model.frontEditor?.editor, let image = try? await editor.render(), let data = try? ImageFile.png(image, scale: editor.capture?.scale ?? 1) else { return print("no image") }
            try? data.write(to: URL(filePath: words[0]))
        case "displays":
            for screen in NSScreen.screens {
                let start = Date.now
                guard let capture = try? await model.capturer.display(screen.displayID) else { print("display failed"); continue }
                print(screen.localizedName, screen.frame.size, "->", capture.image.width, capture.image.height, "x\(capture.scale)", Int(Date.now.timeIntervalSince(start) * 1000), "ms")
            }
            let start = Date.now
            print("all at once", (try? await model.capturer.displays().count) ?? 0, Int(Date.now.timeIntervalSince(start) * 1000), "ms")
        case "window":
            guard let window, let screen = window.screen, let backdrop = WindowBackdrop(rawValue: words[0]) else { return }
            let old = model.preferences.windowBackdrop
            model.preferences.windowBackdrop = backdrop
            defer { model.preferences.windowBackdrop = old }
            guard let capture = try? await model.captureWindow(CGWindowID(window.windowNumber), on: screen.displayID, hidesShadow: flags.contains(.option)) else { return print("window failed") }
            print(backdrop, window.frame.size, "->", capture.image.width, capture.image.height)
            try? ImageFile.png(capture.image, scale: capture.scale).write(to: URL(filePath: words[1]))
        case "clipboard": model.openClipboard()
        case "wait": try? await Task.sleep(for: .seconds(numbers[0]))
        case "scan": while model.frontEditor?.editor.scan == .running { try? await Task.sleep(for: .milliseconds(100)) }
        case "set":
            if words[0] == "language", let language = AppLanguage(rawValue: words[1]) { model.setLanguage(language) }
            if words[0] == "appearance", let appearance = AppAppearance(rawValue: words[1]) { model.preferences.appearance = appearance; model.applyAppearance() }
        case "key", "menu":
            guard let window, let event = key(UInt16(numbers[0]), flags, window) else { return }
            if command == "key" { window.sendEvent(event) } else {
                // The responder chain of a window in the background, which menus do not search.
                let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.keyEquivalent == event.charactersIgnoringModifiers && $0.keyEquivalentModifierMask == flags }
                guard let action = item?.action else { return print("no menu item") }
                print("menu", item?.title ?? "", window.firstResponder?.tryToPerform(action, with: nil) ?? false)
            }
        case "click", "drag":
            guard let window, let canvas = window.firstResponder as? CanvasView else { return print("no canvas") }
            let from = CGPoint(x: numbers[0], y: numbers[1]), to = command == "drag" ? CGPoint(x: numbers[2], y: numbers[3]) : from
            send(.leftMouseDown, from, flags, canvas)
            if command == "drag" {
                for step in 1...8 {
                    let part = Double(step) / 8
                    send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part), flags, canvas)
                }
            }
            send(.leftMouseUp, to, flags, canvas)
        case "shot":
            guard let window else { return }
            try? await Task.sleep(for: .milliseconds(250))
            let process = Process()
            process.executableURL = URL(filePath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", words[0]]
            try? process.run()
            process.waitUntilExit()
        case "state":
            guard let editor = model.frontEditor?.editor else { return print("no editor") }
            print("redactions \(editor.document.redactions.count), selected \(editor.selection.count), scan \(editor.scan), unsaved \(editor.hasUnsavedEdits), zoom \(editor.zoom)")
            for item in editor.document.redactions { print("  ", item.style, item.origin, item.rect.integral) }
        default: print("unknown command", command)
        }
    }

    private static func send(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags, _ canvas: NSView) {
        guard let window = canvas.window, let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        switch type {
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseDragged: canvas.mouseDragged(with: event)
        default: canvas.mouseUp(with: event)
        }
    }

    private static func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ window: NSWindow) -> NSEvent? {
        let characters = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true).flatMap { NSEvent(cgEvent: $0)?.charactersIgnoringModifiers } ?? ""
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    }
}
#endif
