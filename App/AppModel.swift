import AppKit
import CropenCapture
import CropenCore
import CropenRender
import CropenVision
import Observation
import UniformTypeIdentifiers

/// Connects capturing, the editor windows, the preferences and the shortcuts.
@MainActor @Observable
final class AppModel {
    let preferences: Preferences
    let permissions = PermissionCenter()
    let updates = UpdateChecker()
    let recognition: Recognition
    let history: History

    @ObservationIgnored let dialogs = Dialogs()
    @ObservationIgnored let toast = Toast()
    @ObservationIgnored private let hotKeys = HotKeyCenter()
    @ObservationIgnored let capturer = ScreenCapturer()
    @ObservationIgnored private(set) lazy var quick = QuickAccess(model: self)
    @ObservationIgnored private(set) lazy var pins = Pins(model: self)
    let recorder = Recorder()
    @ObservationIgnored private var videoEditors: [VideoEditorWindowController] = []
    @ObservationIgnored private(set) lazy var allInOne = AllInOne(model: self)
    @ObservationIgnored private(set) lazy var historyWindow = HistoryWindowController(model: self)
    @ObservationIgnored private lazy var preferencesWindow = PreferencesWindowController(model: self)
    @ObservationIgnored private var editors: [EditorWindowController] = []
    @ObservationIgnored private var isCapturing = false

    init(preferences: Preferences = Preferences(), history: HistoryStore = HistoryStore()) {
        self.preferences = preferences
        self.history = History(preferences: preferences, store: history)
        recognition = Recognition(preferences: preferences)
        L10n.shared.use(preferences.language)
    }

