//
//  MLKitTranslator.swift
//  VTM
//
//  Google ML Kit 翻译引擎 — 主力翻译方案
//  使用 ML Kit Translate SDK，离线翻译，优先用于 zh↔en 等主流语言
//

import Foundation
import MLKitCommon
import MLKitTranslate

/// Google ML Kit 翻译引擎
/// 利用 ML Kit 的离线模型（~30MB/语言对），质量远优于 NLLB distilled
final class MLKitTranslator: NSObject, TranslationEngine {

    var engineName: String { "Google ML Kit" }
    var isReady: Bool { true }

    static func hasInstalledModel(for code: String) -> Bool {
        guard let language = language(for: code) else { return false }
        if language == .english { return true }
        let model = TranslateRemoteModel.translateRemoteModel(language: language)
        return ModelManager.modelManager().isModelDownloaded(model)
    }

    private static func language(for code: String) -> TranslateLanguage? {
        let shortCode = code.lowercased().split(separator: "-").first.map(String.init) ?? code
        return TranslateLanguage.allLanguages().first { $0.rawValue == shortCode }
    }

    private func makeTranslator(source: String, target: String) throws -> MLKitTranslatorNative {
        guard let from = Self.language(for: source), let to = Self.language(for: target) else {
            throw MLKitError.unsupportedLanguage(source, target)
        }
        return MLKitTranslate.Translator.translator(options: TranslatorOptions(sourceLanguage: from, targetLanguage: to))
    }

    func translate(text: String, sourceLang: String, targetLang: String,
                   completion: @escaping (Result<String, Error>) -> Void) {
        Task {
            do {
                completion(.success(try await translateAsync(text: text, sourceLang: sourceLang, targetLang: targetLang)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func translateAsync(text: String, sourceLang: String, targetLang: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let native = try makeTranslator(source: sourceLang, target: targetLang)
        if !Self.hasInstalledModel(for: sourceLang) || !Self.hasInstalledModel(for: targetLang) {
            if Set([sourceLang, targetLang]) == Set(["zh", "ar"]) {
                throw MLKitError.missingChineseArabicModels
            }
            try await prepareModels(using: native)
        }

        let input = sourceLang == "zh" && targetLang == "en"
            ? NamedEntityReplacer.preReplaceForChineseToEnglish(trimmed)
            : trimmed
        let translated: String = try await withCheckedThrowingContinuation { continuation in
            native.translate(input) { [native] text, error in
                // Keep the SDK translator alive through its completion callback.
                withExtendedLifetime(native) {
                    if let error {
                        continuation.resume(throwing: MLKitError.translationFailed(error.localizedDescription))
                    } else if let text, !text.isEmpty {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: MLKitError.emptyResult)
                    }
                }
            }
        }
        return Self.removeTrailingDuplication(translated)
    }

    func installModels(source: String, target: String) async throws {
        guard !Self.hasInstalledModel(for: source) || !Self.hasInstalledModel(for: target) else { return }
        try await prepareModels(using: makeTranslator(source: source, target: target))
    }

    private func prepareModels(using native: MLKitTranslatorNative) async throws {
        let conditions = ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            native.downloadModelIfNeeded(with: conditions) { [native] error in
                withExtendedLifetime(native) {
                    if let error {
                        continuation.resume(throwing: MLKitError.modelDownloadFailed(error.localizedDescription))
                    } else {
                        continuation.resume()
                    }
                }
            }
        }
    }

    // MARK: - 尾部重复检测

    /// 检测并移除 ML Kit 翻译结果末尾的重复短语
    ///
    /// ML Kit 在离线翻译长句时偶尔会在尾部重复最后几个词，
    /// 例如 "I want to eat rice, I want to eat rice" → "I want to eat rice"
    ///
    /// 策略：将文本按词分割，检查是否存在尾部半截重复（n~n/2 词的滑动窗口），
    /// 如果检测到则截断重复部分
    static func removeTrailingDuplication(_ text: String) -> String {
        // 按词和标点分割（英文以空格为界，中文按字符）
        let isCJK = text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) ||
            (0x3040...0x309F).contains(scalar.value) ||
            (0xAC00...0xD7AF).contains(scalar.value)
        }

        let tokens: [String]
        if isCJK {
            tokens = text.map { String($0) }
        } else {
            tokens = text.components(separatedBy: .whitespaces)
        }

        guard tokens.count >= 3 else { return text }

        // 尝试不同长度的重复检测（从一半到 2 个 token）
        let maxChunk = tokens.count / 2
        for chunkLen in stride(from: maxChunk, through: 2, by: -1) {
            let suffix = Array(tokens.suffix(chunkLen))
            let candidate = Array(tokens.dropLast(chunkLen).suffix(chunkLen))

            // 如果尾部 chunk 和前面的 chunk 完全相同，截断
            if suffix == candidate, !suffix.isEmpty {
                let deduped: String
                if isCJK {
                    deduped = String(tokens.dropLast(chunkLen).map { String($0) }.joined())
                } else {
                    deduped = tokens.dropLast(chunkLen).joined(separator: " ")
                }
                return deduped.trimmingCharacters(in: .whitespaces)
            }
        }

        return text
    }

    // Typealias for the actual ML Kit Translator class to avoid ambiguity
    // 使用完全限定名避免与模块内 Translator 类冲突
    private typealias MLKitTranslatorNative = MLKitTranslate.Translator
}

// MARK: - ML Kit 错误类型

enum MLKitError: LocalizedError {
    case missingChineseArabicModels
    case unsupportedLanguage(String, String)
    case modelDownloadFailed(String)
    case translationFailed(String)
    case emptyResult

    var errorDescription: String? {
        switch self {
        case .missingChineseArabicModels:
            return "请在模型管理中下载中文和阿拉伯语翻译语言包。下载后即可断网互译。"
        case .unsupportedLanguage(let src, let tgt):
            return "ML Kit 不支持 \"\(src)\" → \"\(tgt)\" 的语言对"
        case .modelDownloadFailed(let detail):
            return "ML Kit 模型下载失败: \(detail)"
        case .translationFailed(let detail):
            return "ML Kit 翻译失败: \(detail)"
        case .emptyResult:
            return "ML Kit 翻译返回空结果"
        }
    }
}
