import CropenCore
import SwiftUI

/// The tools in the title bar.
struct EditorToolbar: View {
    @Bindable var editor: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EditorTool.groups, id: \.self) { group in
                ForEach(group, id: \.self) { tool in
                    IconButton(title: tool.title + "  " + tool.key, symbol: tool.symbol, isSelected: editor.tool == tool && !editor.showsBackdrop, width: 28) { editor.tool = tool }
                }
                ToolbarLine()
            }
            ForEach(RedactionKind.allCases, id: \.self) { kind in
                IconButton(title: kind.title + "  " + kind.key, symbol: kind.symbol, isSelected: editor.tool == .redact && editor.preferences.redactionKind == kind && !editor.showsBackdrop, width: 28) {
                    editor.selection = []
                    editor.tool = .redact
                    editor.choose(kind)
                }
            }
            ToolbarLine()
            IconButton(title: tr("tool.backdrop"), symbol: "photo.on.rectangle.angled", isSelected: editor.showsBackdrop, width: 28) {
                let shows = !editor.showsBackdrop
                if shows { editor.tool = .select; editor.selection = [] }
                editor.showsBackdrop = shows
            }
        }
        .padding(.horizontal, 2)
        .disabled(editor.capture == nil)
        .opacity(editor.capture == nil ? 0.45 : 1)
    }
}

private struct ToolbarLine: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 18).padding(.horizontal, 5) }
}

struct EditorActions: View {
    let editor: EditorModel
    let pin: () -> Void, save: () -> Void, copy: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            IconButton(title: tr("editor.pin") + "  ⌘P", symbol: "pin", action: pin)
            IconButton(title: tr("editor.save") + "  ⌘S", symbol: "square.and.arrow.down", action: save)
            Button(action: copy) { Label(tr("editor.copy"), systemImage: "doc.on.doc") }
                .buttonStyle(CropenButtonStyle(kind: .primary))
                .help(tr("editor.copy") + "  ⌘C")
        }
        .padding(.horizontal, 4)
        .disabled(editor.capture == nil)
        .opacity(editor.capture == nil ? 0.45 : 1)
    }
}

extension RedactionKind {
    @MainActor var title: String { tr("redact.\(rawValue)") }
    var symbol: String {
        switch self {
        case .pixelate: "checkerboard.rectangle"
        case .blur: "drop"
        case .blackout: "rectangle.fill"
        }
    }
    var key: String {
        switch self {
        case .pixelate: "M"
        case .blur: "B"
        case .blackout: "K"
        }
    }
}

struct EditorStatusBar: View {
    let editor: EditorModel
    /// Screen pixels per point, so that 100% means one image pixel on one screen pixel.
    let screenScale: Double
    let fit: () -> Void, actualSize: () -> Void

    var body: some View {
        ZStack {
            HStack {
                if let size = editor.layout?.outer.size { Text(verbatim: "\(Int(size.width)) × \(Int(size.height)) px").font(Theme.number) }
                Spacer()
                if editor.capture != nil {
                    Menu {
                        Button(tr("editor.fit"), action: fit)
                        Button(tr("editor.actualSize"), action: actualSize)
                    } label: { Text(verbatim: "\(Int((editor.zoom * screenScale * 100).rounded()))%").font(Theme.number) }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                }
            }
            HStack(spacing: 6) {
                if editor.scan == .running { ProgressView().controlSize(.mini) }
                if let message { Text(message).font(.system(size: 11.5)).lineLimit(1) }
            }
        }
        .foregroundStyle(Theme.text2)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var message: String? {
        switch editor.scan {
        case .idle: nil
        case .running: tr(editor.recognition.isPreparing ? "scan.preparing" : "scan.running")
        case .found(let count): tr("scan.found", count)
        case .none: tr("scan.none")
        case .failed: tr("scan.failed")
        }
    }
}

/// What an empty editor shows.
struct EditorWelcome: View {
    let isTargeted: Bool
    let paste: () -> Void, open: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            CropMark(isTargeted: isTargeted).frame(width: 88, height: 88)
            Text(tr("welcome.title")).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).padding(.top, 22)
            Text(tr("welcome.hint")).font(.system(size: 13)).foregroundStyle(Theme.text2).padding(.top, 5)
            HStack(spacing: 8) {
                Button(action: paste) { Label(tr("menu.clipboard"), systemImage: "clipboard") }
                Button(action: open) { Label(tr("menu.open"), systemImage: "folder") }
            }
            .buttonStyle(CropenButtonStyle())
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .overlay {
            if isTargeted { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2).padding(10) }
        }
    }
}

/// Crop marks around a few pixels: the idea of the app icon, in lines.
struct CropMark: View {
    let isTargeted: Bool

    var body: some View {
        Canvas { context, size in
            let unit = size.width / 22
            var marks = Path()
            marks.move(to: CGPoint(x: 5 * unit, y: unit))
            marks.addLine(to: CGPoint(x: 5 * unit, y: 17 * unit))
            marks.addLine(to: CGPoint(x: 21 * unit, y: 17 * unit))
            marks.move(to: CGPoint(x: unit, y: 5 * unit))
            marks.addLine(to: CGPoint(x: 17 * unit, y: 5 * unit))
            marks.addLine(to: CGPoint(x: 17 * unit, y: 21 * unit))
            context.stroke(marks, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.1 * unit, lineCap: .round, lineJoin: .round))
            let cells: [(Double, Double, Double)] = [(0, 2, 1), (1, 1, 0.85), (2, 0, 1), (1, 2, 0.4), (0, 1, 0.3), (2, 1, 0.4), (1, 0, 0.2), (2, 2, 0.15)]
            for (x, y, opacity) in cells {
                let cell = CGRect(x: (7.3 + x * 2.6) * unit, y: (7.3 + y * 2.6) * unit, width: 2.2 * unit, height: 2.2 * unit)
                let color = x == 0 && y == 2 ? Theme.amber : Theme.accent.opacity(opacity)
                context.fill(Path(roundedRect: cell, cornerRadius: 0.35 * unit), with: .color(color))
            }
        }
        .scaleEffect(isTargeted ? 1.08 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.3), value: isTargeted)
        .accessibilityHidden(true)
    }
}
