import AVFoundation
import Foundation

@main
struct VekolSmoke {
    static func main() async throws {
        let model = URL(fileURLWithPath: CommandLine.arguments[1])
        let config = URL(fileURLWithPath: CommandLine.arguments[2])
        let wave = URL(fileURLWithPath: CommandLine.arguments[3])
        try SoraniVoiceModel.verify(model)

        let clock = ContinuousClock()
        let start = clock.now
        let audio = try await VekolTTS.render(text: "سڵاو، چۆنی؟ کاتژمێر ٩ دێم.", model: model, configuration: config)
        let elapsed = start.duration(to: clock.now)
        try audio.write(to: wave)
        let file = try AVAudioFile(forReading: wave)
        guard file.fileFormat.sampleRate == 22_050, file.fileFormat.channelCount == 1,
              file.fileFormat.commonFormat == .pcmFormatInt16, file.length >= 22_050 else {
            throw VekolTTSError.invalidAudio
        }
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        print("::notice::Vekol generated \(String(format: "%.2f", seconds)) s of 22.05 kHz mono audio offline in \(elapsed).")
    }
}
