import AppKit
import CropenCapture
import CropenCore
import CropenRender
import CropenVision
import Observation

/// One image and its edits.
@MainActor @Observable
final class EditorModel {
    enum Scan: Equatable { case idle, running, found(Int), none, failed }

    /// Which screenshot of the history this is.
    private(set) var shotID = UUID()
    private(set) var capture: Capture?
    private(set) var document = Document()
    var selection: Set<UUID> = []
    var tool = EditorTool.redact { didSet { if tool != oldValue { toolChanged(oldValue) } } }
    var showsBackdrop = false
    var zoom = 1.0
    /// The text annotation that is being typed.
    var typing: UUID?
    /// What the eyedropper points at.
    var picked: InkColor?
    private(set) var scan = Scan.idle
    private(set) var wallpaper: CGImage?

    let preferences: Preferences
    let recognition: Recognition
    private var saved = Document()
    private var past: [Document] = []
    private var future: [Document] = []
    private var beforeGesture: Document?
    @ObservationIgnored private var scanning: Task<Void, Never>?
    @ObservationIgnored var loadWallpaper: () async -> CGImage? = { nil }

    init(preferences: Preferences, recognition: Recognition) {
        self.preferences = preferences
        self.recognition = recognition
    }

    func load(_ shot: Shot) {
        finishTyping()
        scanning?.cancel()
        shotID = shot.id
        capture = shot.capture
        document = shot.document
        saved = document
        selection = []
        typing = nil
        past = []
        future = []
        scan = .idle
        if tool == .crop { tool = .select }
        needWallpaper()
    }

    var shot: Shot? { capture.map { Shot(id: shotID, capture: $0, document: document) } }
    var hasUnsavedEdits: Bool { capture != nil && document != saved }
    var newRedactions: Int { max(document.redactions.count - saved.redactions.count, 0) }
    func markExported(_ exported: Document) { saved = exported }

    // MARK: Layout

    var isGesturing: Bool { beforeGesture != nil }

    var layout: Layout? {
        capture.map { Layout(document, image: CGSize(width: $0.image.width, height: $0.image.height), scale: $0.scale) }
    }

    var imageBounds: CGRect { capture.map { CGRect(x: 0, y: 0, width: $0.image.width, height: $0.image.height) } ?? .zero }

