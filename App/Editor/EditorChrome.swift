import CropenCore
import SwiftUI

/// The tools in the title bar.
struct EditorToolbar: View {
    let editor: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            IconButton(title: tr("tool.select") + "  V", symbol: "cursorarrow", isSelected: editor.tool == .select) { editor.tool = .select }
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 18).padding(.horizontal, 6)
            ForEach(RedactionKind.allCases, id: \.self) { kind in
                IconButton(title: kind.title + "  " + kind.key, symbol: kind.symbol, isSelected: editor.tool == .redact && editor.preferences.redactionKind == kind) {
                    editor.selection = []
                    editor.tool = .redact
                    editor.choose(kind)
                }
            }
        }
        .padding(.horizontal, 4)
        .disabled(editor.capture == nil)
        .opacity(editor.capture == nil ? 0.45 : 1)
    }
}

struct EditorActions: View {
    let editor: EditorModel
    let save: () -> Void, copy: () -> Void

    var body: some View {
        HStack(spacing: 6) {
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

/// The options of the current tool, floating above the bottom of the canvas.
struct EditorOptions: View {
    let editor: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            SegmentedControl(items: RedactionKind.allCases.map { ($0, $0.title) }, selection: editor.kind) { editor.choose($0) }
            line
            if editor.kind == .blackout {
                HStack(spacing: 6) {
                    ForEach([InkColor.black, .graphite, .white, .pine, .cobalt, .amber], id: \.self) { swatch($0) }
                }
            } else {
                Text(tr(editor.kind == .blur ? "redact.radius" : "redact.block")).font(.system(size: 12)).foregroundStyle(Theme.text2)
                ValueSlider(title: tr("redact.block"), value: editor.strength, range: editor.kind.strengthRange, width: 90, change: editor.setStrength) {
                    if $0 { editor.beginGesture() } else { editor.endGesture() }
                }
            }
            line
            if !editor.selection.isEmpty {
                IconButton(title: tr("editor.delete"), symbol: "trash") { editor.deleteSelection() }
            }
            Button { editor.redactAutomatically() } label: { Label(tr("redact.smart"), systemImage: "wand.and.stars") }
                .buttonStyle(CropenButtonStyle(kind: .soft))
                .disabled(editor.scan == .running)
                .help(tr("redact.smart.help") + "  R")
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .floating()
        .padding(24)
        .fixedSize()
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 18) }

    private func swatch(_ color: InkColor) -> some View {
        Button { editor.setColor(color) } label: {
            Circle().fill(Color(cgColor: color.cgColor)).overlay(Circle().strokeBorder(Theme.hairline)).frame(width: 16, height: 16)
                .padding(3)
                .overlay { if editor.color == color { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "#%02X%02X%02X", Int(color.red * 255), Int(color.green * 255), Int(color.blue * 255)))
        .accessibilityAddTraits(editor.color == color ? .isSelected : [])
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
                if let image = editor.capture?.image { Text(verbatim: "\(image.width) × \(image.height) px").font(Theme.number) }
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
