import CoreGraphics
import Foundation

/// Everything the editor can change. A value type, so undo only has to keep old values;
/// the screenshot itself is never modified. Geometry is in image pixels from the top left.
public struct Document: Equatable, Codable, Sendable {
    public var redactions: [Redaction] = []
    public init(redactions: [Redaction] = []) { self.redactions = redactions }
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
