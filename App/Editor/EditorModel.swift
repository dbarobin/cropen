import AppKit
import CropenCapture
import CropenCore
import CropenRender
import CropenVision
import Observation

enum EditorTool: Equatable { case select, redact }

/// One image and its edits.
@MainActor @Observable
final class EditorModel {
    enum Scan: Equatable { case idle, running, found(Int), none, failed }

    private(set) var capture: Capture?
    private(set) var document = Document()
    var selection: Set<UUID> = []
    var tool = EditorTool.redact
    var zoom = 1.0
    private(set) var scan = Scan.idle
    private(set) var hasUnsavedEdits = false

    let preferences: Preferences
    let recognition: Recognition
    private var past: [Document] = []
    private var future: [Document] = []
    @ObservationIgnored private var beforeGesture: Document?
    @ObservationIgnored private var scanning: Task<Void, Never>?

    init(preferences: Preferences, recognition: Recognition) {
        self.preferences = preferences
        self.recognition = recognition
    }

    func load(_ capture: Capture) {
        scanning?.cancel()
        self.capture = capture
        document = Document()
        selection = []
        past = []
        future = []
        scan = .idle
        hasUnsavedEdits = false
    }

    func markExported() { hasUnsavedEdits = false }

    // MARK: Editing

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Everything until `endGesture` becomes a single step to undo.
    func beginGesture() { if beforeGesture == nil { beforeGesture = document } }

    func endGesture() {
        guard let before = beforeGesture else { return }
        beforeGesture = nil
        if before != document { record(before) }
    }

    func edit(_ change: (inout Document) -> Void) {
        let before = document
        change(&document)
        if beforeGesture == nil, before != document { record(before) }
    }

    private func record(_ before: Document) {
        past.append(before)
        if past.count > 200 { past.removeFirst() }
        future = []
        hasUnsavedEdits = true
    }

    func undo() { step(from: \.past, to: \.future) }
    func redo() { step(from: \.future, to: \.past) }

    private func step(from: ReferenceWritableKeyPath<EditorModel, [Document]>, to: ReferenceWritableKeyPath<EditorModel, [Document]>) {
        guard beforeGesture == nil, let next = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(document)
        document = next
        selection.formIntersection(next.redactions.map(\.id))
        hasUnsavedEdits = !document.redactions.isEmpty
        if case .found = scan { scan = .idle }
    }

    func deleteSelection() {
        let selected = selection
        edit { $0.redactions.removeAll { selected.contains($0.id) } }
        selection = []
        scan = .idle
    }

    func moveSelection(by delta: CGVector) {
        let selected = selection
        edit { document in
            for index in document.redactions.indices where selected.contains(document.redactions[index].id) {
                document.redactions[index].rect = document.redactions[index].rect.offsetBy(dx: delta.dx, dy: delta.dy)
            }
        }
    }

    func setRect(_ rect: CGRect, for id: UUID) {
        edit { document in
            if let index = document.redactions.firstIndex(where: { $0.id == id }) { document.redactions[index].rect = rect }
        }
    }

    func add(_ rect: CGRect) -> UUID? {
        guard let capture else { return nil }
        var style = preferences.style(preferences.redactionKind, scale: capture.scale)
        if case .blackout = style { style = .blackout(barColor) }
        let redaction = Redaction(rect: rect, style: style)
        edit { $0.redactions.append(redaction) }
        selection = [redaction.id]
        return redaction.id
    }

    // MARK: Style

    /// The color of new bars.
    private(set) var barColor = InkColor.black

    private var selected: [Redaction] { document.redactions.filter { selection.contains($0.id) } }

    /// What the options show: the selection, or what the next redaction will look like.
    var kind: RedactionKind { selected.last?.style.kind ?? preferences.redactionKind }

    /// In points.
    var strength: Double {
        let scale = capture?.scale ?? 2
        switch selected.last?.style {
        case .pixelate(let block): return block / scale
        case .blur(let radius): return radius / scale
        case .blackout: return 0
        case nil: return preferences.redactionKind == .blur ? preferences.blurRadius : preferences.pixelateBlock
        }
    }

    var color: InkColor {
        if case .blackout(let color) = selected.last?.style { return color }
        return barColor
    }

    func choose(_ kind: RedactionKind) {
        // Changing the detected areas should not change what the tool draws next.
        if !selected.contains(where: { $0.origin != .manual }) { preferences.redactionKind = kind }
        if selected.isEmpty { tool = .redact }
        restyle { style, scale in if style.kind != kind { style = kind == .blackout ? .blackout(self.barColor) : self.preferences.style(kind, scale: scale) } }
    }

    func setStrength(_ value: Double) {
        if kind == .blur { preferences.blurRadius = value } else { preferences.pixelateBlock = value }
        let kind = kind
        restyle { style, scale in if style.kind == kind { style = self.preferences.style(kind, scale: scale) } }
    }

    func setColor(_ color: InkColor) {
        barColor = color
        restyle { style, _ in if style.kind == .blackout { style = .blackout(color) } }
    }

    private func restyle(_ change: (inout Redaction.Style, Double) -> Void) {
        guard let scale = capture?.scale, !selection.isEmpty else { return }
        let selected = selection
        edit { document in
            for index in document.redactions.indices where selected.contains(document.redactions[index].id) { change(&document.redactions[index].style, scale) }
        }
    }

    // MARK: Smart redaction

    /// Covers what looks like personal data with solid bars, each of which stays editable.
    func redactAutomatically() {
        guard scan != .running, let capture else { return }
        scan = .running
        scanning = Task {
            do {
                let areas = try await TextFinder.sensitiveAreas(in: capture.image)
                guard !Task.isCancelled else { return }
                let added = areas.filter { area in !document.redactions.contains { $0.rect.contains(area.rect.insetBy(dx: 4, dy: 4)) } }
                    .map { Redaction(rect: $0.rect.integral, style: .blackout(barColor), origin: .detected($0.kind)) }
                if !added.isEmpty {
                    edit { $0.redactions += added }
                    selection = Set(added.map(\.id))
                }
                scan = added.isEmpty ? .none : .found(added.count)
            } catch {
                if !Task.isCancelled { scan = .failed }
            }
        }
    }

    // MARK: Export

    /// The image as the user sees it. Drawn away from the main thread.
    func render() async throws -> CGImage? {
        guard let capture else { return nil }
        let document = document
        return try await Task.detached(priority: .userInitiated) { try Renderer.render(document, on: capture.image) }.value
    }
}
