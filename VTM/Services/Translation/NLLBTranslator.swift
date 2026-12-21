import Foundation
#if canImport(UIKit)
import UIKit
#endif

nonisolated enum NLLBTranslatorError: LocalizedError {
    case modelNotLoaded
    case invalidOutput
    case unsupportedTensorInputs

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "请在模型管理中安装 NLLB-200 离线翻译模型。"
        case .invalidOutput: return "NLLB 未能生成译文，请尝试较清晰或较短的句子。"
        case .unsupportedTensorInputs: return "NLLB 模型输入格式不匹配，请检查模型版本。"
        }
    }
}

nonisolated final class NLLBTranslator: NSObject, TranslationEngine, @unchecked Sendable {
    private struct Model {
        let name: String
        let environment: ORTEnv
        let encoder: ORTSession
        let decoder: ORTSession
        let tokenizer: NLLBTokenizer
        let decoderInputNames: [String]
    }

    private let queue = DispatchQueue(label: "com.vtm.nllb.translator", qos: .userInitiated)
    private let stateLock = NSLock()
    private var model: Model?
    private var loadGeneration: UInt64 = 0

    var engineName: String { "NLLB-200" }
    var isReady: Bool { stateLock.withLock { model != nil } }

    override init() {
        super.init()
        let notifications = NotificationCenter.default
        #if canImport(UIKit)
        notifications.addObserver(self, selector: #selector(handleUnload), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #endif
        notifications.addObserver(self, selector: #selector(handleUnload), name: Notification.Name("WhisperWillLoad"), object: nil)
    }

    @objc private func handleUnload() { unload() }

    func unload() {
        stateLock.withLock {
            loadGeneration &+= 1
            model = nil
        }
    }

    func loadModel(named name: String, encoderPath: URL, decoderPath: URL, tokenizerPath: URL) throws {
        // Callers load on a background queue. ONNX sessions are published
        // together only after initialization has completed successfully.
        try queue.sync {
            if stateLock.withLock({ self.model?.name == name }) { return }
            let generation = stateLock.withLock { loadGeneration }
            let tokenizer = try NLLBTokenizer(contentsOf: tokenizerPath)
            let environment = try ORTEnv(loggingLevel: .warning)
            let encoder = try Self.session(environment, model: encoderPath, optimization: .all)
            let decoder = try Self.session(environment, model: decoderPath, optimization: .basic)
            let model = Model(name: name, environment: environment, encoder: encoder, decoder: decoder,
                              tokenizer: tokenizer, decoderInputNames: try decoder.inputNames())
            try stateLock.withLock {
                guard generation == loadGeneration else { throw NLLBTranslatorError.modelNotLoaded }
                self.model = model
            }
        }
    }

    func translate(text: String, sourceLang: String, targetLang: String,
                   completion: @escaping (Result<String, Error>) -> Void) {
        Task {
            let result: Result<String, Error>
            do {
                result = .success(try await translateAsync(text: text, sourceLang: sourceLang, targetLang: targetLang))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func translateAsync(text: String, sourceLang: String, targetLang: String) async throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let source = try NLLBLanguage.fromBCP47(sourceLang)
        let target = try NLLBLanguage.fromBCP47(targetLang)
        if source == target { return text }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result {
                    guard let model = self.stateLock.withLock({ self.model }) else {
                        throw NLLBTranslatorError.modelNotLoaded
                    }
                    return try Self.infer(model: model, text: text, source: source, target: target)
                })
            }
        }
    }

    private static func infer(model: Model, text: String, source: NLLBLanguage, target: NLLBLanguage) throws -> String {
        let ids = try model.tokenizer.encode(text, sourceLanguage: source)
        let mask = try intTensor(Array(repeating: 1, count: ids.count))
        let encoded = try model.encoder.run(withInputs: [
            "input_ids": try intTensor(ids),
            "attention_mask": mask,
        ], outputNames: ["last_hidden_state"], runOptions: nil)
        guard let encoderStates = encoded["last_hidden_state"] else { throw NLLBTranslatorError.invalidOutput }

        var useCache: UInt8 = 0
        var inputs: [String: ORTValue] = [
            "encoder_attention_mask": mask,
            "encoder_hidden_states": encoderStates,
            "use_cache_branch": try ORTValue(tensorData: NSMutableData(bytes: &useCache, length: 1),
                                            elementType: .bool, shape: [1]),
        ]
        // The merged decoder accepts mandatory but empty past tensors when
        // use_cache_branch is false. This checkpoint has 16 heads of width 64.
        let pastKeys = model.decoderInputNames.filter { $0.hasPrefix("past_key_values.") }
        guard pastKeys.count == 48 else { throw NLLBTranslatorError.unsupportedTensorInputs }
        let empty = try ORTValue(tensorData: NSMutableData(length: MemoryLayout<Float>.stride)!,
                                 elementType: .float, shape: [1, 16, 0, 64])
        for key in pastKeys { inputs[key] = empty }

        var generated = try model.tokenizer.decoderPrefix(for: target)
        for _ in 0..<96 {
            let token = try autoreleasepool {
                inputs["input_ids"] = try intTensor(generated)
                let outputs = try model.decoder.run(withInputs: inputs, outputNames: ["logits"], runOptions: nil)
                guard let logits = outputs["logits"],
                      let dimensions = try logits.tensorTypeAndShapeInfo().shape.last?.intValue,
                      dimensions > 0 else { throw NLLBTranslatorError.invalidOutput }
                let data = try logits.tensorData() as Data
                return try data.withUnsafeBytes { bytes in
                    let floats = bytes.bindMemory(to: Float.self)
                    guard floats.count == generated.count * dimensions,
                          let base = floats.baseAddress,
                          let next = model.tokenizer.nextToken(logits: UnsafeBufferPointer(
                            start: base + floats.count - dimensions, count: dimensions
                          )) else { throw NLLBTranslatorError.invalidOutput }
                    return next
                }
            }
            if token == model.tokenizer.endOfSentence { break }
            generated.append(token)
        }

        let result = model.tokenizer.decode(Array(generated.dropFirst(2)))
        guard !result.isEmpty else { throw NLLBTranslatorError.invalidOutput }
        return result
    }

    private static func intTensor(_ ids: [Int]) throws -> ORTValue {
        let values = ids.map(Int64.init)
        let tensorBytes = values.withUnsafeBytes { bytes in
            NSMutableData(bytes: bytes.baseAddress, length: bytes.count)
        }
        return try ORTValue(tensorData: tensorBytes, elementType: .int64,
                            shape: [NSNumber(value: 1), NSNumber(value: ids.count)])
    }

    private static func session(_ environment: ORTEnv, model: URL,
                                optimization: ORTGraphOptimizationLevel) throws -> ORTSession {
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(Int32(min(4, ProcessInfo.processInfo.activeProcessorCount)))
        try options.setGraphOptimizationLevel(optimization)
        return try ORTSession(env: environment, modelPath: model.path, sessionOptions: options)
    }
}
