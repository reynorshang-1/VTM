import SwiftUI
import UniformTypeIdentifiers

struct SoraniVoiceView: View {
    @Binding var installing: Bool
    @State private var selecting = false
    @State private var installed = SoraniVoiceModel.isInstalled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Vekol · 索拉尼语音色", systemImage: "speaker.wave.2")
                .font(.headline)
            Text(L10n: "离线朗读 · 77 MB · 非商业许可")
                .font(.caption)
                .foregroundStyle(.secondary)
            if installed {
                Label(L10n: "音色已导入", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if installing {
                ProgressView { Text(L10n: "正在校验音色…") }
            } else {
                HStack {
                    Button { selecting = true } label: { Text(L10n: "导入音色") }
                        .buttonStyle(.borderedProminent)
                    Link(destination: SoraniVoiceModel.downloadURL) { Text(L10n: "下载音色") }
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
            switch result {
            case .success(let url): install(url)
            case .failure(let error): self.error = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ModelDownloaded"))) { _ in
            installed = SoraniVoiceModel.isInstalled
        }
    }

    private func install(_ file: URL) {
        guard !installing else { return }
        installing = true
        error = nil
        Task {
            defer { installing = false }
            do {
                try await SoraniVoiceModel.install(from: file)
                NotificationCenter.default.post(name: Notification.Name("ModelDownloaded"), object: nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
