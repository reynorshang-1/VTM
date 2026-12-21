//
//  VTMApp.swift
//  VTM
//
//  应用入口 — 环境对象注入 + 模型自动加载
//

import SwiftUI
import AVFoundation

@main
struct VTMApp: App {
    @StateObject private var speechRecognizer = SpeechRecognizer()
    @StateObject private var ttsManager = TTSManager()
    @StateObject private var translator = Translator()
    @StateObject private var appStrings = AppStrings.shared

    @AppStorage("appColorScheme") private var appColorScheme = "system"
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var hasAppeared = false
    @State private var didEnterBackground = false
    @State private var languageID = UUID()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Bundle.enableLanguageSwitching()
    }

    var body: some Scene {
        WindowGroup {
            let sr = speechRecognizer
            let tr = translator

            Group {
                if hasCompletedOnboarding {
                    ContentView()
                        .id(languageID)
                        .environmentObject(sr)
                        .environmentObject(ttsManager)
                        .environmentObject(tr)
                        .environmentObject(appStrings)
                        .environment(\.locale, appStrings.locale)
                        .preferredColorScheme(colorScheme)
                        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("AppStringsLanguageDidChange"))) { _ in
                            languageID = UUID()
                        }
                        .onAppear {
                            guard !hasAppeared else { return }
                            hasAppeared = true

#if DEBUG
                            CrashDiagnostics.reportLastCrash()
                            CrashDiagnostics.log("APP.LAUNCH: VTM started")
                            CrashDiagnostics.logMemory(tag: "launch")
#endif

                            VTMLog.app("🚀 VTM 启动")

                            ActivationManager.shared.setFirstLaunchDateIfNeeded()

                            prepareSpeechRecognizer()
                        }
                        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ModelDownloaded"))) { _ in
                            prepareSpeechRecognizer()
                        }
                        .onChange(of: scenePhase) { _, newPhase in
                            if newPhase == .background || newPhase == .inactive {
                                CrashDiagnostics.closeFile()
                            }
                            if newPhase == .background {
                                didEnterBackground = true
                            } else if newPhase == .active, didEnterBackground {
                                didEnterBackground = false
                                prepareSpeechRecognizer()
                            }
                        }
                } else {
                    OnboardingView()
                }
            }
        }
    }

    private func prepareSpeechRecognizer() {
        guard !translator.isTranslating else { return }
        if SoraniModel.isInstalled {
            speechRecognizer.preloadSoraniModel()
        } else if translator.sourceLanguage != "ckb" {
            Task {
                guard !translator.isTranslating, !SoraniModel.isInstalled else { return }
                await speechRecognizer.loadDefaultModel()
            }
        }
    }

    private var colorScheme: ColorScheme? {
        switch appColorScheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}
