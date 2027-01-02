/// 应用公开信息：版本、作者、仓库、开源协议与第三方声明。
/// 所有公开文本只使用英文署名，不包含中文姓名。
class AboutInfo {
  static const String appName = '声镜';
  static const String appNameEn = 'VoiceMirror';
  static const String humName = '哼作';
  static const String humNameEn = 'HumCompose';
  static const String version = '0.2.4';
  static const String tagline = '本地离线专业音频工作台';
  static const String taglineEn = 'Local-first offline audio workstation';

  static const String author = 'Guo Xinjie';
  static const String authorHandle = '@JiangShanOvO';
  static const String copyrightLine = 'Copyright (c) 2026 Guo Xinjie (GitHub: @JiangShanOvO)';

  static const String repoUrl = 'https://github.com/JiangShanOvO/VoiceMirror';
  static const String giteeRepoUrl = 'https://gitee.com/JiangShanOvO/VoiceMirror';
  static const String issuesUrl = '$repoUrl/issues';
  static const String repoLicenseUrl = '$repoUrl/blob/main/LICENSE';
  static const String licenseName = 'Apache License 2.0';
  static const String licenseUrl = 'https://www.apache.org/licenses/LICENSE-2.0';

  static const String aiStatementShort =
      '本项目由 Guo Xinjie 发起、设计并主导开发。开发过程中使用 AI 协助完成代码实现、重构、文档草拟与构建排错；产品构想、需求、交互、架构与验收均由作者负责。AI 工具不享有本项目著作权。';
  static const String aiStatementShortEn =
      'Initiated, designed, and directed by Guo Xinjie. AI assistance was used for implementation, refactoring, documentation, and build troubleshooting. Product decisions and acceptance remain the author\'s. AI tools hold no copyright.';

  static const String privacyText =
      '音频分析、降噪、变调、混音、编曲合成、扒谱、哼作编配、音源分离与 PDF 导出均在本机离线完成。应用不接入云端 AI，不上传音频、文本或使用记录；仅在你主动点击「检查更新」时访问所选更新源（GitHub 或 Gitee）获取版本信息，安装包由你手动确认后才会下载、安装。';
  static const String privacyTextEn =
      'Audio analysis, noise reduction, pitch shifting, mixing, synthesis, transcription, HumCompose arrangement, stem separation, and PDF export run entirely on-device. No cloud AI is integrated; recordings and usage data are never uploaded. The app contacts the selected update source (GitHub or Gitee) only when you tap "Check for updates", and a new APK is downloaded and installed only after your confirmation.';

  static const List<String> repoHighlights = <String>[
    '完整 Flutter + Kotlin 源码与构建说明',
    'Apache License 2.0 许可与 NOTICE 声明',
    '中英双语 README 与 AI 协助声明',
    '哼作 V0.2 模型权重（Apache 2.0，同仓开源）',
    '音源分离 Open-Unmix umxhq 模型（MIT，同仓开源）',
  ];
  static const List<String> repoHighlightsEn = <String>[
    'Complete Flutter + Kotlin source and build instructions',
    'Apache License 2.0 with NOTICE attribution',
    'Bilingual README and AI assistance statement',
    'HumCompose V0.2 model weights (Apache 2.0, in-repo)',
    'Open-Unmix umxhq stem-separation weights (MIT, in-repo)',
  ];

  /// 第三方组件声明：名称与许可说明（关于页展示，NOTICE/README 同步）。
  static const List<Map<String, String>> thirdPartyComponents = <Map<String, String>>[
    <String, String>{
      'name': '哼作 V0.2 模型 · hum_v0.2_kv.onnx',
      'desc': '本项目自研的端侧哼作编配小模型，Apache License 2.0 开源，权重随本仓库分发；训练代码不开源。',
    },
    <String, String>{
      'name': 'Open-Unmix umxhq 模型 · umxhq_{vocals,drums,bass,other}.onnx',
      'desc': '音源分离 4-stem 模型，来自 sigsep 的 Open-Unmix（Stöter & Liutkus 等，github.com/sigsep/open-unmix-pytorch）。代码与 umxhq 预训练权重（Zenodo 3370489）均为 MIT License；本仓库分发的是由原权重转换、量化为 fp16 存储的 ONNX 版本（固定 431 帧、fp32 计算）。其训练数据 MUSDB18-HQ 以教育与研究用途为主，详见 NOTICE。',
    },
    <String, String>{
      'name': 'ONNX Runtime 1.32.0',
      'desc': 'Microsoft 端侧推理引擎，MIT License，用于本地模型推理。',
    },
    <String, String>{
      'name': 'jump3r 1.0.5',
      'desc': 'LAME MP3 编码器的 Java 移植（de.sciss），LGPL 2.1，用于有损 MP3 导出。',
    },
    <String, String>{
      'name': 'Flutter · material_ui · cupertino_icons',
      'desc': '界面框架与组件库，遵循各自的开源许可。',
    },
  ];

  /// 第三方组件声明的英文版本（English UI 时使用，顺序与中文列表一致）。
  static const List<Map<String, String>> thirdPartyComponentsEn = <Map<String, String>>[
    <String, String>{
      'name': 'HumCompose V0.2 model · hum_v0.2_kv.onnx',
      'desc': 'In-house on-device HumCompose arrangement model, open-sourced under Apache License 2.0 and distributed with this repository; training code is not open-sourced.',
    },
    <String, String>{
      'name': 'Open-Unmix umxhq models · umxhq_{vocals,drums,bass,other}.onnx',
      'desc': '4-stem source separation models from sigsep Open-Unmix (Stöter & Liutkus et al., github.com/sigsep/open-unmix-pytorch). Code and umxhq pretrained weights (Zenodo 3370489) are MIT licensed; this repository distributes ONNX conversions of the original weights stored in fp16 (fixed 431 frames, fp32 compute). Training data MUSDB18-HQ is primarily for educational and research use; see NOTICE for details.',
    },
    <String, String>{
      'name': 'ONNX Runtime 1.32.0',
      'desc': 'Microsoft on-device inference engine, MIT License, used for local model inference.',
    },
    <String, String>{
      'name': 'jump3r 1.0.5',
      'desc': 'Java port of the LAME MP3 encoder (de.sciss), LGPL 2.1, used for lossy MP3 export.',
    },
    <String, String>{
      'name': 'Flutter · material_ui · cupertino_icons',
      'desc': 'UI framework and component libraries under their respective open-source licenses.',
    },
  ];
}
