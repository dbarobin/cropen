import AppKit
import CropenCapture
import CropenCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let editor: EditorModel
    var onClose: (EditorWindowController) -> Void = { _ in }
    private let model: AppModel
    private let content: EditorContentView

    init(model: AppModel, capture: Capture?) {
        self.model = model
        editor = EditorModel(preferences: model.preferences, recognition: model.recognition)
        content = EditorContentView(editor: editor)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.backgroundColor = Theme.windowNS
        window.contentMinSize = NSSize(width: 720, height: 440)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = content
        content.onDrop = { [weak self] in self?.receive($0) ?? false }
        content.onPaste = { [weak self] in self?.paste(nil) }
        content.onOpen = { [weak model] in model?.chooseFile() }
        followLanguage()
        place(window.frame.size)
        if let capture { load(capture) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func followLanguage() {
        withObservationTracking {
            window?.title = tr("editor.title")
            let toolbar = NSToolbar(identifier: "Editor")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.centeredItemIdentifiers = [.tools]
            window?.toolbar = toolbar
        } onChange: { [weak self] in Task { @MainActor in self?.followLanguage() } }
    }

    func present() {
        #if DEBUG
        if Script.isRunning {
            window?.orderBack(nil)
            return content.focusCanvas()
        }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        content.focusCanvas()
    }

    func load(_ capture: Capture) {
        editor.load(capture)
        resize(for: capture)
        content.showImage()
    }

    /// Large enough for the image at its real size, when the screen allows it.
    private func resize(for capture: Capture) {
        guard let screen = NSScreen.underPointer else { return }
        let area = screen.visibleFrame, margin = CanvasScrollView.margin
        let width = Double(capture.image.width) / screen.backingScaleFactor + margin.left + margin.right
        let height = Double(capture.image.height) / screen.backingScaleFactor + margin.top + margin.bottom + 32 + 52
        let size = NSSize(width: min(max(width, 760), area.width * 0.86), height: min(max(height, 520), area.height * 0.88))
        place(size)
    }

    /// In the middle of the screen the user is working on.
    private func place(_ size: NSSize) {
        guard let area = NSScreen.underPointer?.visibleFrame else { return }
        window?.setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: true)
    }

    // MARK: Actions

    private func receive(_ pasteboard: NSPasteboard) -> Bool {
        guard let capture = ImageSource.read(pasteboard) else { return false }
        // Never replace an image someone is working on.
        if editor.capture == nil { load(capture); present() } else { model.edit(capture) }
        return true
    }

    @objc func paste(_ sender: Any?) {
        if !receive(.general) { model.toast.show(tr("error.clipboard"), symbol: "clipboard", isWarning: true) }
    }

    // Not named undo, because NSWindow has a method of that name that comes first.
    @objc func undoEdit(_ sender: Any?) { editor.undo() }
    @objc func redoEdit(_ sender: Any?) { editor.redo() }
    @objc func zoomIn(_ sender: Any?) { content.scroll.zoom(to: content.scroll.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { content.scroll.zoom(to: content.scroll.magnification / 1.25) }
    @objc func actualSize(_ sender: Any?) { content.scroll.zoom(to: 1 / (window?.backingScaleFactor ?? 2)) }
    @objc func fit(_ sender: Any?) { content.scroll.zoomToFit() }
    @objc func copy(_ sender: Any?) { Task { _ = await copyImage() } }

    private func copyImage() async -> Bool {
        await export { image, capture in
            try await Exporter.copy(image, scale: capture.scale)
            return tr("toast.copied")
        }
    }

    @objc func saveImage(_ sender: Any?) {
        Task {
            await export { image, capture in
                tr("toast.saved", try await Exporter.save(image, scale: capture.scale, app: capture.appName, self.model.preferences).lastPathComponent)
            }
        }
    }

    @objc func saveImageAs(_ sender: Any?) {
        guard let window, editor.capture != nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = FileNameTemplate.name(model.preferences.fileNameTemplate, app: editor.capture?.appName) + ".png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await self?.export { image, capture in
                    try await Exporter.write(image, scale: capture.scale, to: url)
                    return tr("toast.saved", url.lastPathComponent)
                }
            }
        }
    }

    @discardableResult
    private func export(_ send: (CGImage, Capture) async throws -> String) async -> Bool {
        do {
            let redactions = editor.hasUnsavedEdits ? editor.document.redactions.count : 0
            guard let capture = editor.capture, let image = try await editor.render() else { return false }
            let message = try await send(image, capture)
            model.preferences.redactionCount += redactions
            editor.markExported()
            model.toast.show(message, symbol: "checkmark")
            return true
        } catch {
            model.toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true)
            return false
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoEdit(_:)): editor.canUndo
        case #selector(redoEdit(_:)): editor.canRedo
        case #selector(paste(_:)): true
        default: editor.capture != nil
        }
    }

    // MARK: Window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard editor.hasUnsavedEdits else { return true }
        switch model.dialogs.choose(title: tr("close.title"), message: tr("close.message"), buttons: [tr("close.copy"), tr("close.discard")]) {
        case 0:
            // Only closes once the image really is on the clipboard.
            Task { if await copyImage() { close() } }
            return false
        case 1: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) { onClose(self) }

    // MARK: Toolbar

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .tools, .actions] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .tools, .flexibleSpace, .actions] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        switch identifier {
        case .tools: item.view = NSHostingView(rootView: EditorToolbar(editor: editor))
        case .actions: item.view = NSHostingView(rootView: EditorActions(editor: editor, save: { [weak self] in self?.saveImage(nil) }, copy: { [weak self] in self?.copy(nil) }))
        default: return nil
        }
        item.isBordered = false
        item.visibilityPriority = .high
        return item
    }
}

