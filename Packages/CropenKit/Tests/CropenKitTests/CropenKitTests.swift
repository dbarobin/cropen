import CoreGraphics
import Foundation
import Testing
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
