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

        for text in ["بەیەکەوە لە بە", "بەیەکەوە له به", "سڵاو", "ئەمڕۆ ناچمە نەخۆشخانە."] {
            guard let pair = QwenTranslationPair(source: "ckb", target: "zh") else {
                throw QwenTranslationError.unsupportedPair
            }
            let answer = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
            let example = "示例\nسوپاس بۆ یارمەتیت. → 谢谢你的帮助。"
            let prefix = "<|im_start|>user\n"
            let candidates = [
                ("original", pair.prompt(for: text)),
                ("marked", "\(prefix)请把索拉尼库尔德语原文翻译成简体中文。只输出译文，保留原意、数字和否定。\n\(example)\n\n[原文]\n\(text)\n[/原文]\n\(answer)"),
                ("plain", "\(prefix)把索拉尼库尔德语翻译成简体中文。只输出译文。原文不完整时，只翻译能确定的内容。\n\n\(text)\n\(answer)"),
                ("chat-example", "<|im_start|>system\n你是索拉尼库尔德语到简体中文的翻译器。将用户的文字译成简体中文，只输出译文，保留数字和否定。原文不完整时，只翻译能确定的内容。<|im_end|>\n\(prefix)سوپاس بۆ یارمەتیت.\(answer)谢谢你的帮助。<|im_end|>\n\(prefix)\(text)\(answer)"),
                ("sorani-instruction", "\(prefix)ئەم دەقەی کوردیی سۆرانی وەربگێڕە بۆ چینیی سادە. تەنها وەرگێڕانەکە بنووسە.\n\n\(text)\n\(answer)"),
            ]
            var reports: [String] = []
            for (name, prompt) in candidates {
                let result: String
                do {
                    result = pair.normalized(try engine.complete(prompt: prompt, outputLimit: pair.outputLimit(for: text)))
                } catch {
                    result = error.localizedDescription
                }
                let report = result.replacingOccurrences(of: "\n", with: " | ")
                    .replacingOccurrences(of: "%", with: "%25")
                reports.append("\(name) => \(report)")
            }
            print("::notice::Probe \(text) | \(reports.joined(separator: " | "))")
            fflush(stdout)
        }

        let samples = [
            Sample(source: "zh", target: "ckb", text: "你好，", expected: [["سڵاو", "سلاو"]]),
            Sample(source: "zh", target: "ckb", text: "你好呀，", expected: [["سڵاو", "سلاو"]]),
            Sample(source: "ckb", target: "zh", text: "سڵاو", expected: [["你好", "您好", "哈喽", "嗨"]]),
            Sample(source: "ckb", target: "zh", text: "ئەمڕۆ ناچمە نەخۆشخانە.", expected: [["今天"], ["不", "没"], ["医院"]]),
            Sample(source: "ckb", target: "zh", text: "بەیەکەوە لە بە", expected: [["一起", "一同", "共同", "一块"]]),
            Sample(source: "zh", target: "ckb", text: "明天上午九点见。", expected: [["سبەی", "سبەینێ"], ["بەیانی"], ["نۆ", "9", "٩", "۹"], ["دەبین", "بینین", "دیدار", "چاوپێکەوت"]]),
            Sample(source: "ar", target: "ckb", text: "صباح الخير", expected: [["بەیانی"]]),
            Sample(source: "ckb", target: "ar", text: "بەیانی باش", expected: [["صباح"]]),
        ]

        var validChineseSorani = 0
        var validArabicSorani = 0
        var validWithoutExample = 0
        var validWithPivot = 0
        for sample in samples {
            guard let pair = QwenTranslationPair(source: sample.source, target: sample.target) else {
                throw QwenTranslationError.unsupportedPair
            }
            let direct = check(sample, engine: engine, pair: pair, includeExample: nil)
            var details = ["app prompt: \(direct.detail)"]
            if direct.passed {
                if sample.source == "ar" || sample.target == "ar" {
                    validArabicSorani += 1
                } else {
                    validChineseSorani += 1
                }
            } else {
                let noExamplePrompt = pair.prompt(for: sample.text, includeExample: false)
                let plain = noExamplePrompt != pair.prompt(for: sample.text)
                    ? check(sample, engine: engine, pair: pair, includeExample: false)
                    : nil
                if let plain { details.append("without example: \(plain.detail)") }
                if plain?.passed == true {
                    validWithoutExample += 1
                } else {
                    let pivot = checkEnglishPivot(sample, engine: engine, pair: pair)
                    details.append("through English: \(pivot.detail)")
                    if pivot.passed { validWithPivot += 1 }
                }
            }
            let report = details.joined(separator: " | ")
                .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "%", with: "%25")
            print("::notice::\(pair.source)→\(pair.target) \(sample.text) | \(report)")
            fflush(stdout)
        }

        print("::notice::Qwen direct results: Chinese↔Sorani \(validChineseSorani)/6, Arabic↔Sorani \(validArabicSorani)/2.")
        if validWithoutExample > 0 {
            print("::notice::The same task without an example recovered \(validWithoutExample) additional inputs.")
        }
        if validWithPivot > 0 {
            print("::notice::A translation through English using Qwen for both stages recovered \(validWithPivot) additional inputs.")
        }
        if validChineseSorani < 6 { exit(1) }
    }

    private static func checkEnglishPivot(
        _ sample: Sample, engine: QwenLocalSession, pair: QwenTranslationPair
    ) -> (passed: Bool, detail: String) {
        let languages = ["zh": "Simplified Chinese", "ckb": "Central Kurdish (Sorani)", "ar": "Modern Standard Arabic"]
        let source = languages[sample.source, default: sample.source]
        let target = languages[sample.target, default: sample.target]
        func prompt(_ input: String, from: String, to: String) -> String {
            let plainInput = input.replacingOccurrences(of: "<|", with: "＜|")
            return "<|im_start|>user\nTranslate the following text from \(from) into \(to). " +
                "Only output the translation and preserve all facts.\n\n\(plainInput)\n<|im_end|>\n" +
                "<|im_start|>assistant\n<think>\n\n</think>\n\n"
        }

        do {
            let english = try engine.complete(prompt: prompt(sample.text, from: source, to: "English"),
                                              outputLimit: pair.outputLimit(for: sample.text))
            guard english.range(of: #"\p{Latin}"#, options: .regularExpression) != nil else {
                return (false, "no English translation")
            }
            let result = pair.normalized(try engine.complete(
                prompt: prompt(english, from: "English", to: target),
                outputLimit: pair.outputLimit(for: sample.text)
            ))
            let structurallyValid = (try? pair.validate(result, translating: sample.text)) != nil
            let passed = structurallyValid && sample.expected.allSatisfy { alternatives in
                alternatives.contains { result.contains($0) }
            }
            return (passed, "\(passed ? "pass" : "fail") => \(result)")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func check(
        _ sample: Sample, engine: QwenLocalSession, pair: QwenTranslationPair, includeExample: Bool?
    ) -> (passed: Bool, detail: String) {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let answer: String
            if let includeExample {
                answer = pair.normalized(try engine.complete(
                    prompt: pair.prompt(for: sample.text, includeExample: includeExample),
                    outputLimit: pair.outputLimit(for: sample.text)
                ))
            } else {
                answer = try engine.translate(sample.text, pair: pair)
            }
            let structurallyValid = (try? pair.validate(answer, translating: sample.text)) != nil
            let passed = structurallyValid && sample.expected.allSatisfy { alternatives in
                alternatives.contains { answer.contains($0) }
            }
            return (passed, "\(passed ? "pass" : "fail") \(start.duration(to: clock.now)) => \(answer)")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func checkExpansionGuard() throws {
        guard let pair = QwenTranslationPair(source: "zh", target: "ckb"),
              let chinese = QwenTranslationPair(source: "ckb", target: "zh") else {
            throw QwenTranslationError.unsupportedPair
        }
        precondition(chinese.normalized("今天不去醫院。") == "今天不去医院。")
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
