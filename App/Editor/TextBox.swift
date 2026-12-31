import AppKit
import CropenCore

/// Where a text annotation is typed, directly on the image.
final class TextBox: NSTextView, NSTextViewDelegate {
    private let storage = NSTextStorage()
    private let history = UndoManager()
    private let onEnd: (String) -> Void
    private var hasEnded = false

    init(text: String, origin: CGPoint, size: Double, color: NSColor, plate: Bool, onEnd: @escaping (String) -> Void) {
        self.onEnd = onEnd
        let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 100_000, height: 100_000))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.lineFragmentPadding = 0
        super.init(frame: NSRect(origin: origin, size: NSSize(width: size, height: size * 1.25)), textContainer: container)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size * 1.25
        paragraph.maximumLineHeight = size * 1.25
        let isLight = color.redComponent * 0.299 + color.greenComponent * 0.587 + color.blueComponent * 0.114 > 0.62
        let ink = plate ? (isLight ? NSColor(hex: 0x1B2326) : .white) : color
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: ink, .paragraphStyle: paragraph, .baselineOffset: size * 0.04]
        isRichText = false
        allowsUndo = true
        delegate = self
        drawsBackground = plate
        backgroundColor = color
        textContainerInset = plate ? NSSize(width: size * 0.45, height: size * 0.25) : .zero
        insertionPointColor = ink
        isHorizontallyResizable = true
        isVerticallyResizable = true
        maxSize = NSSize(width: 100_000, height: 100_000)
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isContinuousSpellCheckingEnabled = false
        storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        typingAttributes = attributes
        wantsLayer = true
        layer?.zPosition = 5
        layer?.borderWidth = max(size / 24, 1)
        layer?.borderColor = Theme.accentNS.cgColor
        fitText()
        setSelectedRange(NSRange(location: 0, length: storage.length))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func fitText() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer), size = font?.pointSize ?? 20
        setFrameSize(NSSize(width: max(used.width, size * 0.5) + size * 0.3 + textContainerInset.width * 2, height: max(used.height, size * 1.25) + textContainerInset.height * 2))
    }

    override func didChangeText() {
        super.didChangeText()
        fitText()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    override func keyDown(with event: NSEvent) {
        // Escape or Command-Return. An input method gets Escape first, to cancel what it composes.
        if event.keyCode == 53 && !hasMarkedText() || event.keyCode == 36 && event.modifierFlags.contains(.command) { return finish() }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns { finish() }
        return resigns
    }

    func finish() {
        guard !hasEnded else { return }
        hasEnded = true
        onEnd(string)
    }
}
