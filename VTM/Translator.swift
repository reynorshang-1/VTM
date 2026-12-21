import Combine
import Foundation
import SwiftUI

struct TranslationResult {
    let text: String
    let engine: String?
}

@MainActor
final class Translator: ObservableObject {
    @Published private(set) var sourceLanguage = "zh"
    @Published private(set) var targetLanguage = "en"
    @Published private(set) var isTranslating = false
    @Published private(set) var isNLLBLoading = false
    @Published private(set) var isMLKitDownloading = false
    @Published private(set) var setupError: String?
    @Published private(set) var usesQwen = UserDefaults.standard.bool(forKey: "useQwenSorani")

    private let router = TranslationRouter()
    private let qwen = QwenTranslator()

    static let languages: [(name: String, code: String, locale: String)] = [
        ("中文", "zh", "zh-CN"),
        ("کوردیی سۆرانی", "ckb", "ckb-IQ"),
        ("العربية", "ar", "ar-SA"),
        ("English", "en", "en-US"),
        ("日本語", "ja", "ja-JP"),
        ("한국어", "ko", "ko-KR"),
        ("Español", "es", "es-ES"),
        ("Français", "fr", "fr-FR"),
        ("Deutsch", "de", "de-DE"),
        ("Português", "pt", "pt-PT"),
        ("Русский", "ru", "ru-RU"),
        ("Italiano", "it", "it-IT"),
        ("Nederlands", "nl", "nl-NL"),
        ("Polski", "pl", "pl-PL"),
        ("Türkçe", "tr", "tr-TR"),
        ("ไทย", "th", "th-TH"),
    ]