    func start() {
        recorder.model = self
        applyAppearance()
        applyDockIcon()
        hotKeys.onPress = { [weak self] in self?.perform($0) }
        enableShortcuts(true)
        recognition.prepareSoon()
        history.start()
        if permissions.screen { Task { [capturer] in await capturer.prepare() } }
        Exporter.removeOldTemporaryFiles()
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
        switch action {
        case .clipboard: return openClipboard()
        case .pinClipboard: return pinClipboard()
        case .history: return historyWindow.show()
        case .restoreLast: return restoreLast()
        case .allInOne: return allInOne.toggle()
        default: break
        }
        allInOne.close()
        // The same shortcut starts and ends a recording.
        if action == .record, recorder.advance() { return }
        guard !isCapturing else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            guard ensureScreenAccess() else { return }
            do {
                if action == .text { return try await readText() }
                if action == .record { return try await startRecording() }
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
        case .clipboard, .pinClipboard, .history, .restoreLast, .allInOne, .text, .record: return nil
        case .scrolling: return try await captureScrolling()
        case .timer: return try await captureLater()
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
        let needsStills = isFrozen || preferences.showsMagnifier, capturer = capturer
        guard let (selection, stills) = try await SelectionSession.run(mode: mode, isFrozen: isFrozen, preferences: preferences, stills: { needsStills ? try await capturer.displays() : [:] }) else { return nil }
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

    private func pickArea(_ purpose: SelectionPurpose) async throws -> (CGDirectDisplayID, CGRect, still: Capture?)? {
        let needsStills = preferences.freezesScreen || preferences.showsMagnifier, capturer = capturer
        let result = try await SelectionSession.run(mode: .area, purpose: purpose, isFrozen: preferences.freezesScreen, preferences: preferences, stills: { needsStills ? try await capturer.displays() : [:] })
        guard let (selection, stills) = result, case .area(let display, let rect) = selection else { return nil }
        return (display, rect, preferences.freezesScreen ? stills[display] : nil)
    }

    /// Selects what to record, and shows the bar with the options there.
    func startRecording(again: Bool = false) async throws {
        if !again, preferences.remembersRecordingArea, let last = preferences.lastRecordingArea, let screen = NSScreen.screens.first(where: { $0.displayID == last.display }),
           CGRect(origin: .zero, size: screen.frame.size).contains(last.rect) { return recorder.prepare(last) }
        let needsStills = preferences.showsMagnifier, capturer = capturer
        // Never frozen, since a recording shows what happens next.
        let result = try await SelectionSession.run(mode: .area, purpose: .record, isFrozen: false, preferences: preferences, stills: { needsStills ? try await capturer.displays() : [:] })
        switch result?.0 {
        case .area(let display, let rect): recorder.prepare(SavedArea(display: display, rect: rect))
        case .window(let id, let display, _):
            let bounds = CGDisplayBounds(display)
            guard let window = WindowInfo.onScreen().first(where: { $0.id == id }) else { throw CaptureError.targetGone }
            recorder.prepare(SavedArea(display: display, rect: window.frame.intersection(bounds).offsetBy(dx: -bounds.minX, dy: -bounds.minY)))
        case nil: break
        }
    }

    private func captureScrolling() async throws -> Capture? {
        guard let (display, area, _) = try await pickArea(.scrolling) else { return nil }
        permissions.refresh()
        let scrolling = ScrollCapture(display: display, area: area, preferences: preferences, canScroll: permissions.accessibility) { [permissions] in permissions.requestAccessibility() }
        return try await scrolling.run(capturer, startsAutomatically: true)
    }

    private func captureLater() async throws -> Capture? {
        guard let (display, area, _) = try await pickArea(.timer), let screen = NSScreen.screens.first(where: { $0.displayID == display }) else { return nil }
        guard await Countdown.run(preferences.timerDelay, in: area, on: screen) else { return nil }
        // Let macOS take the countdown off the screen first.
        try await Task.sleep(for: .milliseconds(80))
        return try await capturer.display(display, showsCursor: preferences.showsCursor).cropped(to: area)
    }

    private func readText() async throws {
        guard let (display, area, still) = try await pickArea(.text) else { return }
        var capture = still?.cropped(to: area)
        if capture == nil {
            try await Task.sleep(for: .milliseconds(80))
            capture = try await capturer.display(display).cropped(to: area)
        }
        if let capture { await readText(in: capture.image) }
    }

    /// Copies the text or the contents of the codes in an image.
    func readText(in image: CGImage) async {
        if recognition.isPreparing { toast.show(tr("scan.preparing"), symbol: "text.viewfinder") }
        guard let found = try? await TextFinder.text(in: image, language: preferences.textLanguage, keepsLineBreaks: preferences.keepsLineBreaks) else {
            return toast.show(tr("scan.failed"), symbol: "exclamationmark.circle", isWarning: true)
        }
        guard !found.text.isEmpty else { return toast.show(tr("text.none"), symbol: "text.viewfinder", isWarning: true) }
        Exporter.pasteboard.clearContents()
        Exporter.pasteboard.setString(found.text, forType: .string)
        let line = found.text.replacingOccurrences(of: "\n", with: " "), preview = line.count > 36 ? line.prefix(36) + "…" : line[...]
        if preferences.detectsLinks, let link = found.links.first {
            toast.show(tr("text.copied", String(preview)), symbol: found.isCode ? "qrcode" : "link", button: tr("text.open")) { NSWorkspace.shared.open(link) }
        } else {
            toast.show(tr("text.copied", String(preview)), symbol: found.isCode ? "qrcode" : "text.viewfinder")
        }
    }

    // MARK: After a screenshot

    func deliver(_ capture: Capture) async {
        preferences.captureCount += 1
        if preferences.playsSound { Shutter.play() }
        let shot = Shot(capture: capture, document: newDocument())
        history.add(shot)
        let actions = preferences.afterCapture
        if actions.contains(.edit) { edit(shot) }
        if actions.contains(.pin) { pin(shot) }
        if actions.contains(.overlay) { Task { await quick.show(shot) } }
        if actions.contains(.copy) { await copy(shot, isQuiet: actions.contains(.save)) }
        if actions.contains(.save) { await save(shot) }
    }

    private func newDocument() -> Document {
        var document = Document(backdrop: preferences.defaultBackdrop)
        document.growsToFit = preferences.growsCanvas
        return document
    }

    /// The desktop picture of the display in use.
    func wallpaper() async -> CGImage? {
        guard let id = NSScreen.underPointer?.displayID else { return nil }
        return await capturer.wallpaper(id)
    }

    func render(_ shot: Shot) async throws -> CGImage { try await shot.render(wallpaper: shot.document.backdrop?.fill == .wallpaper ? await wallpaper() : nil) }

    @discardableResult
    func copy(_ shot: Shot, isQuiet: Bool = false) async -> Bool {
        await send(shot, isQuiet: isQuiet) {
            try await Exporter.copy($0, scale: shot.capture.scale, app: shot.capture.appName, self.preferences)
            return tr("toast.copied")
        }
    }

    @discardableResult
    func save(_ shot: Shot) async -> Bool {
        await send(shot) { tr("toast.saved", try await Exporter.save($0, scale: shot.capture.scale, app: shot.capture.appName, self.preferences).lastPathComponent) }
    }

    private func send(_ shot: Shot, isQuiet: Bool = false, _ export: (CGImage) async throws -> String) async -> Bool {
        do {
            let message = try await export(try await render(shot))
            if !isQuiet { toast.show(message, symbol: "checkmark") }
            return true
        } catch {
            toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true)
            return false
        }
    }

    func pin(_ shot: Shot) {
        Task {
            do { pins.add(shot, image: try await render(shot)) } catch { toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true) }
        }
    }

    private func pinClipboard() {
        if let capture = ImageSource.read(Exporter.pasteboard) { pin(Shot(capture: capture)) } else {
            toast.show(tr("error.clipboard"), symbol: "clipboard", isWarning: true)
        }
    }

    /// Edits were copied or saved, so the other places that show this image follow.
    func changed(_ shot: Shot) {
        history.update(shot)
        Task { await quick.update(shot) }
    }

    // MARK: History

