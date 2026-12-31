import AppKit
import CropenCore
import SwiftUI

struct CaptureView: View {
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
            SettingsGroup(title: tr("capture.saving")) {
                SettingsRow(title: tr("capture.folder"), caption: (preferences.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath) {
                    Button(tr("capture.folder.choose"), action: chooseFolder)
                }
            }
        }
        .buttonStyle(CropenButtonStyle())
    }

    private var usesPadding: Bool { [.wallpaper, .solid].contains(preferences.windowBackdrop) }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = preferences.folder
        if panel.runModal() == .OK, let url = panel.url { preferences.folder = url }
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
