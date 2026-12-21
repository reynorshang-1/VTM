import Foundation

@main
struct BuzzSmoke {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        // Synthetic input exercises the real model path without recording speech.
        // The returned words are not a test of Sorani recognition accuracy.
        let samples = (0..<32_000).map { Float(0.02 * sin(2 * Double.pi * 220 * Double($0) / 16_000)) }
        let recognizer = try await SoraniRecognizer.prepare(directory: directory)
        let text = try await recognizer.transcribe(samples: samples)
        print("::notice::BuzzASR loaded all Core ML components and completed local transcription (\(text.count) characters).")
    }
}
