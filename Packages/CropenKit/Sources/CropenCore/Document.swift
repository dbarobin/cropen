import CoreGraphics
import Foundation

/// Everything the editor can change. A value type, so undo only has to keep old values;
/// the screenshot itself is never modified. Geometry is in image pixels from the top left.
public struct Document: Equatable, Codable, Sendable {
    /// The part of the image to keep. It can be larger than the image. `nil` keeps all of it.
    public var crop: CGRect?
    /// Always below the annotations, and only over the image itself.
    public var redactions: [Redaction] = []
    public var annotations: [Annotation] = []
    public var backdrop: Backdrop?
    /// Whether annotations that reach over the edge make the image larger.
    public var growsToFit = true
    public init(redactions: [Redaction] = [], annotations: [Annotation] = [], backdrop: Backdrop? = nil) {
        self.redactions = redactions
        self.annotations = annotations
        self.backdrop = backdrop
    }
    public var isUntouched: Bool { crop == nil && redactions.isEmpty && annotations.isEmpty && backdrop == nil }
}

/// A drawing on top of the image. Sizes are in image pixels.
public struct Annotation: Identifiable, Equatable, Codable, Sendable {
    public enum Shape: Equatable, Codable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case line(from: CGPoint, to: CGPoint)
        case rectangle(CGRect, radius: Double)
        case ellipse(CGRect)
        case text(String, origin: CGPoint, size: Double, plate: Bool)
        case step(Int, center: CGPoint, radius: Double)
        case highlight([CGPoint])
        case freehand([CGPoint])
        case spotlight(CGRect)
        case ruler(from: CGPoint, to: CGPoint)
    }

    public let id: UUID
    public var shape: Shape
    public var style: InkStyle
    public init(id: UUID = UUID(), shape: Shape, style: InkStyle) {
        self.id = id
        self.shape = shape
        self.style = style
    }
}

public struct InkStyle: Equatable, Codable, Sendable {
    public var color: InkColor
    public var width: Double
    public var isFilled: Bool
    public var hasShadow: Bool
    public init(color: InkColor, width: Double, isFilled: Bool = false, hasShadow: Bool = false) {
        self.color = color
        self.width = width
        self.isFilled = isFilled
        self.hasShadow = hasShadow
    }
}

/// The background a screenshot is presented on. Sizes are in points.
public struct Backdrop: Hashable, Codable, Sendable {
    public enum Fill: Hashable, Codable, Sendable {
        case solid(InkColor)
        /// From the top left to the bottom right.
        case gradient([InkColor])
        case wallpaper
    }
    public var fill: Fill
    public var padding: Double
    public var cornerRadius: Double
    /// From 0 to 1.
    public var shadow: Double
    public var hasBorder: Bool
    public init(fill: Fill, padding: Double = 48, cornerRadius: Double = 12, shadow: Double = 0.5, hasBorder: Bool = false) {
        self.fill = fill
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.hasBorder = hasBorder
    }

    public static let fills: [Fill] = [
        .gradient([InkColor(hex: 0x8CC7BE), InkColor(hex: 0x2B6F78), InkColor(hex: 0x12333D)]),
        .gradient([InkColor(hex: 0xBFD6F2), InkColor(hex: 0x5C83CF), InkColor(hex: 0x2E3F8F)]),
        .gradient([InkColor(hex: 0xF6E3B4), InkColor(hex: 0xD9B25F), InkColor(hex: 0x5E7F6E)]),
        .gradient([InkColor(hex: 0xD6EBD3), InkColor(hex: 0x6FB48F), InkColor(hex: 0x1F5C58)]),
        .gradient([InkColor(hex: 0x4A5A62), InkColor(hex: 0x263238), InkColor(hex: 0x11181B)]),
        .solid(InkColor(hex: 0xF1EFE9)), .solid(InkColor(hex: 0xDDE5E3)), .solid(InkColor(hex: 0x1B2326)),
    ]
}

/// An area of the screenshot that is made unreadable. Exporting burns it into the pixels.
public struct Redaction: Identifiable, Equatable, Codable, Sendable {
    public enum Style: Equatable, Codable, Sendable {
        case pixelate(block: Double)
        case blur(radius: Double)
        case blackout(InkColor)

        public var kind: RedactionKind {
            switch self {
            case .pixelate: .pixelate
            case .blur: .blur
            case .blackout: .blackout
            }
        }
    }

    public enum Origin: Equatable, Codable, Sendable { case manual, detected(SensitiveKind) }

    public let id: UUID
    public var rect: CGRect
    public var style: Style
    public var origin: Origin

    public init(id: UUID = UUID(), rect: CGRect, style: Style, origin: Origin = .manual) {
        self.id = id
        self.rect = rect
        self.style = style
        self.origin = origin
    }
}

public enum RedactionKind: String, Codable, CaseIterable, Sendable {
    case pixelate, blur, blackout

    /// In points. Weaker settings can leave text that is possible to reconstruct.
    public var strengthRange: ClosedRange<Double> {
        switch self {
        case .pixelate: 6...40
        case .blur: 6...40
        case .blackout: 0...0
        }
    }
}

public enum SensitiveKind: String, Codable, CaseIterable, Sendable { case email, phone, secret, ipAddress, bankCard }

/// An sRGB color.
public struct InkColor: Hashable, Codable, Sendable {
    public var red, green, blue, alpha: Double
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
    public init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    /// Such as `#2467E0`.
    public var hex: String { String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded())) }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    public static let black = InkColor(hex: 0x000000)
    public static let graphite = InkColor(hex: 0x23292B)
    public static let white = InkColor(hex: 0xFFFFFF)
    public static let cobalt = InkColor(hex: 0x2467E0)
    public static let indigo = InkColor(hex: 0x4650C4)
    public static let amber = InkColor(hex: 0xE8A317)
    public static let emerald = InkColor(hex: 0x1C9A68)
    public static let pine = InkColor(hex: 0x0F6B6E)
}
