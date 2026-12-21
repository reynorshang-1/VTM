import Foundation

struct CheckFailure: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message: message) }
}

do {
    let tokenizer = try NLLBTokenizer(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    let samples: [(NLLBLanguage, Int, String, [Int])] = [
        (.chineseSimplified, 256200, "你好世界", [12695, 249725, 4509]),
        (.sorani, 256038, "سڵاو جیهان", [236, 156419, 66278]),
        (.arabic, 256011, "مرحبا بالعالم", [147168, 4413, 248197, 13801]),
    ]
    for (source, sourceID, text, reference) in samples {
        let ids = try tokenizer.encode(text, sourceLanguage: source)
        let expected = [sourceID] + reference + [2]
        try check(ids == expected, "\(source.rawValue) expected \(expected), got \(ids)")
        let decoded = tokenizer.decode(ids)
        try check(decoded == text, "\(source.rawValue) expected \(text), decoded \(decoded)")
        for (target, targetID, _, _) in samples where source != target {
            let prefix = try tokenizer.decoderPrefix(for: target)
            try check(prefix == [2, targetID], "Wrong decoder prefix for \(target.rawValue): \(prefix)")
            print("\(source.rawValue) → \(target.rawValue) passed")
        }
    }
    let sorani = try NLLBLanguage.fromBCP47("ckb-IQ")
    try check(sorani == .sorani, "Wrong application language for ckb-IQ")
    do {
        _ = try NLLBLanguage.fromBCP47("fa")
        throw CheckFailure(message: "Persian silently mapped to a different language")
    } catch TokenizerError.unsupportedLanguage {}
    print("::notice::NLLB verified against the pinned tokenizer.json and Hugging Face reference IDs in six directions.")
} catch {
    print("::error title=NLLB tokenizer::\(error.localizedDescription)")
    exit(1)
}
