/// 应用公开信息：版本、作者、仓库、开源协议与第三方声明。
/// 所有公开文本只使用英文署名，不包含中文姓名。
class AboutInfo {
  static const String appName = '声镜';
  static const String appNameEn = 'ShengJing';
  static const String version = '0.2.0';
  static const String tagline = '本地离线专业音频工作台';
  static const String taglineEn = 'Local-first offline audio workstation';

  static const String author = 'Guo Xinjie';
  static const String authorHandle = '@JiangShanOvO';
  static const String copyrightLine = 'Copyright (c) 2026 Guo Xinjie (GitHub: @JiangShanOvO)';

  static const String repoUrl = 'https://github.com/JiangShanOvO/ShengJing';
  static const String issuesUrl = '$repoUrl/issues';
  static const String repoLicenseUrl = '$repoUrl/blob/main/LICENSE';
  static const String licenseName = 'Apache License 2.0';
  static const String licenseUrl = 'https://www.apache.org/licenses/LICENSE-2.0';

  static const String aiStatementShort =
      '本项目由 Guo Xinjie 发起、设计并主导开发。开发过程中使用 AI 编程助手（豆包）协助代码实现、重构、文档草拟与构建排错；产品构想、需求、交互、架构与验收均由作者负责。AI 工具不享有本项目著作权。';
  static const String aiStatementShortEn =
      'Initiated, designed, and directed by Guo Xinjie. AI coding assistants (Doubao) helped with implementation, refactoring, documentation, and build troubleshooting. Product decisions and acceptance remain the author\'s. AI tools hold no copyright.';

  static const String privacyText =
      '音频分析、降噪、变调、混音、编曲合成、扒谱、哼作编配与 PDF 导出均在本机离线完成。应用不接入云端 AI，不上传音频、文本或使用记录。';
  static const String privacyTextEn =
      'Audio analysis, noise reduction, pitch shifting, mixing, synthesis, transcription, HumComposer arrangement, and PDF export run entirely on-device. No cloud AI is integrated; recordings and usage data are never uploaded.';

  static const List<String> repoHighlights = <String>[
    '完整 Flutter + Kotlin 源码与构建说明',
    'Apache License 2.0 许可与 NOTICE 声明',
    '中英双语 README 与 AI 协助开发声明',
    '哼作 V0.2 模型权重（Apache 2.0，同仓开源）',
  ];
  static const List<String> repoHighlightsEn = <String>[
    'Complete Flutter + Kotlin source and build instructions',
    'Apache License 2.0 with NOTICE attribution',
    'Bilingual README and AI-assistance statement',
    'HumComposer V0.2 model weights (Apache 2.0, in-repo)',
  ];

  /// 第三方组件声明：名称与许可说明（关于页展示，NOTICE/README 同步）。
  static const List<Map<String, String>> thirdPartyComponents = <Map<String, String>>[
    <String, String>{
      'name': '哼作 V0.2 模型 · hum_v0.2_kv.onnx',
      'desc': '本项目自研的端侧哼作编配小模型，Apache License 2.0 开源，权重随本仓库分发；训练代码不开源。',
    },
    <String, String>{
      'name': 'HTDemucs 模型 · htdemucs_fp16weights.onnx',
      'desc': '音源分离 4-stem 模型，来自 Meta AI demucs（facebookresearch/demucs）。代码为 MIT；预训练权重仅限科研用途（作者声明权重不受 MIT 覆盖），不随本仓库开源再分发，需自行按官方渠道获取。',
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
}
