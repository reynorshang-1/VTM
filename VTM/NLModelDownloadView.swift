import SwiftUI

struct NLModelDownloadButton: View {
    let model: NLModel
    @Binding var downloading: Bool
    @EnvironmentObject private var translator: Translator
    @State private var task: Task<Void, Never>?
    @State private var currentFile = 0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if downloading {
                ProgressView(value: Double(currentFile), total: Double(model.files.count))
                Text("正在下载第 \(currentFile + 1)/\(model.files.count) 个文件…")
                    .font(.caption)
                Button("取消下载") { task?.cancel() }
                    .buttonStyle(.bordered)
            } else if model.isFullyDownloaded {
                Label("已下载", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .contextMenu {
                        Button("删除模型", role: .destructive, action: remove)
                            .disabled(translator.isTranslating)
                    }
            } else {
                Button("下载 NLLB-200") { start() }
                    .buttonStyle(.bordered)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .font(.subheadline)
        .onDisappear { task?.cancel() }
    }

    private func start() {
        guard task == nil, !downloading else { return }
        error = nil
        downloading = true
        task = Task {
            defer {
                task = nil
                downloading = false
            }
            do {
                for (index, file) in model.files.enumerated() {
                    currentFile = index
                    try Task.checkCancellation()
                    if !file.exists() { try await Self.download(file) }
                }
                NotificationCenter.default.post(name: Notification.Name("ModelDownloaded"), object: nil)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    @concurrent
    private static func download(_ file: NLModelFile) async throws {
        guard let url = URL(string: file.url) else { throw URLError(.badURL) }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        try ModelIntegrity.verify(temporary, bytes: file.fileSize, digest: file.sha256)
        try Task.checkCancellation()
        let destination = file.localURL
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: destination)
        }
    }

    private func remove() {
        guard !translator.isTranslating else { return }
        translator.unloadNLLB()
        do {
            for file in model.files where FileManager.default.fileExists(atPath: file.localURL.path) {
                try FileManager.default.removeItem(at: file.localURL)
            }
        } catch {
            self.error = error.localizedDescription
        }
        NotificationCenter.default.post(name: Notification.Name("ModelDownloaded"), object: nil)
    }
}
