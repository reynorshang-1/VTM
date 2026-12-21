import SwiftUI
import UniformTypeIdentifiers

struct QwenModelView: View {
    @EnvironmentObject private var translator: Translator
    @Binding var installing: Bool
    @State private var selecting = false
    @State private var installed = QwenModel.isInstalled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Qwen3.5 Sorani · 试译", systemImage: "globe")
                .font(.headline)
            Text("索拉尼语 ↔ 中文、阿拉伯语 · 本地推理 · 1.29 GB")
                .font(.caption)
                .foregroundStyle(.secondary)
            if installed {
                Toggle("使用 Qwen 试译", isOn: Binding(
                    get: { translator.usesQwen },
                    set: { translator.setUsesQwen($0) }
                ))
                .disabled(translator.isTranslating)
            } else if installing {
                ProgressView("正在复制并校验 GGUF…")
            } else {
                HStack {
                    Button("导入 GGUF") { selecting = true }
                        .buttonStyle(.borderedProminent)
                    Link("模型文件", destination: QwenModel.repository)
                        .buttonStyle(.bordered)
                }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 12))
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.data]) { result in
            do {
                install(try result.get())
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ModelDownloaded"))) { _ in
            installed = QwenModel.isInstalled
        }
    }

    private func install(_ file: URL) {
        guard !installing else { return }
        installing = true
        error = nil
        Task {
            defer { installing = false }
            do {
                try await QwenModel.install(from: file)
                installed = true
                NotificationCenter.default.post(name: Notification.Name("ModelDownloaded"), object: nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
