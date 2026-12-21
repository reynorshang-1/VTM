import Foundation
import WhisperKit

nonisolated enum SoraniRecognizer {
    // This decoder setting identifies the model's training prompt.
    // The app language remains ckb throughout the translation flow.
    private static let decodingLanguage = "fa"

    @concurrent
    static func transcribe(samples: [Float], directory: URL) async throws -> String {
        try Task.checkCancellation()
        let config = WhisperKitConfig(
            modelFolder: directory.path,
            tokenizerFolder: directory,
            verbose: false,
            prewarm: false,
            load: true,
            download: false
        )
        let whisper = try await LocalWhisperKit(config)
        let options = DecodingOptions(
            task: .transcribe,
            language: decodingLanguage,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            concurrentWorkerCount: 1
        )
        do {
            let results = try await whisper.transcribe(audioArray: samples, decodeOptions: options)
            await whisper.unloadModels()
            return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            await whisper.unloadModels()
            throw error
        }
    }
}

// WhisperKit's default tokenizer loader can consult the Hub even with
// download=false. Use its local-only tokenizer interface for this model.
nonisolated private final class LocalWhisperKit: WhisperKit {
    override func loadTokenizerIfNeeded() async throws {
        guard let directory = tokenizerFolder else { throw SoraniModelError.tokenizer }
        let local = try await LocalWhisperTokenizer(directory: directory)
        guard textDecoder.logitsSize == local.specialTokens.timeTokenBegin + 1501 else {
            throw SoraniModelError.tokenizer
        }
        textDecoder.isModelMultilingual = true
        tokenizer = local
    }
}

nonisolated private struct LocalWhisperTokenizer: WhisperTokenizer {
    private let base: TokenizerWrapper
    let specialTokens: SpecialTokens
    let allLanguageTokens: Set<Int>

    init(directory: URL) async throws {
        guard directory.isFileURL else { throw SoraniModelError.tokenizer }
        let tokenizer = try await AutoTokenizerWrapper.from(modelFolder: directory, strict: false)
        func id(_ text: String) -> Int? {
            guard let value = tokenizer.convertTokenToId(text),
                  tokenizer.convertIdToToken(value) == text else { return nil }
            return value
        }

        guard let end = id("<|endoftext|>"),
              let english = id("<|en|>"),
              let persian = id("<|fa|>"), persian > end,
              let silence = id("<|nospeech|>") ?? id("<|nocaptions|>"),
              let noTimestamps = id("<|notimestamps|>"),
              let previous = id("<|startofprev|>"),
              let start = id("<|startoftranscript|>"),
              let timestamp = id("<|0.00|>"),
              let transcribe = id("<|transcribe|>"),
              let translate = id("<|translate|>"),
              let space = id("Ġ") ?? id(" ") else { throw SoraniModelError.tokenizer }

        base = tokenizer
        specialTokens = SpecialTokens(
            endToken: end, englishToken: english, noSpeechToken: silence,
            noTimestampsToken: noTimestamps, specialTokenBegin: end,
            startOfPreviousToken: previous, startOfTranscriptToken: start,
            timeTokenBegin: timestamp, transcribeToken: transcribe,
            translateToken: translate, whitespaceToken: space
        )
        allLanguageTokens = Set(Constants.languageCodes.compactMap { id("<|\($0)|>") })
    }

    func encode(text: String) -> [Int] { base.encode(text: text) }
    func decode(tokens: [Int]) -> String { base.decode(tokens: tokens) }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }

    func splitToWordTokens(tokenIds: [Int]) -> (words: [String], wordTokens: [[Int]]) {
        var groups: [[Int]] = []
        for token in tokenIds {
            if token >= specialTokens.specialTokenBegin ||
                (groups.last?.last ?? specialTokens.specialTokenBegin) >= specialTokens.specialTokenBegin ||
                base.convertIdToToken(token)?.hasPrefix("Ġ") == true {
                groups.append([token])
            } else {
                groups[groups.count - 1].append(token)
            }
        }
        return (groups.map { base.decode(tokens: $0) }, groups)
    }
}

nonisolated private enum SoraniModelError: LocalizedError {
    case tokenizer

    var errorDescription: String? {
        "BuzzASR 分词器与识别模型不匹配。请重新导入完整的模型文件夹。"
    }
}
