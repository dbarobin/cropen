import AppKit
import CropenCore
import Observation

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: AppModel) {
        self.model = model
        super.init()
        item.autosaveName = "Cropen"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        followIcon()
    }

    private func followIcon() {
        withObservationTracking {
            item.button?.image = model.preferences.menuBarIcon.image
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
        func action(_ action: AppAction, _ title: String, _ symbol: String) -> NSMenuItem {
            let item = ActionItem(tr(title), symbol: symbol) { model.perform(action) }
            if let combo = model.preferences.shortcuts[action], let key = combo.menuKey {
                item.keyEquivalent = key.key
                item.keyEquivalentModifierMask = key.modifiers
            }
            return item
        }
        let repeated = action(.repeatArea, "menu.repeatArea", "arrow.counterclockwise")
        if model.preferences.lastArea == nil { repeated.action = nil }
        let login = ActionItem(tr("general.login")) { model.setStartsAtLogin(!model.startsAtLogin) }
        login.state = model.startsAtLogin ? .on : .off
        return [
            ActionItem(tr("menu.editor"), symbol: "macwindow") { model.showEditor() },
            .separator(),
            action(.area, "menu.area", "rectangle.dashed"),
            action(.window, "menu.window", "macwindow.on.rectangle"),
            action(.fullscreen, "menu.fullscreen", "display"),
            repeated,
            .separator(),
            action(.clipboard, "menu.clipboard", "clipboard"),
            ActionItem(tr("menu.open"), symbol: "folder") { model.chooseFile() },
            .separator(),
            login,
            ActionItem(tr("menu.preferences"), symbol: "gearshape", key: ",") { model.showPreferences(.general) },
            .separator(),
            ActionItem(tr("menu.quit"), key: "q") { NSApp.terminate(nil) },
        ]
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
