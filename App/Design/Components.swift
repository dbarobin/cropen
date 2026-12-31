import CropenCore
import SwiftUI

// MARK: Surfaces

extension View {
    /// The raised surface that groups of settings sit on.
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(Theme.card, in: shape).clipShape(shape).overlay(shape.strokeBorder(Theme.hairline))
    }

    /// A translucent surface above the canvas or the screen.
    func floating(cornerRadius: CGFloat = 14) -> some View { modifier(Floating(cornerRadius: cornerRadius)) }
}

private struct Floating: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background { if isOpaque { shape.fill(Theme.elevated) } else { shape.fill(.regularMaterial).overlay(shape.fill(Theme.elevated.opacity(0.55))) } }
            .overlay(shape.strokeBorder(Theme.hairline))
            .compositingGroup()
            .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
    }
}

// MARK: Controls

struct CropenButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, soft }
    var kind = Kind.normal
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .labelStyle(CompactLabel())
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(kind == .primary ? Theme.onAccent : kind == .soft ? Theme.accent : Theme.text)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(kind == .primary ? Theme.accent : kind == .soft ? Theme.accentSoft : Theme.elevated, in: shape)
            .overlay { if kind == .normal { shape.strokeBorder(Theme.hairline) } }
            .overlay { if configuration.isPressed { shape.fill(.black.opacity(0.1)) } }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}

/// A square button with only a symbol.
struct IconButton: View {
    let title: String, symbol: String
    var isSelected = false
    var width: CGFloat = 32
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? Theme.accent : Theme.text2)
                .frame(width: width, height: 28)
                .background(isSelected ? Theme.accentSoft : isHovered ? Theme.trough : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A button that stays pressed.
struct ToggleChip: View {
    let title: String, isOn: Bool
    let action: (Bool) -> Void

    var body: some View {
        Button(title) { action(!isOn) }
            .buttonStyle(CropenButtonStyle(kind: isOn ? .soft : .normal))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.text3.opacity(0.45)))
                .frame(width: 36, height: 21)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                }
                .animation(.snappy(duration: 0.18), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct SegmentedControl<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    let selection: Value?
    let select: (Value) -> Void
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.value) { item in
                let isSelected = item.value == selection
                Button { select(item.value) } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? Theme.text : Theme.text2)
                        .padding(.horizontal, 11)
                        .frame(height: 22)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.raised)
                                    .shadow(color: .black.opacity(0.16), radius: 1.5, y: 0.5)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.trough, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.snappy(duration: 0.18), value: selection)
        .fixedSize()
    }
}

struct Badge: View {
    let text: String, symbol: String, color: Color

    var body: some View {
        HStack(spacing: 4) { Image(systemName: symbol).imageScale(.small); Text(text) }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

/// A slider in the accent color, with its value in digits of equal width.
struct ValueSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var unit = "pt"
    var width: CGFloat = 110
    /// Shown in place of the value.
    var text: String?
    let change: (Double) -> Void
    var editing: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { value }, set: { change($0.rounded()) }), in: range, onEditingChanged: editing) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
                .tint(Theme.accent)
                .frame(width: width)
            Text(verbatim: text ?? "\(Int(value.rounded())) \(unit)").font(Theme.number).foregroundStyle(Theme.text2).lineLimit(1).fixedSize().frame(minWidth: 48, alignment: .trailing)
        }
    }
}

// MARK: Settings

struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).padding(.leading, 4) }
            VStack(spacing: 0) { content }.card()
        }
    }
}

struct SettingsRow<Content: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.text)
                if let caption { Text(caption).font(.system(size: 11)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 16)
            content.labelsHidden().fixedSize()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

struct SettingsLine: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 16) }
}

struct SettingsToggle: View {
    let title: String
    var caption: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, caption: caption) { Toggle(title, isOn: $isOn).toggleStyle(SwitchStyle()) }
    }
}
