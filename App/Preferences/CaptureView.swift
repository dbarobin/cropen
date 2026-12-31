import AppKit
import CropenCore
import SwiftUI

struct CaptureView: View {
    let model: AppModel
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsPage {
            SettingsGroup(title: tr("capture.area")) {
                SettingsToggle(title: tr("capture.freeze"), caption: tr("capture.freeze.caption"), isOn: $preferences.freezesScreen)
                SettingsLine()
                SettingsToggle(title: tr("capture.magnifier"), caption: tr("capture.magnifier.caption"), isOn: $preferences.showsMagnifier)
                SettingsLine()
                SettingsToggle(title: tr("capture.cursor"), caption: tr("capture.cursor.caption"), isOn: $preferences.showsCursor)
            }
            SettingsGroup(title: tr("capture.window")) {
                HStack(spacing: 12) {
                    ForEach(WindowBackdrop.allCases, id: \.self) { backdrop in
                        BackdropTile(backdrop: backdrop, isSelected: preferences.windowBackdrop == backdrop) { preferences.windowBackdrop = backdrop }
                    }
                }
                .padding(16)
                SettingsLine()
                SettingsRow(title: tr("capture.padding"), caption: tr("capture.padding.caption")) {
                    ValueSlider(title: tr("capture.padding"), value: preferences.windowPadding, range: 0...160, width: 150) { preferences.windowPadding = $0 }
                }
                .disabled(!usesPadding)
                .opacity(usesPadding ? 1 : 0.45)
                SettingsLine()
                SettingsToggle(title: tr("capture.shadow"), caption: tr("capture.shadow.caption"), isOn: $preferences.windowShadow)
                    .disabled(preferences.windowBackdrop == .trimmed)
                    .opacity(preferences.windowBackdrop == .trimmed ? 0.45 : 1)
            }
            SettingsGroup(title: tr("capture.overlay")) {
                SettingsToggle(title: tr("overlay.enabled"), caption: preferences.showsOverlay || !preferences.afterCapture.contains(.save) ? nil : tr("overlay.disabled", (preferences.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath), isOn: $preferences.showsOverlay)
                if preferences.showsOverlay {
                    SettingsLine()
                    SettingsRow(title: tr("overlay.side")) {
                        SegmentedControl(items: ScreenSide.allCases.map { ($0, tr("side.\($0.rawValue)")) }, selection: preferences.overlaySide) { preferences.overlaySide = $0 }
                    }
                    SettingsLine()
                    SettingsRow(title: tr("overlay.size")) {
                        ValueSlider(title: tr("overlay.size"), value: preferences.overlayWidth, range: 160...320, width: 150) { preferences.overlayWidth = $0 }
                    }
                    SettingsLine()
                    SettingsRow(title: tr("overlay.timeout")) {
                        Picker(tr("overlay.timeout"), selection: $preferences.overlayTimeout) {
                            Text(tr("overlay.never")).tag(0)
                            ForEach([5, 10, 30, 60], id: \.self) { Text(tr("unit.seconds", $0)).tag($0) }
                        }
                    }
                    if preferences.overlayTimeout > 0 {
                        SettingsLine()
                        SettingsToggle(title: tr("overlay.saves"), isOn: $preferences.overlaySavesOnTimeout)
                    }
                    SettingsLine()
                    SettingsToggle(title: tr("overlay.drag"), caption: tr("overlay.drag.caption"), isOn: $preferences.overlayClosesAfterDrag)
                    SettingsLine()
                    SettingsToggle(title: tr("overlay.follow"), isOn: $preferences.overlayFollowsPointer)
                }
            }
            SettingsGroup(title: tr("capture.scrolling")) {
                SettingsRow(title: tr("scroll.height")) {
                    ValueSlider(title: tr("scroll.height"), value: Double(preferences.scrollMaxHeight) / 1000, range: 2...60, width: 150, text: "\(preferences.scrollMaxHeight.formatted(.number.locale(Locale(identifier: "en_US")))) px") { preferences.scrollMaxHeight = Int($0) * 1000 }
                }
                SettingsLine()
                SettingsRow(title: tr("scroll.speed")) {
                    SegmentedControl(items: [(0.3, tr("speed.slow")), (0.5, tr("speed.normal")), (0.75, tr("speed.fast"))], selection: preferences.scrollSpeed) { preferences.scrollSpeed = $0 }
                }
                SettingsLine()
                SettingsToggle(title: tr("scroll.reversed"), caption: tr("scroll.reversed.caption"), isOn: $preferences.scrollReversed)
            }
            SettingsGroup(title: tr("capture.timer")) {
                SettingsRow(title: tr("timer.delay")) {
                    SegmentedControl(items: [3, 5, 10].map { ($0, tr("unit.seconds", $0)) }, selection: preferences.timerDelay) { preferences.timerDelay = $0 }
                }
            }
            SettingsGroup(title: tr("capture.text")) {
                SettingsRow(title: tr("text.language")) {
                    SegmentedControl(items: TextLanguage.allCases.map { ($0, tr("textLanguage.\($0.rawValue)")) }, selection: preferences.textLanguage) { preferences.textLanguage = $0 }
                }
                SettingsLine()
                SettingsToggle(title: tr("text.lines"), isOn: $preferences.keepsLineBreaks)
                SettingsLine()
                SettingsToggle(title: tr("text.links"), isOn: $preferences.detectsLinks)
            }
            SettingsGroup(title: tr("capture.pins")) {
                SettingsRow(title: tr("pin.style"), caption: tr("pin.style.caption")) {
                    HStack(spacing: 6) {
                        ToggleChip(title: tr("pin.rounded"), isOn: preferences.pinRounded) { preferences.pinRounded = $0 }
                        ToggleChip(title: tr("ink.shadow"), isOn: preferences.pinShadow) { preferences.pinShadow = $0 }
                        ToggleChip(title: tr("backdrop.border"), isOn: preferences.pinBorder) { preferences.pinBorder = $0 }
                    }
                }
            }
            SettingsGroup(title: tr("menu.history")) {
                SettingsRow(title: tr("history.keep")) {
                    Picker(tr("history.keep"), selection: Binding(get: { preferences.retention }, set: { keep($0) })) {
                        ForEach(Retention.allCases, id: \.self) { Text(tr("retention.\($0)")).tag($0) }
                    }
                }
                SettingsLine()
                SettingsToggle(title: tr("history.redacted"), caption: tr("history.redacted.caption"), isOn: $preferences.historyRedactedOnly)
            }
        }
        .buttonStyle(CropenButtonStyle())
    }

