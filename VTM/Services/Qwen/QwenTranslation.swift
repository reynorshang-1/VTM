import Foundation
#if os(Linux)
import VTMQwenBridge
#endif

nonisolated enum QwenTranslationError: LocalizedError {
    case unsupportedPair
    case modelLoadFailed
    case inputTooLong
    case outputTooLong
    case outputBufferTooSmall
    case invalidTranslation
    case expandedShortInput
    case inferenceFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedPair: return "Qwen 试译适用于索拉尼语与中文或阿拉伯语互译。"
        case .modelLoadFailed: return "Qwen 模型加载失败，请检查是否已完整导入指定 GGUF 文件。"
        case .inputTooLong: return "Qwen 输入过长，请分段翻译。"
        case .outputTooLong: return "Qwen 达到生成上限，未完成译文。"
        case .outputBufferTooSmall: return "Qwen 输出超过文字缓冲区上限。"
        case .invalidTranslation: return "Qwen 未生成符合目标语言的译文。可以在模型管理中切回 NLLB。"
        case .expandedShortInput: return "Qwen 把短句扩写成了长段落，未采用这段译文。"
        case .inferenceFailed: return "Qwen 本地推理失败。可以在模型管理中切回 NLLB。"
        }
    }
}

nonisolated struct QwenTranslationPair {
    let source: String
    let target: String

    private static let thankYou = [
        "zh": "谢谢你的帮助。",
        "ckb": "سوپاس بۆ یارمەتیت.",
        "ar": "شكراً على مساعدتك.",
    ]
    private static let soraniTimeTerms = [
        ("昨天", "دوێنێ"), ("今天", "ئەمڕۆ"), ("明天", "سبەی"), ("后天", "دووسبەینێ"),
        ("上午", "بەیانی"), ("下午", "دوای نیوەڕۆ"), ("今晚", "ئەمشەو"),
    ]

    init?(source: String, target: String) {
        guard source != target, source == "ckb" || target == "ckb",
              Self.thankYou[source] != nil, Self.thankYou[target] != nil else { return nil }
        self.source = source
        self.target = target
    }

    func prompt(for text: String, includeExample: Bool = true) -> String {
        let input = text.replacingOccurrences(of: "<|", with: "＜|")
            .replacingOccurrences(of: "<think>", with: "＜think＞")
            .replacingOccurrences(of: "</think>", with: "＜/think＞")
        let instruction: String
        let exampleLabel: String
        let sourceLabel: String
        switch target {
        case "zh":
            instruction = "请把索拉尼库尔德语原文翻译成简体中文。只输出译文，保留原意、数字和否定。"
            exampleLabel = "示例"
            sourceLabel = "现在翻译这段原文"
        case "ar":
            instruction = "ترجم النص الكردي السوراني إلى العربية الفصحى. اكتب الترجمة فقط وحافظ على المعنى والأعداد والنفي."
            exampleLabel = "مثال"
            sourceLabel = "ترجم هذا النص"
        default:
            let sourceName = source == "zh" ? "چینیی سادە" : "عەرەبیی ستاندارد"
            instruction = "دەقەکە وەربگێڕە بۆ کوردیی سۆرانی. زمانی سەرچاوە \(sourceName)یە. تەنها وەرگێڕانەکە بنووسە و مانا، ژمارە و نەفی بپارێزە."
            exampleLabel = "نموونە"
            sourceLabel = "ئەم دەقە وەربگێڕە"
        }
        var example = includeExample
            ? "\n\(exampleLabel)\n\(Self.thankYou[source, default: ""]) → \(Self.thankYou[target, default: ""])\n"
            : ""
        if source == "zh", target == "ckb" {
            let terms = Self.soraniTimeTerms.filter { input.contains($0.0) }
            if !terms.isEmpty {
                let glossary = terms.map { "\($0.0) → \($0.1)" }.joined(separator: "\n")
                example += "\nزاراوەکانی کات\n\(glossary)\n"
                if includeExample {
                    example += "\nنموونە\n后天晚上八点见。 → دووسبەینێ ئێوارە کاتژمێر هەشت یەکتر دەبینین.\n"
                }
            }
        }
        return "<|im_start|>user\n\(instruction)\n\(example)\n\(sourceLabel)\n\(input)\n<|im_end|>\n" +
            "<|im_start|>assistant\n<think>\n\n</think>\n\n"
    }

    func normalized(_ result: String) -> String {
        guard target == "zh" else { return result }
        return result.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? result
    }

    func outputLimit(for sourceText: String) -> Int32 {
        let length = sourceText.unicodeScalars.lazy.filter { CharacterSet.alphanumerics.contains($0) }.prefix(9).count
        return length <= 8 ? 48 : 192
    }

    func validate(_ result: String, translating sourceText: String) throws {
        let script = target == "zh" ? #"\p{Han}"# : #"\p{Arabic}"#
        guard result != sourceText, !result.contains("<think>"), !result.contains("</think>"),
              result.range(of: script, options: .regularExpression) != nil else {
            throw QwenTranslationError.invalidTranslation
        }

        // Reject paragraph-length output from a very short conversation turn.
        if outputLimit(for: sourceText) == 48 {
            let outputLength = result.unicodeScalars.lazy.filter { CharacterSet.alphanumerics.contains($0) }.prefix(65).count
            if outputLength > 64 { throw QwenTranslationError.expandedShortInput }
        }
    }
}

nonisolated final class QwenLocalSession {
    private let session: OpaquePointer

    init(model: URL, preferMetal: Bool) throws {
        guard model.isFileURL,
              let session = model.path.withCString({ vtm_qwen_open($0, preferMetal) }) else {
            throw QwenTranslationError.modelLoadFailed
        }
        self.session = session
    }

    deinit { vtm_qwen_close(session) }

    func translate(_ text: String, pair: QwenTranslationPair) throws -> String {
        let result = pair.normalized(try complete(prompt: pair.prompt(for: text), outputLimit: pair.outputLimit(for: text)))
        try pair.validate(result, translating: text)
        return result
    }

    func complete(prompt: String, outputLimit: Int32) throws -> String {
        var bytes = [CChar](repeating: 0, count: 8192)
        let count = prompt.withCString { pointer in
            bytes.withUnsafeMutableBufferPointer {
                vtm_qwen_generate(session, pointer, $0.baseAddress, $0.count, outputLimit)
            }
        }
        switch count {
        case -1: throw QwenTranslationError.inputTooLong
        case -2: throw QwenTranslationError.inferenceFailed
        case -3: throw QwenTranslationError.outputTooLong
        case -4: throw QwenTranslationError.outputBufferTooSmall
        case 0: throw QwenTranslationError.invalidTranslation
        default: break
        }
        guard count > 0, count < bytes.count else { throw QwenTranslationError.inferenceFailed }
        return String(decoding: bytes.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
