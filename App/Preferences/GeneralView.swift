import AppKit
import CropenCore
import SwiftUI

struct GeneralView: View {
    let model: AppModel
    @State private var startsAtLogin = false

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsPage {
            SettingsGroup {
                SettingsRow(title: tr("general.screen"), caption: tr("general.screen.caption")) {
                    access(model.permissions.screen) { model.permissions.requestScreen() }
                }
                SettingsLine()
                SettingsRow(title: tr("general.accessibility"), caption: tr("general.accessibility.caption")) {
                    access(model.permissions.accessibility) { model.permissions.requestAccessibility() }
                }
            }
            SettingsGroup {
                SettingsToggle(title: tr("general.login"), isOn: Binding(get: { startsAtLogin }, set: { on in
                    model.setStartsAtLogin(on)
                    startsAtLogin = model.startsAtLogin
                }))
                SettingsLine()
                SettingsRow(title: tr("general.language")) {
                    Picker(tr("general.language"), selection: Binding(get: { preferences.language }, set: { model.setLanguage($0) })) {
                        Text(tr("general.system")).tag(AppLanguage.system)
                        Text(verbatim: "English").tag(AppLanguage.en)
                        Text(verbatim: "简体中文").tag(AppLanguage.zhHans)
                    }
                }
                SettingsLine()
                SettingsRow(title: tr("general.appearance")) {
                    SegmentedControl(items: AppAppearance.allCases.map { ($0, tr("appearance.\($0.rawValue)")) }, selection: preferences.appearance) {
                        preferences.appearance = $0
                        model.applyAppearance()
                    }
                }
            }
            SettingsGroup {
                SettingsToggle(title: tr("general.menuBar"), caption: preferences.showsMenuBarIcon ? nil : tr("general.menuBar.hidden"), isOn: $preferences.showsMenuBarIcon)
                SettingsLine()
                SettingsRow(title: tr("general.icon")) { icons.disabled(!preferences.showsMenuBarIcon).opacity(preferences.showsMenuBarIcon ? 1 : 0.4) }
                SettingsLine()
                SettingsToggle(title: tr("general.dock"), isOn: Binding(get: { preferences.showsDockIcon }, set: { preferences.showsDockIcon = $0; model.applyDockIcon() }))
            }
            SettingsGroup {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Text(tr("general.after")).foregroundStyle(Theme.text)
                        Text(tr("general.after.caption")).font(.system(size: 11)).foregroundStyle(Theme.text2)
                    }
                    HStack(spacing: 6) { ForEach(AfterCapture.allCases, id: \.self) { chip($0) } }
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                SettingsLine()
                SettingsToggle(title: tr("general.sound"), isOn: $preferences.playsSound)
            }
            SettingsGroup {
                SettingsRow(title: tr("general.updates"), caption: tr("updates.version", UpdateChecker.version, UpdateChecker.build)) { updates }
                SettingsLine()
                SettingsRow(title: tr("general.support"), caption: tr("donate.hint")) {
                    HStack(spacing: 8) {
                        Button(tr("general.feedback")) { NSWorkspace.shared.open(Links.issues) }
                        Button { NSWorkspace.shared.open(Links.sponsors) } label: { Label(tr("donate.sponsor"), systemImage: "heart") }
                        Button { NSWorkspace.shared.open(Links.donation) } label: { Label(tr("donate.action"), systemImage: "cup.and.saucer") }
                    }
                }
            }
        }
        .buttonStyle(CropenButtonStyle())
        .task {
            // macOS does not announce permission or login item changes.
            while !Task.isCancelled {
                model.permissions.refresh()
                startsAtLogin = model.startsAtLogin
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private func access(_ isGranted: Bool, request: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            if isGranted {
                Badge(text: tr("permission.granted"), symbol: "checkmark", color: Theme.success)
            } else {
                Badge(text: tr("permission.denied"), symbol: "minus", color: Theme.amberText)
                Button(tr("permission.allow"), action: request)
            }
        }
    }

    private var icons: some View {
        HStack(spacing: 4) {
            ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                let isSelected = model.preferences.menuBarIcon == icon
                Button { model.preferences.menuBarIcon = icon } label: {
                    Image(nsImage: icon.image).renderingMode(.template)
                        .foregroundStyle(isSelected ? Theme.accent : Theme.text2)
                        .frame(width: 38, height: 28)
                        .background(isSelected ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("icon.\(icon.rawValue)"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func chip(_ action: AfterCapture) -> some View {
        let isOn = model.preferences.afterCapture.contains(action)
        return Button { model.preferences.toggle(action) } label: {
            Label(tr("after.\(action.rawValue)"), systemImage: isOn ? "checkmark" : "plus")
        }
        .buttonStyle(CropenButtonStyle(kind: isOn ? .soft : .normal))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var updates: some View {
        HStack(spacing: 8) {
            switch model.updates.state {
            case .idle: EmptyView()
            case .checking: ProgressView().controlSize(.small)
            case .upToDate: Text(tr("updates.current")).font(.system(size: 11)).foregroundStyle(Theme.text2)
            case .available(let version, let page): Link(tr("updates.available", version), destination: page).foregroundStyle(Theme.accent)
            case .failed: Text(tr("updates.failed")).font(.system(size: 11)).foregroundStyle(Theme.text2)
            }
            Button(tr("updates.check")) { Task { await model.updates.check() } }.disabled(model.updates.state == .checking)
        }
    }
}
