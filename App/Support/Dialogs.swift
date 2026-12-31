import AppKit
import CropenCore

@MainActor
struct Dialogs {
    func show(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: tr("dialog.ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func confirm(title: String, message: String, button: String) -> Bool { choose(title: title, message: message, buttons: [button]) == 0 }

    /// The index of the chosen button, or `nil` when cancelled.
    func choose(title: String, message: String, buttons: [String]) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for button in buttons { alert.addButton(withTitle: button) }
        alert.addButton(withTitle: tr("dialog.cancel")).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttons.indices.contains(index) ? index : nil
    }
}

@MainActor
enum Shutter {
    private static let sound = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)
    static func play() {
        sound?.stop()
        sound?.play()
    }
}
