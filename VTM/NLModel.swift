//
//  NLModel.swift
//  VTM
//
//  NLLB-200 ONNX 翻译模型定义 — 可选高级翻译引擎
//  - 一个模型: distilled 600M (量化版 ~917 MB)
//  - Encoder + Decoder + Tokenizer + SentencePiece 四文件
//

import Foundation

// MARK: - Model File Descriptor

/// 单个模型文件描述
nonisolated struct NLModelFile: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let url: String
    let filename: String
    let fileSize: Int64
    let sha256: String

    var localURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(filename)
    }

    func exists() -> Bool {
        let size = try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return size.map(Int64.init) == fileSize
    }

    var formattedSize: String {
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useMB, .useGB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: fileSize)
    }
}

// MARK: - NLModel

nonisolated struct NLModel: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let info: String
    let supportedPairs: String
    let files: [NLModelFile]

    var totalSize: Int64 {
        files.reduce(0) { $0 + $1.fileSize }
    }

    var formattedTotalSize: String {
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useMB, .useGB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: totalSize)
    }

    var isFullyDownloaded: Bool {
        files.allSatisfy { $0.exists() }
    }

    var downloadedCount: Int {
        files.filter { $0.exists() }.count
    }

    var encoderPath: URL? {
        files.first { $0.filename.contains("encoder") }?.localURL
    }

    var decoderPath: URL? {
        files.first { $0.filename.contains("decoder") }?.localURL
    }

    var tokenizerPath: URL? {
        files.first { $0.filename.contains("tokenizer.json") }?.localURL
    }

    var sentencePiecePath: URL? {
        files.first { $0.filename.contains("sentencepiece") }?.localURL
    }

    // MARK: - 唯一模型

    // Keep the download revision aligned with the vocabulary and ONNX tensor layout.
    static let distilled600M = NLModel(
        name: "nllb-200-distilled-600M",
        info: "600M 参数 · ~917 MB · 200 语言",
        supportedPairs: "支持索拉尼语、中文、阿拉伯语等",
        files: [
            NLModelFile(
                name: "Encoder (量化版)",
                url: "https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea/onnx/encoder_model_quantized.onnx",
                filename: "nllb-600M_encoder_quantized.onnx",
                fileSize: 419120483,
                sha256: "5cde664eacba07a62f198857ec6c06e09572b1ebb77c8137f1fa99ac604a3a28"
            ),
            NLModelFile(
                name: "Decoder (量化版)",
                url: "https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea/onnx/decoder_model_merged_quantized.onnx",
                filename: "nllb-600M_decoder_quantized.onnx",
                fileSize: 475505771,
                sha256: "dd66608c2a4194e78f95548fa0e64f24302303698c5b09fa8e1f9e16ec00676b"
            ),
            NLModelFile(
                name: "Tokenizer",
                url: "https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea/tokenizer.json",
                filename: "nllb-600M_tokenizer.json",
                fileSize: 17331224,
                sha256: "8ac789ad7dabea44d41537822d48c516ba358374c51813e2cba78c006e150c94"
            ),
            NLModelFile(
                name: "SentencePiece 模型",
                url: "https://huggingface.co/Xenova/nllb-200-distilled-600M/resolve/261c31d1a5732c67cdd16d80e8d6088507c7ccea/sentencepiece.bpe.model",
                filename: "nllb-600M_sentencepiece.bpe.model",
                fileSize: 4852054,
                sha256: "14bb8dfb35c0ffdea7bc01e56cea38b9e3d5efcdcb9c251d6b40538e1aab555a"
            ),
        ]
    )
}
