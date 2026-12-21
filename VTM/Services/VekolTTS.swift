import Foundation

nonisolated enum VekolTTSError: LocalizedError {
    case invalidConfig
    case unsupportedText
    case invalidAudio
    case playbackFailed

    var errorDescription: String? {
        switch self {
        case .invalidConfig: return "索拉尼语音色的字符配置无效。"
        case .unsupportedText: return "这段文本没有可以朗读的索拉尼文字。"
        case .invalidAudio: return "索拉尼语音色未生成有效音频。"
        case .playbackFailed: return "无法播放索拉尼语音频。"
        }
    }
}

nonisolated enum VekolTTS {
    private struct Configuration: Decodable {
        struct Audio: Decodable { let sample_rate: UInt32 }
        struct Inference: Decodable {
            let noise_scale: Float
            let length_scale: Float
            let noise_w: Float
        }
        let audio: Audio
        let inference: Inference
        let phoneme_id_map: [String: [Int64]]
    }

    @concurrent
    static func render(text: String, model: URL, configuration: URL) async throws -> Data {
        try Task.checkCancellation()
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configuration))
        let phrases = try VekolText(ids: config.phoneme_id_map).phrases(for: text)
        guard !phrases.isEmpty else { throw VekolTTSError.unsupportedText }

        let environment = try ORTEnv(loggingLevel: .warning)
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(2)
        let session = try ORTSession(env: environment, modelPath: model.path, sessionOptions: options)
        guard let outputName = try session.outputNames().first else { throw VekolTTSError.invalidConfig }
        let scales = config.inference
        let controls = try tensor([scales.noise_scale, scales.length_scale, scales.noise_w], type: .float, shape: [3])
        let speaker = try tensor([Int64(0)], type: .int64, shape: [1])
        let rate = config.audio.sample_rate
        var samples: [Float] = []

        for tokens in phrases {
            try Task.checkCancellation()
            let rendered: [Float] = try autoreleasepool {
                let input = try tensor(tokens, type: .int64, shape: [1, NSNumber(value: tokens.count)])
                let length = try tensor([Int64(tokens.count)], type: .int64, shape: [1])
                let values = try session.run(withInputs: [
                    "input": input, "input_lengths": length, "scales": controls, "sid": speaker,
                ], outputNames: [outputName], runOptions: nil)
                guard let output = values[outputName],
                      try output.tensorTypeAndShapeInfo().elementType == .float else {
                    throw VekolTTSError.invalidAudio
                }
                return try withExtendedLifetime(output) {
                    let waveform = try output.tensorData() as Data
                    return waveform.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                }
            }
            if !samples.isEmpty { samples.append(contentsOf: repeatElement(0, count: Int(rate / 8))) }
            samples.append(contentsOf: rendered)
        }
        try Task.checkCancellation()
        return try wave(samples: samples, sampleRate: rate)
    }

    private static func tensor<T>(_ values: [T], type: ORTTensorElementDataType, shape: [NSNumber]) throws -> ORTValue {
        let storage = values.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress, length: $0.count) }
        return try ORTValue(tensorData: storage, elementType: type, shape: shape)
    }

    private static func wave(samples: [Float], sampleRate: UInt32) throws -> Data {
        guard let byteCount = UInt32(exactly: samples.count * 2), byteCount <= UInt32.max - 36,
              let peak = samples.lazy.filter(\.isFinite).map({ abs($0) }).max(), peak > 0.0001 else {
            throw VekolTTSError.invalidAudio
        }
        let gain = 0.9 / peak
        var data = Data(capacity: Int(byteCount) + 44)
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(byteCount + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(sampleRate * 2)
        data.appendLittleEndian(UInt16(2))
        data.appendLittleEndian(UInt16(16))
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(byteCount)
        let pcm = samples.map { sample in
            Int16(sample.isFinite ? (sample * gain * 32_767).rounded() : 0).littleEndian
        }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

nonisolated private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
