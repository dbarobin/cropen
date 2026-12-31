import AppKit
import CropenCore
import SwiftUI

struct SavingView: View {
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsPage {
            SettingsGroup(title: tr("saving.files")) {
                SettingsRow(title: tr("capture.folder"), caption: (preferences.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath) {
                    Button(tr("capture.folder.choose"), action: chooseFolder)
                }
                SettingsLine()
                SettingsRow(title: tr("saving.format"), caption: preferences.imageFormat == .auto ? tr("saving.auto.caption") : nil) {
                    SegmentedControl(items: [(.png, "PNG"), (.jpeg, "JPEG"), (.auto, tr("saving.auto"))], selection: preferences.imageFormat) { preferences.imageFormat = $0 }
                }
                SettingsLine()
                SettingsToggle(title: tr("saving.1x"), caption: tr("saving.1x.caption"), isOn: $preferences.savesAt1x)
                SettingsLine()
                SettingsToggle(title: tr("saving.suffix"), isOn: $preferences.addsScaleSuffix)
                SettingsLine()
                SettingsToggle(title: tr("saving.srgb"), caption: tr("saving.srgb.caption"), isOn: $preferences.convertsToSRGB)
            }
            SettingsGroup(title: tr("saving.name")) { TemplateEditor(preferences: preferences).padding(16) }
            SettingsGroup(title: tr("saving.editor")) {
                SettingsRow(title: tr("saving.copy"), caption: tr("saving.copy.caption")) {
                    SegmentedControl(items: CopyMode.allCases.map { ($0, tr("copyMode.\($0.rawValue)")) }, selection: preferences.copyMode) { preferences.copyMode = $0 }
                }
                SettingsLine()
                SettingsRow(title: tr("saving.escape")) {
                    SegmentedControl(items: EscapeAction.allCases.map { ($0, tr("escape.\($0.rawValue)")) }, selection: preferences.escapeAction) { preferences.escapeAction = $0 }
                }
            }
        }
        .buttonStyle(CropenButtonStyle())
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = preferences.folder
        if panel.runModal() == .OK, let url = panel.url { preferences.folder = url }
    }
}

/// A text field for the template, with every field as a button that adds it.
private struct TemplateEditor: View {
    @Bindable var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField(tr("saving.name"), text: $preferences.fileNameTemplate)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Theme.trough, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Button(tr("saving.name.reset")) { preferences.fileNameTemplate = FileNameTemplate.standard }.disabled(preferences.fileNameTemplate == FileNameTemplate.standard)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6) {
                    Image(systemName: "photo").foregroundStyle(Theme.accent)
                    Text(verbatim: FileNameTemplate.name(preferences.fileNameTemplate, date: context.date, app: "Safari") + (preferences.addsScaleSuffix && !preferences.savesAt1x ? "@2x" : "") + (preferences.imageFormat == .jpeg ? ".jpg" : ".png"))
                        .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), alignment: .leading, spacing: 8) {
                ForEach(FileNameTemplate.tokens, id: \.self) { token in
                    Button { preferences.fileNameTemplate += token } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: token).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
                            Text(tr("token.\(token.dropFirst())")).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Theme.trough, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
