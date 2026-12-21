//
//  SpeechRecognizer.swift
//  VTM
//
//  基于 whisper.cpp 的本地语音识别引擎
//  - 替代 Apple SFSpeechRecognizer
//  - 完全离线，无需网络
//  - 支持多语言（需下载对应模型）
//

import Foundation
import AVFoundation
import Combine
import whisper
import UIKit

// MARK: - SpeechRecognizer (ObservableObject)

class SpeechRecognizer: ObservableObject {
    @Published var transcribedText: String = ""
    @Published var isRecording: Bool = false
    @Published var errorMessage: String?
    @Published private(set) var isModelLoaded = false
    @Published private(set) var isLoadingModel = false
    @Published private(set) var isTranscribing = false
    @Published private(set) var isPreparingSoraniModel = false
    @Published private var preparedSorani: SoraniRecognizer?

    private var whisperContext: WhisperContext?
    private var audioRecorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var recordingStartTime: Date?

    private var whisperLoad: Task<Void, Never>?
    private var soraniLoad: Task<Void, Never>?
    private var soraniLoadError: Error?

    /// 最短有效录音时长（秒），低于此值视为误触
    static let minRecordingDuration: TimeInterval = 0.5

    /// 短录音时长阈值 — 低于此值视为"可能误触"，使用更严格的过滤策略
    /// 1.2 秒以内的短暂噪音采用更严格的过滤阈值
    static let shortRecordingThreshold: TimeInterval = 1.2

    /// 普通录音 RMS 静音阈值 — 低于此值视为静音
    static let normalSilenceRMS: Float = 0.008

    /// 短录音 RMS 静音阈值 — 更严格（关门声等尖锐噪音峰值高但无持续语音特征）
    /// 提高到 0.025：1 秒左右的环境噪音 RMS 通常 < 0.02，真实语音 > 0.03
    static let shortSilenceRMS: Float = 0.025

    /// 最短有效字符数 — 转录结果少于此值视为噪音幻觉
    /// 设为 2：允许真实短词（"你好"、"乐观"、"可以"等），拒绝单字噪音（"嗯"、"啊"）
    /// "小小姐" 等 3 字已知幻觉由 hallucinationPatterns 黑名单拦截
    static let minTranscriptionLength = 2

    /// 幻觉模式黑名单 — 静音录音时 Whisper 可能产生的伪影
    /// 含这些子串的转录结果直接丢弃
    static let hallucinationPatterns: [String] = [
        "小小姐",     // 短录音 Whisper 幻觉（与训练数据中的影视字幕相关）
        "字幕",      // 日/中文字幕标记幻觉，如 "(字幕：小小姐)"
        "感谢观看",   // 视频结尾伪影
        "订阅",      // YouTube 订阅呼吁
        "点赞",      // 社交媒体伪影
        "♪",        // 音乐符号
        "♫",        // 音乐符号
    ]

    /// 当前录音的语言提示（用于 Whisper initial_prompt 引导标点符号输出）
    private var transcriptionLanguage: String?

    /// 当前录音临时文件路径
    private var recordingFile: URL {
        URL.temporaryDirectory.appending(path: "vtm_recording.wav")
    }

    // MARK: - Lifecycle

    init() {
        // 监听内存警告：内存不足时自动卸载模型防止 OOM 崩溃
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
    }

    // MARK: - Memory Management

    var isSoraniModelLoaded: Bool { preparedSorani != nil }

    func canStartRecording(for language: String) -> Bool {
        language == "ckb" ? SoraniModel.isInstalled : isModelLoaded
    }

    func unload() {
        releaseWhisperModel()
        releaseSoraniModel()
    }

    private func releaseWhisperModel() {
        whisperLoad?.cancel()
        whisperContext = nil
        isModelLoaded = false
    }

    func unloadForTranslation() async {
        // Core ML and whisper.cpp may still be finishing a cancelled load.
        let pendingWhisper = whisperLoad
        let pendingSorani = soraniLoad
        unload()
        await pendingWhisper?.value
        await pendingSorani?.value
    }

    @objc private func handleMemoryWarning() {
        unload()
    }

    // MARK: - Model Loading

    func loadModel(path: String) async {
        guard !isModelLoaded, !isRecording, !isTranscribing else { return }
        if let pending = whisperLoad {
            let needsReplacement = pending.isCancelled
            await pending.value
            if let replacement = whisperLoad {
                await replacement.value
                return
            }
            guard needsReplacement, !isModelLoaded, !isRecording, !isTranscribing else { return }
        }
        releaseSoraniModel()
        let pendingSorani = soraniLoad
        NotificationCenter.default.post(name: Notification.Name("WhisperWillLoad"), object: nil)
        isLoadingModel = true
        let task = Task { @MainActor in
            defer {
                whisperLoad = nil
                isLoadingModel = false
            }
            do {
                if let pendingSorani { await pendingSorani.value }
                try Task.checkCancellation()
                let context = try await Task.detached(priority: .userInitiated) {
                    try WhisperContext.createContext(path: path)
                }.value
                try Task.checkCancellation()
                whisperContext = context
                isModelLoaded = true
                errorMessage = nil
            } catch {
                if !Task.isCancelled {
                    errorMessage = "Whisper 模型加载失败：\(error.localizedDescription)"
                }
            }
        }
        whisperLoad = task
        await task.value
    }

