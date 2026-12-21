import CryptoKit
import Foundation

nonisolated enum ModelIntegrity {
    static func verify(_ url: URL, bytes: Int64, digest: String) throws {
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        guard try reader.seekToEnd() == UInt64(bytes) else { throw Failure.invalidFile(url.lastPathComponent) }
        try reader.seek(toOffset: 0)

        // Hugging Face reports SHA-256 for LFS objects and a Git blob ID for
        // small files stored directly in the pinned commit.
        let isGitBlob = digest.count == 40
        var gitHash = Insecure.SHA1()
        var sha256 = SHA256()
        if isGitBlob {
            gitHash.update(data: Data("blob \(bytes)\0".utf8))
        }
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            if isGitBlob {
                gitHash.update(data: chunk)
            } else {
                sha256.update(data: chunk)
            }
        }
        let actual = isGitBlob ? Array(gitHash.finalize()) : Array(sha256.finalize())
        guard actual.map({ String(format: "%02x", $0) }).joined() == digest else {
            throw Failure.invalidFile(url.lastPathComponent)
        }
    }

    private enum Failure: LocalizedError {
        case invalidFile(String)

        var errorDescription: String? {
            switch self {
            case .invalidFile(let filename): return "模型校验失败：\(filename)。请准备完整的指定版本。"
            }
        }
    }
}
