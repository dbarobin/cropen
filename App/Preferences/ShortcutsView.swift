import AppKit
import CropenCore
import SwiftUI

struct ShortcutsView: View {
    let model: AppModel
    @State private var recording: AppAction?
    @State private var problem: (action: AppAction, text: String)?
    @State private var monitor: Any?

    private static let groups: [(String, [AppAction])] = [
        ("shortcuts.capture", [.allInOne, .area, .window, .fullscreen, .repeatArea, .scrolling, .text, .timer, .record]),
        ("shortcuts.images", [.clipboard, .pinClipboard, .history, .restoreLast]),
    ]

    var body: some View {
        SettingsPage {
            ForEach(Self.groups, id: \.0) { title, actions in
                SettingsGroup(title: tr(title)) {
                    ForEach(actions, id: \.self) { action in
                        if action != actions.first { SettingsLine() }
                        SettingsRow(title: action.title, caption: problem?.action == action ? problem?.text : nil) { recorder(action) }
                    }
                }
            }
            SettingsGroup(title: tr("shortcuts.system")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("shortcuts.system.text")).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(tr("shortcuts.system.open")) { NSWorkspace.shared.open(Links.keyboardSettings) }
                        Button(tr("shortcuts.reset")) {
                            stop()
                            problem = nil
                            model.preferences.restoreDefaultShortcuts()
                            model.enableShortcuts(true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .buttonStyle(CropenButtonStyle())
        .onDisappear(perform: stop)
    }

    private func recorder(_ action: AppAction) -> some View {
        let combo = model.preferences.shortcuts[action], isRecording = recording == action
        return HStack(spacing: 6) {
            Button { isRecording ? stop() : record(action) } label: {
                Group {
                    if isRecording { Text(tr("shortcuts.press")).foregroundStyle(Theme.accent) }
                    else if let combo { HStack(spacing: 3) { ForEach(Array(combo.keys.enumerated()), id: \.offset) { Text(verbatim: $1).frame(minWidth: 14) } }.foregroundStyle(Theme.text) }
                    else { Text(tr("shortcuts.none")).foregroundStyle(Theme.text3) }
                }
                .font(.system(size: 12, weight: .medium))
                .frame(width: 128, height: 26)
                .background(Theme.trough, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { if isRecording { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(combo?.display ?? tr("shortcuts.none"))
            Button { problem = nil; _ = model.setShortcut(nil, for: action); model.enableShortcuts(true) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.text3)
            }
            .buttonStyle(.plain)
            .opacity(combo == nil || isRecording ? 0 : 1)
            .disabled(combo == nil || isRecording)
            .accessibilityLabel(tr("shortcuts.clear"))
        }
    }

    private func record(_ action: AppAction) {
        stop()
        problem = nil
        recording = action
        model.enableShortcuts(false)
        HotKeyCenter.pauseSystemShortcuts(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) { stop() } else { accept(KeyCombo(event), for: action) }
            return nil
        }
    }

    private func accept(_ combo: KeyCombo?, for action: AppAction) {
        guard let combo else { problem = (action, tr("shortcuts.needsModifier")); return }
        // macOS would take the screenshot itself, and Cropen would never hear of it.
        if HotKeyCenter.isUsedBySystem(combo) { problem = (action, tr("shortcuts.taken", combo.display)); return }
        let owner = model.preferences.shortcuts.first { $0.value == combo && $0.key != action }?.key
        problem = nil
        if !model.setShortcut(combo, for: action) { problem = (action, tr("shortcuts.refused", combo.display)) } else if let owner { problem = (action, tr("shortcuts.moved", owner.title)) }
        stop()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeyCenter.pauseSystemShortcuts(false)
        if recording != nil {
            recording = nil
            model.enableShortcuts(true)
        }
    }
}