    func loadDefaultModel() async {
        guard let model = WhisperModel.downloadedModels().first else { return }
        await loadModel(path: model.fileURL.path)
    }

    func preloadSoraniModel() {
        guard SoraniModel.isInstalled, !isRecording, !isTranscribing else { return }
        prepareSoraniModel()
    }

    private func prepareSoraniModel() {
        guard soraniLoad == nil, preparedSorani == nil else { return }
        let pendingWhisper = whisperLoad
        releaseWhisperModel()
        soraniLoadError = nil
        NotificationCenter.default.post(name: Notification.Name("WhisperWillLoad"), object: nil)
        isPreparingSoraniModel = true
        soraniLoad = Task(priority: .userInitiated) {
            defer {
                soraniLoad = nil
                isPreparingSoraniModel = false
            }
            do {
                if let pendingWhisper { await pendingWhisper.value }
                try Task.checkCancellation()
                let started = ContinuousClock.now
                let recognizer = try await SoraniRecognizer.prepare(directory: SoraniModel.directory)
                try Task.checkCancellation()
                preparedSorani = recognizer
                VTMLog.speech("BuzzASR load \(started.duration(to: .now))")
            } catch {
                if !Task.isCancelled {
                    soraniLoadError = error
                    VTMLog.error("BuzzASR load failed: \(error.localizedDescription)", category: "Speech")
                }
            }
        }
    }

    private func releaseSoraniModel() {
        soraniLoad?.cancel()
        preparedSorani = nil
        soraniLoadError = nil
    }

    private func transcribeSorani(_ samples: [Float]) async throws -> String {
        let clock = ContinuousClock()
        let start = clock.now
        if let pending = soraniLoad, pending.isCancelled { await pending.value }
        if soraniLoadError == nil { prepareSoraniModel() }
        await soraniLoad?.value
        if let error = soraniLoadError { throw error }
        guard let recognizer = preparedSorani else { throw CancellationError() }
        preparedSorani = nil
        let decodeStart = clock.now
        let text = try await recognizer.transcribe(samples: samples)
        let finish = clock.now
        VTMLog.speech("BuzzASR model wait \(start.duration(to: decodeStart)), transcription \(decodeStart.duration(to: finish))")
        return text
    }

    // MARK: - Recording

    func startRecording(language: String? = nil) throws {
        guard !isRecording, !isTranscribing else { return }
        guard canStartRecording(for: language ?? "auto") else {
            let instruction = language == "ckb" ? "请先导入 BuzzASR 模型。" : "请先下载并加载 Whisper 模型。"
            throw NSError(domain: "VTM.Audio", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: instruction])
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)

