import Foundation

@main
struct TranslationQuality {
    private struct Sample {
        let source: String
        let target: String
        let text: String
        // Each group represents a detail that has to survive in the output.
        let expected: [[String]]
    }

    static func main() throws {
        try checkExpansionGuard()
        if CommandLine.arguments.count == 1 { return }
        let model = URL(fileURLWithPath: CommandLine.arguments[1])
        let clock = ContinuousClock()
        let start = clock.now
        let engine = try QwenLocalSession(model: model, preferMetal: false)
        print("::notice::Qwen model loaded in \(start.duration(to: clock.now))")
        fflush(stdout)

        let samples = [
            Sample(source: "zh", target: "ckb", text: "你好，", expected: [["سڵاو", "سلاو"]]),
            Sample(source: "zh", target: "ckb", text: "你好呀，", expected: [["سڵاو", "سلاو"]]),
            Sample(source: "ckb", target: "zh", text: "سڵاو", expected: [["你好", "您好", "哈喽", "嗨"]]),
            Sample(source: "ckb", target: "zh", text: "ئەمڕۆ ناچمە نەخۆشخانە.", expected: [["今天"], ["不", "没"], ["医院"]]),
            Sample(source: "zh", target: "ckb", text: "明天上午九点见。", expected: [["سبەی", "سبەینێ"], ["بەیانی"], ["نۆ", "9", "٩", "۹"]]),
            Sample(source: "ar", target: "ckb", text: "صباح الخير", expected: [["بەیانی"]]),
            Sample(source: "ckb", target: "ar", text: "بەیانی باش", expected: [["صباح"]]),
        ]

        var validCount = 0
        var validWithoutExample = 0
        var validWithPivot = 0
        for sample in samples {
            guard let pair = QwenTranslationPair(source: sample.source, target: sample.target) else {
                throw QwenTranslationError.unsupportedPair
            }
            let succeeded = check(sample, engine: engine, pair: pair, includeExample: true)
            if succeeded {
                validCount += 1
            } else if check(sample, engine: engine, pair: pair, includeExample: false) {
                validWithoutExample += 1
            } else if checkEnglishPivot(sample, engine: engine, pair: pair) {
                validWithPivot += 1
            }
        }

        print("::notice::Qwen direct translation retained the expected details in \(validCount)/\(samples.count) inputs using the new prompt with an example.")
        if validWithoutExample > 0 {
            print("::notice::The same task without an example recovered \(validWithoutExample) additional inputs.")
        }
        if validWithPivot > 0 {
            print("::notice::A translation through English using Qwen for both stages recovered \(validWithPivot) additional inputs.")
        }
        if validCount < samples.count { exit(1) }
    }

    private static func checkEnglishPivot(_ sample: Sample, engine: QwenLocalSession, pair: QwenTranslationPair) -> Bool {
        let languages = ["zh": "Simplified Chinese", "ckb": "Central Kurdish (Sorani)", "ar": "Modern Standard Arabic"]
        let source = languages[sample.source, default: sample.source]
        let target = languages[sample.target, default: sample.target]
        let direction = "\(sample.source)→\(sample.target)"
        func prompt(_ input: String, from: String, to: String) -> String {
            let plainInput = input.replacingOccurrences(of: "<|", with: "＜|")
            return "<|im_start|>user\nTranslate the following text from \(from) into \(to). " +
                "Only output the translation and preserve all facts.\n\n\(plainInput)\n<|im_end|>\n" +
                "<|im_start|>assistant\n<think>\n\n</think>\n\n"
        }

        defer { fflush(stdout) }
        do {
            let english = try engine.complete(prompt: prompt(sample.text, from: source, to: "English"),
                                              outputLimit: pair.outputLimit(for: sample.text))
            guard english.range(of: #"\p{Latin}"#, options: .regularExpression) != nil else { return false }
            let result = try engine.complete(prompt: prompt(english, from: "English", to: target),
                                             outputLimit: pair.outputLimit(for: sample.text))
            try pair.validate(result, translating: sample.text)
            let safe = result.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "%", with: "%25")
            print("::notice::\(direction) through English | \(sample.text) => \(safe)")
            return sample.expected.allSatisfy { alternatives in
                alternatives.contains { result.contains($0) }
            }
        } catch {
            print("::notice::\(direction) through English | \(sample.text) | \(error.localizedDescription)")
            return false
        }
    }

    private static func check(
        _ sample: Sample, engine: QwenLocalSession, pair: QwenTranslationPair, includeExample: Bool
    ) -> Bool {
        let clock = ContinuousClock()
        let start = clock.now
        let style = includeExample ? "with example" : "without example"
        let direction = "\(sample.source)→\(sample.target)"
        defer { fflush(stdout) }
        do {
            let answer = try engine.complete(prompt: pair.prompt(for: sample.text, includeExample: includeExample),
                                             outputLimit: pair.outputLimit(for: sample.text))
            let safe = answer.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "%", with: "%25")
            print("::notice::\(direction) \(style) \(start.duration(to: clock.now)) | \(sample.text) => \(safe)")
            try pair.validate(answer, translating: sample.text)
            return sample.expected.allSatisfy { alternatives in
                alternatives.contains { answer.contains($0) }
            }
        } catch {
            print("::notice::\(direction) \(style) \(sample.text) | \(error.localizedDescription)")
            return false
        }
    }

    private static func checkExpansionGuard() throws {
        guard let pair = QwenTranslationPair(source: "zh", target: "ckb") else {
            throw QwenTranslationError.unsupportedPair
        }
        for text in ["你好，", "你好呀，"] {
            try pair.validate("سڵاو، چۆنی؟", translating: text)
            let paragraph = "سڵاو هاوڕێیان. ئەمڕۆ دەچم بۆ کتێبخانە و دوای ئەوە لەگەڵ هاوڕێکانم یاری دەکەم. سبەی بەیانی کاتژمێر ٩ دەچین بۆ قوتابخانە."
            do {
                try pair.validate(paragraph, translating: text)
                fatalError("A paragraph was accepted as a translation of a greeting")
            } catch QwenTranslationError.expandedShortInput {
                // Both short inputs must reject an invented paragraph.
            }
        }
        print("Qwen short input validation passed.")
    }
}
