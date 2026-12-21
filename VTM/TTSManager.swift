//
//  TTSManager.swift
//  VTM
//
//  TTS 语音合成管理器 - AVSpeechSynthesizer
//

import Foundation
import AVFoundation
import Combine

class TTSManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published private(set) var isSpeaking = false
    @Published private(set) var playbackError: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtterance: AVSpeechUtterance?
    private var voiceTask: Task<Void, Never>?
    private var localPlayer: AVAudioPlayer?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// 朗读文本
    /// - Parameters:
    ///   - text: 要朗读的文本
    ///   - language: BCP-47 语言代码 (默认 en-US)
    @discardableResult
    func speak(text: String, language: String = "en-US") -> Bool {
        guard !text.isEmpty else { return false }
        if Translator.shortCode(language) == "ckb", SoraniVoiceModel.isInstalled {
            return speakSorani(text)
        }
        guard let voice = systemVoice(for: language) else { return false }
        stopSpeaking()
        playbackError = nil
        configurePlaybackSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        print("🔊 TTS: 使用语音 \(utterance.voice?.language ?? "unknown")")

        utterance.rate = 0.48          // 稍慢，更清晰
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.1   // 给音频系统预热时间
        utterance.postUtteranceDelay = 0.05

        activeUtterance = utterance
        isSpeaking = true
        synthesizer.speak(utterance)
        return true
    }

    func canSpeak(language: String) -> Bool {
        (Translator.shortCode(language) == "ckb" && SoraniVoiceModel.isInstalled) || systemVoice(for: language) != nil
    }

    private func systemVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let code = Translator.shortCode(language)
        return voices.first { $0.language.caseInsensitiveCompare(language) == .orderedSame }
            ?? voices.first { Translator.shortCode($0.language) == code }
    }

    private func speakSorani(_ text: String) -> Bool {
        guard let configuration = Bundle.main.url(forResource: "vekol-tts-ckb", withExtension: "json") else {
            playbackError = VekolTTSError.invalidConfig.localizedDescription
            return false
        }
        let previous = voiceTask
        stopSpeaking()
        playbackError = nil
        isSpeaking = true
        voiceTask = Task { [weak self] in
            if let previous { await previous.value }
            do {
                let audio = try await VekolTTS.render(text: text, model: SoraniVoiceModel.file, configuration: configuration)
                try Task.checkCancellation()
                guard let self else { return }
                configurePlaybackSession()
                let player = try AVAudioPlayer(data: audio, fileTypeHint: AVFileType.wav.rawValue)
                player.delegate = self
                localPlayer = player
                guard player.play() else { throw VekolTTSError.playbackFailed }
            } catch {
                guard let self, !Task.isCancelled else { return }
                localPlayer = nil
                isSpeaking = false
                playbackError = error.localizedDescription
            }
        }
        return true
    }

    /// 配置纯播放音频会话
    private func configurePlaybackSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("⚠️ TTS 音频会话失败: \(error.localizedDescription)")
        }
    }

    /// 停止播放
    func stopSpeaking() {
        voiceTask?.cancel()
        localPlayer?.stop()
        localPlayer = nil
        activeUtterance = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isSpeaking = false
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        print("🔊 TTS: 播放开始")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    private func finish(_ utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.activeUtterance === utterance else { return }
            self.activeUtterance = nil
            self.isSpeaking = false
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard self.localPlayer === player else { return }
            self.localPlayer = nil
            self.isSpeaking = false
            if !flag { self.playbackError = VekolTTSError.playbackFailed.localizedDescription }
        }
    }
}
