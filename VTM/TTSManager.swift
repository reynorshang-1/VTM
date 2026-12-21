//
//  TTSManager.swift
//  VTM
//
//  TTS 语音合成管理器 - AVSpeechSynthesizer
//

import Foundation
import AVFoundation
import Combine

class TTSManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isSpeaking: Bool = false

    private let synthesizer = AVSpeechSynthesizer()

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
        let code = Translator.shortCode(language)
        let voices = AVSpeechSynthesisVoice.speechVoices()
        guard let voice = voices.first(where: { $0.language.caseInsensitiveCompare(language) == .orderedSame })
            ?? voices.first(where: { Translator.shortCode($0.language) == code }) else { return false }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        configurePlaybackSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        print("🔊 TTS: 使用语音 \(utterance.voice?.language ?? "unknown")")

        utterance.rate = 0.48          // 稍慢，更清晰
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.1   // 给音频系统预热时间
        utterance.postUtteranceDelay = 0.05

        DispatchQueue.main.async {
            self.isSpeaking = true
        }

        synthesizer.speak(utterance)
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
        guard synthesizer.isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        print("🔊 TTS: 播放开始")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        print("🔊 TTS: 播放完成")
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
    }
}
