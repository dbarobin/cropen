import AppKit
import CropenCore
import Observation

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private var menu = NSMenu()
    private var timer: Task<Void, Never>?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: AppModel) {
        self.model = model
        super.init()
        item.autosaveName = "Cropen"
        menu.delegate = self
        item.menu = menu
        item.button?.target = self
        item.button?.action = #selector(stopRecording)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        followIcon()
        followRecording()
    }

    /// While recording, the icon shows the time, and a click ends it. The right button still opens the menu.
    private func followRecording() {
        withObservationTracking {
            let isRecording = model.recorder.isRecording
            timer?.cancel()
            item.menu = isRecording ? nil : menu
            item.length = isRecording ? NSStatusItem.variableLength : NSStatusItem.squareLength
            item.button?.imagePosition = isRecording ? .imageLeading : .imageOnly
            item.button?.toolTip = isRecording ? tr("record.stop.help") : nil
            guard isRecording else { item.button?.title = ""; return }
            timer = Task { [weak self] in
                while !Task.isCancelled, let self {
                    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                    item.button?.attributedTitle = NSAttributedString(string: " " + model.recorder.elapsed.clock, attributes: [.font: font])
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.followRecording() }
        }
    }

    @objc private func stopRecording() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = model.recorder.isRecording ? nil : menu
        } else { model.recorder.stop() }
    }

    private func followIcon() {
        withObservationTracking {
            if model.recorder.isRecording {
                item.button?.image = NSImage(systemSymbolName: model.recorder.phase == .paused ? "pause.circle" : "stop.circle", accessibilityDescription: tr("menu.stopRecording"))
            } else { item.button?.image = model.preferences.menuBarIcon.image }
            item.isVisible = model.preferences.showsMenuBarIcon
        } onChange: { [weak self] in
            Task { @MainActor in self?.followIcon() }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        Self.items(model).forEach(menu.addItem)
    }

    static func items(_ model: AppModel) -> [NSMenuItem] {
        func action(_ action: AppAction) -> NSMenuItem {
            let item = ActionItem(action == .record && model.recorder.isRecording ? tr("menu.stopRecording") : action.title, symbol: action.symbol) { model.perform(action) }
            if let combo = model.preferences.shortcuts[action], let key = combo.menuKey {
                item.keyEquivalent = key.key
                item.keyEquivalentModifierMask = key.modifiers
            }
            return item
        }
        let repeated = action(.repeatArea)
        if model.preferences.lastArea == nil { repeated.action = nil }
        let restore = action(.restoreLast)
        if model.history.entries.isEmpty { restore.action = nil }
        let login = ActionItem(tr("general.login")) { model.setStartsAtLogin(!model.startsAtLogin) }
        login.state = model.startsAtLogin ? .on : .off
        return [
            ActionItem(tr("menu.editor"), symbol: "macwindow") { model.showEditor() },
            .separator(),
            action(.allInOne), action(.area), action(.window), action(.fullscreen), repeated,
            action(.scrolling), action(.text), action(.timer),
            .separator(),
            action(.record),
            .separator(),
            action(.clipboard), action(.pinClipboard),
            ActionItem(tr("menu.open"), symbol: "folder") { model.chooseFile() },
            .separator(),
            action(.history), restore,
            .separator(),
            login,
            ActionItem(tr("menu.preferences"), symbol: "gearshape", key: ",") { model.showPreferences(.general) },
            .separator(),
            ActionItem(tr("menu.quit"), key: "q") { NSApp.terminate(nil) },
        ]
    }
}

extension AppAction {
    @MainActor var title: String { tr("menu.\(rawValue)") }
    var symbol: String {
        switch self {
        case .allInOne: "square.grid.2x2"
        case .area: "rectangle.dashed"
        case .window: "macwindow.on.rectangle"
        case .fullscreen: "display"
        case .repeatArea: "arrow.counterclockwise"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .text: "text.viewfinder"
        case .timer: "timer"
        case .record: "record.circle"
        case .clipboard: "clipboard"
        case .pinClipboard: "pin"
        case .history: "clock"
        case .restoreLast: "arrow.uturn.backward"
        }
    }
}

extension MenuBarIcon {
    var image: NSImage {
        let image = NSImage(named: "MenuBar/\(rawValue)") ?? NSImage(systemSymbolName: "crop", accessibilityDescription: nil)!
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        image.accessibilityDescription = "Cropen"
        return image
    }
}
