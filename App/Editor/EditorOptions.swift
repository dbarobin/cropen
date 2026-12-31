import CropenCore
import SwiftUI

/// The options of the current tool or selection, floating above the bottom of the canvas.
struct EditorOptions: View {
    let editor: EditorModel

    var body: some View {
        Group {
            if editor.showsBackdrop { BackdropOptions(editor: editor) } else {
                HStack(spacing: 10) { content }.padding(.horizontal, 10).frame(height: 44)
            }
        }
        .buttonStyle(CropenButtonStyle())
        .floating()
        .padding(24)
        .fixedSize()
    }

    @ViewBuilder private var content: some View {
        if editor.tool == .crop { crop }
        else if editor.showsRedactionOptions { redaction }
        else if editor.tool == .eyedropper { eyedropper }
        else if let tool = editor.inkTool { ink(tool) }
        if editor.tool != .crop, !editor.selection.isEmpty {
            IconButton(title: tr("editor.delete"), symbol: "trash") { editor.deleteSelection() }
        }
        if editor.tool == .redact || editor.tool == .select, editor.inkTool == nil {
            Button { editor.redactAutomatically() } label: { Label(tr("redact.smart"), systemImage: "wand.and.stars") }
                .buttonStyle(CropenButtonStyle(kind: .soft))
                .disabled(editor.scan == .running)
                .help(tr("redact.smart.help") + "  R")
        }
    }

    // MARK: Tools

    @ViewBuilder private var redaction: some View {
        SegmentedControl(items: RedactionKind.allCases.map { ($0, $0.title) }, selection: editor.kind) { editor.choose($0) }
        OptionsLine()
        if editor.kind == .blackout {
            Swatches(colors: [.black, .graphite, .white, .pine, .cobalt, .amber], selection: editor.color, choose: editor.setColor)
        } else {
            slider(tr(editor.kind == .blur ? "redact.radius" : "redact.block"), editor.strength, editor.kind.strengthRange, editor.setStrength)
        }
        OptionsLine()
    }

    private static let inks: [InkColor] = [.cobalt, .indigo, .pine, .emerald, .amber, .graphite, .white]
    private static let markers: [InkColor] = [InkColor(hex: 0xFFD24A), InkColor(hex: 0x9BE8B4), InkColor(hex: 0x9CD3FF), InkColor(hex: 0xC9BCFF)]

    @ViewBuilder private func ink(_ tool: EditorTool) -> some View {
        if tool == .spotlight { Text(tr("spotlight.hint")).font(.system(size: 12)).foregroundStyle(Theme.text2).padding(.horizontal, 4) }
        if tool.hasColor {
            Swatches(colors: tool == .highlighter ? Self.markers : Self.inks, selection: editor.inkColor, allowsAny: true, choose: editor.setInkColor)
            OptionsLine()
        }
        if tool.hasWidth { slider(tr(tool == .step ? "ink.size" : "ink.width"), editor.inkWidth, 1...20, editor.setInkWidth) }
        if tool == .text {
            slider(tr("ink.size"), editor.textSize, 10...96, editor.setTextSize)
            ToggleChip(title: tr("ink.plate"), isOn: editor.hasPlate, action: editor.setPlate)
        }
        if tool == .rectangle { slider(tr("ink.radius"), editor.shapeRadius, 0...40, editor.setShapeRadius) }
        if tool.hasFill { ToggleChip(title: tr("ink.fill"), isOn: editor.isFilled, action: editor.setFilled) }
        if tool.hasColor, tool != .highlighter { ToggleChip(title: tr("ink.shadow"), isOn: editor.hasShadow, action: editor.setShadow) }
    }

    @ViewBuilder private var crop: some View {
        Button(tr("crop.trim")) { editor.trim() }.help(tr("crop.trim.help"))
        Button(tr("crop.reset")) { editor.setCrop(nil) }.disabled(editor.document.crop == nil)
        ToggleChip(title: tr("crop.grow"), isOn: editor.growsCanvas, action: editor.setGrowsCanvas).help(tr("crop.grow.help"))
        OptionsLine()
        Button(tr("crop.done") + "  ↩") { editor.tool = .select }.buttonStyle(CropenButtonStyle(kind: .primary))
    }

    private var eyedropper: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(cgColor: (editor.picked ?? editor.preferences.inkColor).cgColor)).overlay(Circle().strokeBorder(Theme.hairline)).frame(width: 16, height: 16)
            Text(verbatim: (editor.picked ?? editor.preferences.inkColor).hex).font(Theme.number).foregroundStyle(Theme.text)
            Text(tr("eyedropper.hint")).font(.system(size: 12)).foregroundStyle(Theme.text2)
        }
        .padding(.horizontal, 4)
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ change: @escaping (Double) -> Void) -> some View {
        LabeledSlider(editor: editor, title: title, value: value, range: range, change: change)
    }
}

private struct OptionsLine: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 18) }
}

