import Foundation

@main
struct NLLBSmoke {
    static func main() async {
        do {
            let model = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let translator = NLLBTranslator()
            try translator.loadModel(
                named: "Xenova NLLB-200",
                encoderPath: model.appending(path: "encoder_model_quantized.onnx"),
                decoderPath: model.appending(path: "decoder_model_merged_quantized.onnx"),
                tokenizerPath: model.appending(path: "tokenizer.json")
            )
            let cases = [
                ("zh", "ckb", "你好世界", #"[\p{Arabic}]"#),
                ("ckb", "zh", "سڵاو جیهان", #"[\p{Han}]"#),
                ("ar", "ckb", "مرحبا بالعالم", #"[\p{Arabic}]"#),
                ("ckb", "ar", "سڵاو جیهان", #"[\p{Arabic}]"#),
            ]
            for (source, target, input, script) in cases {
                let text = try await translator.translateAsync(text: input, sourceLang: source, targetLang: target)
                guard text != input, text.range(of: script, options: .regularExpression) != nil else {
                    print("::error::NLLB \(source) → \(target) returned unexpected text \(text)")
                    exit(1)
                }
                print("::notice::NLLB \(source) → \(target) completed with \(text)")
            }
        } catch {
            print("::error title=NLLB inference::\(error.localizedDescription)")
            exit(1)
        }
    }
}
