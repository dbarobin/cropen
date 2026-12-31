import CropenCore

enum EditorTool: String, CaseIterable {
    case select, crop, arrow, line, rectangle, ellipse, text, step, highlighter, pen, spotlight, ruler, eyedropper, redact

    static let groups: [[EditorTool]] = [[.select, .crop], [.arrow, .line, .rectangle, .ellipse], [.text, .step, .highlighter, .pen, .spotlight], [.ruler, .eyedropper]]

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .crop: "crop"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .step: "1.circle"
        case .highlighter: "highlighter"
        case .pen: "scribble.variable"
        case .spotlight: "circle.dashed.rectangle"
        case .ruler: "ruler"
        case .eyedropper: "eyedropper"
        case .redact: "checkerboard.rectangle"
        }
    }

    /// Pressed alone. Redactions have a key for each kind.
    var key: String {
        switch self {
        case .select: "V"
        case .crop: "C"
        case .arrow: "A"
        case .line: "L"
        case .rectangle: "U"
        case .ellipse: "O"
        case .text: "T"
        case .step: "N"
        case .highlighter: "H"
        case .pen: "P"
        case .spotlight: "S"
        case .ruler: "G"
        case .eyedropper: "I"
        case .redact: ""
        }
    }

    @MainActor var title: String { tr("tool.\(rawValue)") }
    var hasColor: Bool { ![.select, .crop, .spotlight, .eyedropper, .redact].contains(self) }
    var hasWidth: Bool { hasColor && self != .text }
    var hasFill: Bool { self == .rectangle || self == .ellipse }
}

extension Annotation {
    /// The tool that makes this.
    var tool: EditorTool {
        switch shape {
        case .arrow: .arrow
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        case .text: .text
        case .step: .step
        case .highlight: .highlighter
        case .freehand: .pen
        case .spotlight: .spotlight
        case .ruler: .ruler
        }
    }
}
