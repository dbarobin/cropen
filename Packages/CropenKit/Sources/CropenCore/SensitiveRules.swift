import Foundation

/// Finds personal data in recognized text. Recognition adds spaces and confuses letters, so the
/// rules rather hide too much: an extra redaction is easy to remove, a missed one is a leak.
public enum SensitiveRules {
    public struct Match: Equatable, Sendable {
        public let kind: SensitiveKind
        public let range: Range<String.Index>
    }

    /// - Parameter isCertain: whether the recognition was confident enough to trust check digits.
    public static func matches(in original: String, isCertain: Bool = true) -> [Match] {
        let text = narrowed(original)
        var found: [Match] = []
        func add(_ kind: SensitiveKind, _ pattern: Pattern, _ accept: (Substring) -> Bool = { _ in true }) {
            for range in pattern.ranges(in: text) where !found.contains(where: { $0.range.overlaps(range) }) && accept(text[range]) {
                found.append(Match(kind: kind, range: range))
            }
        }
        add(.secret, prefixed)
        add(.secret, webToken)
        add(.email, email)
        add(.secret, labelled) { !["true", "false", "null", "none"].contains($0.lowercased()) }
        add(.secret, longToken, isRandom)
        add(.bankCard, card) { text in
            let digits = text.compactMap(\.wholeNumberValue)
            return (13...19).contains(digits.count) && (passesLuhn(digits) || (!isCertain && digits.count == 16))
        }
        add(.phone, chinesePhone)
        add(.phone, internationalPhone) { (8...15).contains($0.filter(\.isNumber).count) }
        add(.phone, americanPhone)
        add(.ipAddress, ipv4)
        add(.ipAddress, ipv6, isIPv6)
        // Narrowing keeps the number of characters, so offsets carry over.
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }.map { match in
            let start = text.distance(from: text.startIndex, to: match.range.lowerBound), length = text.distance(from: match.range.lowerBound, to: match.range.upperBound)
            let from = original.index(original.startIndex, offsetBy: start)
            return Match(kind: match.kind, range: from..<original.index(from, offsetBy: length))
        }
    }

    /// Recognition of Chinese likes to answer with full-width punctuation, such as （ for (.
    private static func narrowed(_ text: String) -> String {
        String(text.map { character in
            guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first, (0xFF01...0xFF5E).contains(scalar.value),
                  let narrow = Unicode.Scalar(scalar.value - 0xFEE0) else { return character }
            return Character(narrow)
        })
    }

    /// The first word of a line when it looks like the rest of a secret that was wrapped.
    public static func continuation(in text: String) -> Range<String.Index>? {
        wrapped.ranges(in: text).first
    }

    // MARK: Patterns

    /// The last capture group is the part to hide, or the whole match when there is none.
    /// NSRegularExpression is immutable and safe to share, but not marked as such.
    struct Pattern: @unchecked Sendable {
        let expression: NSRegularExpression
        init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
            expression = try! NSRegularExpression(pattern: pattern, options: options)
        }
        func ranges(in text: String) -> [Range<String.Index>] {
            expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: $0.numberOfRanges - 1), in: text) }
        }
    }

    private static let prefixed = Pattern(
        #"(?<![A-Za-z0-9])(?:(?:sk|pk|rk)[-_][A-Za-z0-9_\-]{12,}|gh[pousr]_[A-Za-z0-9]{16,}|github_pat_\w{16,}|glpat-[\w\-]{12,}|xox[abeoprs]-[\w\-]{10,}|(?:AKIA|ASIA)[A-Z0-9]{12,}|AIza[\w\-]{24,}|ya29\.[\w\-]{16,}|npm_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{16,}|SG\.[\w\-.]{20,})[\w\]|]*"#, .caseInsensitive)
    private static let webToken = Pattern(#"eyJ[\w\-]{8,}\.[\w\-]{8,}(?:\.[\w\-]*)?"#)
    private static let labelled = Pattern(
        #"(?:ap[il1][ _\-]?key|access[ _\-]?key(?:[ _\-]?id)?|secret(?:[ _\-]?key)?|(?:access|auth|bearer|refresh)?[ _\-]?token|passw(?:or)?d|pwd|密码|密钥|口令|令牌)["']?\s*[:=]\s*(?:bearer\s+)?["']?([^\s"',;]{6,})"#, .caseInsensitive)
    private static let longToken = Pattern(#"(?<![\w/+\-])[\w+/\-]{32,}={0,2}(?![\w/+\-])"#)
    private static let wrapped = Pattern(#"^\s*([\w+/\-.]{8,}={0,2})"#)
    private static let email = Pattern(#"[A-Z0-9._%+\-]+ ?@ ?[A-Z0-9](?:[A-Z0-9\-]*\.)+ ?[A-Z]{2,}"#, .caseInsensitive)
    private static let card = Pattern(#"(?<![\d.])\d(?:[ \-]?\d){12,18}(?![\d.])"#)
    private static let chinesePhone = Pattern(#"(?<![\d.])(?:\+?86[ \-]?)?1 ?[3-9] ?\d(?:[ \-]?\d){8}(?!\d)"#)
    private static let internationalPhone = Pattern(#"(?<![\w+])\+\d{1,3}(?:[ \-.]?\(?\d{1,4}\)?){2,5}(?!\d)"#)
    private static let americanPhone = Pattern(#"(?<!\d)(?:\(\d{3}\) ?|\d{3}[\-.])\d{3}[\-.]\d{4}(?!\d)"#)
    private static let ipv4 = Pattern(#"(?<![\d.])(?<![vV])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d) ?\. ?){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d]|\.\d)"#)
    private static let ipv6 = Pattern(#"(?<![\w:])[0-9A-FO]{0,4}(?::[0-9A-FO]{0,4}){2,7}(?![\w:])"#, .caseInsensitive)

    // MARK: Checks

    static func passesLuhn(_ digits: [Int]) -> Bool {
        let sum = digits.reversed().enumerated().reduce(0) { total, item in
            let value = item.offset % 2 == 1 ? item.element * 2 : item.element
            return total + (value > 9 ? value - 9 : value)
        }
        return sum % 10 == 0 && Set(digits).count > 1
    }

    private static func isRandom(_ text: Substring) -> Bool {
        text.contains(where: \.isUppercase) && text.contains(where: \.isLowercase) && text.filter(\.isNumber).count >= 3
    }

    private static func isIPv6(_ text: Substring) -> Bool {
        // Not a time such as 12:30:45, and not ::, which is common in code.
        guard text.filter({ $0 != ":" }).count >= 3 else { return false }
        var address = in6_addr()
        return inet_pton(AF_INET6, text.replacingOccurrences(of: "o", with: "0", options: .caseInsensitive), &address) == 1
    }
}
