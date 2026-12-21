import Foundation

let tokenizer = try NLLBTokenizer(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let samples: [(NLLBLanguage, Int, String, [Int])] = [
    (.chineseSimplified, 256200, "你好世界", [12695, 249725, 4509]),
    (.sorani, 256038, "سڵاو جیهان", [236, 156419, 66278]),
    (.arabic, 256011, "مرحبا بالعالم", [147168, 4413, 248197, 13801]),
]
for (source, sourceID, text, reference) in samples {
    let ids = try tokenizer.encode(text, sourceLanguage: source)
    precondition(ids == [sourceID] + reference + [2], "Unexpected \(source.rawValue) token IDs: \(ids)")
    precondition(tokenizer.decode(ids) == text)
    for (target, targetID, _, _) in samples where source != target {
        let prefix = try tokenizer.decoderPrefix(for: target)
        precondition(prefix == [2, targetID])
        print("\(source.rawValue) → \(target.rawValue) passed")
    }
}
let sorani = try NLLBLanguage.fromBCP47("ckb-IQ")
precondition(sorani == .sorani)
do {
    _ = try NLLBLanguage.fromBCP47("fa")
    preconditionFailure("Persian silently mapped to Sorani")
} catch TokenizerError.unsupportedLanguage {}
print("::notice::NLLB verified against pinned tokenizer.json and Hugging Face reference IDs in six directions.")