    /// Opens the last screenshot, or the one before when that is already in front.
    private func restoreLast() {
        if let front = frontEditor, front.window?.isKeyWindow == true, history.entries.contains(where: { $0.id == front.editor.shotID }) { return step(from: front, by: 1) }
        guard let last = history.entries.first else { return toast.show(tr("history.empty"), symbol: "clock", isWarning: true) }
        if last.isRecording {
            Task { if let recording = await history.recording(last.id) { edit(recording) } }
            return
        }
        Task { if let shot = await history.shot(last.id) { edit(shot) } }
    }

    /// Shows an older or a newer screenshot in the same window.
    func step(from editor: EditorWindowController, by offset: Int) {
        let entries = history.entries.filter { !$0.isRecording }, current = entries.firstIndex { $0.id == editor.editor.shotID }
        let next = current.map { $0 + offset } ?? 0
        guard entries.indices.contains(next) else { return NSSound.beep() }
        Task {
            guard let shot = await history.shot(entries[next].id) else { return }
            if editor.editor.hasUnsavedEdits { edit(shot) } else { editor.load(shot) }
        }
    }

    // MARK: Editor

    /// Shows an image in the empty editor window, or in a new one.
    func edit(_ shot: Shot) {
        if let open = editors.first(where: { $0.editor.capture != nil && $0.editor.shotID == shot.id }) { return open.present() }
        if let empty = editors.first(where: { $0.editor.capture == nil }) {
            empty.load(shot)
            empty.present()
        } else {
            newEditor(shot)
        }
    }

    func showEditor() {
        if let last = editors.last { last.present() } else { newEditor(nil) }
    }

    private func newEditor(_ shot: Shot?) {
        let editor = EditorWindowController(model: self, shot: shot)
        editor.onClose = { [weak self] closed in
            self?.editors.removeAll { $0 === closed }
            Memory.trimSoon()
        }
        editors.append(editor)
        editor.present()
    }

    var frontEditor: EditorWindowController? { editors.last }
    var hasUnsavedEdits: Bool { editors.contains { $0.editor.hasUnsavedEdits } }

    func edit(_ recording: Recording) {
        if let open = videoEditors.first(where: { $0.editor.recording.id == recording.id }) { return open.present() }
        let editor = VideoEditorWindowController(model: self, recording: recording)
        editor.onClose = { [weak self] closed in
            self?.videoEditors.removeAll { $0 === closed }
            Memory.trimSoon()
        }
        videoEditors.append(editor)
        editor.present()
    }
    var frontVideoEditor: VideoEditorWindowController? { videoEditors.last }

    func openClipboard() {
        if let capture = ImageSource.read(Exporter.pasteboard) { edit(Shot(capture: capture)) } else {
            toast.show(tr("error.clipboard"), symbol: "clipboard", isWarning: true)
        }
    }

    func open(_ url: URL) {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
            Task {
                if let recording = try? await Recording.open(url) { edit(recording) } else { toast.show(tr("error.openVideo", url.lastPathComponent), symbol: "film", isWarning: true) }
            }
            return
        }
        if let capture = ImageSource.read(url) { edit(Shot(capture: capture)) } else {
            toast.show(tr("error.open", url.lastPathComponent), symbol: "photo", isWarning: true)
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { panel.urls.forEach(open) }
    }

    // MARK: Permissions

    private func ensureScreenAccess() -> Bool {
        // Checking takes a moment. When access was taken away since, the capture itself reports that.
        if permissions.screen { return true }
        permissions.refresh()
        if permissions.screen { return true }
        guideToScreenAccess()
        return false
    }

    func guideToScreenAccess() {
        guard dialogs.confirm(title: tr("permission.screen.title"), message: tr("permission.screen.message"), button: tr("permission.allow")) else { return }
        permissions.requestScreen()
    }

    // MARK: Shortcuts

    /// Off while a new shortcut is recorded, so that pressing one does not start it.
    func enableShortcuts(_ on: Bool) {
        for action in AppAction.allCases {
            hotKeys.unregister(action)
            if on, let combo = preferences.shortcuts[action] { _ = hotKeys.register(combo, for: action) }
        }
    }

    /// `false` when macOS does not accept the shortcut.
    func setShortcut(_ combo: KeyCombo?, for action: AppAction) -> Bool {
        if let combo {
            guard hotKeys.register(combo, for: action) else { return false }
            if let owner = preferences.shortcuts.first(where: { $0.value == combo && $0.key != action })?.key { preferences.setShortcut(nil, for: owner) }
        }
        preferences.setShortcut(combo, for: action)
        return true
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

    var startsAtLogin: Bool { LoginItem.isOn }

    func setStartsAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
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
    static let sponsors = URL(string: "https://github.com/sponsors/dbarobin")!
    static let donation = URL(string: "https://ko-fi.com/robinwen")!
    static let license = repository.appending(path: "blob/main/LICENSE")
    static let keyboardSettings = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!
    static let latestRelease = URL(string: "https://api.github.com/repos/dbarobin/cropen/releases/latest")!
}

extension NSScreen {
    var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
    static var underPointer: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main }
}