    init() {
        readLanguages()
        NotificationCenter.default.addObserver(
            self, selector: #selector(preferencesChanged),
            name: UserDefaults.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelAvailabilityChanged),
            name: Notification.Name("ModelDownloaded"), object: nil
        )
    }

    @objc private func preferencesChanged() {
        DispatchQueue.main.async { [weak self] in self?.readLanguages() }
    }

    @objc private func modelAvailabilityChanged() {
        DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
    }

    private func readLanguages() {
        let defaults = UserDefaults.standard
        let source = Self.shortCode(defaults.string(forKey: "sourceLanguage") ?? "zh-CN")
        let target = Self.shortCode(defaults.string(forKey: "targetLanguage") ?? "en-US")
        if sourceLanguage != source { sourceLanguage = source }
        if targetLanguage != target { targetLanguage = target }
    }

    nonisolated static func shortCode(_ code: String) -> String {
        code.lowercased().split(separator: "-").first.map(String.init) ?? code
    }

    static func displayName(for code: String) -> String {
        languages.first { $0.code == shortCode(code) }?.name ?? code
    }

    static func toBCP47(_ code: String) -> String {
        languages.first { $0.code == shortCode(code) }?.locale ?? code
    }

    static func usesExplicitSource(_ source: String, _ target: String) -> Bool {
        let pair = Set([shortCode(source), shortCode(target)])
        return pair.contains("ckb") || pair == Set(["zh", "ar"])
    }

    static func readsRightToLeft(_ code: String) -> Bool {
        let tag = shortCode(code)
        return tag == "ckb" || tag == "ar"
    }

    var sourceLanguageDisplay: LocalizedStringKey { LocalizedStringKey(Self.displayName(for: sourceLanguage)) }
    var targetLanguageDisplay: LocalizedStringKey { LocalizedStringKey(Self.displayName(for: targetLanguage)) }

    func setLanguages(source: String, target: String) {
        let defaults = UserDefaults.standard
        defaults.set(Self.toBCP47(source), forKey: "sourceLanguage")
        defaults.set(Self.toBCP47(target), forKey: "targetLanguage")
        readLanguages()
    }

    func setUsesQwen(_ enabled: Bool) {
        guard !isTranslating, !enabled || QwenModel.isInstalled else { return }
        usesQwen = enabled
        UserDefaults.standard.set(enabled, forKey: "useQwenSorani")
        if !enabled { qwen.unload() }
    }

    var isUsingQwen: Bool {
        usesQwen && QwenTranslationPair(source: sourceLanguage, target: targetLanguage) != nil
    }

    func translateAsync(
        text: String, source: String, target: String, speechRecognizer: SpeechRecognizer
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return TranslationResult(text: "", engine: nil) }
        guard !isTranslating else { throw TranslatorError.busy }
        let source = Self.shortCode(source)
        let target = Self.shortCode(target)
        if source == target { return TranslationResult(text: trimmed, engine: nil) }

        isTranslating = true
        defer { isTranslating = false }

        if usesQwen, let pair = QwenTranslationPair(source: source, target: target) {
            do {
                guard QwenModel.isInstalled else { throw QwenModel.Failure.notInstalled }
                unloadNLLB()
                await speechRecognizer.unloadForTranslation()
                let translation = try await qwen.translate(trimmed, pair: pair)
                return TranslationResult(text: translation, engine: "Qwen · 试译")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard isNLLBDownloaded else {
                    throw TranslatorError.fallbackUnavailable(error.localizedDescription)
                }
            }
        }

        qwen.unload()
        let engine = router.selectEngine(for: source, targetLang: target)
        if let nllb = engine as? NLLBTranslator, !nllb.isReady {
            try await loadNLLB(nllb, speechRecognizer: speechRecognizer)
        }
        let translation = try await engine.translateAsync(text: trimmed, sourceLang: source, targetLang: target)
        return TranslationResult(text: translation, engine: engine.engineName)
    }

    private func loadNLLB(_ engine: NLLBTranslator, speechRecognizer: SpeechRecognizer) async throws {
        let model = NLModel.distilled600M
        guard model.isFullyDownloaded, let encoder = model.encoderPath,
              let decoder = model.decoderPath, let tokenizer = model.tokenizerPath else {
            throw NLLBTranslatorError.modelNotLoaded
        }
        isNLLBLoading = true
        defer { isNLLBLoading = false }
        await speechRecognizer.unloadForTranslation()
        let name = model.name
        try await Task.detached(priority: .userInitiated) {
            try engine.loadModel(named: name, encoderPath: encoder, decoderPath: decoder, tokenizerPath: tokenizer)
        }.value
    }

    func unloadNLLB() {
        router.nllbEngine.unload()
        objectWillChange.send()
    }

    var isUsingMLKit: Bool {
        TranslationRouter.isMLKitSupported(sourceLang: sourceLanguage, targetLang: targetLanguage)
    }
    var isNLLBReady: Bool { router.nllbEngine.isReady }
    var isNLLBDownloaded: Bool { NLModel.distilled600M.isFullyDownloaded }
    var hasChinesePack: Bool { MLKitTranslator.hasInstalledModel(for: "zh") }
    var hasArabicPack: Bool { MLKitTranslator.hasInstalledModel(for: "ar") }
    var isMLKitReady: Bool {
        isUsingMLKit && MLKitTranslator.hasInstalledModel(for: sourceLanguage)
            && MLKitTranslator.hasInstalledModel(for: targetLanguage)
    }
    var activeEngineName: LocalizedStringKey {
        if isUsingQwen { return "Qwen · 试译" }
        if isUsingMLKit { return isMLKitReady ? "Google ML Kit" : "ML Kit (待下载)" }
        return "NLLB-200"
    }

    func prepareMLKit(target: String) {
        guard !isMLKitDownloading else { return }
        isMLKitDownloading = true
        setupError = nil
        Task {
            defer { isMLKitDownloading = false }
            do {
                try await router.mlKitEngine.installModels(source: "zh", target: target)
            } catch {
                setupError = error.localizedDescription
            }
        }
    }
}

private enum TranslatorError: LocalizedError {
    case busy
    case fallbackUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .busy: return "上一条翻译正在处理。"
        case .fallbackUnavailable(let reason):
            return "\(reason) 请在模型管理中安装 NLLB-200，以便自动补译。"
        }
    }
}
