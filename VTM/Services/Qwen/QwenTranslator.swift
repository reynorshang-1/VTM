import Foundation
import UIKit

nonisolated final class QwenTranslator: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vtm.qwen.translator", qos: .userInitiated)
    private let stateLock = NSLock()
    private var session: QwenLocalSession?
    private var loadGeneration: UInt64 = 0

    override init() {
        super.init()
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(unload), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        notifications.addObserver(self, selector: #selector(unload), name: Notification.Name("WhisperWillLoad"), object: nil)
    }

    @objc func unload() {
        stateLock.withLock {
            loadGeneration &+= 1
            session = nil
        }
    }

    func translate(_ text: String, pair: QwenTranslationPair) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result {
                    let local = try self.loadIfNeeded()
                    return try local.translate(text, pair: pair)
                })
            }
        }
    }

    private func loadIfNeeded() throws -> QwenLocalSession {
        let (cached, generation) = stateLock.withLock { (session, loadGeneration) }
        if let cached { return cached }
        guard QwenModel.isInstalled else { throw QwenModel.Failure.notInstalled }
        let local = try QwenLocalSession(model: QwenModel.file, preferMetal: true)
        // A memory warning during initialization also invalidates this load.
        return try stateLock.withLock {
            guard loadGeneration == generation else { throw QwenTranslationError.modelLoadFailed }
            session = local
            return local
        }
    }
}
