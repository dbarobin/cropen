import AppKit
import CropenCapture
import CropenCore
import CropenRender
import Observation
import ServiceManagement

/// Connects capturing, the editor windows, the preferences and the shortcuts.
@MainActor @Observable
final class AppModel {
    let preferences: Preferences
    let permissions = PermissionCenter()
    let updates = UpdateChecker()
    let recognition: Recognition

    @ObservationIgnored let dialogs = Dialogs()
    @ObservationIgnored let toast = Toast()
    @ObservationIgnored private let hotKeys = HotKeyCenter()
    @ObservationIgnored let capturer = ScreenCapturer()
    @ObservationIgnored private lazy var preferencesWindow = PreferencesWindowController(model: self)
    @ObservationIgnored private var editors: [EditorWindowController] = []
    @ObservationIgnored private var isCapturing = false

    init(preferences: Preferences = Preferences()) {
        self.preferences = preferences
        recognition = Recognition(preferences: preferences)
        L10n.shared.use(preferences.language)
    }

    func start() {
        applyAppearance()
        applyDockIcon()
        hotKeys.onPress = { [weak self] in self?.perform($0) }
        for (action, combo) in preferences.shortcuts { _ = hotKeys.register(combo, for: action) }
        recognition.prepareSoon()
        if !preferences.hasLaunched {
            preferences.hasLaunched = true
            showPreferences(.general)
        }
        #if DEBUG
        runLaunchArguments()
        #endif
    }

    // MARK: Capture

