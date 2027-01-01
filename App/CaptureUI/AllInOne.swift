import AppKit
import CropenCore
import SwiftUI

/// One bar with every way to take or open an image.
@MainActor
final class AllInOne {
    private var panel: FloatingPanel?
    private unowned let model: AppModel
    init(model: AppModel) { self.model = model }

    static let captures: [AppAction] = [.area, .window, .fullscreen, .scrolling, .text, .timer, .record]
    static let others: [AppAction] = [.repeatArea, .clipboard]

    func toggle() {
        if panel != nil { return close() }
        guard let screen = NSScreen.underPointer else { return }
        let host = PanelHost(rootView: AllInOneView(model: model) { [weak self] in self?.choose($0) } open: { [weak self] in
            self?.close()
            self?.model.chooseFile()
        })
        let size = host.fittingSize
        let panel = FloatingPanel(NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + screen.visibleFrame.height * 0.16, width: size.width, height: size.height))
        panel.contentView = host
        panel.takesKeys = true
        panel.onKey = { [weak self] event in
            if event.keyCode == 53 { self?.close(); return true }
            guard let number = event.charactersIgnoringModifiers.flatMap(Int.init), Self.captures.indices.contains(number - 1) else { return false }
            self?.choose(Self.captures[number - 1])
            return true
        }
        panel.alphaValue = 0
        self.panel = panel
        #if DEBUG
        if Script.isRunning { panel.alphaValue = 1; panel.orderBack(nil); return }
        #endif
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    private func choose(_ action: AppAction) {
        close()
        model.perform(action)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    #if DEBUG
    var windowNumber: Int? { panel?.windowNumber }
    #endif
}

struct AllInOneView: View {
    let model: AppModel
    let choose: (AppAction) -> Void, open: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(AllInOne.captures.enumerated()), id: \.element) { index, action in
                BarButton(title: tr("bar.\(action.rawValue)"), symbol: action.symbol, key: "\(index + 1)") { choose(action) }
            }
            line
            if model.preferences.lastArea != nil { BarButton(title: tr("bar.repeatArea"), symbol: AppAction.repeatArea.symbol) { choose(.repeatArea) } }
            BarButton(title: tr("bar.clipboard"), symbol: AppAction.clipboard.symbol) { choose(.clipboard) }
            BarButton(title: tr("bar.open"), symbol: "folder", action: open)
            line
            VStack(spacing: 5) {
                SegmentedControl(items: [3, 5, 10].map { ($0, "\($0)") }, selection: model.preferences.timerDelay) { model.preferences.timerDelay = $0 }
                Text(tr("bar.delay")).font(.system(size: 11)).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, 8)
        }
        .padding(8)
        .floating(cornerRadius: 18)
        .padding(28)
        .fixedSize()
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 40).padding(.horizontal, 5) }
}

private struct BarButton: View {
    let title: String, symbol: String
    var key: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(height: 26).foregroundStyle(isHovered ? Theme.accent : Theme.text)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).foregroundStyle(isHovered ? Theme.accent : Theme.text2)
            }
            .frame(minWidth: 62)
            .padding(.horizontal, 5)
            .frame(height: 58)
            .background(isHovered ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(alignment: .topTrailing) { if let key { Text(verbatim: key).font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text3).padding(5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

/// Counts down in the middle of the area. A click cancels.
@MainActor
enum Countdown {
    /// `false` when cancelled.
    static func run(_ seconds: Int, in area: CGRect, on screen: NSScreen) async -> Bool {
        let state = CountdownState(seconds)
        let side: CGFloat = 168, center = CGPoint(x: screen.frame.minX + area.midX, y: screen.frame.maxY - area.midY)
        let panel = FloatingPanel(NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        panel.contentView = PanelHost(rootView: CountdownView(state: state))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        for remaining in stride(from: seconds, to: 0, by: -1) {
            state.remaining = remaining
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                if state.isCancelled { return false }
            }
        }
        return true
    }
}

@MainActor @Observable
final class CountdownState {
    let total: Int
    var remaining: Int
    var isCancelled = false
    init(_ total: Int) { self.total = total; remaining = total }
}

private struct CountdownView: View {
    let state: CountdownState

    var body: some View {
        Button { state.isCancelled = true } label: {
            ZStack {
                Circle().stroke(Theme.trough, lineWidth: 5)
                Circle().trim(from: 0, to: Double(state.remaining - 1) / Double(state.total)).stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: state.remaining)
                VStack(spacing: 0) {
                    Text(verbatim: "\(state.remaining)").font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.text).contentTransition(.numericText(countsDown: true))
                    Text(tr("timer.cancel")).font(.system(size: 10.5)).foregroundStyle(Theme.text2)
                }
            }
            .padding(9)
            .frame(width: 120, height: 120)
            .floating(cornerRadius: 60)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(24)
        .accessibilityLabel(tr("timer.cancel"))
    }
}