        let url = recordingFile
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else {
                throw NSError(domain: "VTM.Audio", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "无法启动麦克风录音。"])
            }
            audioRecorder = recorder
            recordingURL = url
            transcriptionLanguage = language
            recordingStartTime = Date()
            transcribedText = ""
            errorMessage = nil
            isRecording = true
            if language == "ckb" {
                prepareSoraniModel()
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    func cancelRecording() {
        guard isRecording else { return }
        finishRecording()
    }

    func stopRecording() async -> String {
        guard isRecording, let url = recordingURL else { return "" }
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        isTranscribing = true
        defer {
            finishRecording()
            isTranscribing = false
        }
        let duration = recordingStartTime.map { Date().timeIntervalSince($0) } ?? 0
        guard duration >= Self.minRecordingDuration else { return "" }

        let language = transcriptionLanguage
        do {
            let samples = try decodeWaveFile(url)
            guard !samples.isEmpty else { return "" }
            let threshold = duration < Self.shortRecordingThreshold ? Self.shortSilenceRMS : Self.normalSilenceRMS
            let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
            guard rms >= threshold else { return "" }

            let text: String
            if language == "ckb" {
                text = try await transcribeSorani(samples)
            } else {
                guard let context = whisperContext else {
                    errorMessage = "Whisper 模型已卸载，请重新录音。"
                    return ""
                }
                await context.fullTranscribe(samples: samples, language: language, skipPrompt: duration < 2)
                text = await context.getTranscription()
            }

            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("[BLANK_AUDIO]"),
                  trimmed.range(of: #"^\[.*\]$"#, options: .regularExpression) == nil else { return "" }
            if language != "ckb" {
                guard trimmed.count >= Self.minTranscriptionLength,
                      !Self.hallucinationPatterns.contains(where: { trimmed.contains($0) }) else { return "" }
            }
            transcribedText = trimmed
            return trimmed
        } catch {
            errorMessage = "转写失败：\(error.localizedDescription)"
            return ""
        }
    }

    private func finishRecording() {
        audioRecorder?.stop()
        audioRecorder = nil
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
        recordingStartTime = nil
        transcriptionLanguage = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// Read the recording through Core Audio so extra WAV chunks are handled.
private func decodeWaveFile(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let format = file.processingFormat
    guard format.channelCount == 1, format.sampleRate == 16_000,
          let frameCount = AVAudioFrameCount(exactly: file.length), frameCount > 0,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
        throw NSError(domain: "VTM.Audio", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "录音不是有效的 16 kHz 单声道 PCM。"])
    }
    try file.read(into: buffer)
    guard let data = buffer.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
}

// MARK: - WhisperContext (内嵌 Actor)

/// whisper.cpp C 桥接层（actor 保证线程安全）
actor WhisperContext {
    private var context: OpaquePointer

    init(context: OpaquePointer) {
        self.context = context
    }

    deinit {
        whisper_free(context)
    }

    func fullTranscribe(samples: [Float], language: String? = nil, skipPrompt: Bool = false) {
        let maxThreads = max(1, min(8, cpuCount() - 2))
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)

        let langStr = language ?? "auto"
        let promptText = skipPrompt ? nil : Self.initialPrompt(for: langStr)

        params.print_realtime   = true
        params.print_progress   = false
        params.print_timestamps = false
        params.print_special    = false
        params.translate        = false
        params.n_threads        = Int32(maxThreads)
        params.offset_ms        = 0
        params.no_context       = true
        params.single_segment   = false

        langStr.withCString { langPtr in
            params.language = langPtr

            // 📝 标点符号引导：通过 initial_prompt 教 Whisper 输出带标点的文本
            // ML Kit 翻译质量严重依赖输入文本的标点 — 有标点的分句翻译准确得多
            // ⚠️ carry_initial_prompt = false：避免 initial_prompt 被重复注入每个 decode 窗口
            // 与 no_context = true 组合时不会产生训练数据伪影（如 *subs by @dryfus*）
            if let prompt = promptText {
                prompt.withCString { promptPtr in
                    params.initial_prompt       = promptPtr
                    params.carry_initial_prompt = false

                    whisper_reset_timings(context)
                    samples.withUnsafeBufferPointer { samples in
                        if whisper_full(context, params, samples.baseAddress, Int32(samples.count)) != 0 {
                            print("❌ whisper_full 执行失败")
                        }
                    }
                }
            } else {
                whisper_reset_timings(context)
                samples.withUnsafeBufferPointer { samples in
                    if whisper_full(context, params, samples.baseAddress, Int32(samples.count)) != 0 {
                        print("❌ whisper_full 执行失败")
                    }
                }
            }
        }
    }

    // MARK: - initial_prompt 模板

    /// 根据语言返回标点符号引导文本
    /// Whisper 会从这些文本中学习标点风格，从而在输出中更倾向于添加标点
    private static func initialPrompt(for language: String) -> String? {
        switch language {
        // 中文：包含逗号、句号、问号、感叹号
        case "zh", "zh-CN", "zh-TW", "zh-HK", "zh-Hans", "zh-Hant", "chinese":
            return "你好，请问今天天气怎么样？我想去公园散步，但是不知道会不会下雨。好吧，那我们带把伞吧！"

        // 英文：包含 commas, periods, question marks, exclamation marks
        case "en", "en-US", "en-GB", "en-AU", "english":
            return "Hello, how are you today? I'd like to go for a walk, but I'm not sure if it will rain. Well, let's bring an umbrella then!"

        // 日文：包含句読点
        case "ja", "japanese":
            return "こんにちは、今日の天気はどうですか？散歩に行きたいのですが、雨が降るかもしれません。では、傘を持っていきましょう。"

        // 韩文
        case "ko", "korean":
            return "안녕하세요, 오늘 날씨가 어떻습니까? 산책하러 가고 싶은데, 비가 올지 모르겠네요. 그럼, 우산을 가져갑시다."

        // 其他语言：使用通用英文提示（包含标点）
        default:
            return "Hello, how are you? I'd like to go for a walk, but I'm not sure about the weather. Well, let's go anyway!"
        }
    }

    func getTranscription() -> String {
        var transcription = ""
        for i in 0..<whisper_full_n_segments(context) {
            transcription += String(cString: whisper_full_get_segment_text(context, i))
        }
        // 🛡 安全过滤：去除 whisper 可能产生的训练数据伪影
        // 例如 "*subs by @dryfus*"、"[MUSIC]" 等标记
        var cleaned = transcription
            .replacingOccurrences(of: #"\*[^*]+\*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[MUSIC\]"#, with: "", options: .regularExpression)
        // 清理可能出现的多余空格
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return cleaned
    }

    static func createContext(path: String) throws -> WhisperContext {
        var params = whisper_context_default_params()
#if targetEnvironment(simulator)
        params.use_gpu = false
        print("🔧 模拟器环境，使用 CPU 推理")
#else
        params.flash_attn = true
#endif
        let context = whisper_init_from_file_with_params(path, params)
        if let context {
            return WhisperContext(context: context)
        } else {
            print("❌ 无法加载模型: \(path)")
            throw NSError(domain: "WhisperContext", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法初始化 Whisper 模型上下文"])
        }
    }
}

nonisolated private func cpuCount() -> Int {
    ProcessInfo.processInfo.processorCount
}
