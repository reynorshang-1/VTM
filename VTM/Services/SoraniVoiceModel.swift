import Foundation

nonisolated enum SoraniVoiceModel {
    static let revision = "64037ebd9dedeacb7b946752d474a3a265b3f853"
    static let downloadURL = URL(string: "https://huggingface.co/RevgeAI/vekol-tts-ckb-edge/resolve/\(revision)/model.onnx?download=true")!
    private static let bytes: Int64 = 77_071_526
    private static let sha256 = "92a30317e6e9a5bf7f61cca4e6f37d7ecff495677169e83e085757760c033f39"
    private static let storageLock = NSLock()

    private static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "VTMModels/VekolVoice/\(revision)", directoryHint: .isDirectory)
    }

    static var file: URL { directory.appending(path: "model.onnx", directoryHint: .notDirectory) }
    static var isInstalled: Bool { matchesSize(file) }

    static func verify(_ file: URL) throws {
        try ModelIntegrity.verify(file, bytes: bytes, digest: sha256)
    }

    @concurrent
    static func install(from source: URL) async throws {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        if isInstalled { return }
        guard matchesSize(source) else { throw VoiceFileError.invalidFile }

        let manager = FileManager.default
        var folder = directory
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try folder.setResourceValues(excluded)

        let staged = folder.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: staged) }
        try manager.copyItem(at: source, to: staged)
        try verify(staged)
        try Task.checkCancellation()

        try storageLock.withLock {
            guard !isInstalled else { return }
            if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            try manager.moveItem(at: staged, to: file)
        }
    }

    static func remove() throws {
        try storageLock.withLock {
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func matchesSize(_ url: URL) -> Bool {
        let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return attributes?.isRegularFile == true && attributes?.fileSize.map(Int64.init) == bytes
    }

    private enum VoiceFileError: LocalizedError {
        case invalidFile

        var errorDescription: String? { "请选择完整的 Vekol 索拉尼语 model.onnx（约 77 MB）。" }
    }
}
