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

## 中索双向试译修订

应用把翻译任务和原文放在同一条用户消息中，使用目标语言说明和简短示例。中文原文出现已识别的相对时间词时，提示词提供时间词表。含时间的完整示例曾将实际输入的「九点」替换成示例里的「八点」，所以这类输入采用词表。中文译文在本机转成简体。

Qwen 解码显式识别 ChatML 结束标记，短句采用较小的生成上限。短句被扩写成段落时，应用拒绝采用该输出。识别区和译文区显示本句的语种，译文区还显示实际出结果的引擎，对话模式可以继续切换下一轮方向。

索拉尼语转中文时，如果转写末尾连着多个没有宾语的介词，VTM 会保留识别区的完整转写。Qwen 翻译可辨明的前半段，译文用省略号标记中断。Qwen 复述翻译指令时，应用拒绝将那段文字用于显示或朗读。离线测试覆盖实际报告的「بەیەکەوە لە بە」及其另一种键盘拼写。

使用原来的 Qwen Q4 权重和应用的推理代码，在禁网 Runner 上验证了中索双向的五条样本。「你好」「你好呀」均译为「سڵاو」。「سڵاو」译为「你好」，「ئەمڕۆ ناچمە نەخۆشخانە.」译为「今天不去医院」。「明天上午九点见」保留了明天、上午、九点和见面。两条涉及阿拉伯语的样本未通过。测试直接调用 Qwen，iPhone 的运行质量和延迟仍需验证。 [Qwen 离线复测](https://github.com/reynorshang-1/VTM/actions/runs/50783343588)

提交 `ba21e21` 在 Xcode 26.6 下通过 iPhone arm64 Release 编译和未签名 IPA 校验。IPA 为 98,999,077 字节，SHA-256 为 `57358afc5121fc5cb0e459b9c7730a21a6b2cae311e33f571651e01ba1c7a65c`。 [构建记录](https://github.com/reynorshang-1/VTM/actions/runs/50783343650) · [新版 IPA](https://github.com/reynorshang-1/VTM/actions/runs/50783343650/artifacts/17431185160)

## 初版构建记录

提交 `083d572` 在 Xcode 26.6 下通过 arm64 Release 编译和打包校验。IPA 为 98,928,738 字节，SHA-256 为 `ee92cca0b07e9e67b2d046e2e3d5beea59abe49d041826601a3621eb786ca32d`。NLLB 分词回归测试通过。手机端的延迟和飞行模式下的语音流程需要用侧载设备验证。 [构建记录](https://github.com/reynorshang-1/VTM/actions/runs/50746805047) · [未签名 IPA](https://github.com/reynorshang-1/VTM/actions/runs/50746805047/artifacts/17415591230)

## 初版四向推理结果

macOS Runner 下载并校验了指定 GGUF，模型在禁网进程中用约 31 秒加载。八个用例中四个未通过基础检查。返回文本的用例耗时约 79 至 260 秒，部分译文仍有明显错误。这些时间来自该 Runner。

| 方向 | 两个用例的结果 |
| --- | --- |
| 索拉尼语 → 中文 | 两例均未生成符合目标语言检查的译文 |
| 索拉尼语 → 阿拉伯语 | 一例原样复述，另一例输出仍是索拉尼语 |
| 中文 → 索拉尼语 | 问候语未通过检查。医院句子的译文漏掉了今天不去和上午 9 点 |
| 阿拉伯语 → 索拉尼语 | 问候语产生索拉尼文。订房句子只保留了需要一间房，丢掉拒绝订两间房的语义 |

这版 Qwen 适合留作实验，日常路由默认使用 NLLB。四向准确率的下一项候选是 SeamlessM4T 的文本翻译链路。 [Qwen 离线测试](https://github.com/reynorshang-1/VTM/actions/runs/50744228865) · [NLLB 对照](https://github.com/reynorshang-1/VTM/actions/runs/50732647169)

## 接入 SeamlessM4T 的文本路径

用同一批输入测试官方文本翻译模型，映射 VTM 的 `zh`、`ckb`、`ar` 到 `cmn`、`ckb`、`arb`。比较实际译文后，再验证文本编码器、带缓存的解码器和分词器能否转换为 iOS 上可用的模型，并在手机上实测内存和首句延迟。

将通过检验的文本后端接入 `Translator.translateAsync` 的索拉尼语分支。VTM 负责把语音识别的转写交给翻译后端，再按目标语言调用本地朗读。
