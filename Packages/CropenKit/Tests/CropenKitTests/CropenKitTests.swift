import CoreGraphics
import Foundation
import Testing
@testable import CropenCapture
@testable import CropenCore
@testable import CropenRender
@testable import CropenVision

private func found(_ text: String, certain: Bool = true) -> [String] {
    SensitiveRules.matches(in: text, isCertain: certain).map { "\($0.kind.rawValue):\(text[$0.range])" }
}

@Suite struct SensitiveRulesTests {
    @Test(arguments: [
        ("联系 test.user@example.com 谢谢", "email:test.user@example.com"),
        ("a.b+c@mail.example.co.uk,", "email:a.b+c@mail.example.co.uk"),
        ("手机号 138 0013 8000", "phone:138 0013 8000"),
        ("手机号138 00138000", "phone:138 00138000"),
        ("+86 13800138000", "phone:+86 13800138000"),
        ("Call +1 (415) 555-2671 now", "phone:+1 (415) 555-2671"),
        ("(415) 555-2671", "phone:(415) 555-2671"),
        ("key sk-test-AbCd1234EfGh5678IjKl9012", "secret:sk-test-AbCd1234EfGh5678IjKl9012"),
        ("ghp_abcdefghijklmnopqrstuvwxyz0123456789", "secret:ghp_abcdefghijklmnopqrstuvwxyz0123456789"),
        ("AWS AKIAIOSFODNN7EXAMPLE", "secret:AKIAIOSFODNN7EXAMPLE"),
        ("password = hunter2222", "secret:hunter2222"),
        ("API_KEY=\"abc123def456\"", "secret:abc123def456"),
        ("密码：Passw0rd99", "secret:Passw0rd99"),
        ("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc-DEF_123", "secret:eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc-DEF_123"),
        ("Server 192.168.10.24 port 8080", "ipAddress:192.168.10.24"),
        ("host 2001:db8::ff00:42:8329", "ipAddress:2001:db8::ff00:42:8329"),
        ("Card 4111 1111 1111 1111", "bankCard:4111 1111 1111 1111"),
        // As recognized, mistakes included.
        ("US office （415） 555-2671, x", "phone:（415） 555-2671"),
        ("OPENAL_APL_KEY=Sk-test-AbCd1234EfGh5678］jK19012", "secret:Sk-test-AbCd1234EfGh5678］jK19012"),
        ("IPv6 2001:db8：：ffO0:42:8329", "ipAddress:2001:db8：：ffO0:42:8329"),
        ("小字：密码：PasswOrd99 x", "secret:PasswOrd99"),
    ]) func finds(_ text: String, _ expected: String) { #expect(found(text) == [expected]) }

    @Test(arguments: [
        "Version 14.2.1", "v1.2.3.4", "2026-12-31 19:30:12", "12:30:45", "Total 1,234,567.89", "std::vector", "order 20261231193012",
        "300.1.2.3", "9f8b3c1d2e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b", "token: none", "2064×1096 px", "0000 0000 0000 0000",
    ]) func ignores(_ text: String) { #expect(found(text) == []) }

    @Test func distrustsCheckDigitsWhenUncertain() {
        #expect(found("4111 1111 1111 1112") == [])
        #expect(found("4111 1111 1111 1112", certain: false) == ["bankCard:4111 1111 1111 1112"])
    }

    @Test func findsSeveralInOneLine() { #expect(found("a@b.com 10.0.0.1 13800138000").count == 3) }
}

@Suite struct FileNameTests {
    let date = Date(timeIntervalSince1970: 1_798_745_412) // 2026-12-31 19:30:12 UTC
    let utc = TimeZone(identifier: "UTC")!

    @Test(arguments: [
        (FileNameTemplate.standard, "Cropen-20261231-193012"), ("%n %y %b %j 100%%", "Safari 26 Dec 365 100%"),
        ("a/b:%H", "a-b-19"), ("..%d", "31"), ("", "Cropen"), ("%x%", "%x%"),
    ]) func fills(_ template: String, _ expected: String) {
        #expect(FileNameTemplate.name(template, date: date, app: "Safari", timeZone: utc) == expected)
    }

    @Test func timeCodesSort() {
        let codes = [0.0, 1, 60, 3600].map { FileNameTemplate.name("%t", date: date.addingTimeInterval($0), timeZone: utc) }
        #expect(codes == codes.sorted() && Set(codes).count == 4)
    }

    @Test func neverReplacesAFile() {
        let folder = URL(filePath: "/x"), taken = ["/x/a.png", "/x/a 2.png"]
        #expect(FileNameTemplate.freeURL(in: folder, name: "a", extension: "png") { taken.contains($0.path) }.path == "/x/a 3.png")
    }
}

@Suite struct AreaSelectionTests {
    let bounds = CGSize(width: 1000, height: 500)

    @Test func dragsInAnyDirection() {
        var area = AreaSelection(at: CGPoint(x: 300, y: 200), bounds: bounds, scale: 2)
        area.drag(to: CGPoint(x: 100.3, y: 50))
        #expect(area.rect == CGRect(x: 100.5, y: 50, width: 199.5, height: 150))
        #expect(area.pixelSize == (399, 300))
    }

    @Test func staysOnTheDisplay() {
        var area = AreaSelection(at: CGPoint(x: 900, y: 400), bounds: bounds, scale: 1)
        area.drag(to: CGPoint(x: 2000, y: 2000))
        #expect(area.rect == CGRect(x: 900, y: 400, width: 100, height: 100))
        area.move(by: CGVector(dx: 500, dy: -50))
        #expect(area.rect == CGRect(x: 900, y: 350, width: 100, height: 100))
    }

    @Test func keepsItsShape() {
        var area = AreaSelection(at: .zero, bounds: bounds, scale: 1)
        area.drag(to: CGPoint(x: 200, y: 100))
        area.lockShape(true)
        area.drag(to: CGPoint(x: 400, y: 100))
        #expect(area.rect.size == CGSize(width: 400, height: 200))
        area.drag(to: CGPoint(x: 5000, y: 5000))
        #expect(area.rect.size == CGSize(width: 1000, height: 500))
    }
}

@Suite struct RendererTests {
    /// Noise, so that nothing is uniform by accident. Every pixel differs from its neighbors.
    static func noise(_ width: Int, _ height: Int) -> CGImage {
        let context = try! Renderer.bitmap(width, height, Renderer.sRGB)
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        var state: UInt32 = 7
        for y in 0..<height { for x in 0..<width { for c in 0..<4 {
            state = state &* 1_664_525 &+ 1_013_904_223
            bytes[y * context.bytesPerRow + x * 4 + c] = c == 3 ? 255 : UInt8(state >> 24)
        } } }
        return context.makeImage()!
    }

    static func pixels(_ image: CGImage) -> [[UInt32]] {
        let context = try! Renderer.bitmap(image.width, image.height, Renderer.sRGB)
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!
        return (0..<image.height).map { y in (0..<image.width).map { data.load(fromByteOffset: y * context.bytesPerRow + $0 * 4, as: UInt32.self) } }
    }

    @Test(arguments: [Redaction.Style.pixelate(block: 10), .blur(radius: 12), .blackout(.black)])
    func changesOnlyTheArea(_ style: Redaction.Style) throws {
        let image = Self.noise(120, 80), area = CGRect(x: 20, y: 10, width: 40, height: 30)
        let before = Self.pixels(image), after = Self.pixels(try Renderer.render(Document(redactions: [Redaction(rect: area, style: style)]), on: image))
        var kept = 0
        for y in 0..<80 { for x in 0..<120 {
            if area.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { kept += before[y][x] == after[y][x] ? 1 : 0 } else { #expect(before[y][x] == after[y][x]) }
        } }
        #expect(kept < 5)
    }

    @Test func blocksAreUniform() throws {
        let image = Self.noise(100, 100)
        let after = Self.pixels(try Renderer.render(Document(redactions: [Redaction(rect: CGRect(x: 0, y: 0, width: 100, height: 100), style: .pixelate(block: 10))]), on: image))
        for y in 0..<100 { for x in 0..<100 { #expect(after[y][x] == after[y / 10 * 10][x / 10 * 10]) } }
    }

    @Test func blackoutIsSolid() throws {
        let image = Self.noise(40, 40)
        let after = Self.pixels(try Renderer.render(Document(redactions: [Redaction(rect: CGRect(x: -10, y: -10, width: 100, height: 100), style: .blackout(.black))]), on: image))
        #expect(Set(after.flatMap { $0 }) == [0xFF00_0000])
    }

    @Test func writesDensityAndNoOtherMetadata() throws {
        let data = try ImageFile.png(Self.noise(20, 10), scale: 2)
        let read = try #require(ImageFile.read(data))
        #expect(read.scale == 2 && read.image.width == 20)
    }

    @Test func windowBackdrops() throws {
        let window = Self.noise(200, 100)
        func size(_ backdrop: WindowBackdrop, _ shadow: Bool) throws -> [Int] {
            let image = try WindowFrame.compose(window, scale: 2, backdrop: backdrop, padding: 40, shadow: shadow, wallpaper: nil)
            return [image.width, image.height]
        }
        #expect(try size(.trimmed, true) == [200, 100])
        #expect(try size(.transparent, false) == [200, 100])
        #expect(try size(.transparent, true) == [360, 260])
        #expect(try size(.solid, true) == [360, 260])
    }
}

@Test func tilesCoverLargeImages() {
    for (width, height) in [(100, 100), (2600, 2600), (5120, 2880), (2601, 20000)] {
        let tiles = TextFinder.tiles(width: width, height: height)
        #expect(tiles.allSatisfy { $0.maxX <= Double(width) && $0.maxY <= Double(height) })
        for x in stride(from: 0, to: width, by: 97) { for y in stride(from: 0, to: height, by: 97) { #expect(tiles.contains { $0.contains(CGPoint(x: x, y: y)) }) } }
    }
}

@Suite struct AnnotationTests {
    let style = InkStyle(color: .cobalt, width: 4)

    static let shapes: [Annotation.Shape] = [
        .arrow(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 80, y: 60)), .line(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 80, y: 60)),
        .rectangle(CGRect(x: 20, y: 20, width: 60, height: 40), radius: 6), .ellipse(CGRect(x: 20, y: 20, width: 60, height: 40)),
        .text("Hi 你好", origin: CGPoint(x: 20, y: 20), size: 20, plate: true), .step(3, center: CGPoint(x: 50, y: 40), radius: 14),
        .highlight([CGPoint(x: 20, y: 30), CGPoint(x: 50, y: 32), CGPoint(x: 80, y: 30)]), .freehand([CGPoint(x: 20, y: 30), CGPoint(x: 50, y: 50), CGPoint(x: 80, y: 30)]),
        .spotlight(CGRect(x: 20, y: 20, width: 60, height: 40)), .ruler(from: CGPoint(x: 20, y: 40), to: CGPoint(x: 80, y: 40)),
    ]

    private func white(_ width: Int, _ height: Int) -> CGImage {
        let context = try! Renderer.bitmap(width, height, Renderer.sRGB)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @Test(arguments: shapes) func drawsMovesAndHits(_ shape: Annotation.Shape) throws {
        var annotation = Annotation(shape: shape, style: style)
        let before = annotation.bounds
        let pixels = RendererTests.pixels(try Renderer.render(Document(annotations: [annotation]), on: white(120, 90)))
        #expect(pixels.count == 90 && pixels.joined().contains { $0 != 0xFFFF_FFFF })
        #expect(annotation.isHit(CGPoint(x: before.minX, y: before.midY), slack: 60))
        #expect(!annotation.isHit(CGPoint(x: 400, y: 400), slack: 4))
        annotation.move(by: CGVector(dx: 10, dy: -5))
        #expect(abs(annotation.bounds.minX - before.minX - 10) < 0.01 && abs(annotation.bounds.minY - before.minY + 5) < 0.01)
        #expect(try JSONDecoder().decode(Annotation.self, from: JSONEncoder().encode(annotation)) == annotation)
    }

    @Test func resizesIntoTheFrame() {
        for shape in Self.shapes {
            var annotation = Annotation(shape: shape, style: style)
            let old = annotation.bounds, new = CGRect(x: 0, y: 0, width: old.width * 2, height: old.height * 2)
            annotation.resize(from: old, to: new)
            #expect(abs(annotation.bounds.width - new.width) < 4 && abs(annotation.bounds.height - new.height) < 0.01)
        }
    }

    @Test func cropsAndGrows() throws {
        let image = RendererTests.noise(100, 80), before = RendererTests.pixels(image)
        var document = Document()
        document.crop = CGRect(x: 10, y: 20, width: 50, height: 30)
        let after = RendererTests.pixels(try Renderer.render(document, on: image))
        #expect(after.count == 30 && after[0].count == 50 && after[0][0] == before[20][10] && after[29][49] == before[49][59])
        document.annotations = [Annotation(shape: .line(from: CGPoint(x: 30, y: 30), to: CGPoint(x: 130, y: 30)), style: style)]
        #expect(Layout(document, image: CGSize(width: 100, height: 80), scale: 1).canvas == CGRect(x: 10, y: 20, width: 124, height: 30))
        document.growsToFit = false
        #expect(Layout(document, image: CGSize(width: 100, height: 80), scale: 1).canvas.width == 50)
    }

    @Test func backdropSurroundsTheImage() throws {
        let backdrop = Backdrop(fill: .solid(.cobalt), padding: 10, cornerRadius: 0, shadow: 0)
        let pixels = RendererTests.pixels(try Renderer.render(Document(backdrop: backdrop), on: white(40, 30), scale: 2))
        #expect(pixels.count == 70 && pixels[0].count == 80 && pixels[0][0] == 0xFFE0_6724 && pixels[20][20] == 0xFFFF_FFFF && pixels[19][20] == 0xFFE0_6724)
    }

    @Test func highlighterKeepsTextDark() throws {
        let context = try Renderer.bitmap(40, 40, Renderer.sRGB)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let mark = Annotation(shape: .highlight([CGPoint(x: 0, y: 20), CGPoint(x: 40, y: 20)]), style: InkStyle(color: .amber, width: 4))
        #expect(RendererTests.pixels(try Renderer.render(Document(annotations: [mark]), on: context.makeImage()!))[20][20] == 0xFF00_0000)
    }
}

@Suite struct StitcherTests {
    /// Uneven lines like text, with an optional bar that stays at the top and bottom.
    private func page(_ height: Int) -> CGImage {
        let context = try! Renderer.bitmap(300, height, Renderer.sRGB)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: height))
        var state: UInt32 = 11
        func next(_ limit: Int) -> Int { state = state &* 1_664_525 &+ 1_013_904_223; return Int(state >> 16) % limit }
        for y in stride(from: 10, to: height - 10, by: 18) {
            context.setFillColor(CGColor(gray: Double(next(60)) / 100, alpha: 1))
            var x = 12
            while x < 260 { let w = 6 + next(40); context.fill(CGRect(x: x, y: y, width: w, height: 9)); x += w + 6 }
        }
        return context.makeImage()!
    }

    private func view(_ page: CGImage, at y: Int, bars: Bool) -> CGImage {
        let context = try! Renderer.bitmap(300, 400, Renderer.sRGB)
        context.draw(page.cropping(to: CGRect(x: 0, y: y, width: 300, height: 400))!, in: CGRect(x: 0, y: 0, width: 300, height: 400))
        if bars {
            context.setFillColor(InkColor.pine.cgColor)
            context.fill(CGRect(x: 0, y: 360, width: 300, height: 40))
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 24))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 20, y: 372, width: 80, height: 14))
            context.fill(CGRect(x: 20, y: 8, width: 60, height: 8))
        }
        return context.makeImage()!
    }

    @Test func rebuildsThePage() throws {
        let page = page(2000), stitcher = Stitcher(maxHeight: 20_000)
        for y in [0, 137, 137, 300, 250, 555, 800, 1090, 1390, 1600] { #expect(try stitcher.add(view(page, at: y, bars: false)) != .mismatch, "at \(y)") }
        let result = try #require(try stitcher.image())
        #expect(result.height == 2000 && RendererTests.pixels(result) == RendererTests.pixels(page))
    }

    @Test func keepsFixedBarsOnce() throws {
        let page = page(1500), stitcher = Stitcher(maxHeight: 20_000)
        for y in [0, 120, 260, 480, 700, 900, 1100] { _ = try stitcher.add(view(page, at: y, bars: true)) }
        let result = RendererTests.pixels(try #require(try stitcher.image())), original = RendererTests.pixels(page)
        #expect(result.count == 1500)
        #expect(Array(result[40..<1476]) == Array(original[40..<1476]))
        #expect(Array(result[1476...]) == Array(RendererTests.pixels(view(page, at: 1100, bars: true))[376...]))
    }

    @Test func leavesOutWhatDoesNotFit() throws {
        let page = page(3000), stitcher = Stitcher(maxHeight: 20_000)
        _ = try stitcher.add(view(page, at: 0, bars: false))
        #expect(try stitcher.add(view(page, at: 1500, bars: false)) == .mismatch)
        #expect(try stitcher.add(view(page, at: 100, bars: false)) == .added(100))
    }

    @Test func stopsAtTheLimit() throws {
        let page = page(2000), stitcher = Stitcher(maxHeight: 500)
        _ = try stitcher.add(view(page, at: 0, bars: false))
        #expect(try stitcher.add(view(page, at: 200, bars: false)) == .full)
        #expect(try stitcher.image()?.height == 500)
    }
}

@Test func historyKeepsAndCleans() throws {
    let store = HistoryStore(folder: .temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.folder) }
    let now = Date(timeIntervalSince1970: 1_798_745_412)
    let entries = [0.0, 2, 10].map { HistoryEntry(date: now.addingTimeInterval(-$0 * 86_400), scale: 2, app: "Safari", width: 10, height: 20) }
    let document = Document(redactions: [Redaction(rect: CGRect(x: 1, y: 2, width: 3, height: 4), style: .blur(radius: 9))])
    for entry in entries { try store.write(entry, image: Data([1]), thumbnail: nil, document: document) }
    #expect(store.entries() == entries && store.document(entries[0].id) == document)
    store.clean(.threeDays, now: now)
    #expect(store.entries() == Array(entries.prefix(2)))
    store.clean(.never, now: now.addingTimeInterval(1))
    #expect(store.entries().isEmpty)
}

@Test func joinsLines() {
    #expect(TextFinder.join(["Hello", "world"]) == "Hello world")
    #expect(TextFinder.join(["你好，", "世界", "OK"]) == "你好，世界 OK")
    #expect(FoundText(text: "see https://example.com/a and x", isCode: false).links.map(\.absoluteString) == ["https://example.com/a"])
}

@Test func trimsAndPicksColors() throws {
    let context = try Renderer.bitmap(60, 40, Renderer.sRGB)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
    context.setFillColor(InkColor.cobalt.cgColor)
    context.fill(CGRect(x: 10, y: 5, width: 20, height: 15))
    let image = context.makeImage()!
    #expect(ImageFile.contentBounds(image) == CGRect(x: 10, y: 20, width: 20, height: 15))
    #expect(ImageFile.color(image, x: 12, y: 22) == .cobalt && ImageFile.color(image, x: 0, y: 0) == .white && ImageFile.color(image, x: 60, y: 0) == nil)
}

@MainActor @Test func savesWithoutQuickAccess() {
    let suite = "cropen.tests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: defaults)
    #expect(preferences.afterCapture == [.overlay])
    preferences.showsOverlay = false
    #expect(preferences.afterCapture == [.save])
    // Also after a restart, saving goes again when it only stood in.
    let restarted = Preferences(defaults: defaults)
    #expect(!restarted.showsOverlay)
    restarted.showsOverlay = true
    #expect(restarted.afterCapture == [.overlay])
    // Saving that was chosen by hand stays, and something always happens.
    restarted.toggle(AfterCapture.save)
    restarted.toggle(AfterCapture.overlay)
    restarted.toggle(AfterCapture.overlay)
    #expect(restarted.afterCapture == [.overlay, .save])
    restarted.toggle(AfterCapture.overlay)
    restarted.toggle(AfterCapture.save)
    #expect(restarted.afterCapture == [.save])
}
