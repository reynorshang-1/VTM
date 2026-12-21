# VTM 索拉尼语录音和离线朗读

## 录音与翻译

点按麦克风开始录音，点按停止图标结束并翻译。选择「取消录音」会丢弃当前录音。对话模式共用这个操作。

VTM 打开时会在后台优先加载已导入的 BuzzASR，即使当前源语言是中文。回到 App 或选中索拉尼语时也会检查是否需要加载。索拉尼语录音可以立即开始，并复用正在进行的加载或已加载的模型。界面在加载时显示「正在加载 BuzzASR」，开始转写后显示「识别中」。转写完成后显示识别耗时。

需要使用 Whisper 识别其他源语言时，VTM 先释放 BuzzASR，再加载 Whisper。启动时尚未导入 BuzzASR 的设备会按当前源语言准备识别模型。

Qwen 试译达到生成上限、未输出所需文字或复述原文时，VTM 使用已安装的 NLLB-200 重译同一份转写，并在结果旁标明使用的引擎。可以在「模型管理」关闭试译，直接使用 NLLB。没有安装 NLLB 时，应用会保留转写并提示安装。

## 导入 Vekol 音色

1. 下载固定版本的 `model.onnx`，约 77 MB，保存到 iPhone 的「文件」。 [下载 Vekol 音色](https://huggingface.co/RevgeAI/vekol-tts-ckb-edge/resolve/64037ebd9dedeacb7b946752d474a3a265b3f853/model.onnx?download=true)
2. 打开「设置 → 模型管理 → Vekol · 索拉尼语音色 → 导入音色」，选择下载的文件。应用完成 SHA-256 校验后显示「音色已导入」。
3. 将翻译目标设为索拉尼语。译文旁的扬声器播放本机合成的语音。「翻译后自动播放语音」也适用。

Vekol 是 Darvan Shvan 和 Revge 发布的索拉尼语男声，采用 ONNX Runtime 在设备上生成 22.05 kHz 单声道音频，许可为 CC BY-NC 4.0。音色权重单独导入，IPA 包含字符表、许可和推理代码。 [模型卡](https://huggingface.co/RevgeAI/vekol-tts-ckb-edge) · [许可与来源](https://github.com/Revge/vekol-tts-ckb-edge/blob/724942e959709f024f0eecdcf67fde4616a9ab42/NOTICE)

## 验证

macOS arm64 Runner 使用应用的 Swift 和 ONNX 推理代码校验模型，并在禁止联网的进程里用约 1.85 秒合成了 3.01 秒的有效单声道 WAV。合成质量、识别延迟和点按录音需要在 iPhone 上验证。 [离线音色测试](https://github.com/reynorshang-1/VTM/actions/runs/50775062952)

提交 `084b468` 使用 macOS 15 arm64 和 Xcode 26.3 编译。未签名 Release IPA 为 99,016,868 字节，SHA-256 为 `64a165154613fdff27fed1ccc8455a8ef34a53b1ce19ae96cf91c7cd4c95a663`。构建任务重新下载并校验了 IPA，NLLB 分词回归测试也已通过。 [Release 构建](https://github.com/reynorshang-1/VTM/actions/runs/50775064130) · [下载 IPA](https://github.com/reynorshang-1/VTM/actions/runs/50775064130/artifacts/17427455616)
