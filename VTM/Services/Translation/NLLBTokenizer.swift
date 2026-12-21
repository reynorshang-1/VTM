import Foundation

nonisolated enum NLLBLanguage: String, CaseIterable {
    case chineseSimplified = "zho_Hans"
    case chineseTraditional = "zho_Hant"
    case english = "eng_Latn"
    case sorani = "ckb_Arab"
    case arabic = "arb_Arab"
    case japanese = "jpn_Jpan"
    case korean = "kor_Hang"
    case french = "fra_Latn"
    case spanish = "spa_Latn"
    case german = "deu_Latn"
    case russian = "rus_Cyrl"
    case portuguese = "por_Latn"
    case italian = "ita_Latn"
    case thai = "tha_Thai"
    case vietnamese = "vie_Latn"
    case hindi = "hin_Deva"
    case turkish = "tur_Latn"
    case dutch = "nld_Latn"
    case polish = "pol_Latn"

    static func fromBCP47(_ code: String) throws -> NLLBLanguage {
        let tags = code.lowercased().split { $0 == "-" || $0 == "_" }
        switch tags.first {
        case "zh":
            let traditional = ["hant", "hk", "tw", "mo"].contains { tags.contains(Substring($0)) }
            return traditional ? .chineseTraditional : .chineseSimplified
        case "ckb": return .sorani
        case "ar": return .arabic
        case "en": return .english
        case "ja": return .japanese
        case "ko": return .korean
        case "fr": return .french
        case "es": return .spanish
        case "de": return .german
        case "ru": return .russian
        case "pt": return .portuguese
        case "it": return .italian
        case "th": return .thai
        case "vi": return .vietnamese
        case "hi": return .hindi
        case "tr": return .turkish
        case "nl": return .dutch
        case "pl": return .polish
        default: throw TokenizerError.unsupportedLanguage(code)
        }
    }
}

nonisolated enum TokenizerError: LocalizedError {
    case unsupportedLanguage(String)
    case invalidVocabulary(String)
    case inputTooLong

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguage(let code): return "NLLB 模型不支持语言 \(code)。"
        case .invalidVocabulary(let detail): return "NLLB 分词器无效（\(detail)），请重新下载模型。"
        case .inputTooLong: return "文本过长，请分段翻译。"
        }
    }
}

