import Foundation

nonisolated struct VekolText {
    private let ids: [String: [Int64]]
    private let pad: Int64
    private let start: Int64
    private let end: Int64

    init(ids: [String: [Int64]]) throws {
        guard let pad = ids["_"]?.first, let start = ids["^"]?.first,
              let end = ids["$"]?.first else { throw VekolTTSError.invalidConfig }
        self.ids = ids
        self.pad = pad
        self.start = start
        self.end = end
    }

    func phrases(for text: String) -> [[Int64]] {
        let separators = CharacterSet(charactersIn: ".!؟?،,؛;:\n")
        let clauses = Self.normalize(text).components(separatedBy: separators)
        return clauses.flatMap { clause in
            var phrases: [[Int64]] = []
            var phrase = ""
            for word in clause.split(whereSeparator: \.isWhitespace) {
                if !phrase.isEmpty, phrase.count + word.count >= 70 {
                    if let tokens = encode(phrase) { phrases.append(tokens) }
                    phrase = ""
                }
                if !phrase.isEmpty { phrase.append(" ") }
                phrase.append(contentsOf: word)
            }
            if let tokens = encode(phrase) { phrases.append(tokens) }
            return phrases
        }
    }

    private func encode(_ text: String) -> [Int64]? {
        var tokens = [start, pad]
        var hasLetter = false
        for scalar in (text + ".").decomposedStringWithCanonicalMapping.unicodeScalars {
            if let values = ids[String(scalar)] {
                for value in values { tokens.append(contentsOf: [value, pad]) }
                if CharacterSet.letters.contains(scalar) { hasLetter = true }
            }
        }
        guard hasLetter else { return nil }
        tokens.append(end)
        return tokens
    }

    private static let spellings: [Character: String] = [
        "ك": "ک", "ھ": "ه", "ہ": "ه", "ۀ": "ە", "ة": "ە",
        "ى": "ی", "ٸ": "ئ", "ؤ": "و", "أ": "ا", "إ": "ا", "آ": "ا",
        "ٱ": "ا", "ڭ": "گ", "ـ": "", "，": "،", "。": ".", "！": "!", "？": "؟",
    ]

    private static func normalize(_ text: String) -> String {
        let text = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{200D}", with: "")
        var result = ""
        var digits = ""
        for character in text {
            if let value = character.wholeNumberValue, (0...9).contains(value) {
                digits.append(String(value))
                continue
            }
            if !digits.isEmpty {
                result += " " + numberWords(digits) + " "
                digits.removeAll()
            }
            result += spellings[character] ?? String(character)
        }
        if !digits.isEmpty { result += " " + numberWords(digits) }
        return result
    }

    private static let digits = ["سفر", "یەک", "دوو", "سێ", "چوار", "پێنج", "شەش", "حەوت", "هەشت", "نۆ"]
    private static let teens = ["دە", "یازدە", "دوازدە", "سێزدە", "چواردە", "پازدە", "شازدە", "حەڤدە", "هەژدە", "نۆزدە"]
    private static let tens = ["", "", "بیست", "سی", "چل", "پەنجا", "شەست", "حەفتا", "هەشتا", "نەوەد"]

    private static func numberWords(_ raw: String) -> String {
        guard let value = Int(raw), value < 1_000_000_000_000, raw == String(value) else {
            return raw.compactMap(\.wholeNumberValue).map { digits[$0] }.joined(separator: " ")
        }
        if value == 0 { return digits[0] }
        var remaining = value
        var parts: [String] = []
        for (scale, word) in [(1_000_000_000, "ملیار"), (1_000_000, "ملیۆن"), (1_000, "هەزار")] {
            let count = remaining / scale
            if count > 0 {
                parts.append(count == 1 ? word : smallNumber(count) + " " + word)
                remaining %= scale
            }
        }
        if remaining > 0 { parts.append(smallNumber(remaining)) }
        return parts.joined(separator: " و ")
    }

    private static func smallNumber(_ value: Int) -> String {
        if value < 10 { return digits[value] }
        if value < 20 { return teens[value - 10] }
        if value < 100 {
            let prefix = tens[value / 10]
            return value % 10 == 0 ? prefix : prefix + " و " + digits[value % 10]
        }
        let hundreds = value / 100
        let prefix = hundreds == 1 ? "سەد" : digits[hundreds] + "سەد"
        return value % 100 == 0 ? prefix : prefix + " و " + smallNumber(value % 100)
    }
}
