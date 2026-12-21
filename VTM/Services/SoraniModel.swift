import Foundation

nonisolated enum SoraniModel {
    static let folderName = "buzzasr-sorani-ckb-4bit"
    static let revision = "36db7870d0b7934369dc7893f932f578af15c3b4"
    static let repository = URL(string: "https://huggingface.co/UIDUser-NSB/BuzzASR-Sorani-CoreML/tree/\(revision)/\(folderName)")!

    private struct File {
        let path: String
        let bytes: Int64
        let digest: String
    }

    private static let files: [File] = [
        File(path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, digest: "4a70e51c7a786650f9a1f694a2f7dd9d31ec3309d6d715976315c18e7c2c39fd"),
        File(path: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 409, digest: "c89f8b41d2da380f69ee9f3671b2afd9b8bd561b1f7e03836aa59525fc5d4453"),
        File(path: "AudioEncoder.mlmodelc/metadata.json", bytes: 2042, digest: "dacc8494d2f54a4dc091f599cb13a003da98bc56"),
        File(path: "AudioEncoder.mlmodelc/model.mil", bytes: 8820810, digest: "f7b1a610af6fbb624976306605d2e4cab5e27224"),
        File(path: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 322900736, digest: "00812f5fa7242509d12b5b62e11ab73be9d7a68e517606e10f97023a3127f8db"),
        File(path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, digest: "d5c2f8b1e652060835b69228148fd7d73c1eb43d7822b122fec65c45cf8ba450"),
        File(path: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 390, digest: "78987f52f99d65dd25974792e7740d6a5a40c6e76b764719c8bb0cf95dc54de8"),
        File(path: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1949, digest: "754019ffd1b01c9be3600b4b3a463bff15d43904"),
        File(path: "MelSpectrogram.mlmodelc/model.mil", bytes: 10145, digest: "1c39ce5f91af3f5861dd16251ac86c98f7b6b0cc"),
        File(path: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 373376, digest: "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49"),
        File(path: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, digest: "8c025ad19055dc837a61cdc869f5d1e79bb8a4a530f70b7bfa5015d9e37586d7"),
        File(path: "TextDecoder.mlmodelc/coremldata.bin", bytes: 698, digest: "7ed55d41bd4c96dd4c17527ff1e26a927c8e31377d79eaf89de2532a2b5d6231"),
        File(path: "TextDecoder.mlmodelc/metadata.json", bytes: 5113, digest: "fffb6d9ed7f908e544e8509c6cb4673bf0b91235"),
        File(path: "TextDecoder.mlmodelc/model.mil", bytes: 899543, digest: "3a197f268cbc06ad5d66407752f84f73c6172568"),
        File(path: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 559256836, digest: "59b8ebc046a61117b453050ea98b8e460ae6774d9f5140bacf0f36f7771fe3b8"),
        File(path: "config.json", bytes: 1196, digest: "8b00263315d691527e2e19699feeade3b6d86b27"),
        File(path: "generation_config.json", bytes: 812, digest: "5801dd4231fa27d275fe5936b72b13e3a3e4d6bc"),
        File(path: "tokenizer.json", bytes: 5622464, digest: "60b1922b16edbd90dbc528efdc55b4b00215d22c"),
        File(path: "tokenizer_config.json", bytes: 282894, digest: "e8d0584325a05b42fcac1cc6527c30c9d57ef0df"),
    ]

    static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: "VTMModels/BuzzASR", directoryHint: .isDirectory)
            .appending(path: revision, directoryHint: .isDirectory)
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: ".verified").path)
    }

    @concurrent
    static func install(from folder: URL) async throws {
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        let final = directory
        if isInstalled { return }
        let root = final.deletingLastPathComponent()
        let staging = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }

        for file in files {
            try Task.checkCancellation()
            let source = folder.appending(path: file.path)
            let attributes = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard attributes?.isRegularFile == true, attributes?.fileSize.map(Int64.init) == file.bytes else {
                throw ImportFailure.missingFile(file.path)
            }
            let copy = staging.appending(path: file.path)
            try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: source, to: copy)
            try ModelIntegrity.verify(copy, bytes: file.bytes, digest: file.digest)
        }

        try Task.checkCancellation()
        try Data().write(to: staging.appending(path: ".verified"))
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var staged = staging
        try staged.setResourceValues(excluded)
        try manager.moveItem(at: staging, to: final)
    }

    static func remove() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private enum ImportFailure: LocalizedError {
        case missingFile(String)

        var errorDescription: String? {
            switch self {
            case .missingFile(let path): return "缺少有效的 \(path)。请选择完整的 \(folderName) 文件夹。"
            }
        }
    }
}