private extension NSToolbarItem.Identifier {
    static let tools = Self("tools"), actions = Self("actions")
}

/// The canvas with its floating options, or the welcome view.
final class EditorContentView: NSView {
    let scroll: CanvasScrollView
    var onDrop: (NSPasteboard) -> Bool = { _ in false }
    var onPaste: () -> Void = {}, onOpen: () -> Void = {}
    private let editor: EditorModel
    private let canvas: CanvasView
    private let checkerboard = CheckerboardView()
    private let options: NSHostingView<EditorOptions>
    private var status: NSHostingView<EditorStatusBar>?
    private var welcome: NSHostingView<EditorWelcome>?
    private var isTargeted = false { didSet { if oldValue != isTargeted { updateWelcome() } } }

    init(editor: EditorModel) {
        self.editor = editor
        canvas = CanvasView(editor: editor)
        scroll = CanvasScrollView(canvas: canvas)
        options = NSHostingView(rootView: EditorOptions(editor: editor))
        super.init(frame: NSRect(x: 0, y: 0, width: 880, height: 600))
        scroll.onZoom = { [weak editor] in editor?.zoom = $0 }
        registerForDraggedTypes(ImageSource.types)
        let welcome = NSHostingView(rootView: makeWelcome())
        self.welcome = welcome
        addSubview(welcome)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func makeWelcome() -> EditorWelcome { EditorWelcome(isTargeted: isTargeted, paste: { [weak self] in self?.onPaste() }, open: { [weak self] in self?.onOpen() }) }
    private func updateWelcome() { welcome?.rootView = makeWelcome() }

    func showImage() {
        welcome?.removeFromSuperview()
        welcome = nil
        if status == nil {
            let status = NSHostingView(rootView: EditorStatusBar(editor: editor, screenScale: Double(window?.backingScaleFactor ?? 2),
                                                                 fit: { [weak self] in self?.scroll.zoomToFit() },
                                                                 actualSize: { [weak self] in self.map { $0.scroll.zoom(to: 1 / ($0.window?.backingScaleFactor ?? 2)) } }))
            self.status = status
            for view in [checkerboard, scroll, options, status] { addSubview(view) }
        }
        canvas.sync()
        needsLayout = true
        layoutSubtreeIfNeeded()
        scroll.zoomToFit()
    }

    func focusCanvas() { if editor.capture != nil { window?.makeFirstResponder(canvas) } }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let status, let scale = window.map({ Double($0.backingScaleFactor) }) else { return }
        let old = status.rootView
        status.rootView = EditorStatusBar(editor: editor, screenScale: scale, fit: old.fit, actualSize: old.actualSize)
    }

    override func layout() {
        super.layout()
        welcome?.frame = bounds
        let bar: CGFloat = 32
        status?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bar)
        checkerboard.frame = NSRect(x: 0, y: bar, width: bounds.width, height: bounds.height - bar)
        scroll.frame = checkerboard.frame
        let size = options.fittingSize
        options.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: bar - 6, width: size.width, height: size.height)
    }

    // MARK: Dropping

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { isTargeted = true; return .copy }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTargeted = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { isTargeted = false }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { onDrop(sender.draggingPasteboard) }
}
