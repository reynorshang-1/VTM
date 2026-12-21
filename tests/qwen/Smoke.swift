import Foundation

@main
struct QwenSmoke {
    static func main() throws {
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        let clock = ContinuousClock()
        let start = clock.now
        let engine = try QwenLocalSession(model: path, preferMetal: true)
        print("::notice::Qwen model load \(start.duration(to: clock.now))")

        // The first four are the same static cases used in the NLLB smoke.
        // The remaining cases probe negation and numeric preservation.
        let cases = [
            ("zh", "ckb", "你好世界"),
            ("ckb", "zh", "سڵاو جیهان"),
            ("ar", "ckb", "مرحبا بالعالم"),
            ("ckb", "ar", "سڵاو جیهان"),
            ("zh", "ckb", "我今天不去医院。我明天上午9点去。"),
            ("ckb", "zh", "ئەمڕۆ ناچمە نەخۆشخانە. سبەی کاتژمێر ٩ دەچم."),
            ("ar", "ckb", "لا أريد حجز غرفتين. أحتاج إلى غرفة واحدة فقط."),
            ("ckb", "ar", "نامەوێت دوو ژوور حجز بکەم. تەنها پێویستم بە یەک ژوورە."),
        ]

        var failures = 0
        for (source, target, text) in cases {
            guard let pair = QwenTranslationPair(source: source, target: target) else {
                throw QwenTranslationError.unsupportedPair
            }
            let begin = clock.now
            do {
                let result = try engine.translate(text, pair: pair)
                let safe = result.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "%", with: "%25")
                print("::notice::\(source)→\(target) \(begin.duration(to: clock.now)): \(safe)")
                if result == text {
                    failures += 1
                    print("::error::\(source)→\(target) echoed the source.")
                }
            } catch {
                failures += 1
                print("::error::\(source)→\(target) \(error.localizedDescription)")
            }
        }
        if failures > 0 { exit(1) }
    }
}
