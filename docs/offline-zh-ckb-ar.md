# 中文、索拉尼语和阿拉伯语的离线使用

当前流程需要一次模型准备。模型就绪后，在 iPhone 上关闭蜂窝数据和 Wi-Fi，再冷启动 VTM 验证。

| 功能 | 中文与阿拉伯语 | 索拉尼语 |
| --- | --- | --- |
| 语音识别 | Whisper Small，whisper.cpp | BuzzASR 4-bit，WhisperKit 和 Core ML |
| 文字翻译 | 中阿互译使用 ML Kit 的中文和阿拉伯语语言包 | 涉及索拉尼语的四个方向使用 NLLB-200 |
| 朗读 | 设备已安装的中文或阿拉伯语音色 | 系统提供索拉尼语音色时可朗读，否则显示译文 |

## 准备模型

1. 重新签名并安装 GitHub Actions 生成的 IPA。进入 VTM 的 **设置 → 模型管理**。
2. 下载 Whisper Small、NLLB-200 以及 ML Kit 的中文和阿拉伯语语言包。
3. 登录 Hugging Face 并申请 BuzzASR 模型仓库访问权限。可在电脑上用 Hugging Face CLI 下载固定版本，之后把完整文件夹传到 iPhone 的「文件」中。[BuzzASR 模型页](https://huggingface.co/UIDUser-NSB/BuzzASR-Sorani-CoreML)

       hf auth login
       hf download UIDUser-NSB/BuzzASR-Sorani-CoreML \
         --revision 36db7870d0b7934369dc7893f932f578af15c3b4 \
         --include 'buzzasr-sorani-ckb-4bit/**' \
         --local-dir BuzzASR

4. 在 BuzzASR 卡片点击 **导入模型文件夹**，选择上一步下载的 **buzzasr-sorani-ckb-4bit**。VTM 会核对 19 个文件并显示「已导入」。下载用的令牌留在 Hugging Face CLI 或 GitHub Actions Secret 中。iPhone 上的导入使用本地文件。

## 飞行模式验收

- 在 iPhone 17 Pro Max 开启飞行模式并关闭 Wi-Fi。完全退出再启动 VTM。
- 选择中文、کوردیی سۆرانی 或阿拉伯语。测试中文↔索拉尼语、中文↔阿拉伯语、索拉尼语↔阿拉伯语。记录每个方向的识别原文、译文、朗读及延迟。
- 打开对话模式，轮流录三轮。每轮都应在所选的两种语言之间交换方向，重播应使用上一轮译文的音色。
- 对比短句、数字、专名、噪声和口音。由母语者核验索拉尼语和阿拉伯语质量。

应用使用 **ckb** 标记索拉尼语，NLLB 使用 **ckb_Arab**。BuzzASR 的 **fa** 参数只用于 WhisperKit 解码。缺少本地模型时，VTM 会提示准备模型。译文朗读取决于系统音色。

macOS 的 Core ML 检查使用合成音频，能验证组件装载和转写调用。手机麦克风、语言包、音色、内存与飞行模式仍需实机验收。

## 当前构建结果

- Ubuntu Runner 使用已绑定的 Hugging Face Secret 下载并校验了固定版本的 19 个 BuzzASR 文件，共 898,180,142 字节。[下载验证](https://github.com/reynorshang-1/VTM/actions/runs/50729406727/attempts/2)
- 提交 2cb0582 通过 Xcode 26.6 的 iOS arm64 Release 编译、打包和回下载校验。Artifact ZIP 内含 VTM-unsigned.ipa 和 SHA-256 文件。IPA 仍需重新签名后安装。[下载 IPA](https://github.com/reynorshang-1/VTM/actions/runs/50732647173/artifacts/17409575307)
- NLLB 的六向词表检查通过。禁网 ONNX 测试跑完了涉及索拉尼语的四个翻译方向。中译索拉尼的「你好世界」样例出现了词义偏差，需继续评估模型质量。[ONNX 推理记录](https://github.com/reynorshang-1/VTM/actions/runs/50732647169)
- macOS 上的 BuzzASR 首个受限文件通过认证。随后下载 AudioEncoder.mlmodelc/analytics/coremldata.bin 时收到 HTTP 302，curl 退出码 56。Core ML 转写检查因此跳过，未重复下载。[macOS 检查记录](https://github.com/reynorshang-1/VTM/actions/runs/50732647173/job/156551355396)