    func perform(_ action: AppAction) {
        if action == .clipboard { return openClipboard() }
        guard !isCapturing else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            guard ensureScreenAccess() else { return }
            do {
                guard let capture = try await capture(action) else { return }
                await deliver(capture)
            } catch CaptureError.notPermitted {
                permissions.refresh()
                guideToScreenAccess()
            } catch CaptureError.targetGone {
                toast.show(tr("error.targetGone"), symbol: "exclamationmark.circle", isWarning: true)
            } catch {
                toast.show(tr("error.capture"), symbol: "exclamationmark.circle", isWarning: true)
            }
        }
    }

    private func capture(_ action: AppAction) async throws -> Capture? {
        switch action {
        case .clipboard: return nil
        case .fullscreen:
            guard let id = NSScreen.underPointer?.displayID else { return nil }
            return try await capturer.display(id, showsCursor: preferences.showsCursor)
        case .repeatArea:
            guard let area = preferences.lastArea else { return try await select(.area) }
            guard NSScreen.screens.contains(where: { $0.displayID == area.display }) else {
                toast.show(tr("error.displayGone"), symbol: "display", isWarning: true)
                return nil
            }
            return try await capturer.display(area.display, showsCursor: preferences.showsCursor).cropped(to: area.rect)
        case .area: return try await select(.area)
        case .window: return try await select(.window)
        }
    }

    private func select(_ mode: SelectionMode) async throws -> Capture? {
        let isFrozen = preferences.freezesScreen
        let stills = isFrozen || preferences.showsMagnifier ? try await capturer.displays() : [:]
        guard let selection = await SelectionSession.run(mode: mode, stills: stills, isFrozen: isFrozen, preferences: preferences) else { return nil }
        switch selection {
        case .area(let display, let rect):
            preferences.lastArea = SavedArea(display: display, rect: rect)
            if isFrozen, let still = stills[display] { return still.cropped(to: rect) }
            // Let macOS take the overlay off the screen first.
            try await Task.sleep(for: .milliseconds(80))
            return try await capturer.display(display).cropped(to: rect)
        case .window(let id, let display, let hidesShadow):
            return try await captureWindow(id, on: display, hidesShadow: hidesShadow)
        }
    }

    /// A window on the background chosen in the settings.
    func captureWindow(_ id: CGWindowID, on display: CGDirectDisplayID, hidesShadow: Bool) async throws -> Capture {
        let window = try await capturer.window(id)
        let backdrop = preferences.windowBackdrop, padding = preferences.windowPadding, shadow = preferences.windowShadow && !hidesShadow
        let wallpaper = backdrop == .wallpaper ? await capturer.wallpaper(display) : nil
        let image = try await Task.detached {
            try WindowFrame.compose(window.image, scale: window.scale, backdrop: backdrop, padding: padding, shadow: shadow, wallpaper: wallpaper)
        }.value
        return Capture(image: image, scale: window.scale, appName: window.appName)
    }

    private func deliver(_ capture: Capture) async {
        preferences.captureCount += 1
        if preferences.playsSound { Shutter.play() }
        let actions = preferences.afterCapture
        if actions.contains(.edit) || actions.isEmpty { edit(capture) }
        do {
            if actions.contains(.copy) { try await Exporter.copy(capture.image, scale: capture.scale) }
            let file = actions.contains(.save) ? try await Exporter.save(capture.image, scale: capture.scale, app: capture.appName, preferences) : nil
            if let file {
                toast.show(tr("toast.saved", file.lastPathComponent), symbol: "checkmark")
            } else if actions.contains(.copy) {
                toast.show(tr("toast.copied"), symbol: "checkmark")
            }
        } catch {
            toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true)
        }
    }

    // MARK: Editor

    /// Shows an image in the empty editor window, or in a new one.
    func edit(_ capture: Capture) {
        if let empty = editors.first(where: { $0.editor.capture == nil }) {
            empty.load(capture)
            empty.present()
        } else {
            newEditor(capture)
        }
    }

    func showEditor() {
        if let last = editors.last { last.present() } else { newEditor(nil) }
    }

    private func newEditor(_ capture: Capture?) {
        let editor = EditorWindowController(model: self, capture: capture)
        editor.onClose = { [weak self] closed in
            self?.editors.removeAll { $0 === closed }
            Memory.trimSoon()
        }
        editors.append(editor)
        editor.present()
    }

    var frontEditor: EditorWindowController? { editors.last }
    var hasUnsavedEdits: Bool { editors.contains { $0.editor.hasUnsavedEdits } }

    func openClipboard() {
        if let capture = ImageSource.read(.general) { edit(capture) } else {
            toast.show(tr("error.clipboard"), symbol: "clipboard", isWarning: true)
        }
    }

    func open(_ url: URL) {
        if let capture = ImageSource.read(url) { edit(capture) } else {
            toast.show(tr("error.open", url.lastPathComponent), symbol: "photo", isWarning: true)
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { panel.urls.forEach(open) }
    }

    // MARK: Permissions

    private func ensureScreenAccess() -> Bool {
        permissions.refresh()
        if permissions.screen { return true }
        guideToScreenAccess()
        return false
    }

    func guideToScreenAccess() {
        guard dialogs.confirm(title: tr("permission.screen.title"), message: tr("permission.screen.message"), button: tr("permission.open")) else { return }
        permissions.requestScreen()
    }

    // MARK: App

    func showPreferences(_ tab: PreferencesTab) { preferencesWindow.show(tab) }

    func applyAppearance() {
        NSApp.appearance = switch preferences.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func applyDockIcon() { NSApp.setActivationPolicy(preferences.showsDockIcon ? .regular : .accessory) }

    func setLanguage(_ language: AppLanguage) {
        preferences.language = language
        L10n.shared.use(language)
        MainMenu.install(self)
    }

    var startsAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setStartsAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            dialogs.show(title: tr("general.login.error"), message: error.localizedDescription)
        }
    }

    #if DEBUG
    /// For checking the app from a terminal: `--perform area`, `--open file.png`, `--preferences capture`.
    private func runLaunchArguments() {
        let arguments = CommandLine.arguments
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if let file = value("--script") { Task { await Script.run(file, self) } }
        if let action = value("--perform").flatMap(AppAction.init) { perform(action) }
        if let file = value("--open") { open(URL(filePath: file)) }
        if arguments.contains("--editor") { showEditor() }
        if let tab = value("--preferences").flatMap({ name in PreferencesTab.allCases.first { "\($0)" == name } }) { showPreferences(tab) }
    }
    #endif
}

enum Links {
    static let repository = URL(string: "https://github.com/dbarobin/cropen")!
    static let issues = repository.appending(path: "issues")
    static let donation = URL(string: "https://ko-fi.com/robinwen")!
    static let license = repository.appending(path: "blob/main/LICENSE")
    static let latestRelease = URL(string: "https://api.github.com/repos/dbarobin/cropen/releases/latest")!
}

extension NSScreen {
    var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
    static var underPointer: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main }
}
