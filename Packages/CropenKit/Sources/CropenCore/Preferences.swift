import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, Sendable { case system, en, zhHans = "zh-Hans" }
public enum AppAppearance: String, CaseIterable, Sendable { case system, light, dark }
public enum MenuBarIcon: String, CaseIterable, Sendable { case crop, pen, letter }
public enum WindowBackdrop: String, CaseIterable, Sendable { case wallpaper, transparent, solid, trimmed }
public enum AfterCapture: String, CaseIterable, Sendable { case edit, copy, save }

/// Everything that can be started from the menu bar or with a global shortcut.
public enum AppAction: String, CaseIterable, Codable, Sendable { case area, window, fullscreen, repeatArea, clipboard }

/// A global shortcut: a virtual key code and Carbon modifier flags.
public struct KeyCombo: Codable, Hashable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// The area last captured, kept per display so that it is never applied to another one.
public struct SavedArea: Codable, Equatable, Sendable {
    public let display: UInt32
    public let rect: CGRect
    public init(display: UInt32, rect: CGRect) {
        self.display = display
        self.rect = rect
    }
}

@MainActor @Observable
public final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults

    public var language: AppLanguage { didSet { save(language.rawValue, "language") } }
    public var appearance: AppAppearance { didSet { save(appearance.rawValue, "appearance") } }
    public var menuBarIcon: MenuBarIcon { didSet { save(menuBarIcon.rawValue, "menuBarIcon") } }
    public var showsMenuBarIcon: Bool { didSet { save(showsMenuBarIcon, "showsMenuBarIcon") } }
    public var showsDockIcon: Bool { didSet { save(showsDockIcon, "showsDockIcon") } }
    public var playsSound: Bool { didSet { save(playsSound, "playsSound") } }
    public var afterCapture: Set<AfterCapture> { didSet { save(afterCapture.map(\.rawValue).sorted(), "afterCapture") } }

    public var freezesScreen: Bool { didSet { save(freezesScreen, "freezesScreen") } }
    public var showsMagnifier: Bool { didSet { save(showsMagnifier, "showsMagnifier") } }
    public var showsCursor: Bool { didSet { save(showsCursor, "showsCursor") } }
    public var lastArea: SavedArea? { didSet { save(try? JSONEncoder().encode(lastArea), "lastArea") } }

    public var windowBackdrop: WindowBackdrop { didSet { save(windowBackdrop.rawValue, "windowBackdrop") } }
    /// In points.
    public var windowPadding: Double { didSet { save(windowPadding, "windowPadding") } }
    public var windowShadow: Bool { didSet { save(windowShadow, "windowShadow") } }

    public var redactionKind: RedactionKind { didSet { save(redactionKind.rawValue, "redactionKind") } }
    /// In points, so that a screenshot of any display gets the same look.
    public var pixelateBlock: Double { didSet { save(pixelateBlock, "pixelateBlock") } }
    public var blurRadius: Double { didSet { save(blurRadius, "blurRadius") } }

    public var folder: URL { didSet { save(folder.path(percentEncoded: false), "folder") } }
    public var fileNameTemplate: String { didSet { save(fileNameTemplate, "fileNameTemplate") } }
    public private(set) var shortcuts: [AppAction: KeyCombo] {
        didSet { save(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })), "shortcuts") }
    }

    public var captureCount: Int { didSet { save(captureCount, "captureCount") } }
    public var redactionCount: Int { didSet { save(redactionCount, "redactionCount") } }
    /// The build whose text recognition models macOS has prepared.
    public var preparedBuild: String { didSet { save(preparedBuild, "preparedBuild") } }
    public var hasLaunched: Bool { didSet { save(hasLaunched, "hasLaunched") } }

    /// Control-Shift with the digits macOS uses for its own screenshots.
    public static let defaultShortcuts: [AppAction: KeyCombo] = {
        let controlShift: UInt32 = 4096 | 512
        return [
            .fullscreen: KeyCombo(keyCode: 20, modifiers: controlShift), // 3
            .area: KeyCombo(keyCode: 21, modifiers: controlShift), // 4
            .window: KeyCombo(keyCode: 23, modifiers: controlShift), // 5
            .clipboard: KeyCombo(keyCode: 9, modifiers: controlShift), // V
        ]
    }()

    /// Not the desktop, because macOS asks for permission before an app may write there.
    public static let defaultFolder = URL.picturesDirectory.appending(path: "Cropen")

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap { T(rawValue: $0) } ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            min(max(defaults.object(forKey: key) as? Double ?? fallback, range.lowerBound), range.upperBound)
        }
        language = value("language", .system)
        appearance = value("appearance", .system)
        menuBarIcon = value("menuBarIcon", .crop)
        showsMenuBarIcon = flag("showsMenuBarIcon", true)
        showsDockIcon = flag("showsDockIcon", false)
        playsSound = flag("playsSound", true)
        afterCapture = defaults.stringArray(forKey: "afterCapture").map { Set($0.compactMap(AfterCapture.init)) } ?? [.edit]
        freezesScreen = flag("freezesScreen", true)
        showsMagnifier = flag("showsMagnifier", true)
        showsCursor = flag("showsCursor", false)
        lastArea = defaults.data(forKey: "lastArea").flatMap { try? JSONDecoder().decode(SavedArea.self, from: $0) }
        windowBackdrop = value("windowBackdrop", .transparent)
        windowPadding = number("windowPadding", 48, 0...160)
        windowShadow = flag("windowShadow", true)
        redactionKind = value("redactionKind", .pixelate)
        pixelateBlock = number("pixelateBlock", 10, RedactionKind.pixelate.strengthRange)
        blurRadius = number("blurRadius", 10, RedactionKind.blur.strengthRange)
        folder = defaults.string(forKey: "folder").map { URL(filePath: $0) } ?? Self.defaultFolder
        fileNameTemplate = defaults.string(forKey: "fileNameTemplate") ?? FileNameTemplate.standard
        shortcuts = defaults.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([String: KeyCombo].self, from: $0) }
            .map { Dictionary(uniqueKeysWithValues: $0.compactMap { key, combo in AppAction(rawValue: key).map { ($0, combo) } }) } ?? Self.defaultShortcuts
        captureCount = defaults.integer(forKey: "captureCount")
        redactionCount = defaults.integer(forKey: "redactionCount")
        preparedBuild = defaults.string(forKey: "preparedBuild") ?? ""
        hasLaunched = flag("hasLaunched", false)
    }

    private func save(_ value: Any?, _ key: String) { defaults.set(value, forKey: key) }

    public func setShortcut(_ combo: KeyCombo?, for action: AppAction) { shortcuts[action] = combo }

    /// The style for a new redaction, sized for a screenshot with this many pixels per point.
    public func style(_ kind: RedactionKind, scale: Double) -> Redaction.Style {
        switch kind {
        case .pixelate: .pixelate(block: (pixelateBlock * scale).rounded())
        case .blur: .blur(radius: (blurRadius * scale).rounded())
        case .blackout: .blackout(.black)
        }
    }
}