/// One drag of the slider is one step to undo.
private struct LabeledSlider: View {
    let editor: EditorModel, title: String, value: Double, range: ClosedRange<Double>
    var unit = "pt", width: CGFloat = 84
    let change: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize()
            ValueSlider(title: title, value: min(max(value, range.lowerBound), range.upperBound), range: range, unit: unit, width: width, change: change) {
                if $0 { editor.beginGesture() } else { editor.endGesture() }
            }
        }
    }
}

struct Swatches: View {
    let colors: [InkColor], selection: InkColor
    var allowsAny = false
    let choose: (InkColor) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(colors, id: \.self) { color in
                Button { choose(color) } label: {
                    Circle().fill(Color(cgColor: color.cgColor)).overlay(Circle().strokeBorder(Theme.hairline)).frame(width: 16, height: 16)
                        .padding(3)
                        .overlay { if selection == color { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) } }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.hex)
                .accessibilityAddTraits(selection == color ? .isSelected : [])
            }
            if allowsAny {
                ColorPicker(tr("ink.color"), selection: Binding(get: { selection.cgColor }, set: { color in
                    guard let parts = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, parts.count >= 3 else { return }
                    choose(InkColor(red: parts[0], green: parts[1], blue: parts[2]))
                }), supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .help(tr("ink.color"))
            }
        }
    }
}

/// Puts the image on a background.
private struct BackdropOptions: View {
    let editor: EditorModel
    private var backdrop: Backdrop? { editor.document.backdrop }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                tile(isSelected: backdrop == nil, label: tr("backdrop.none")) { Image(systemName: "slash.circle").font(.system(size: 13)).foregroundStyle(Theme.text2) } action: { editor.setBackdrop(nil) }
                tile(isSelected: backdrop?.fill == .wallpaper, label: tr("backdrop.wallpaper")) { Image(systemName: "photo").font(.system(size: 13)).foregroundStyle(Theme.text2) } action: { fill(.wallpaper) }
                ForEach(Backdrop.fills, id: \.self) { item in
                    tile(isSelected: backdrop?.fill == item, label: tr("backdrop.color")) { FillView(fill: item) } action: { fill(item) }
                }
                Spacer(minLength: 8)
                presets
            }
            if let backdrop {
                HStack(spacing: 12) {
                    LabeledSlider(editor: editor, title: tr("backdrop.padding"), value: backdrop.padding, range: 0...160, width: 70) { value in editor.changeBackdrop { $0.padding = value } }
                    LabeledSlider(editor: editor, title: tr("ink.radius"), value: backdrop.cornerRadius, range: 0...40, width: 60) { value in editor.changeBackdrop { $0.cornerRadius = value } }
                    LabeledSlider(editor: editor, title: tr("ink.shadow"), value: backdrop.shadow * 100, range: 0...100, unit: "%", width: 60) { value in editor.changeBackdrop { $0.shadow = value / 100 } }
                    ToggleChip(title: tr("backdrop.border"), isOn: backdrop.hasBorder) { on in editor.changeBackdrop { $0.hasBorder = on } }
                }
            }
        }
        .padding(12)
    }

    private func fill(_ fill: Backdrop.Fill) {
        if backdrop == nil { editor.setBackdrop(Backdrop(fill: fill)) } else { editor.changeBackdrop { $0.fill = fill } }
    }

    private var presets: some View {
        let preferences = editor.preferences
        return Menu {
            ForEach(Array(preferences.backdropPresets.enumerated()), id: \.offset) { index, preset in
                Button(tr("preset.name", index + 1)) { editor.setBackdrop(preset) }
            }
            if !preferences.backdropPresets.isEmpty { Divider() }
            Button(tr("preset.save")) { if let backdrop, !preferences.backdropPresets.contains(backdrop) { preferences.backdropPresets.append(backdrop) } }.disabled(backdrop == nil)
            if let backdrop, preferences.backdropPresets.contains(backdrop) { Button(tr("preset.remove")) { preferences.backdropPresets.removeAll { $0 == backdrop } } }
            Divider()
            Toggle(tr("preset.always"), isOn: Binding(get: { preferences.defaultBackdrop != nil && preferences.defaultBackdrop == backdrop }, set: { preferences.defaultBackdrop = $0 ? backdrop : nil }))
                .disabled(backdrop == nil && preferences.defaultBackdrop == nil)
        } label: { Text(tr("preset.title")) }
            .menuStyle(.borderlessButton)
            .fixedSize()
    }

    private func tile(isSelected: Bool, label: String, @ViewBuilder content: () -> some View, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: action) {
            content().frame(width: 30, height: 24).background(Theme.trough).clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? Theme.accent : Theme.hairline, lineWidth: isSelected ? 2 : 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct FillView: View {
    let fill: Backdrop.Fill
    var body: some View {
        switch fill {
        case .solid(let color): Color(cgColor: color.cgColor)
        case .gradient(let colors): LinearGradient(colors: colors.map { Color(cgColor: $0.cgColor) }, startPoint: .topLeading, endPoint: .bottomTrailing)
        case .wallpaper: Color.clear
        }
    }
}
