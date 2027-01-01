import AppKit
import CropenCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > index + 1 {
            Task { await Snapshots.write(to: URL(filePath: CommandLine.arguments[index + 1])); exit(0) }
            return
        }
        #endif
        #if DEBUG
        let model = Script.isRunning || CommandLine.arguments.contains("--isolated") ? Script.makeModel() : AppModel()
        #else
        let model = AppModel()
        #endif
        self.model = model
        MainMenu.install(model)
        statusBar = StatusBarController(model: model)
        model.start()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Files opened with Cropen can arrive before it has finished launching.
        Task { @MainActor in urls.forEach { model?.open($0) } }
    }

    /// Opening the app again, for example from Finder, is the way back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model?.showPreferences(.general) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let model, model.recorder.isBusy {
            // Quitting must not lose what was recorded.
            Task {
                await model.recorder.saveBeforeQuitting()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        guard let model, model.hasUnsavedEdits else { return .terminateNow }
        return model.dialogs.confirm(title: tr("quit.title"), message: tr("quit.message"), button: tr("quit.confirm")) ? .terminateNow : .terminateCancel
    }
}

/// Hidden while Cropen has no Dock icon, but its shortcuts work either way.
@MainActor
enum MainMenu {
    private static weak var model: AppModel?

    static func install(_ model: AppModel) {
        self.model = model
        NSApp.mainMenu = make()
    }

    private static func make() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let submenu = NSMenu(title: title)
            items.forEach(submenu.addItem)
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        let preferences = ActionItem(tr("menu.preferences"), key: ",") { model?.showPreferences(.general) }
        add("Cropen", [preferences, .separator(), item(tr("menu.quit"), #selector(NSApplication.terminate(_:)), "q")])
        add(tr("mainMenu.file"), [
            ActionItem(tr("menu.open"), key: "o") { model?.chooseFile() },
            item(tr("editor.save"), #selector(EditorWindowController.saveImage(_:)), "s"),
            item(tr("editor.saveAs"), #selector(EditorWindowController.saveImageAs(_:)), "s", [.command, .shift]),
            item(tr("editor.pin"), #selector(EditorWindowController.pinImage(_:)), "p"),
            item(tr("mainMenu.close"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(tr("mainMenu.edit"), [
            item(tr("mainMenu.undo"), #selector(EditorWindowController.undoEdit(_:)), "z"), item(tr("mainMenu.redo"), #selector(EditorWindowController.redoEdit(_:)), "z", [.command, .shift]), .separator(),
            item(tr("mainMenu.cut"), #selector(NSText.cut(_:)), "x"), item(tr("editor.copy"), #selector(NSText.copy(_:)), "c"),
            item(tr("mainMenu.paste"), #selector(NSText.paste(_:)), "v"), item(tr("mainMenu.selectAll"), #selector(NSText.selectAll(_:)), "a"),
            item(tr("mainMenu.duplicate"), #selector(EditorWindowController.duplicate(_:)), "d"),
        ])
        add(tr("mainMenu.view"), [
            item(tr("editor.zoomIn"), #selector(EditorWindowController.zoomIn(_:)), "+"), item(tr("editor.zoomOut"), #selector(EditorWindowController.zoomOut(_:)), "-"),
            item(tr("editor.actualSize"), #selector(EditorWindowController.actualSize(_:)), "1"), item(tr("editor.fit"), #selector(EditorWindowController.fit(_:)), "0"), .separator(),
            item(tr("editor.older"), #selector(EditorWindowController.olderImage(_:)), "["), item(tr("editor.newer"), #selector(EditorWindowController.newerImage(_:)), "]"),
        ])
        return menu
    }
}

/// A menu item that runs a closure.
@MainActor
final class ActionItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", modifiers: NSEvent.ModifierFlags = .command, _ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}
