import AppKit
import CropenCore
import SwiftUI

@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    private(set) var window: NSWindow?
    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 580), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.title = tr("menu.history")
            window.titlebarAppearsTransparent = true
            window.backgroundColor = Theme.windowNS
            window.contentMinSize = NSSize(width: 520, height: 360)
            window.delegate = self
            window.contentView = NSHostingView(rootView: HistoryView(model: model))
            window.center()
            self.window = window
        }
        #if DEBUG
        if Script.isRunning { window?.orderBack(nil); return }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
        Memory.trimSoon()
    }
}

struct HistoryView: View {
    let model: AppModel
    private var history: History { model.history }

    var body: some View {
        VStack(spacing: 0) {
            if history.entries.isEmpty { empty } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 18)], spacing: 20) {
                        ForEach(history.entries) { HistoryTile(entry: $0, model: model) }
                    }
                    .padding(24)
                }
                HStack {
                    Text(tr("history.kept", tr("retention.\(model.preferences.retention)"))).font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                    Spacer()
                    Button(tr("history.clear")) {
                        if model.dialogs.confirm(title: tr("history.clear.title"), message: tr("history.clear.message"), button: tr("history.clear")) { history.removeAll() }
                    }
                    .buttonStyle(CropenButtonStyle())
                }
                .padding(.horizontal, 20)
                .frame(height: 44)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            CropMark(isTargeted: false).frame(width: 72, height: 72).padding(.bottom, 12)
            Text(tr("history.empty")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            Text(tr(model.preferences.retention == .never ? "history.off" : "history.empty.hint")).font(.system(size: 12.5)).foregroundStyle(Theme.text2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryTile: View {
    let entry: HistoryEntry
    let model: AppModel
    @State private var isHovered = false
    @State private var picture: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Theme.trough
                if let picture { Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(8).shadow(color: .black.opacity(0.18), radius: 4, y: 2) }
                if let duration = entry.duration {
                    RecordingBadge(duration: duration, isGIF: entry.format == "gif").padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                if isHovered {
                    HStack(spacing: 2) {
                        IconButton(title: tr("quick.edit"), symbol: entry.isRecording ? "scissors" : "pencil", action: open)
                        IconButton(title: tr("editor.copy"), symbol: "doc.on.doc") {
                            if entry.isRecording { record { model.copy($0) } } else { act { shot in Task { await model.copy(shot) } } }
                        }
                        if entry.isRecording { IconButton(title: tr("editor.save"), symbol: "square.and.arrow.down") { record { model.save($0) } } } else {
                            IconButton(title: tr("editor.pin"), symbol: "pin") { act { model.pin($0) } }
                        }
                        IconButton(title: tr("editor.delete"), symbol: "trash") { model.history.remove(entry.id) }
                    }
                    .padding(3)
                    .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                }
            }
            .frame(height: 130)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isHovered ? Theme.accent : Theme.hairline))
            .contentShape(shape)
            .onTapGesture(count: 2, perform: open)
            HStack {
                Text(entry.app ?? tr("history.screen")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: "\(entry.width) × \(entry.height)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.text3)
            }
            Text(entry.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.shared.locale))).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.text2)
        }
        .onHover { isHovered = $0 }
        .task(id: model.history.versions[entry.id] ?? 0) { picture = NSImage(contentsOf: model.history.store.thumbnailURL(entry.id)) }
        .accessibilityElement(children: .contain)
    }

    private func open() { if entry.isRecording { record { model.edit($0) } } else { act { model.edit($0) } } }

    private func record(_ action: @escaping @MainActor (Recording) -> Void) {
        Task { if let recording = await model.history.recording(entry.id) { action(recording) } }
    }

    private func act(_ action: @escaping @MainActor (Shot) -> Void) {
        Task { if let shot = await model.history.shot(entry.id) { action(shot) } }
    }
}