/// Tokenization for the BPE and Metaspace format shipped with the pinned Xenova model.
nonisolated final class NLLBTokenizer {
    private struct Pair: Hashable {
        let left: Int
        let right: Int
    }

    private struct Merge {
        let rank: Int
        let token: Int
    }

    private let vocabulary: [Data: Int]
    private let pieces: [Int: String]
    private let merges: [Pair: Merge]
    private let specialIDs: Set<Int>
    private let unknown: Int
    let endOfSentence: Int

    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = json["model"] as? [String: Any],
              model["type"] as? String == "BPE",
              let rawVocabulary = model["vocab"] as? NSDictionary,
              let rules = model["merges"] as? [Any] else {
            throw TokenizerError.invalidVocabulary("BPE schema")
        }
        // The Hub tokenizer compares UTF-8 pieces literally. Swift String
        // equality would collapse canonically equivalent but distinct pieces.
        var vocabulary: [Data: Int] = [:]
        vocabulary.reserveCapacity(rawVocabulary.count)
        for (key, value) in rawVocabulary {
            guard let piece = key as? String, let token = value as? Int else {
                throw TokenizerError.invalidVocabulary("malformed BPE vocabulary")
            }
            vocabulary[Data(piece.utf8)] = token
        }
        var merges: [Pair: Merge] = [:]
        merges.reserveCapacity(rules.count)
        let prefix = Data((model["continuing_subword_prefix"] as? String ?? "").utf8)
        for (rank, entry) in rules.enumerated() {
            // A combining mark may form one grapheme with the separating
            // space. Split the serialized merge rule on the literal byte.
            let pair: [Data]
            if let parts = entry as? [String] {
                pair = parts.map { Data($0.utf8) }
            } else if let rule = entry as? String {
                pair = rule.utf8.split(separator: 0x20, omittingEmptySubsequences: false).map { Data($0) }
            } else {
                throw TokenizerError.invalidVocabulary("unsupported merge \(rank)")
            }
            guard pair.count == 2 else { throw TokenizerError.invalidVocabulary("merge \(rank) has \(pair.count) parts") }
            guard let left = vocabulary[pair[0]], let right = vocabulary[pair[1]] else {
                throw TokenizerError.invalidVocabulary("merge \(rank) has an unknown component")
            }
            let second = pair[1].starts(with: prefix) ? pair[1].dropFirst(prefix.count) : pair[1][...]
            guard let joined = vocabulary[pair[0] + second] else {
                throw TokenizerError.invalidVocabulary("merge \(rank) has an unknown result")
            }
            merges[Pair(left: left, right: right)] = Merge(rank: rank, token: joined)
        }

        var specialIDs: Set<Int> = []
        for entry in json["added_tokens"] as? [[String: Any]] ?? [] {
            guard let text = entry["content"] as? String, let tokenID = entry["id"] as? Int else {
                throw TokenizerError.invalidVocabulary("malformed added token")
            }
            vocabulary[Data(text.utf8)] = tokenID
            if entry["special"] as? Bool == true {
                specialIDs.insert(tokenID)
            }
        }
        guard let eos = vocabulary[Data("</s>".utf8)], let bos = vocabulary[Data("<s>".utf8)],
              let pad = vocabulary[Data("<pad>".utf8)], let unknown = vocabulary[Data("<unk>".utf8)] else {
            throw TokenizerError.invalidVocabulary("missing special token")
        }
        specialIDs.formUnion([eos, bos, pad, unknown])
        var pieces: [Int: String] = [:]
        pieces.reserveCapacity(vocabulary.count)
        for (piece, tokenID) in vocabulary {
            guard tokenID >= 0, pieces.updateValue(String(decoding: piece, as: UTF8.self), forKey: tokenID) == nil else {
                throw TokenizerError.invalidVocabulary("duplicate or negative token ID \(tokenID)")
            }
        }

        self.vocabulary = vocabulary
        self.pieces = pieces
        self.merges = merges
        self.specialIDs = specialIDs
        self.unknown = unknown
        endOfSentence = eos
    }

    private func languageToken(_ language: NLLBLanguage) throws -> Int {
        guard let id = vocabulary[Data(language.rawValue.utf8)] else {
            throw TokenizerError.unsupportedLanguage(language.rawValue)
        }
        return id
    }

    func encode(_ text: String, sourceLanguage: NLLBLanguage, limit: Int = 256) throws -> [Int] {
        var ids = [try languageToken(sourceLanguage)]
        let normalized = text.precomposedStringWithCompatibilityMapping
        for word in normalized.split(whereSeparator: \.isWhitespace) {
            let piece = "▁" + word
            guard piece.unicodeScalars.count <= limit * 8 else { throw TokenizerError.inputTooLong }
            ids += bpe(piece)
            guard ids.count < limit else { throw TokenizerError.inputTooLong }
        }
        return ids + [endOfSentence]
    }

    func decoderPrefix(for language: NLLBLanguage) throws -> [Int] {
        [endOfSentence, try languageToken(language)]
    }

    func decode(_ ids: [Int]) -> String {
        ids.filter { !specialIDs.contains($0) }
            .compactMap { pieces[$0] }
            .joined()
            .replacingOccurrences(of: "▁", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func nextToken(logits: UnsafeBufferPointer<Float>) -> Int? {
        var best: Int?
        var score = -Float.infinity
        for (id, value) in logits.enumerated() where value.isFinite && value > score {
            guard id == endOfSentence || (!specialIDs.contains(id) && pieces[id] != nil) else { continue }
            best = id
            score = value
        }
        return best
    }

    private func bpe(_ text: String) -> [Int] {
        var tokens = text.unicodeScalars.map { vocabulary[Data(String($0).utf8)] ?? unknown }
        while tokens.count > 1 {
            var bestPair: Pair?
            var best: Merge?
            for i in 0..<(tokens.count - 1) {
                let pair = Pair(left: tokens[i], right: tokens[i + 1])
                if let merge = merges[pair], merge.rank < (best?.rank ?? Int.max) {
                    bestPair = pair
                    best = merge
                }
            }
            guard let best, let bestPair else { break }

            var merged: [Int] = []
            merged.reserveCapacity(tokens.count - 1)
            var index = 0
            while index < tokens.count {
                if index + 1 < tokens.count, tokens[index] == bestPair.left, tokens[index + 1] == bestPair.right {
                    merged.append(best.token)
                    index += 2
                } else {
                    merged.append(tokens[index])
                    index += 1
                }
            }
            tokens = merged
        }
        return tokens
    }
}
