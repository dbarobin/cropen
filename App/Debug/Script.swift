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

    /// One for each run, so that several can run at the same time.
    private static let suite = "io.github.dbarobin.cropen.script\(getpid())"
    private static let folder = URL.temporaryDirectory.appending(path: suite)

    /// Separate settings and history, so that tests never touch those of the user.
    static func makeModel() -> AppModel {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        Exporter.pasteboard = NSPasteboard(name: .init(suite))
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.hasLaunched = true
        preferences.playsSound = false
        preferences.folder = folder.appending(path: "saved")
        preferences.preparedBuild = Preferences().preparedBuild
        return AppModel(preferences: preferences, history: HistoryStore(folder: folder.appending(path: "history")))
    }

    static func run(_ file: String, _ model: AppModel) async {
        let lines = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n")
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            await perform(words[0], Array(words.dropFirst()), model)
            try? await Task.sleep(for: .milliseconds(60))
        }
        await model.history.finishWriting()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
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
        case "tool": if let tool = EditorTool(rawValue: words[0]) { model.frontEditor?.editor.tool = tool }
        case "text":
            guard let box = window?.firstResponder as? TextBox else { return print("no text box") }
            box.insertText(words.joined(separator: " ").replacingOccurrences(of: "\\n", with: "\n"), replacementRange: box.selectedRange())
        case "backdrop":
            model.frontEditor?.editor.showsBackdrop = true
            model.frontEditor?.editor.setBackdrop(Backdrop(fill: words[0] == "wallpaper" ? .wallpaper : Backdrop.fills[Int(words[0]) ?? 0]))
        case "crop": model.frontEditor?.editor.setCrop(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]))
        case "trim": model.frontEditor?.editor.trim()
        case "deliver": if let capture = ImageSource.read(URL(filePath: words[0])) { await model.deliver(capture) }
        case "after": model.preferences.afterCapture = Set(words.compactMap(AfterCapture.init))
        case "perform": if let action = AppAction(rawValue: words[0]) { model.perform(action) }
        case "overlay": model.preferences.showsOverlay = words[0] == "on"; print("after", model.preferences.afterCapture.map(\.rawValue).sorted(), "saved", (try? FileManager.default.contentsOfDirectory(atPath: model.preferences.folder.path(percentEncoded: false)).count) ?? 0, "cards", model.quick.cards.count)
        case "redactedOnly": model.preferences.historyRedactedOnly = words[0] == "on"
        case "recognize": if let capture = ImageSource.read(URL(filePath: words[0])) { await model.readText(in: capture.image); print("clipboard:", Exporter.pasteboard.string(forType: .string) ?? "nil") }
        case "history":
            await model.history.finishWriting()
            for entry in model.history.entries { print("history", entry.width, entry.height, entry.app ?? "-", model.history.store.document(entry.id).map { "redactions \($0.redactions.count) annotations \($0.annotations.count)" } ?? "none", words.first ?? "")
                if let first = words.first { try? FileManager.default.removeItem(atPath: first); try? FileManager.default.copyItem(at: model.history.store.imageURL(entry.id), to: URL(filePath: first)) } }
        case "panel":
            let numbers = ["quick": model.quick.windowNumber, "bar": model.allInOne.windowNumber, "pin": model.pins.last?.windowNumber, "history": model.historyWindow.window?.windowNumber]
            guard let number = numbers[words[0]] ?? nil else { return print("no panel") }
            try? await Task.sleep(for: .milliseconds(700))
            await photograph(number, words[1])
        case "statusMenu":
            // Stays open for a moment, for a picture taken from outside.
            let menu = NSMenu()
            StatusBarController.items(model).forEach(menu.addItem)
            NSApp.appearance.map { menu.appearance = $0 }
            menu.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 1.5, inModes: [.common, .eventTracking])
            menu.popUp(positioning: nil, at: NSPoint(x: numbers[0], y: numbers[1]), in: nil)
        case "hover": model.quick.hovered = model.quick.cards.last?.id
        case "pinZoom": model.pins.last?.setZoom(numbers[0]); print("pin", model.pins.last?.frame.size ?? .zero)
        case "pinOpacity": model.pins.last?.setOpacity(numbers[0])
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
            guard let window, let canvas = (window.firstResponder as? CanvasView) ?? (window.firstResponder as? TextBox)?.superview as? CanvasView else { return print("no canvas") }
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
            await photograph(window.windowNumber, words[0])
        case "state":
            guard let editor = model.frontEditor?.editor else { return print("no editor") }
            print("redactions \(editor.document.redactions.count), selected \(editor.selection.count), scan \(editor.scan), unsaved \(editor.hasUnsavedEdits), zoom \(editor.zoom)")
            print("annotations", editor.document.annotations.map { "\($0.tool) \($0.bounds.integral)" }, "area", editor.visibleArea)
            for item in editor.document.redactions { print("  ", item.style, item.origin, item.rect.integral) }
        default: print("unknown command", command)
        }
    }

    private static func photograph(_ number: Int, _ file: String) async {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", "\(number)", file]
        try? process.run()
        while process.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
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
