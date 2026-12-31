import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, Sendable { case system, en, zhHans = "zh-Hans" }
public enum AppAppearance: String, CaseIterable, Sendable { case system, light, dark }
public enum MenuBarIcon: String, CaseIterable, Sendable { case crop, pen, letter }
public enum WindowBackdrop: String, CaseIterable, Sendable { case wallpaper, transparent, solid, trimmed }
public enum AfterCapture: String, CaseIterable, Sendable { case overlay, edit, copy, save, pin }
public enum ScreenSide: String, CaseIterable, Sendable { case left, right }
public enum ImageFormat: String, CaseIterable, Sendable { case png, jpeg, auto }
public enum CopyMode: String, CaseIterable, Sendable { case fileAndImage, image }
public enum EscapeAction: String, CaseIterable, Sendable { case close, copy, save }
public enum TextLanguage: String, CaseIterable, Sendable { case automatic, chinese, english }

/// How long screenshots stay in the history, in days.
public enum Retention: Int, CaseIterable, Sendable { case never = 0, day = 1, threeDays = 3, week = 7, month = 30 }

/// Everything that can be started from the menu bar or with a global shortcut.
public enum AppAction: String, CaseIterable, Codable, Sendable { case allInOne, area, window, fullscreen, repeatArea, scrolling, text, timer, clipboard, pinClipboard, history, restoreLast }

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
    /// Never empty, so that no screenshot goes unnoticed.
    public var afterCapture: Set<AfterCapture> { didSet { save(afterCapture.map(\.rawValue).sorted(), "afterCapture") } }
    /// Saving was turned on in place of Quick Access, so it goes off again when Quick Access returns.
    private var savesInsteadOfOverlay: Bool { didSet { save(savesInsteadOfOverlay, "savesInsteadOfOverlay") } }

    /// Without Quick Access, screenshots are saved to the folder.
    public var showsOverlay: Bool {
        get { afterCapture.contains(.overlay) }
        set {
            guard newValue != showsOverlay else { return }
            var actions = afterCapture
            if newValue {
                actions.insert(.overlay)
                if savesInsteadOfOverlay { actions.remove(.save) }
                savesInsteadOfOverlay = false
            } else {
                actions.remove(.overlay)
                savesInsteadOfOverlay = actions.insert(.save).inserted
            }
            afterCapture = actions
        }
    }

    public func toggle(_ action: AfterCapture) {
        if action == .overlay { return showsOverlay.toggle() }
        // Chosen by hand from now on.
        if action == .save { savesInsteadOfOverlay = false }
        let actions = afterCapture.symmetricDifference([action])
        afterCapture = actions.isEmpty ? [.save] : actions
    }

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

    public var inkColor: InkColor { didSet { save(try? JSONEncoder().encode(inkColor), "inkColor") } }
    public var highlightColor: InkColor { didSet { save(try? JSONEncoder().encode(highlightColor), "highlightColor") } }
    /// In points.
    public var inkWidth: Double { didSet { save(inkWidth, "inkWidth") } }
    public var textSize: Double { didSet { save(textSize, "textSize") } }
    public var textPlate: Bool { didSet { save(textPlate, "textPlate") } }
    public var fillsShapes: Bool { didSet { save(fillsShapes, "fillsShapes") } }
    /// In points. 0 makes square corners.
    public var shapeRadius: Double { didSet { save(shapeRadius, "shapeRadius") } }
    public var inkShadow: Bool { didSet { save(inkShadow, "inkShadow") } }
    public var growsCanvas: Bool { didSet { save(growsCanvas, "growsCanvas") } }
    public var backdropPresets: [Backdrop] { didSet { save(try? JSONEncoder().encode(backdropPresets), "backdropPresets") } }
    /// Applied to every new screenshot.
    public var defaultBackdrop: Backdrop? { didSet { save(defaultBackdrop.flatMap { try? JSONEncoder().encode($0) }, "defaultBackdrop") } }
    public var escapeAction: EscapeAction { didSet { save(escapeAction.rawValue, "escapeAction") } }

    public var overlaySide: ScreenSide { didSet { save(overlaySide.rawValue, "overlaySide") } }
    /// The width of a thumbnail in points.
    public var overlayWidth: Double { didSet { save(overlayWidth, "overlayWidth") } }
    public var overlayFollowsPointer: Bool { didSet { save(overlayFollowsPointer, "overlayFollowsPointer") } }
    /// In seconds. 0 keeps thumbnails until they are closed.
    public var overlayTimeout: Int { didSet { save(overlayTimeout, "overlayTimeout") } }
    public var overlaySavesOnTimeout: Bool { didSet { save(overlaySavesOnTimeout, "overlaySavesOnTimeout") } }
    public var overlayClosesAfterDrag: Bool { didSet { save(overlayClosesAfterDrag, "overlayClosesAfterDrag") } }
    public var pinRounded: Bool { didSet { save(pinRounded, "pinRounded") } }
    public var pinShadow: Bool { didSet { save(pinShadow, "pinShadow") } }
    public var pinBorder: Bool { didSet { save(pinBorder, "pinBorder") } }

    /// In seconds.
    public var timerDelay: Int { didSet { save(timerDelay, "timerDelay") } }
    /// In pixels.
    public var scrollMaxHeight: Int { didSet { save(scrollMaxHeight, "scrollMaxHeight") } }
    /// The part of the area to move at a time, from 0 to 1.
    public var scrollSpeed: Double { didSet { save(scrollSpeed, "scrollSpeed") } }
    public var scrollReversed: Bool { didSet { save(scrollReversed, "scrollReversed") } }
    public var textLanguage: TextLanguage { didSet { save(textLanguage.rawValue, "textLanguage") } }
    public var keepsLineBreaks: Bool { didSet { save(keepsLineBreaks, "keepsLineBreaks") } }
    public var detectsLinks: Bool { didSet { save(detectsLinks, "detectsLinks") } }

    public var retention: Retention { didSet { save(retention.rawValue, "retention") } }
    /// Burns redactions into the images of the history, so that what they cover is not kept.
    public var historyRedactedOnly: Bool { didSet { save(historyRedactedOnly, "historyRedactedOnly") } }

    public var imageFormat: ImageFormat { didSet { save(imageFormat.rawValue, "imageFormat") } }
    public var savesAt1x: Bool { didSet { save(savesAt1x, "savesAt1x") } }
    public var addsScaleSuffix: Bool { didSet { save(addsScaleSuffix, "addsScaleSuffix") } }
    public var convertsToSRGB: Bool { didSet { save(convertsToSRGB, "convertsToSRGB") } }
    public var copyMode: CopyMode { didSet { save(copyMode.rawValue, "copyMode") } }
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
            .allInOne: KeyCombo(keyCode: 18, modifiers: controlShift), // 1
            .text: KeyCombo(keyCode: 19, modifiers: controlShift), // 2
            .scrolling: KeyCombo(keyCode: 22, modifiers: controlShift), // 6
            .history: KeyCombo(keyCode: 4, modifiers: controlShift), // H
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
        let after = Set((defaults.stringArray(forKey: "afterCapture") ?? []).compactMap(AfterCapture.init))
        afterCapture = after.isEmpty ? [.overlay] : after
        savesInsteadOfOverlay = defaults.bool(forKey: "savesInsteadOfOverlay")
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
        func decoded<T: Decodable>(_ key: String, _ type: T.Type) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) } }
        inkColor = decoded("inkColor", InkColor.self) ?? .cobalt
        highlightColor = decoded("highlightColor", InkColor.self) ?? InkColor(hex: 0xFFD24A)
        inkWidth = number("inkWidth", 4, 1...20)
        textSize = number("textSize", 20, 10...96)
        textPlate = flag("textPlate", false)
        fillsShapes = flag("fillsShapes", false)
        shapeRadius = number("shapeRadius", 6, 0...40)
        inkShadow = flag("inkShadow", true)
        growsCanvas = flag("growsCanvas", true)
        backdropPresets = decoded("backdropPresets", [Backdrop].self) ?? []
        defaultBackdrop = decoded("defaultBackdrop", Backdrop.self)
        escapeAction = value("escapeAction", .close)
        overlaySide = value("overlaySide", .left)
        overlayWidth = number("overlayWidth", 216, 160...320)
        overlayFollowsPointer = flag("overlayFollowsPointer", true)
        overlayTimeout = defaults.integer(forKey: "overlayTimeout")
        overlaySavesOnTimeout = flag("overlaySavesOnTimeout", false)
        overlayClosesAfterDrag = flag("overlayClosesAfterDrag", true)
        pinRounded = flag("pinRounded", true)
        pinShadow = flag("pinShadow", true)
        pinBorder = flag("pinBorder", true)
        timerDelay = Int(number("timerDelay", 5, 1...60))
        scrollMaxHeight = Int(number("scrollMaxHeight", 20_000, 2_000...60_000))
        scrollSpeed = number("scrollSpeed", 0.5, 0.2...0.8)
        scrollReversed = flag("scrollReversed", false)
        textLanguage = value("textLanguage", .automatic)
        keepsLineBreaks = flag("keepsLineBreaks", true)
        detectsLinks = flag("detectsLinks", true)
        retention = (defaults.object(forKey: "retention") as? Int).flatMap(Retention.init) ?? .week
        historyRedactedOnly = flag("historyRedactedOnly", false)
        imageFormat = value("imageFormat", .png)
        savesAt1x = flag("savesAt1x", false)
        addsScaleSuffix = flag("addsScaleSuffix", false)
        convertsToSRGB = flag("convertsToSRGB", false)
        copyMode = value("copyMode", .fileAndImage)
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

    public func owner(of combo: KeyCombo) -> AppAction? { shortcuts.first { $0.value == combo }?.key }
    public func restoreDefaultShortcuts() { shortcuts = Self.defaultShortcuts }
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
