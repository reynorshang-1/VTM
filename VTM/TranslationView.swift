//
//  TranslationView.swift
//  VTM
//
//  翻译主界面 — 点按录音、识别、翻译和朗读
//

import SwiftUI
import UIKit
import AVFoundation
import Combine
import NaturalLanguage

struct TranslationView: View {
    @ObservedObject private var strings = AppStrings.shared
    @EnvironmentObject var speechRecognizer: SpeechRecognizer
    @EnvironmentObject private var translator: Translator
    @EnvironmentObject private var ttsManager: TTSManager
    @Environment(\.scenePhase) private var scenePhase

    @State private var sourceText: String = ""
    @State private var translatedText: String = ""

    /// 翻译完成后是否自动播放
    @AppStorage("autoPlayTranslation") private var autoPlay = true

    /// 是否自动检测源语言
    @AppStorage("autoDetectLanguage") private var autoDetectLanguage = true

    /// 对话模式：双人交替翻译
    @AppStorage("conversationMode") private var conversationMode = false

    @State private var recordedPair: (source: String, target: String, detect: Bool)?
    @State private var recognitionTime: Duration?
    @State private var sourceTextLanguage = "zh"
    @State private var translatedTextLanguage = "en"
    @State private var translationEngine: String?

    private var fixedSource: Bool {
        Translator.usesExplicitSource(translator.sourceLanguage, translator.targetLanguage)
    }
    private var usesSoraniASR: Bool { translator.sourceLanguage == "ckb" }
    private var canRecord: Bool {
        usesSoraniASR ? SoraniModel.isInstalled : !WhisperModel.downloadedModels().isEmpty
    }

    @State private var recordingStart: Task<Void, Never>?

    /// 是否正在转写中
    @State private var isTranscribing = false

    /// 页面级错误消息（置顶显示，可关闭）
    @State private var topErrorMessage: String?
    @State private var showTopError = false

    /// 行内语言选择器
    @State private var showSourceLanguagePicker = false
    @State private var showTargetLanguagePicker = false

    /// 复制成功 toast
    @State private var showCopyToast = false

