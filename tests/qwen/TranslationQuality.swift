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
        let instruction = "把索拉尼库尔德语译成简体中文。保留原意、数字和否定。若原文是片段，只译现有文字并保留残句。"
        let example = "سوپاس بۆ یارمەتیت. → 谢谢你的帮助。\nلە ماڵەوە → 在家\nبۆ... → 为了……"
        func generate(_ prompt: String, text: String) -> String {
            do {
                return chinese.normalized(try engine.complete(prompt: prompt, outputLimit: chinese.outputLimit(for: text)))
                    .replacingOccurrences(of: "\n", with: " / ").replacingOccurrences(of: "%", with: "%25")
            } catch {
                return error.localizedDescription
            }
        }
        for text in ["بەیەکەوە لە بە", "بەیەکەوە له به", "سڵاو", "ئەمڕۆ ناچمە نەخۆشخانە.", "لە ساڵی ٢٠٢٦دا", "بەیەکەوە دەچین بۆ بازاڕ."] {
            let examples = """
            <|im_start|>system
            \(instruction)<|im_end|>
            \(startUser)بۆ...\(startAnswer)为了……<|im_end|>
            \(startUser)سوپاس بۆ یارمەتیت.\(startAnswer)谢谢你的帮助。<|im_end|>
            \(startUser)\(text)\(startAnswer)
            """
            let candidates = [
                ("prefill", "\(startUser)\(instruction)\n\(example)\n\n索拉尼语：\(text)\(startAnswer)简体中文："),
                ("source-first", "\(startUser)\(text)\n\n把上面的索拉尼库尔德语译成简体中文。保留数字和否定。如果语音转写不完整，只翻译已有词组。\(startAnswer)"),
                ("role-examples", examples),
                ("ellipsis", chinese.prompt(for: text + "…")),
                ("lookup", "\(startUser)这段索拉尼语是录音转写：\n\(text)\n\n请用简体中文表达可以确定的意思，保留数字和否定。原句可能是片段，只输出译文。\(startAnswer)"),
                ("plain-prefill", "\(startUser)\(instruction)\n\n\(text)\(startAnswer)"),
            ]
            var reports = candidates.map { "\($0.0) => \(generate($0.1, text: text))" }
            let english = generate("\(startUser)Translate the Sorani Kurdish transcript to English. If the utterance is unfinished, translate only what is given. Only output English.\n\n\(text)\(startAnswer)English: ", text: text)
            let pivot = generate("\(startUser)把这段英语译成简体中文，只输出译文。\n\n\(english)\(startAnswer)", text: text)
            reports.append("pivot => \(english) / \(pivot)")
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