    private var usesPadding: Bool { [.wallpaper, .solid].contains(preferences.windowBackdrop) }

    /// Keeping less removes screenshots at once, so that is asked first.
    private func keep(_ retention: Retention) {
        if retention.rawValue < preferences.retention.rawValue, !model.history.entries.isEmpty {
            guard model.dialogs.confirm(title: tr("history.shorten.title"), message: tr("history.shorten.message"), button: tr("history.shorten.confirm")) else { return }
        }
        preferences.retention = retention
        model.history.clean()
    }
}

/// A small picture of what the setting does.
private struct BackdropTile: View {
    let backdrop: WindowBackdrop, isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    background
                    window
                        .shadow(color: .black.opacity(backdrop == .trimmed ? 0 : 0.3), radius: 5, y: 3)
                        .padding(backdrop == .trimmed ? 0 : 13)
                }
                .frame(height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isSelected ? Theme.accent : Theme.hairline, lineWidth: isSelected ? 2 : 1))
                Text(tr("backdrop.\(backdrop.rawValue)")).font(.system(size: 12, weight: isSelected ? .medium : .regular)).foregroundStyle(isSelected ? Theme.accent : Theme.text2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var background: some View {
        switch backdrop {
        case .wallpaper: LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x9CC7BF)), Color(nsColor: NSColor(hex: 0x2F6A72)), Color(nsColor: NSColor(hex: 0x16343E))], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .transparent, .trimmed:
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: Theme.checkA)))
                for row in 0...Int(size.height / 7) { for column in 0...Int(size.width / 7) where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: Double(column) * 7, y: Double(row) * 7, width: 7, height: 7)), with: .color(Color(nsColor: Theme.checkB)))
                } }
            }
        case .solid: Color(nsColor: NSColor(hex: 0xDDE5E3))
        }
    }

    private var window: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.elevated)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Theme.text3.opacity(0.5)).frame(width: 4, height: 4) } }.padding(6)
            }
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.hairline))
    }
}
