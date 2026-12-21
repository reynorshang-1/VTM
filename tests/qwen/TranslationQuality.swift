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

        let chinese = QwenTranslationPair(source: "ckb", target: "zh")!
        let startUser = "<|im_start|>user\n"
        let startAnswer = "\n<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
        let instruction = "把索拉尼库尔德语译成简体中文。保留原意、数字和否定。原文末尾若被截断，翻译确定的词，用省略号表示中断。"
        for (text, prefix) in [
            ("بەیەکەوە لە بە", "بەیەکەوە"),
            ("بەیەکەوە له به", "بەیەکەوە"),
            ("سبەی لە بە", "سبەی"),
            ("دەچم بۆ لە", "دەچم"),
            ("سڵاو", "سڵاو"),
            ("ئەمڕۆ ناچمە نەخۆشخانە.", "ئەمڕۆ ناچمە نەخۆشخانە."),
        ] {
            let turns = """
            <|im_start|>system
            \(instruction)<|im_end|>
            \(startUser)سبەی بۆ...\(startAnswer)明天去……<|im_end|>
            \(startUser)سوپاس بۆ یارمەتیت.\(startAnswer)谢谢你的帮助。<|im_end|>
            """
            let variants = [
                ("prefix", chinese.prompt(for: prefix)),
                ("prefix-ellipsis", chinese.prompt(for: prefix + "…")),
                ("chat-full", "\(turns)\n\(startUser)\(text)\(startAnswer)"),
                ("chat-prefix", "\(turns)\n\(startUser)\(prefix)…\(startAnswer)"),
                ("instruction-prefix", "\(startUser)\(instruction)\n\n索拉尼语：\(prefix)…\(startAnswer)"),
                ("base-neutral-prefix", "\(startUser)请把索拉尼库尔德语原文翻译成简体中文。只输出译文，保留原意、数字和否定。\n\n示例\nسوپاس بۆ یارمەتیت. → 谢谢你的帮助。\n\n\(prefix)…\(startAnswer)"),
                ("base-neutral-full", "\(startUser)请把索拉尼库尔德语原文翻译成简体中文。只输出译文，保留原意、数字和否定。\n\n示例\nسوپاس بۆ یارمەتیت. → 谢谢你的帮助。\n\n\(text)\(startAnswer)"),
            ]
            let reports = variants.map { label, prompt in
                do {
                    let result = chinese.normalized(try engine.complete(prompt: prompt, outputLimit: chinese.outputLimit(for: text)))
                    return "\(label) => \(result.replacingOccurrences(of: "\n", with: " / ").replacingOccurrences(of: "%", with: "%25"))"
                } catch {
                    return "\(label) => \(error.localizedDescription)"
                }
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