    /// What the canvas shows. Cropping shows the parts that were cut off too.
    var visibleArea: CGRect {
        guard tool != .crop else { return imageBounds.union(document.crop ?? imageBounds) }
        return layout?.outer ?? .zero
    }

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
        var after = document
        change(&after)
        guard after != before else { return }
        document = after
        if beforeGesture == nil { record(before) }
    }

    private func record(_ before: Document) {
        past.append(before)
        if past.count > 200 { past.removeFirst() }
        future = []
    }

    func undo() { step(from: \.past, to: \.future) }
    func redo() { step(from: \.future, to: \.past) }

    private func step(from: ReferenceWritableKeyPath<EditorModel, [Document]>, to: ReferenceWritableKeyPath<EditorModel, [Document]>) {
        guard beforeGesture == nil, let next = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(document)
        document = next
        selection.formIntersection(next.redactions.map(\.id) + next.annotations.map(\.id))
        if case .found = scan { scan = .idle }
        needWallpaper()
    }

    /// Ends typing before the tool or the image changes.
    @ObservationIgnored var finishTyping: () -> Void = {}

    private func toolChanged(_ old: EditorTool) {
        finishTyping()
        picked = nil
        if tool != .select { selection = [] }
        showsBackdrop = false
    }

    // MARK: Items

    var allItems: Set<UUID> { Set(document.redactions.map(\.id) + document.annotations.map(\.id)) }
    func annotation(_ id: UUID) -> Annotation? { document.annotations.first { $0.id == id } }

    /// Where a redaction or an annotation is.
    func frame(of id: UUID) -> CGRect? { document.redactions.first { $0.id == id }?.rect ?? annotation(id)?.bounds }

    /// The item to pick at a point: annotations are above redactions, and spotlights are below both.
    func item(at point: CGPoint, slack: Double) -> UUID? {
        func isSpotlight(_ annotation: Annotation) -> Bool { annotation.tool == .spotlight }
        return document.annotations.last { !isSpotlight($0) && $0.isHit(point, slack: slack) }?.id
            ?? document.redactions.last { $0.rect.insetBy(dx: -slack / 2, dy: -slack / 2).contains(point) }?.id
            ?? document.annotations.last { isSpotlight($0) && $0.isHit(point, slack: slack) }?.id
    }

    func deleteSelection() {
        let selected = selection
        edit {
            $0.redactions.removeAll { selected.contains($0.id) }
            $0.annotations.removeAll { selected.contains($0.id) }
        }
        selection = []
        scan = .idle
    }

    func duplicateSelection() {
        let selected = selection, distance = 12 * (capture?.scale ?? 1)
        var copies: Set<UUID> = []
        edit { document in
            for redaction in document.redactions where selected.contains(redaction.id) {
                let copy = Redaction(rect: redaction.rect.offsetBy(dx: distance, dy: distance), style: redaction.style)
                document.redactions.append(copy)
                copies.insert(copy.id)
            }
            for annotation in document.annotations where selected.contains(annotation.id) {
                var copy = Annotation(shape: annotation.shape, style: annotation.style)
                copy.move(by: CGVector(dx: distance, dy: distance))
                document.annotations.append(copy)
                copies.insert(copy.id)
            }
        }
        if !copies.isEmpty { selection = copies }
    }

    func moveSelection(by delta: CGVector) {
        let selected = selection
        edit { document in
            for index in document.redactions.indices where selected.contains(document.redactions[index].id) {
                document.redactions[index].rect = document.redactions[index].rect.offsetBy(dx: delta.dx, dy: delta.dy)
            }
            for index in document.annotations.indices where selected.contains(document.annotations[index].id) { document.annotations[index].move(by: delta) }
        }
    }

    func setRect(_ rect: CGRect, for id: UUID) {
        edit { document in
            if let index = document.redactions.firstIndex(where: { $0.id == id }) { document.redactions[index].rect = rect }
        }
    }

    func replace(_ annotation: Annotation) {
        edit { document in
            if let index = document.annotations.firstIndex(where: { $0.id == annotation.id }) { document.annotations[index] = annotation }
        }
    }

    func remove(_ id: UUID) {
        edit { document in
            document.annotations.removeAll { $0.id == id }
            document.redactions.removeAll { $0.id == id }
        }
        selection.remove(id)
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

    /// Adds an annotation in the current style.
    func add(_ shape: Annotation.Shape) -> UUID {
        let isMarker = if case .highlight = shape { true } else { false }
        let style = InkStyle(color: isMarker ? preferences.highlightColor : preferences.inkColor, width: preferences.inkWidth * scale,
                             isFilled: preferences.fillsShapes, hasShadow: preferences.inkShadow && !isMarker)
        let annotation = Annotation(shape: shape, style: style)
        edit { $0.annotations.append(annotation) }
        return annotation.id
    }

    var scale: Double { capture?.scale ?? 2 }
    var nextStep: Int { (document.annotations.compactMap { if case .step(let number, _, _) = $0.shape { number } else { nil } }.max() ?? 0) + 1 }
    /// The radius of a step in pixels.
    var stepRadius: Double { Self.stepRadius(preferences.inkWidth) * scale }
    private static func stepRadius(_ width: Double) -> Double { 7 + width * 1.8 }

    // MARK: Crop

    func setCrop(_ rect: CGRect?) {
        let rect = rect.map { CGRect(x: $0.minX.rounded(), y: $0.minY.rounded(), width: max($0.width.rounded(), 1), height: max($0.height.rounded(), 1)) }
        let before = beforeGesture ?? document, image = imageBounds
        edit {
            $0.crop = rect == image ? nil : rect
            // Cutting through annotations is meant to cut them, not to make room for them again.
            let kept = rect ?? image
            let cuts = $0.annotations.contains { $0.tool != .spotlight && $0.tool != .highlighter && !kept.contains($0.bounds) }
            $0.growsToFit = before.growsToFit && !(rect != nil && cuts)
        }
    }

    /// Cuts off a border of one color.
    func trim() {
        guard let image = capture?.image else { return }
        Task {
            let found = await Task.detached { ImageFile.contentBounds(image) }.value
            if let found, capture?.image === image { setCrop(found) }
        }
    }

    var growsCanvas: Bool { document.growsToFit }
    func setGrowsCanvas(_ on: Bool) {
        preferences.growsCanvas = on
        edit { $0.growsToFit = on }
    }

    // MARK: Style of annotations

    private var selectedInk: [Annotation] { document.annotations.filter { selection.contains($0.id) } }

    /// Whose options to show: the selected annotation, or what the tool draws next.
    var inkTool: EditorTool? { selectedInk.last?.tool ?? (tool == .select || tool == .redact ? nil : tool) }

    var inkColor: InkColor { selectedInk.last?.style.color ?? (tool == .highlighter ? preferences.highlightColor : preferences.inkColor) }
    /// In points.
    var inkWidth: Double { selectedInk.last.map { $0.style.width / scale } ?? preferences.inkWidth }
    var isFilled: Bool { selectedInk.last?.style.isFilled ?? preferences.fillsShapes }
    var hasShadow: Bool { selectedInk.last?.style.hasShadow ?? preferences.inkShadow }
    var textSize: Double { if case .text(_, _, let size, _) = selectedInk.last?.shape { size / scale } else { preferences.textSize } }
    var hasPlate: Bool { if case .text(_, _, _, let plate) = selectedInk.last?.shape { plate } else { preferences.textPlate } }
    var shapeRadius: Double { if case .rectangle(_, let radius) = selectedInk.last?.shape { radius / scale } else { preferences.shapeRadius } }

    func setInkColor(_ color: InkColor) {
        if inkTool == .highlighter { preferences.highlightColor = color } else { preferences.inkColor = color }
        changeInk { $0.style.color = color }
    }

    func setInkWidth(_ width: Double) {
        preferences.inkWidth = width
        let scale = scale
        changeInk {
            $0.style.width = width * scale
            if case .step(let number, let center, _) = $0.shape { $0.shape = .step(number, center: center, radius: Self.stepRadius(width) * scale) }
        }
    }

    func setFilled(_ on: Bool) {
        preferences.fillsShapes = on
        changeInk { $0.style.isFilled = on }
    }

    func setShadow(_ on: Bool) {
        preferences.inkShadow = on
        changeInk { if $0.tool != .highlighter { $0.style.hasShadow = on } }
    }

    func setTextSize(_ size: Double) {
        preferences.textSize = size
        let scale = scale
        changeInk { if case .text(let text, let origin, _, let plate) = $0.shape { $0.shape = .text(text, origin: origin, size: size * scale, plate: plate) } }
    }

    func setPlate(_ on: Bool) {
        preferences.textPlate = on
        changeInk { if case .text(let text, let origin, let size, _) = $0.shape { $0.shape = .text(text, origin: origin, size: size, plate: on) } }
    }

    func setShapeRadius(_ radius: Double) {
        preferences.shapeRadius = radius
        let scale = scale
        changeInk { if case .rectangle(let rect, _) = $0.shape { $0.shape = .rectangle(rect, radius: radius * scale) } }
    }

    private func changeInk(_ change: (inout Annotation) -> Void) {
        let selected = selection
        guard !selected.isEmpty else { return }
        edit { document in
            for index in document.annotations.indices where selected.contains(document.annotations[index].id) { change(&document.annotations[index]) }
        }
    }

    // MARK: Style of redactions

    /// The color of new bars.
    private(set) var barColor = InkColor.black

    private var selected: [Redaction] { document.redactions.filter { selection.contains($0.id) } }
    var showsRedactionOptions: Bool { tool == .redact || !selected.isEmpty }

    /// What the options show: the selection, or what the next redaction will look like.
    var kind: RedactionKind { selected.last?.style.kind ?? preferences.redactionKind }

    /// In points.
    var strength: Double {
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
        guard capture != nil, !selection.isEmpty else { return }
        let selected = selection, scale = scale
        edit { document in
            for index in document.redactions.indices where selected.contains(document.redactions[index].id) { change(&document.redactions[index].style, scale) }
        }
    }

    // MARK: Backdrop

    func setBackdrop(_ backdrop: Backdrop?) {
        edit { $0.backdrop = backdrop }
        needWallpaper()
    }

    func changeBackdrop(_ change: (inout Backdrop) -> Void) {
        guard var backdrop = document.backdrop else { return }
        change(&backdrop)
        setBackdrop(backdrop)
    }

    private func needWallpaper() {
        guard document.backdrop?.fill == .wallpaper, wallpaper == nil else { return }
        Task { wallpaper = await loadWallpaper() }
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

    /// The image as the user sees it.
    func render() async throws -> CGImage? {
        guard let shot else { return nil }
        if shot.document.backdrop?.fill == .wallpaper, wallpaper == nil { wallpaper = await loadWallpaper() }
        return try await shot.render(wallpaper: wallpaper)
    }
}
