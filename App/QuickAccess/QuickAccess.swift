import AppKit
import CropenCore
import Observation
import SwiftUI

/// The screenshots just taken, as small cards in a corner of the screen.
@MainActor @Observable
final class QuickAccess {
    struct Card: Identifiable {
        var shot: Shot
        var picture: CGImage
        /// What dragging hands to other apps. Written ahead of time, so that a drag starts at once.
        var file: URL?
        var id: UUID { shot.id }
    }

    private(set) var cards: [Card] = []
    var hovered: UUID?
    let preferences: Preferences
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var timers: [UUID: Task<Void, Never>] = [:]
    static let limit = 4, spacing: CGFloat = 12, margin: CGFloat = 24

    init(model: AppModel) {
        self.model = model
        preferences = model.preferences
    }

    func show(_ shot: Shot) async {
        guard let image = try? await model.render(shot), let picture = try? await Task.detached(operation: { try ImageThumbnail.make(image, side: 720) }).value else { return }
        while cards.count >= Self.limit, let oldest = cards.first { close(oldest.id) }
        place(count: cards.count + 1)
        withAnimation(.spring(duration: 0.45, bounce: 0.22)) { cards.append(Card(shot: shot, picture: picture)) }
        startTimer(shot.id)
        await writeFile(image, shot)
    }

    /// After the screenshot was changed in the editor.
    func update(_ shot: Shot) async {
        guard cards.contains(where: { $0.id == shot.id }), let image = try? await model.render(shot),
              let picture = try? await Task.detached(operation: { try ImageThumbnail.make(image, side: 720) }).value,
              let index = cards.firstIndex(where: { $0.id == shot.id }) else { return }
        cards[index].shot = shot
        cards[index].picture = picture
        cards[index].file = nil
        await writeFile(image, shot)
    }

    private func writeFile(_ image: CGImage, _ shot: Shot) async {
        let file = try? await Exporter.temporaryFile(image, scale: shot.capture.scale, app: shot.capture.appName, preferences)
        if let index = cards.firstIndex(where: { $0.id == shot.id }) { cards[index].file = file }
    }

    func close(_ id: UUID) {
        timers.removeValue(forKey: id)?.cancel()
        if hovered == id { hovered = nil }
        withAnimation(.spring(duration: 0.35, bounce: 0.1)) { cards.removeAll { $0.id == id } }
        Task {
            // Shrinking the panel at once would cut off the animation.
            try? await Task.sleep(for: .milliseconds(400))
            if cards.isEmpty {
                panel?.orderOut(nil)
                panel?.contentView = nil
                panel = nil
                Memory.trimSoon()
            } else { place(count: cards.count) }
        }
    }

    private func startTimer(_ id: UUID) {
        guard preferences.overlayTimeout > 0 else { return }
        timers[id] = Task {
            var remaining = Double(preferences.overlayTimeout)
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                if hovered != id { remaining -= 0.25 }
            }
            guard let card = cards.first(where: { $0.id == id }) else { return }
            if preferences.overlaySavesOnTimeout { await model.save(card.shot) }
            close(id)
        }
    }

    // MARK: Actions

    func copy(_ card: Card) { Task { if await model.copy(card.shot) { close(card.id) } } }
    func save(_ card: Card) { Task { if await model.save(card.shot) { close(card.id) } } }
    func edit(_ card: Card) { model.edit(card.shot); close(card.id) }
    func pin(_ card: Card) { model.pin(card.shot); close(card.id) }
    /// Holding Option keeps the card.
    func dragged(_ id: UUID, keeps: Bool) { if preferences.overlayClosesAfterDrag, !keeps { close(id) } }

    // MARK: Window

    var cardSize: CGSize { CGSize(width: preferences.overlayWidth, height: (preferences.overlayWidth * 0.64).rounded()) }

    private func place(count: Int) {
        let followed = preferences.overlayFollowsPointer || panel == nil ? NSScreen.underPointer : panel?.screen
        guard let screen = preferences.overlayFollowsPointer ? followed : NSScreen.screens.first else { return }
        let area = screen.visibleFrame, size = cardSize
        let width = size.width + Self.margin * 2, height = Double(count) * (size.height + Self.spacing) - Self.spacing + Self.margin * 2
        let frame = NSRect(x: preferences.overlaySide == .left ? area.minX : area.maxX - width, y: area.minY, width: width, height: height)
        if panel == nil {
            let panel = FloatingPanel(frame)
            panel.contentView = PanelHost(rootView: QuickAccessView(quick: self))
            self.panel = panel
        }
        panel?.setFrame(frame, display: true)
        #if DEBUG
        if Script.isRunning { panel?.orderBack(nil); return }
        #endif
        panel?.orderFrontRegardless()
    }

    #if DEBUG
    var windowNumber: Int? { panel?.windowNumber }
    #endif
}

