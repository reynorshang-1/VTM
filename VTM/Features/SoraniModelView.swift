import SwiftUI
import UniformTypeIdentifiers

struct SoraniModelView: View {
    @State private var selectingFolder = false
    @Binding var installing: Bool
    @State private var installed = SoraniModel.isInstalled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("BuzzASR · کوردیی سۆرانی", systemImage: "mic.badge.plus")
                .font(.headline)
            Text("索拉尼语识别 · Core ML · 898 MB")
                .font(.caption)
                .foregroundStyle(.secondary)
            if installed {
                Label("已导入", systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            } else if installing {
                ProgressView("正在复制并校验模型…")
            } else {
                Text("将完整的 buzzasr-sorani-ckb-4bit 文件夹保存到「文件」，然后选择导入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("导入模型文件夹") { selectingFolder = true }
                        .buttonStyle(.borderedProminent)
                    Link("模型文件", destination: SoraniModel.repository)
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
        .fileImporter(isPresented: $selectingFolder, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get()
                install(folder)
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ModelDownloaded"))) { _ in
            installed = SoraniModel.isInstalled
        }
    }

    private func install(_ folder: URL) {
        guard !installing else { return }
        installing = true
        error = nil
        Task {
            defer { installing = false }
            do {
                try await SoraniModel.install(from: folder)
                installed = true
                NotificationCenter.default.post(name: Notification.Name("ModelDownloaded"), object: nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
