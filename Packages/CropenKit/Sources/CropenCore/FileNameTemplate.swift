import Foundation

/// Turns a template such as `Cropen-%Y%m%d-%H%M%S` into a file name.
public enum FileNameTemplate {
    public static let standard = "Cropen-%Y%m%d-%H%M%S"

    /// What the editor of templates offers, in the order it shows them.
    public static let tokens = ["%Y", "%y", "%m", "%b", "%B", "%d", "%j", "%A", "%a", "%W", "%H", "%I", "%p", "%M", "%S", "%Q", "%t", "%n"]

    /// Date fields and the Unicode pattern of each.
    static let fields: [Character: String] = [
        "Y": "yyyy", "y": "yy", "m": "MM", "b": "MMM", "B": "MMMM", "d": "dd", "j": "DDD", "A": "EEEE", "a": "EEE",
        "W": "ww", "H": "HH", "I": "hh", "p": "a", "M": "mm", "S": "ss", "Q": "Q",
    ]

    public static func name(_ template: String, date: Date = .now, app: String? = nil, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        var result = ""
        var characters = template.makeIterator()
        while let character = characters.next() {
            guard character == "%" else { result.append(character); continue }
            guard let field = characters.next() else { result.append("%"); break }
            switch field {
            case "%": result.append("%")
            case "n": result += app ?? "Screen"
            case "t": result += timeCode(date, timeZone)
            default:
                guard let pattern = fields[field] else { result += "%\(field)"; continue }
                formatter.dateFormat = pattern
                result += formatter.string(from: date)
            }
        }
        return clean(result)
    }

    /// Four letters that sort in the order of the time of day.
    private static func timeCode(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        var number = ((parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)) * 5
        var letters: [Character] = []
        for _ in 0..<4 {
            letters.insert(Character(UnicodeScalar(UInt8(97 + number % 26))), at: 0)
            number /= 26
        }
        return String(letters)
    }

    private static func clean(_ name: String) -> String {
        let safe = name.map { "/:\\\0\n\r".contains($0) ? "-" : $0 }
        let trimmed = String(safe).trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file.
        let visible = String(trimmed.drop { $0 == "." }.prefix(200))
        return visible.isEmpty ? "Cropen" : visible
    }

    /// Adds a number when the name is taken, rather than replacing a file.
    public static func freeURL(in folder: URL, name: String, extension ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }) -> URL {
        var url = folder.appending(path: "\(name).\(ext)"), number = 2
        while exists(url) {
            url = folder.appending(path: "\(name) \(number).\(ext)")
            number += 1
        }
        return url
    }
}