struct QuickAccessView: View {
    let quick: QuickAccess

    var body: some View {
        VStack(spacing: QuickAccess.spacing) {
            Spacer(minLength: 0)
            ForEach(quick.cards) { card in
                QuickCard(card: card, size: quick.cardSize, isHovered: quick.hovered == card.id, quick: quick)
                    .transition(.move(edge: quick.preferences.overlaySide == .left ? .leading : .trailing).combined(with: .opacity))
            }
        }
        .padding(QuickAccess.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct QuickCard: View {
    let card: QuickAccess.Card, size: CGSize, isHovered: Bool
    let quick: QuickAccess

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            Theme.elevated
            Image(decorative: card.picture, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size.width, height: size.height)
            DragSource(card: card) { quick.edit(card) } ended: { quick.dragged(card.id, keeps: $0) }
            if isHovered { controls.transition(.opacity) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.45), lineWidth: 1))
        .overlay(shape.inset(by: -0.5).stroke(.black.opacity(0.22), lineWidth: 0.5))
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        .onHover { quick.hovered = $0 ? card.id : (quick.hovered == card.id ? nil : quick.hovered) }
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("quick.card"))
    }

    private var controls: some View {
        ZStack {
            Color(nsColor: NSColor(hex: 0x0B161A, alpha: 0.5)).allowsHitTesting(false)
            VStack(spacing: 6) {
                pill(tr("editor.copy")) { quick.copy(card) }
                pill(tr("editor.save")) { quick.save(card) }
            }
            VStack {
                HStack {
                    corner("xmark", tr("quick.close")) { quick.close(card.id) }
                    Spacer()
                    corner("pin", tr("editor.pin")) { quick.pin(card) }
                }
                Spacer()
                HStack {
                    Text(verbatim: "\(card.shot.capture.image.width) × \(card.shot.capture.image.height)").font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.85)).allowsHitTesting(false)
                    Spacer()
                    corner("pencil", tr("quick.edit")) { quick.edit(card) }
                }
            }
            .padding(8)
        }
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(nsColor: NSColor(hex: 0x14292E)))
                .frame(width: 72, height: 25).background(.white.opacity(0.94), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func corner(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(.black.opacity(0.45), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Starts dragging the image file. A double click opens the editor.
private struct DragSource: NSViewRepresentable {
    let card: QuickAccess.Card
    let open: () -> Void
    let ended: (Bool) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {
        view.file = card.file
        view.picture = card.picture
        view.open = open
        view.ended = ended
    }
}

final class DragView: NSView, NSDraggingSource {
    var file: URL?
    var picture: CGImage?
    var open: () -> Void = {}
    var ended: (Bool) -> Void = { _ in }
    private var start: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return open() }
        start = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) { start = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start, start.distance(to: event.locationInWindow) > 4, let file, let picture else { return }
        self.start = nil
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let width: CGFloat = 140, height = width * Double(picture.height) / Double(picture.width), point = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), contents: NSImage(cgImage: picture, size: NSSize(width: width, height: height)))
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty { ended(NSEvent.modifierFlags.contains(.option)) }
    }
}