    /// 麦克风权限被拒绝提示
    @State private var showMicDeniedAlert = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                // 全屏背景
                Color(.systemBackground)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 0) {

                        // MARK: - 标题 + 引擎状态（双指示器）
                        headerSection
                            .padding(.top, 0)
                            .padding(.bottom, 6)

                        // MARK: - 语言标识（可点击切换 + 交换按钮）
                        languageBar
                            .disabled(recordingStart != nil || speechRecognizer.isRecording ||
                                      isTranscribing || translator.isTranslating)
                            .padding(.bottom, 16)

                        // 将识别/翻译结果稍微下推
                        Spacer().frame(height: 12)

                        // MARK: - 识别文本（自适应高度）
                        sourceTextSection
                            .padding(.bottom, 10)

                        // MARK: - 翻译结果（自适应高度）
                        translatedTextSection

                        // 避免太贴底部按钮，留少量呼吸空间
                        Spacer(minLength: 60)

                        // MARK: - 录音区域
                        if isTranscribing || translator.isTranslating {
                            if translator.isTranslating {
                                ProgressView("正在翻译…")
                            }
                        } else if canRecord {
                            if conversationMode {
                                conversationButtonArea
                            } else {
                                recordButtonArea
                            }
                        } else {
                            modelNotLoadedView
                        }
                    }
                    .frame(minHeight: geometry.size.height - geometry.safeAreaInsets.bottom)
                    .padding(.horizontal, 14)
                    .padding(.bottom, geometry.safeAreaInsets.bottom + 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // MARK: - 顶部错误横幅（浮层，不占用布局空间）
                if showTopError, let msg = topErrorMessage {
                    topErrorBanner(msg)
                }
            }
        }
        .onAppear(perform: readSiriTranslateText)
        .onChange(of: translator.sourceLanguage) { _, _ in
            prepareSelectedSpeechRecognizer()
        }
        .onDisappear(perform: cancelRecording)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cancelRecording() }
        }
        .onChange(of: speechRecognizer.errorMessage) { _, message in
            if let message { showTopErrorMessage(message) }
        }
        .onChange(of: ttsManager.playbackError) { _, message in
            if let message { showTopErrorMessage(message) }
        }
        // 行内语言选择器 Sheet
        .sheet(isPresented: $showSourceLanguagePicker) {
            LanguagePickerView(
                title: "选择源语言",
                currentLanguage: translator.sourceLanguage,
                onSelect: { code in
                    translator.setLanguages(source: code, target: translator.targetLanguage)
                },
                isSourcePicker: true,
                allowsAutomatic: !fixedSource
            )
        }
        .sheet(isPresented: $showTargetLanguagePicker) {
            LanguagePickerView(
                title: "选择目标语言",
                currentLanguage: translator.targetLanguage,
                onSelect: { code in
                    translator.setLanguages(source: translator.sourceLanguage, target: code)
                },
                isSourcePicker: false,
                allowsAutomatic: false
            )
        }
    }

    // MARK: - 顶部错误横幅

    private func topErrorBanner(_ message: String) -> some View {
        VStack {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.white)
                Text(message)
                    .font(.caption)
                    .foregroundColor(.white)
                    .lineLimit(3)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showTopError = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.8))
                        .font(.system(size: 18))
                }
            }
            .padding(12)
            .background(Color.red.opacity(0.92))
            .cornerRadius(10)
            .shadow(color: .red.opacity(0.3), radius: 4)
            .padding(.horizontal, 16)
            .padding(.top, 4)

            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.easeInOut(duration: 0.25), value: showTopError)
        .zIndex(100)
    }

    private func showTopErrorMessage(_ message: String) {
        withAnimation(.easeInOut(duration: 0.25)) {
            topErrorMessage = message
            showTopError = true
        }
        // 5 秒后自动消失
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if topErrorMessage == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showTopError = false
                }
            }
        }
    }

    // MARK: - 标题区 (三引擎状态指示: Whisper + ML Kit + NLLB)

    private var headerSection: some View {
        VStack(spacing: 10) {
            Text(L10n: "VTM 语音翻译")
                .font(.title2)
                .fontWeight(.bold)

            HStack(spacing: 10) {
                // 语音识别模型状态
                engineChip(
                    icon: "waveform.circle.fill",
                    label: usesSoraniASR ? "BuzzASR" : "Whisper",
                    isReady: usesSoraniASR ? speechRecognizer.isSoraniModelLoaded : speechRecognizer.isModelLoaded,
                    badge: "必需"
                )

                // ML Kit 主力翻译引擎
                if translator.isUsingMLKit {
                    if translator.isMLKitDownloading {
                        engineChip(
                            icon: "arrow.down.circle.fill",
                            label: "ML Kit · 下载中",
                            isReady: false
                        )
                    } else {
                        engineChip(
                            icon: "sparkles",
                            label: "ML Kit",
                            isReady: translator.isMLKitReady
                        )
                    }
                }

                // NLLB 后备引擎
                if translator.isUsingQwen {
                    engineChip(
                        icon: "globe",
                        label: "Qwen · 试译",
                        isReady: QwenModel.isInstalled
                    )
                } else if translator.isNLLBReady {
                    engineChip(
                        icon: "globe.asia.australia.fill",
                        label: LocalizedStringKey(translator.isUsingMLKit ? "NLLB 后备" : "NLLB-200"),
                        isReady: true,
                        isFallback: translator.isUsingMLKit,
                        badge: translator.isUsingMLKit ? "后备" : "必需"
                    )
                } else if translator.isNLLBLoading {
                    engineChip(
                        icon: "hourglass",
                        label: "NLLB · 加载中",
                        isReady: false,
                        badge: translator.isUsingMLKit ? "后备" : "必需"
                    )
                } else if translator.isNLLBDownloaded {
                    engineChip(
                        icon: "tray.full",
                        label: "NLLB · 备用",
                        isReady: false,
                        badge: translator.isUsingMLKit ? "后备" : "必需"
                    )
                } else {
                    engineChip(
                        icon: "globe.asia.australia.fill",
                        label: "NLLB",
                        isReady: false,
                        badge: translator.isUsingMLKit ? "后备" : "必需"
                    )
                }
            }

            if speechRecognizer.isPreparingSoraniModel && !speechRecognizer.isLoadingModel &&
                !isTranscribing && !translator.isTranslating {
                ProgressView {
                    Text(L10n: "正在加载 BuzzASR")
                        .font(.caption)
                }
                .controlSize(.small)
            }
        }
    }

    private func engineChip(icon: String, label: LocalizedStringKey, isReady: Bool, isFallback: Bool = false, badge: String? = nil) -> some View {
        let baseColor: Color = isReady ? (isFallback ? .gray : .green) : .orange
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(label)
                    .font(.caption2)
                    .fontWeight(.medium)
            }
            .foregroundColor(isReady ? (isFallback ? .secondary : .green) : .orange)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.adaptiveChipBg(base: baseColor))
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.adaptiveChipBorder(base: baseColor), lineWidth: 0.5)
            )

            // 🏷 角标（"必需"/"后备"）
            if let badge = badge {
                Text(LocalizedStringKey(badge))
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(badge == "必需" ? Color.blue : Color.gray)
                    .cornerRadius(4)
                    .offset(x: 4, y: -6)
            }
        }
    }

    // MARK: - 语言标识（可点击切换 + 交换按钮）

    private var languageBar: some View {
        HStack(spacing: 8) {
            // 源语言（可点击）
            Button {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()
                showSourceLanguagePicker = true
            } label: {
                HStack(spacing: 4) {
                    if autoDetectLanguage && !fixedSource {
                        Text(L10n: "自动")
                            .font(.headline)
                            .foregroundColor(.blue)
                    } else {
                        Text(translator.sourceLanguageDisplay)
                            .font(.headline)
                            .foregroundColor(.blue)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.blue.opacity(0.6))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.adaptiveBlueTranslucent)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)

            // 交换按钮
            Button {
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                    translator.setLanguages(
                        source: translator.targetLanguage,
                        target: translator.sourceLanguage
                    )
                }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)
                    .padding(6)
                    .background(Color(.systemGray5))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)

            // 目标语言（可点击）
            Button {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()
                showTargetLanguagePicker = true
            } label: {
                HStack(spacing: 4) {
                    Text(translator.targetLanguageDisplay)
                        .font(.headline)
                        .foregroundColor(.green)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.green.opacity(0.6))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.adaptiveGreenMedium)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)

            // 对话模式切换
            Button {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()
                withAnimation(.easeInOut(duration: 0.25)) {
                    conversationMode.toggle()
                }
            } label: {
                Image(systemName: conversationMode ? "person.2.fill" : "person.fill")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(conversationMode ? .blue : .secondary)
                    .padding(6)
                    .background(conversationMode ? Color.blue.opacity(0.12) : Color(.systemGray5))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 识别结果

    private var sourceTextSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L10n: "识别结果", systemImage: "ear")
                if !sourceText.isEmpty {
                    Text(L10n: Translator.displayName(for: sourceTextLanguage))
                }
                Spacer()
                if let elapsed = recognitionTime {
                    let parts = elapsed.components
                    let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
                    Text("\(strings.get("识别耗时")) \(seconds.formatted(.number.precision(.fractionLength(1)))) s")
                }
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .padding(.horizontal, 4)

            ZStack {
                ScrollView {
                    Group {
                        if !sourceText.isEmpty {
                            Text(sourceText)
                        } else if speechRecognizer.isRecording {
                            Text(L10n: "正在聆听...")
                        } else if !isTranscribing {
                            Text(L10n: "点按麦克风开始录音")
                        }
                    }
                        .font(.body)
                        .padding(12)
                        .frame(maxWidth: .infinity,
                               alignment: Translator.readsRightToLeft(sourceTextLanguage) && !sourceText.isEmpty ? .trailing : .leading)
                        .animation(.easeInOut, value: sourceText)
                }
                .frame(minHeight: 90, maxHeight: 180)
                .background(Color(.systemGray6))
                .cornerRadius(10)

                // 🔄 "识别中..." 指示器 — 放在文本框内部居中位置
                if isTranscribing && sourceText.isEmpty {
                    VStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.9)
                            .tint(.orange)
                        HStack(spacing: 4) {
                            Text(L10n: speechRecognizer.isPreparingSoraniModel ? "正在加载 BuzzASR" : "识别中")
                                .font(.subheadline)
                                .foregroundColor(.orange)
                            AnimatedDots()
                        }
                    }
                    .padding(16)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut, value: isTranscribing)
        }
    }

    // MARK: - 翻译结果

    private var translatedTextSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L10n: "翻译结果", systemImage: "text.bubble")
                if !translatedText.isEmpty {
                    Text(L10n: Translator.displayName(for: translatedTextLanguage))
                    Spacer()
                    if let translationEngine {
                        Text(L10n: translationEngine)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)

            ZStack {
                ScrollView {
                    HStack {
                        Group {
                            if !translatedText.isEmpty {
                                Text(translatedText)
                            } else if !isTranscribing {
                                Text(L10n: "翻译将显示在这里")
                            }
                        }
                            .font(.body)
                            .padding(12)
                            .frame(maxWidth: .infinity,
                                   alignment: Translator.readsRightToLeft(translatedTextLanguage) && !translatedText.isEmpty ? .trailing : .leading)

                        if !translatedText.isEmpty {
                            // 复制按钮 — 加大触控区域 + 背景
                            Button(action: {
                                UIPasteboard.general.string = translatedText
                                let generator = UINotificationFeedbackGenerator()
                                generator.notificationOccurred(.success)
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showCopyToast = true
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        showCopyToast = false
                                    }
                                }
                            }) {
                                Image(systemName: "doc.on.doc")
                                    .font(.body)
                                    .foregroundColor(.secondary)
                                    .frame(width: 36, height: 36)
                                    .background(Color(.systemGray5))
                                    .cornerRadius(8)
                            }
                            .padding(.trailing, 4)

                            if ttsManager.canSpeak(language: Translator.toBCP47(translatedTextLanguage)) {
                                Button(action: {
                                    speakTranslation(translatedText, language: translatedTextLanguage)
                                }) {
                                    Image(systemName: ttsManager.isSpeaking
                                          ? "speaker.wave.2.fill"
                                          : "speaker.wave.2")
                                        .font(.title3)
                                        .foregroundColor(ttsManager.isSpeaking ? .green : .blue)
                                        .frame(width: 36, height: 36)
                                }
                                .padding(.trailing, 8)
                            }
                        }
                    }
                    .animation(.easeInOut, value: translatedText)
                }
                .frame(minHeight: 90, maxHeight: 180)
                .background(Color.adaptiveGreenTranslucent)
                .cornerRadius(10)

                // 🎉 复制成功 Toast
                if showCopyToast {
                    VStack {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.white)
                            Text(L10n: "已复制")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.adaptiveToastBg)
                        .cornerRadius(16)
                        .padding(.top, 8)

                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            if !translatedText.isEmpty, !ttsManager.canSpeak(language: Translator.toBCP47(translatedTextLanguage)) {
                if translatedTextLanguage == "ckb" {
                    Button {
                        NotificationCenter.default.post(name: Notification.Name("SwitchToSettingsTab"), object: nil)
                    } label: {
                        Text(L10n: "导入索拉尼语音色以朗读")
                    }
                    .font(.caption)
                    .padding(.horizontal, 4)
                } else {
                    Text(L10n: "此语言暂无可用的本地音色")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
        .alert(AppStrings.shared.get("麦克风未开启"), isPresented: $showMicDeniedAlert) {
            Button(AppStrings.shared.get("前往设置")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button(AppStrings.shared.get("取消"), role: .cancel) {}
        } message: {
            Text(L10n: "请在系统设置中允许 VTM 访问麦克风以使用语音翻译功能。")
        }
    }

    // MARK: - 录音区域

    private var recordButtonArea: some View {
        VStack(spacing: 8) {
            if !translator.isUsingQwen && !translator.isUsingMLKit && !translator.isNLLBReady {
                // 只有当前语言对需要 NLLB 时才警告（zh↔en 走 ML Kit，不需要 NLLB）
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                        .font(.caption2)
                    if translator.isNLLBLoading {
                        Text(L10n: "备用翻译模型加载中...")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    } else if translator.isNLLBDownloaded {
                        Text(L10n: "备用翻译模型未加载")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    } else {
                        Text(L10n: "备用翻译模型未下载")
                            .font(.caption2)
                            .foregroundColor(.orange)
                        Button("去下载") {
                            NotificationCenter.default.post(
                                name: NSNotification.Name("SwitchToSettingsTab"),
                                object: nil
                            )
                        }
                        .font(.caption2)
                        .foregroundColor(.blue)
                    }
                }
                .padding(.bottom, 4)
            }

            let recording = speechRecognizer.isRecording
            let color: Color = recording ? .red : .blue
            Button(action: toggleRecording) {
                Image(systemName: recording ? "stop.fill" : "mic.fill")
                    .font(.title)
                    .foregroundStyle(.white)
                    .frame(width: 82, height: 82)
                    .background(color, in: Circle())
                    .shadow(color: color.opacity(0.45), radius: 10)
                    .frame(width: 104, height: 104)
                    .overlay(Circle().strokeBorder(color.opacity(0.2), lineWidth: 2.5))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(recordingStart != nil)
            .accessibilityLabel(Text(L10n: recording ? "结束录音并翻译" : "点按说话"))

            if recording {
                Text(L10n: "结束录音并翻译")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(role: .cancel, action: cancelRecording) {
                    Text(L10n: "取消录音")
                        .frame(minHeight: 44)
                }
                .font(.subheadline)
            } else {
                if speechRecognizer.isLoadingModel && !usesSoraniASR {
                    ProgressView("正在加载 Whisper…")
                } else {
                    Text(L10n: "点按说话")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - 对话模式按钮

    /// 对话模式：单按钮自动轮流切换翻译方向

    private var conversationButtonArea: some View {
        VStack(spacing: 10) {
            // 方向指示器
            HStack(spacing: 8) {
                Text(translator.sourceLanguageDisplay)
                    .font(.subheadline)
                    .foregroundColor(.blue)
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(translator.targetLanguageDisplay)
                    .font(.subheadline)
                    .foregroundColor(.green)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(.systemGray6))
            .cornerRadius(8)

            recordButtonArea
        }
    }

    // MARK: - 模型未加载提示

    private var modelNotLoadedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 42))
                .foregroundStyle(.orange, .orange.opacity(0.35))
                .padding(.bottom, 2)

            Text(usesSoraniASR ? "需要导入索拉尼语识别模型" : "需要下载语音识别模型")
                .font(.title3)
                .fontWeight(.semibold)

            Text(usesSoraniASR ? "在模型管理中导入 BuzzASR 文件夹。" : "下载 Whisper Small 后可离线识别。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)

            Button {
                NotificationCenter.default.post(
                    name: NSNotification.Name("SwitchToSettingsTab"),
                    object: nil
                )
            } label: {
                Label(L10n: "前往设置下载模型", systemImage: "gearshape")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 2)
        }
        .padding(28)
        .background(Color(.systemGray6))
        .cornerRadius(16)
    }

    // MARK: - Actions

    /// 读取 Siri Shortcuts 传入的翻译文本
    private func readSiriTranslateText() {
        let key = "SiriTranslateText"
        var pendingText: String?

        // 优先从 App Group 读取
        if let shared = UserDefaults(suiteName: "group.com.alexzhang.VTM") {
            pendingText = shared.string(forKey: key)
            if pendingText != nil { shared.removeObject(forKey: key) }
        }

        // 备用：标准 UserDefaults
        if pendingText == nil {
            pendingText = UserDefaults.standard.string(forKey: key)
            if pendingText != nil { UserDefaults.standard.removeObject(forKey: key) }
        }

        guard let text = pendingText, !text.isEmpty else { return }

        let source = translator.sourceLanguage
        let target = translator.targetLanguage
        sourceText = text
        sourceTextLanguage = source
        recognitionTime = nil
        translatedText = ""
        Task { await translateAndPresent(text, source: source, target: target, turn: false) }
    }

    private func prepareSelectedSpeechRecognizer() {
        guard recordingStart == nil, !speechRecognizer.isRecording,
              !isTranscribing, !translator.isTranslating else { return }
        if usesSoraniASR {
            speechRecognizer.preloadSoraniModel()
        } else {
            Task {
                guard !usesSoraniASR, !translator.isTranslating,
                      !speechRecognizer.isPreparingSoraniModel, !speechRecognizer.isSoraniModelLoaded else { return }
                await speechRecognizer.loadDefaultModel()
            }
        }
    }

    private func toggleRecording() {
        if speechRecognizer.isRecording {
            stopRecordingAndTranslate()
            return
        }
        guard recordingStart == nil, !isTranscribing, !translator.isTranslating else { return }

        let source = translator.sourceLanguage
        let target = translator.targetLanguage
        let detect = autoDetectLanguage && !fixedSource && !conversationMode
        recordingStart = Task {
            defer { recordingStart = nil }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard granted else {
                showMicDeniedAlert = true
                return
            }
            if source != "ckb", !speechRecognizer.isModelLoaded {
                await speechRecognizer.loadDefaultModel()
            }
            guard !Task.isCancelled else { return }
            guard speechRecognizer.canStartRecording(for: source) else {
                showTopErrorMessage(source == "ckb" ? "请先导入 BuzzASR 模型。" : "请先加载 Whisper 模型。")
                return
            }
            do {
                ttsManager.stopSpeaking()
                try speechRecognizer.startRecording(language: detect ? nil : source)
                recordedPair = (source, target, detect)
                sourceTextLanguage = source
                recognitionTime = nil
                sourceText = ""
                translatedText = ""
            } catch {
                showTopErrorMessage("录音启动失败：\(error.localizedDescription)")
            }
        }
    }

    private func cancelRecording() {
        recordingStart?.cancel()
        recordedPair = nil
        speechRecognizer.cancelRecording()
    }

    private func stopRecordingAndTranslate() {
        guard speechRecognizer.isRecording, let pair = recordedPair else { return }
        recordedPair = nil
        isTranscribing = true
        let clock = ContinuousClock()
        let started = clock.now
        let turn = conversationMode
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            let text = await speechRecognizer.stopRecording()
            isTranscribing = false
            guard !text.isEmpty else {
                if speechRecognizer.errorMessage == nil {
                    showTopErrorMessage(strings.get("未检测到语音，请再试一次"))
                }
                return
            }
            recognitionTime = started.duration(to: clock.now)

            let detected = pair.detect ? LanguageDetector.detectSourceLanguage(text: text, currentLanguage: pair.source) : nil
            let source = detected ?? pair.source
            if let detected {
                translator.setLanguages(source: detected, target: pair.target)
                autoDetectLanguage = false
            }
            sourceText = text
            sourceTextLanguage = source
            await translateAndPresent(text, source: source, target: pair.target, turn: turn)
        }
    }

    private func translateAndPresent(_ text: String, source: String, target: String, turn: Bool) async {
        do {
            let result = try await translator.translateAsync(
                text: text, source: source, target: target, speechRecognizer: speechRecognizer
            )
            translatedText = result.text
            translatedTextLanguage = target
            translationEngine = result.engine
            if !result.text.isEmpty {
                TranslationHistoryManager.shared.addRecord(
                    sourceText: text, translatedText: result.text,
                    sourceLanguage: source, targetLanguage: target
                )
                if autoPlay { speakTranslation(result.text, language: target) }
                if turn { translator.setLanguages(source: target, target: source) }
            }
        } catch {
            showTopErrorMessage("翻译失败：\(error.localizedDescription)")
        }
    }

    private func speakTranslation(_ text: String, language: String) {
        ttsManager.speak(text: text, language: Translator.toBCP47(language))
    }
}

// MARK: - AnimatedDots 组件

/// 三点动画加载指示器 — "识别中..."
struct AnimatedDots: View {
    @ObservedObject private var strings = AppStrings.shared
    @State private var dotCount = 0

    private let timer = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(String(repeating: ".", count: (dotCount % 3) + 1))
            .font(.caption2)
            .foregroundColor(.orange)
            .monospacedDigit()
            .onReceive(timer) { _ in
                dotCount += 1
            }
    }
}

