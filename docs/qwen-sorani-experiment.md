# VTM 的 Qwen Sorani 离线试译

`experiment/qwen-sorani` 提供索拉尼语与简体中文、现代标准阿拉伯语之间的四个试译方向。VTM 在转写后调用本地 llama.cpp，优先使用 Metal。NLLB-200 是默认引擎，中文和阿拉伯语之间由现有 ML Kit 本地语言包处理。

## 在 iPhone 上试用

1. 用自己的侧载工具安装本分支 GitHub Actions 生成的未签名 IPA。
2. 将下面命令下载的 `gguf/qwen3.5-2b-sorani-q4_k_m.gguf` 复制到 iPhone 的「文件」。权重约 1.29 GB。
3. 在 VTM 的「设置 → 模型管理」中选择「导入 GGUF」，等待复制和 SHA-256 校验完成，再打开「使用 Qwen 试译」。
4. 开启飞行模式，选择索拉尼语与中文或阿拉伯语的一个方向。复测同一句话时，关闭试译开关即可切回 NLLB。请分别记录识别原文、译文和松开录音到译文出现的时间。

```powershell
hf download SoftMaxRD/Qwen3.5-2B-Kurdish-Sorani gguf/qwen3.5-2b-sorani-q4_k_m.gguf --revision 2674a8980b5061b2fa7a838312f8f5e883b7b7f3 --local-dir "$HOME\VTM-Qwen"
```

Qwen 处理文字。索拉尼语录音仍需安装 BuzzASR Core ML 识别模型，中文和阿拉伯语录音需安装 Whisper。朗读依赖 iOS 本地音色。

## 两个候选的差异

| 项目 | Qwen3.5-2B-Kurdish-Sorani | SeamlessM4T v2 Large |
| --- | --- | --- |
| 语言依据 | 模型卡列出索拉尼语和英语。涉及中文、阿拉伯语的四个方向需实际评测 | Meta 官方列出索拉尼语 `ckb`、普通话 `cmn` 和标准阿拉伯语 `arb` 的文本输入与输出 |
| 本地推理 | 现有 `Q4_K_M` GGUF，可用 llama.cpp 和 Metal | 2.3B 权重和语音模块，需要为 iOS 选定要部署的子图、转换及量化 |
| 语音 | 由 VTM 的独立语音模块处理 | 官方支持索拉尼语语音输入，索拉尼语输出为文本 |
| 权重许可 | Apache 2.0 | CC BY-NC 4.0 |

两个模型的手机端速度和译文优劣应按相同语料实测。译文检查包括目标语言、否定词、时间、数量、人名和地名。索拉尼语和阿拉伯语共用部分字母，仅凭文字脚本无法识别串语。建议分别统计首次加载与后续短句延迟。

[Qwen 模型卡](https://huggingface.co/SoftMaxRD/Qwen3.5-2B-Kurdish-Sorani) · [SeamlessM4T 官方语言表](https://github.com/facebookresearch/seamless_communication/blob/main/docs/m4t/README.md#supported-languages) · [Meta 模型许可](https://github.com/facebookresearch/seamless_communication#license)

## 源码与验证

- `VTM/Services/Qwen/QwenModel.swift` 校验指定 GGUF 并将其保存到应用的本地模型目录。IPA 只内嵌运行时。
- `VTM/Services/Qwen/VTMQwen.c` 和 `QwenTranslation.swift` 使用固定的非思考提示、逐 token 解码和每句独立上下文。`QwenTranslator.swift` 串行推理，在 Whisper 准备加载和系统内存警告时释放会话。
- `VTM/Translator.swift` 仅在显式开启试译并匹配四个目标方向时分流到 Qwen。`QwenModelView.swift` 提供导入与开关。
- GitHub Actions 使用 macOS 构建 arm64 Release，并校验 IPA 内的 llama.cpp。单独的 Qwen 工作流在禁止网络的进程里运行固定权重的四向样本。

## 试验版构建记录

提交 `af137da` 在 Xcode 26.6 下通过 arm64 Release 编译和打包校验。IPA 为 98,926,358 字节，SHA-256 为 `4752bb0e4bc4375acb2982c85c59fff707b378e5365687cbdf9d501045a8ea99`。NLLB 分词回归测试通过。手机端的延迟和飞行模式下的语音流程需要用侧载设备验证。 [构建记录](https://github.com/reynorshang-1/VTM/actions/runs/50744955251) · [未签名 IPA](https://github.com/reynorshang-1/VTM/actions/runs/50744955251/artifacts/17413978023)
