import Foundation

nonisolated enum QwenModel {
    static let filename = "qwen3.5-2b-sorani-q4_k_m.gguf"
    static let revision = "2674a8980b5061b2fa7a838312f8f5e883b7b7f3"
    static let repository = URL(string: "https://huggingface.co/SoftMaxRD/Qwen3.5-2B-Kurdish-Sorani/blob/\(revision)/gguf/\(filename)")!
    private static let bytes: Int64 = 1_285_207_968
    private static let digest = "200ef60d0ebf9f76fb1fd94b555dcf3153784b0ce34573cc04df2ea03cce6b56"
    private static let storageLock = NSLock()

    private static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: "VTMModels/QwenSorani", directoryHint: .isDirectory)
            .appending(path: revision, directoryHint: .isDirectory)
    }

    static var file: URL { directory.appending(path: filename, directoryHint: .notDirectory) }
    static var isInstalled: Bool { matchesSize(file) }

    @concurrent
    static func install(from source: URL) async throws {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        if isInstalled { return }
        guard matchesSize(source) else { throw Failure.invalidFile }

        let manager = FileManager.default
        let staging = directory.deletingLastPathComponent()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }

        let copy = staging.appending(path: filename)
        try manager.copyItem(at: source, to: copy)
        try ModelIntegrity.verify(copy, bytes: bytes, digest: digest)
        try Task.checkCancellation()

        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var localDirectory = staging
        try localDirectory.setResourceValues(excluded)
        try storageLock.withLock {
            guard !isInstalled else { return }
            try removeModelDirectory()
            try manager.moveItem(at: staging, to: directory)
        }
    }

    static func remove() throws {
        try storageLock.withLock { try removeModelDirectory() }
    }

    private static func removeModelDirectory() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private static func matchesSize(_ url: URL) -> Bool {
        guard let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            return false
        }
        return attributes.isRegularFile == true && attributes.fileSize.map(Int64.init) == bytes
    }

    enum Failure: LocalizedError {
        case invalidFile, notInstalled

        var errorDescription: String? {
            switch self {
            case .invalidFile: return "请选择完整的 qwen3.5-2b-sorani-q4_k_m.gguf 文件（1.29 GB）。"
            case .notInstalled: return "请在模型管理中导入 Qwen 的 GGUF 文件。"
            }
        }
    }
}
