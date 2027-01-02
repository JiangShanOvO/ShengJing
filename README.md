# 声镜 · VoiceMirror

> 本地离线专业音频工作台 · 一款面向 Android 手机的单机音频创作工具箱  
> A local-first, offline professional audio workstation for Android.

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Android%208.0%2B-3ddc84.svg)](https://developer.android.com)
[![Version](https://img.shields.io/badge/version-v0.2.4-168dff.svg)](#版本历史--version-history)

- 仓库 / Repository: <https://github.com/JiangShanOvO/VoiceMirror>
- 作者 / Author: **Guo Xinjie** (GitHub: [@JiangShanOvO](https://github.com/JiangShanOvO))
- 版权 / Copyright: `Copyright (c) 2026 Guo Xinjie (GitHub: @JiangShanOvO)`
- 开源协议 / License: [Apache License 2.0](LICENSE)

---

## 中文说明

### 项目简介

**声镜**是一款运行于 Android 的本地离线音频工作台，覆盖「录音 → 分析 → 处理 → 编曲 → 扒谱」的完整链路。所有音频算法均在手机本机完成，不依赖云端服务，也不会上传音频内容。

应用坚持两条产品约束：

1. **纯本地 DSP**：音频分析、降噪、变调、混音、编曲合成、扒谱与 PDF 导出都在设备端执行。
2. **离线优先**：核心功能不需要网络；不接入 AI 音频服务，不收集、不传输用户的录音素材。

### 主要功能

| 模块 | 功能 |
| --- | --- |
| 录音台 | 多设备/多轨原声录制、无损/有损格式、背景音播放（不录入）、提词器、分轨管理 |
| 录音库 | 多轨录音试听、重命名、删除、导出、分轨查看 |
| 音频分析 | 频谱、波形、响度、H1-A1/H1-A3 等声学指标、声音画像与 PDF 报告 |
| 文件转换 | 视频转音频、常用音频格式互转 |
| 音源分离 | 端侧 4-stem 分离（鼓/贝斯/其他/人声），Open-Unmix umxhq ONNX 模型（MIT，随仓分发），流式分离、支持最长 6 分钟音频 |
| 音频处理（单轨） | 波形/频谱编辑、选区处理、变调、EQ、修复、效果链、工程导入/导出、从工程导入（单轨/多轨/编曲） |
| 多轨音频处理 | 多轨时间线、剪辑、淡入淡出、效果链、混音/多声道导出、工程导入/导出、从工程导入（单轨/多轨/编曲） |
| 调音器 | 十二平均律、多乐器模式、自定义 A4 |
| 和声检测 | 和弦识别、调性分析、录音比对 |
| 编曲 | 钢琴卷帘、多乐器音色与搜索、力度/颤音/滑音、框选复制/移动、节拍宽度缩放、MIDI 导入导出、工程导入/导出 |
| 扒谱器 | 实时/录音/录屏扒谱、五线谱/简谱/双谱显示、节拍器、乐谱 PDF 导出 |
| 哼作（Beta） | 选录音/音频 → 本地转音谱 → 曲风与情绪 → 由端侧 V0.2 模型 + 规则基线生成五轨编配 → 试听 / 保存编曲工程 / 导出 MIDI 与旋律 PDF |
| 拼接台 | 多 take 留段拼接、交叉淡化 |
| 节拍器 | 后台播放、拍号与细分、Tap 测速 |
| 关于 | 版本、检查更新（手动选择 GitHub / Gitee 更新源检查最新版 → 下载进度 → 安装）、作者、仓库链接、开源协议与 AI 协助声明 |
| 设置 | 语言切换（简体中文 / English，全应用即时生效并持久化）、主题色系、夜间模式、应用图标 |

> 注：仓库首个基线提交为 `v0.0.17`；当前版本 `v0.2.4` 在 `v0.2.3` 基础上加入全应用中英文切换（设置内「语言 / Language」，英文界面品牌名为 VoiceMirror / HumCompose）与左侧栏布局重排；`v0.2.3` 加入录音台实时处理链与环境检测、多手机主从同步录音、录音库简版体检、可定位问题事件与更丰富分析指标、效果链预设库、可编辑旋律草稿与 MusicXML 导出、下载中心/跨应用收件箱/批量任务（转换、分析、4 轨音源分离）；`v0.2.0` 是第二大版本更新（详见版本历史）。

### 项目结构

```text
.
├── lib/                       # Flutter 界面、状态与纯 Dart 算法
│   ├── screens/               # 录音、分析、处理、编曲、扒谱、哼作、节拍器等页面
│   ├── widgets/               # 通用界面组件
│   ├── hum_composer_engine.dart # 哼作 V0.1 本地编配引擎
│   ├── theme.dart             # 主题色系与夜间模式
│   └── score_pdf.dart         # 乐谱 PDF 导出
├── android/                   # Android 工程与 Kotlin 原生 DSP 引擎
│   ├── app/bundled_assets/    # 启动图标 PNG 与 jump3r JAR 的 Base64 文本（仓库构建前自动解码）
│   ├── app/src/main/assets/   # 模型权重：hum_v0.2_kv.onnx（哼作 V0.2，Apache 2.0 随仓分发）
│   │                          #   umxhq_{vocals,drums,bass,other}.onnx（音源分离 Open-Unmix umxhq，MIT，随仓分发）
│   └── app/src/main/kotlin/com/chenglu/recorder/
├── README.md                  # 中英双语说明（本文件）
├── LICENSE                    # Apache License 2.0 全文
├── NOTICE                     # 版权与第三方组件声明
├── AI_ASSISTANCE.md           # AI 协助声明
└── 使用说明.md                # 中文使用说明
```

测试脚本不随源码仓库及源码压缩包分发；如需本地测试，可在自己的副本中补充。为保持 GitHub 仓库纯文本、便于浏览与差异对比，启动图标 PNG 与 `jump3r-1.0.5.jar` 以 Base64 文本存放在 `android/app/bundled_assets/`，Gradle 在构建前自动解码到 `build/generated/bundled/`；本地源码压缩包同时附带解码后的原始二进制文件。

### 构建环境

- Flutter 3.x（Dart SDK `^3.14.2`）
- JDK 17
- Android SDK：`compileSdk 36`、`targetSdk 36`、`minSdk 26`
- 设备：Android 8.0（API 26）及以上

### 构建命令

```bash
flutter pub get
flutter build apk --release
```

> 自 `v0.2.1` 起，发布构建使用独立的 release 签名（`android/key.properties` 指向的 release keystore，**不随仓库提交**，`.gitignore` 已排除 `key.properties` / `*.jks`）。缺少 `key.properties` 时会回退到 debug 签名以便本地构建。详见 `使用说明.md`。

### 离线与隐私

- 录音、音频分析、编曲、扒谱、节拍器等核心功能均在设备本地运行。
- 不接入云端 AI，不上传音频、文本或使用记录。
- 录音默认保存到手机「下载/声镜」目录；工程文件保存在应用专属目录，导出文件写入「下载/声镜/导出」。

### 开源协议

本项目采用 **Apache License 2.0** 开源：

- 允许个人与商业使用、修改、分发，并包含明确的专利授权条款；
- 分发时请保留 `LICENSE`、`NOTICE` 及版权声明，并在修改过的文件中注明变更；
- 详见 [`LICENSE`](LICENSE) 与 [`NOTICE`](NOTICE)。

```text
Copyright (c) 2026 Guo Xinjie (GitHub: @JiangShanOvO)
```

### AI 协助声明

本项目由 **Guo Xinjie** 发起、设计并主导开发。开发过程中使用 AI 协助完成代码实现、重构、文档草拟、测试脚手架与构建排错；产品构想、需求、交互、架构与验收均由作者负责。AI 工具不享有本项目著作权。详见 [`AI_ASSISTANCE.md`](AI_ASSISTANCE.md)。

### 版本历史 / Version History

- **v0.2.4** — ① 全应用中英文切换：设置新增「语言 / Language」，中文品牌「声镜 / 哼作」在英文界面显示为 VoiceMirror / HumCompose；覆盖全部页面、左侧栏、设置、弹层、提示、输入框提示、tooltip、画布文字与动态模板，切换即时生效并持久化；② 左侧栏调整：分组与首页一致，首页置顶单独一组；「关于」移至顶部固定栏「关于·版本号」；「下载」「设置」移至底部固定栏同排两列。
- **v0.2.3** — ① 录音台实时处理链（增益 → 降噪三档 → EQ → 混响，总开关 + 各模块独立旁通/调节，按音轨可独立设置；原声始终完整保存，开启“保存处理版”时额外另存最终处理版；监听可选处理后的声音，蓝牙耳麦监听原声时给出提示）；② 环境检测：仅在录音台手动开启，进入录音台后测环境底噪/混响/低频嗡声/削波倾向并给出增益、降噪、EQ 建议，结果可逐项或一键采用；③ 录音库简版体检：按单条分轨生成结论、关键指标、建议并导出 PDF（缓存键含算法版本 1.1）；④ 音频分析增强：新增立体声相关性/声像宽度/左右平衡/相位告警、响度范围 LRA、语流停顿统计，以及削波/疑似喷麦/齿音偏重/低频嗡声段/电平突增五类带起止时间的事件定位；⑤ 多手机主从同步录音：主设备创建 6 位会话码，子设备通过同一 Wi-Fi/热点输入 IP、端口、会话码加入；主设备统一开始/停止并播放 1 kHz 校准音，子设备本地录音后可自动回传或保留本机（主设备可逐台关闭自动回传、重连后申请回传并确认）；按校准音起点自动裁剪对齐，也支持手动偏移，之后可一键创建对齐多轨工程；会话与占位轨保留在主设备录音库中；⑥ 效果链预设库：保存/更新当前机架为预设、内置预设、搜索与分类筛选、重命名、复制、删除，以及 `.sjpreset` 导入/导出（格式校验、版本校验、同名不覆盖、参数范围钳制提示）；⑦ 可编辑旋律草稿：哼作与扒谱结果可进入旋律草稿编辑器，支持点按选中、长按拖动改音高/起点、±半音/±八度、时值/切分/合并/删除/添加音符、全量量化、整体移调、BPM/拍号/调号、低置信度待确认筛选、撤销/重做、五线谱/简谱/双谱预览，并导出 MusicXML 3.1；⑧ 跨应用收件箱：接收其他应用分享的音频/视频/PDF/MIDI/ZIP/预设，支持单轨编辑、分析、转换、导入工程、编曲打开、导入预设、外部打开 PDF；⑨ 下载中心：首页与左侧抽屉「下载」入口，按工作台分类、重命名、本应用打开/其他应用打开/分享/删除，并支持加入批量任务（批量转换、批量分析、批量 4 轨音源分离）；⑩ 统一新页面 UI 风格与对话框/按钮密度。
- **v0.2.2** — ① 删除「综合评分」，避免被误解为声线音色评分；② 声线类型新增男声「大叔音」与女声「女王音」；③ 声音画像、声线类型与年龄感等不确定结果统一标注「仅娱乐参考」；④ 导出的分析 PDF 改为「一线一图」：F0 / F1 / F2 / F3 / F4、H1-H2 / H1-A1 / H1-A3、LTAS 均各自独立成图；⑤ 文件转换列表支持重命名（修改输出文件名前缀，不改动源文件）。
- **v0.2.1** — ① 音源分离模型由 HTDemucs 换成 **Open-Unmix umxhq**（MIT 协议，4 个 stem 模型转为 fp16 ONNX 后随仓分发，端侧 STFT/iSTFT 管线、线性交叉淡化拼接，25 秒测试音频在真机上约 3 秒完成（首次含模型拷入）），同时修复旧版立体声 stem WAV 的声道交错写入问题；② 关于页新增「检查更新」：点击才请求 GitHub 最新 Release，有新版本才亮起「下载更新」按钮，下载走进度条，下载完成后按钮变为「安装」并调起系统安装器；本地已有新版本安装包时直接显示「安装」；安装新版本后自动清理旧安装包；不做启动自动检查；③ 自 0.2.1 起发布构建改用独立 release 签名（keystore 仅保存在作者私有仓库）；④ 首页工作台配色改为随当前主题色系与 6 个分组联动派生：整页统一沿用主题主色相（蓝主题整套都是蓝系、紫主题整套都是紫系），6 个分组之间只通过饱和度与明度拉开层次（录音·素材 / 拆分·转换 / 创作·编曲 / 剪辑·混音 / 工具·检测 / 设置·关于），组内卡片再做细微明度错落，切换主题或夜间模式即时生效；⑤ 同步更新第三方声明（NOTICE / README / 关于页）与隐私说明。
- **v0.2.0** — 第二大版本更新，三大板块齐改：① UI 重设计——首页分区重排（6 组）、横屏双栏、剪辑/混音更顺手的交互、全站「布丁」按压与转场动效、状态管理分层（单轨/多轨/编曲编辑器 Controller 化）；② 混音管线闭环——真峰值限幅、TPDF 抖动、响度计量、自动混音逐轨建议与自动母带（-14 LUFS / -1 dBTP）、混响干湿系统 + 环境预设、新增失真/延迟/颤音/相位等常用效果器、一键降噪与人声分离（2-stem）；③ 音源分离——4-stem 端侧推理（鼓/贝斯/其他/人声），流式分离、后台任务；并修复音源分离入口、空间定位开关、哼作文案（`哼作(Beta)`）、采样器越界等一系列问题，接入哼作 V0.2 模型。
- **v0.1.02** — 首页工作台、左侧抽屉与横屏侧栏新增「哼作」：选择录音/音频后本地转成单音旋律谱（保留连续同音），选择 6 种曲风与 4 种情绪，由本地规则基线引擎生成主旋律/和声/低音/琶音/鼓组五轨编配，可试听、保存为编曲工程、导出多轨 MIDI 或主旋律简谱/五线谱 PDF；并预留训练好后的小模型权重接入接口。
- **v0.1.01** — 单轨精修 / 多轨混音工程库新增「从工程导入」统一选择器（可直接选单轨、多轨或编曲工程，支持整轨混音、单轨提取或全部音轨导入）；多轨编辑器「+ 音轨」同步改为「从工程导入」；工作台顶栏新增「首页」返回键；首页返回需连续两次返回退出到桌面；修复从工程导入时的界面样式与夜间模式适配。
- **v0.1.0** — 增加应用内「关于」页面（首页末尾与左侧抽屉末尾入口）、仓库链接、Apache 2.0 许可与作者信息；更新版本号与文档。
- **v0.0.17** — 扒谱新增谱通量 onset 切分与实时能量突升线索，修复连续同音粘连；新增乐谱 PDF 导出。
- **v0.0.16** — 扒谱五线谱高低音区符号修正与工程回报错修复。
- **v0.0.15** — 扒谱器、节拍器与统一 UI 上线。
- **v0.0.1 – v0.0.14** — 录音、音频分析、单轨/多轨处理、调音器、和声检测、编曲、拼接台等模块持续迭代。

### 第三方组件

- **哼作 V0.2 模型（`android/app/src/main/assets/hum_v0.2_kv.onnx`）** — 本项目自研的端侧编配小模型，以 Apache License 2.0 随本仓库开源分发；训练代码不开源。
- **Open-Unmix umxhq 模型（`android/app/src/main/assets/umxhq_{vocals,drums,bass,other}.onnx`）** — 音源分离 4-stem 模型，来自 sigsep 的 Open-Unmix（<https://github.com/sigsep/open-unmix-pytorch>，Stöter、Uhlich、Liutkus 等）。**代码与 umxhq 预训练权重均为 MIT License**（权重发布在 Zenodo 3370489：<https://zenodo.org/records/3370489>），本仓库随源码分发由原 PyTorch 权重转换而来的 fp16 存储 ONNX 版本（固定 431 帧、n_fft=4096、hop=1024、44.1kHz 立体声，运行时 fp32 计算，复用混合相位重构）；训练数据 MUSDB18-HQ 以教育与研究用途为主，商用前请留意其条款。
- **ONNX Runtime 1.32.0**（`com.microsoft.onnxruntime:onnxruntime-android`）— Microsoft 端侧推理引擎，MIT License，用于本地模型推理。
- **jump3r 1.0.5** — Java 版 LAME MP3 编码器（de.sciss，<https://git.iem.at/sciss/jump3r>），**LGPL 2.1**；GitHub 仓库以 Base64 文本存放于 `android/app/bundled_assets/libs/jump3r-1.0.5.jar.b64`，构建时解码使用；本地源码包直接附带 `android/app/libs/jump3r-1.0.5.jar`。
- **Flutter / material_ui / cupertino_icons** — 遵循各自的开源许可（Flutter 为 BSD-3-Clause）。

---

## English

### Overview

**VoiceMirror (声镜)** is a local-first, offline audio workstation for Android. It covers a complete creative workflow: recording, analysis, editing, multitrack processing, composing, transcribing, and metronome practice. The interface supports Simplified Chinese and English, with the English brand names **VoiceMirror** and **HumCompose**.

Two product principles guide the app:

1. **On-device DSP only** — audio analysis, noise reduction, pitch shifting, mixing, synthesis, transcription, and PDF export all run locally.
2. **Offline first** — core features require no network connection, no cloud AI services are used, and user recordings are never uploaded or collected.

### Feature Modules

| Module | Highlights |
| --- | --- |
| Recorder | Multi-device / multitrack raw recording, lossless and lossy formats, backing track playback (not recorded), teleprompter, track management |
| Recording Library | Audition multitrack sessions, rename, delete, export, inspect tracks |
| Audio Analysis | Spectrum, waveform, loudness, H1-A1 / H1-A3 metrics, voice profile, PDF report |
| File Conversion | Video-to-audio and common audio format conversion |
| Source Separation | On-device 4-stem separation (drums / bass / other / vocals) via Open-Unmix umxhq ONNX (MIT, shipped in-repo), streaming inference, up to 6 minutes |
| Audio Processing (Single Track) | Waveform/spectrum editing, selection processing, pitch shift, EQ, repair, effect chain, project import/export, import from projects (single / multitrack / composer) |
| Multitrack Processing | Timeline editing, clip editing, fades, effect chain, mixdown / multi-channel export, project import/export, import from projects (single / multitrack / composer) |
| Tuner | 12-TET, multiple instrument modes, custom A4 |
| Harmony Detection | Chord recognition, key analysis, recording comparison |
| Composer | Piano roll, many instrument timbres with search, velocity/vibrato/portamento, box-select copy/move, step-width zoom, MIDI import/export, project import/export |
| Transcriber | Real-time / audio / screen-recording transcription, staff notation / numbered notation / both, PDF export |
| HumCompose (Beta) | Pick a recording/audio → local melody transcription → style & mood → five-track arrangement by the on-device V0.2 model + rule baseline → preview / save to Composer / export MIDI & melody PDF |
| Comping | Multi-take segment selection and crossfade assembly |
| Metronome | Background playback, time signatures and subdivisions, tap tempo |
| Settings | Language switch (Simplified Chinese / English, applied instantly across the whole app and persisted), theme palettes, dark mode, app icon |
| About | Version, manual "Check for updates" (choose GitHub / Gitee source → download progress → install), author, repository link, license, and AI-assistance statement |

> The initial open-source baseline is `v0.0.17`; the current release `v0.2.4` adds full-app Simplified Chinese / English switching (Settings → Language, English brand names VoiceMirror / HumCompose, covering every page, drawer, dialog, hint, tooltip and canvas text) and the reorganized left drawer (Home pinned at top, About · version in the header, Downloads and Settings in two columns at the bottom). `v0.2.3` added the recorder live processing chain and environment check, multi-device synchronized recording, quick recording health reports, locatable audio issues, effect-chain presets, editable melody drafts with MusicXML export, the download center / cross-app inbox, and batch tasks; `v0.2.0` is the second major version (see the Chinese changelog above).

### Requirements & Build

- Flutter 3.x (Dart SDK `^3.14.2`)
- JDK 17
- Android SDK: `compileSdk 36`, `targetSdk 36`, `minSdk 26`
- Device: Android 8.0 (API 26) or later

```bash
flutter pub get
flutter build apk --release
```

Since `v0.2.1`, release builds are signed with a dedicated release keystore referenced by `android/key.properties` (**not** committed; `.gitignore` excludes `key.properties`, `*.jks`, `*.keystore`). Without `key.properties` the build falls back to the debug key for local testing. See `使用说明.md` for details.

Test scripts are not included in the source repository or source archive.

### Privacy & Offline Behavior

- Core recording, analysis, composing, transcription, and metronome features run entirely on-device.
- No cloud AI services are integrated; no audio, text, or usage data is uploaded.
- The app contacts the selected update source (GitHub or Gitee) only when you tap "Check for updates". Because Gitee limits each attachment to 100 MB, installers on Gitee are published as `VoiceMirror-<version>.apk.partN` chunks that the app downloads in order and joins before installation.
- Recordings are saved to `Download/声镜`; project files stay in the app-private directory, and exports are written to `Download/声镜/导出`.

### License

Licensed under the **Apache License, Version 2.0**:

- Permits personal and commercial use, modification, and distribution, with an express patent grant.
- Redistributions must retain `LICENSE`, `NOTICE`, and copyright notices, and mark modified files.
- See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

```text
Copyright (c) 2026 Guo Xinjie (GitHub: @JiangShanOvO)
```

### AI Assistance

VoiceMirror was initiated, designed, and directed by **Guo Xinjie**. AI assistance was used during development for code generation, refactoring, documentation drafting, test scaffolding, and build troubleshooting. Product vision, requirements, interaction design, architecture, and acceptance testing were defined and reviewed by the author. AI tools hold no copyright in this project. See [`AI_ASSISTANCE.md`](AI_ASSISTANCE.md) for the full bilingual statement.

### Author & Links

- Author: **Guo Xinjie** (GitHub: [@JiangShanOvO](https://github.com/JiangShanOvO))
- Repository: <https://github.com/JiangShanOvO/VoiceMirror>
- Issues: <https://github.com/JiangShanOvO/VoiceMirror/issues>

### Third-Party Components

- **HumCompose V0.2 model (`android/app/src/main/assets/hum_v0.2_kv.onnx`)** — project-owned on-device arrangement model, released under the Apache License 2.0 together with this repository; the training code is not open-sourced.
- **Open-Unmix umxhq model (`android/app/src/main/assets/umxhq_{vocals,drums,bass,other}.onnx`)** — 4-stem separation model from sigsep's Open-Unmix (<https://github.com/sigsep/open-unmix-pytorch>, Stöter, Uhlich, Liutkus et al.). **Both the code and the umxhq pretrained weights are MIT-licensed** (weights published on Zenodo 3370489: <https://zenodo.org/records/3370489>). This repository redistributes fp16-stored ONNX conversions of the original PyTorch weights (fixed 431 frames, n_fft=4096, hop=1024, 44.1 kHz stereo, fp32 compute, mixture-phase reconstruction); the training dataset MUSDB18-HQ is intended mainly for educational and research use — check its terms before commercial reuse.
- **ONNX Runtime 1.32.0** (`com.microsoft.onnxruntime:onnxruntime-android`) — Microsoft on-device inference engine, MIT License.
- **jump3r 1.0.5** — Java port of the LAME MP3 encoder by de.sciss (<https://git.iem.at/sciss/jump3r>), **LGPL 2.1**; stored as Base64 text at `android/app/bundled_assets/libs/jump3r-1.0.5.jar.b64` in the GitHub repository and decoded during the Gradle build; local source archives include the JAR directly.
- **Flutter / material_ui / cupertino_icons** — governed by their respective open-source licenses (Flutter is BSD-3-Clause).