// MARK: - LanguagePickerView 行内语言选择器

/// 语言选择 Sheet — 15 种常用语言 + 自动检测（仅在源语言选择器）
struct LanguagePickerView: View {
    @ObservedObject private var strings = AppStrings.shared
    let title: String
    let currentLanguage: String
    let onSelect: (String) -> Void
    let isSourcePicker: Bool
    let allowsAutomatic: Bool

    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoDetectLanguage") private var autoDetectLanguage = true

    var body: some View {
        NavigationStack {
            List {
                // 自动检测（仅源语言选择器）
                if isSourcePicker && allowsAutomatic {
                    Button {
                        let generator = UIImpactFeedbackGenerator(style: .light)
                        generator.impactOccurred()
                        autoDetectLanguage = true
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: "sparkles")
                                .foregroundColor(.blue)
                            Text(L10n: "自动")
                                .foregroundColor(.primary)
                            Spacer()
                            if autoDetectLanguage {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }

                ForEach(Translator.languages, id: \.code) { lang in
                    Button {
                        let generator = UIImpactFeedbackGenerator(style: .light)
                        generator.impactOccurred()
                        if isSourcePicker { autoDetectLanguage = false }
                        onSelect(lang.code)
                        dismiss()
                    } label: {
                        HStack {
                            Text(LocalizedStringKey(lang.name))
                                .foregroundColor(.primary)
                            Spacer()
                            if !(isSourcePicker && allowsAutomatic && autoDetectLanguage) && lang.code == currentLanguage {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    TranslationView()
        .environmentObject(SpeechRecognizer())
        .environmentObject(Translator())
        .environmentObject(TTSManager())
}
