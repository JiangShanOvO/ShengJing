import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'i18n_generated.dart';

/// 应用语言：简体中文 / English。
/// 语言偏好通过原生 chenglu/prefs 持久化，设置页切换后立即重建界面。
enum AppLanguage {
  zh('zh', '简体中文', 'Simplified Chinese'),
  en('en', 'English', 'English');

  const AppLanguage(this.code, this.nativeName, this.englishName);
  final String code;
  final String nativeName;
  final String englishName;
}

class AppLanguageController extends ChangeNotifier {
  AppLanguageController._();

  static final AppLanguageController instance = AppLanguageController._();
  static const MethodChannel _prefs = MethodChannel('chenglu/prefs');

  AppLanguage _language = AppLanguage.zh;
  bool _initialized = false;

  AppLanguage get language => _language;
  String get code => _language.code;
  bool get isEnglish => _language == AppLanguage.en;
  bool get initialized => _initialized;

  String get appName => isEnglish ? 'VoiceMirror' : '声镜';
  String get humName => isEnglish ? 'HumCompose' : '哼作';

  Future<void> init() async {
    try {
      final raw = await _prefs.invokeMethod<Map>('getPrefs');
      final code = raw?['app_language']?.toString();
      _language = AppLanguage.values.firstWhere(
        (e) => e.code == code,
        orElse: () => AppLanguage.zh,
      );
    } catch (_) {
      _language = AppLanguage.zh;
    }
    _initialized = true;
  }

  Future<void> setLanguage(AppLanguage lang) async {
    if (_language == lang) return;
    _language = lang;
    notifyListeners();
    try {
      await _prefs.invokeMethod('setPref', <String, dynamic>{
        'key': 'app_language',
        'value': lang.code,
      });
    } catch (_) {}
  }

  /// 取当前语言文案：中文原样返回，英文优先使用 [en] 或内置词表。
  String t(String zh, {String? en}) {
    if (!isEnglish) return zh;
    final manual = en ?? AppTranslations.en[zh];
    if (manual != null) return manual;
    return _translateAuto(zh);
  }

  String _translateAuto(String source) {
    if (source.isEmpty) return source;
    if (!_hasCjk.hasMatch(source)) return source;
    final cached = _autoCache[source];
    if (cached != null) return cached;
    final exact = kAutoEn[source];
    if (exact != null) {
      _autoCache[source] = exact;
      return exact;
    }
    final buckets = _patternBuckets;
    final candidates = <_TrPattern>[
      ...?buckets[source[0]],
      ...?buckets[''],
    ];
    for (final p in candidates) {
      if (!p.matches(source)) continue;
      final hit = p.apply(source);
      if (hit != null) {
        _autoCache[source] = hit;
        return hit;
      }
    }
    _autoCache[source] = source;
    return source;
  }

  static final RegExp _hasCjk = RegExp(r'[\u3400-\u9fff]');
  final Map<String, String> _autoCache = <String, String>{};

  late final Map<String, List<_TrPattern>> _patternBuckets = () {
    final map = <String, List<_TrPattern>>{};
    for (final pair in kAutoEnPatterns) {
      if (pair.length != 2) continue;
      final pattern = _TrPattern.tryParse(pair[0], pair[1]);
      if (pattern == null) continue;
      final key = pattern.firstLiteralChar;
      (map[key] ??= <_TrPattern>[]).add(pattern);
    }
    return map;
  }();
}

/// 把中文插值模板（如 `{0} 声道`）编译成正则，运行时匹配翻译结果并回填捕获值。
class _TrPattern {
  _TrPattern._(this.regex, this.parts, this.groupOf, this.firstLiteralChar);

  final RegExp regex;
  final List<Object> parts; // String | int（占位符编号）
  final Map<int, int> groupOf;
  final String firstLiteralChar;

  static final RegExp _ph = RegExp(r'\{(\d+)\}');

  static _TrPattern? tryParse(String zh, String en) {
    final matches = _ph.allMatches(zh).toList();
    if (matches.isEmpty) return null;
    final chunks = <String>[];
    final ids = <int>[];
    var pos = 0;
    for (final m in matches) {
      chunks.add(zh.substring(pos, m.start));
      ids.add(int.parse(m.group(1)!));
      pos = m.end;
    }
    chunks.add(zh.substring(pos));

    final groupOf = <int, int>{};
    final sb = StringBuffer('^');
    for (var i = 0; i < ids.length; i++) {
      sb.write(RegExp.escape(chunks[i]));
      final group = i + 1;
      groupOf.putIfAbsent(ids[i], () => group);
      sb.write(i == ids.length - 1 ? r'([\s\S]*)' : r'([\s\S]*?)');
    }
    sb.write(RegExp.escape(chunks.last));
    sb.write(r'$');
    final regex = RegExp(sb.toString());

    final parts = <Object>[];
    var last = 0;
    for (final m in _ph.allMatches(en)) {
      if (m.start > last) parts.add(en.substring(last, m.start));
      final id = int.parse(m.group(1)!);
      if (!groupOf.containsKey(id)) return null;
      parts.add(id);
      last = m.end;
    }
    if (last < en.length) parts.add(en.substring(last));
    final key = chunks.isNotEmpty && chunks.first.isNotEmpty
        ? chunks.first[0]
        : '';
    return _TrPattern._(regex, parts, groupOf, key);
  }

  bool matches(String s) => regex.hasMatch(s);

  String? apply(String input) {
    final m = regex.firstMatch(input);
    if (m == null) return null;
    final sb = StringBuffer();
    for (final part in parts) {
      if (part is String) {
        sb.write(part);
      } else if (part is int) {
        final g = groupOf[part];
        if (g == null) return null;
        final value = m.group(g) ?? '';
        sb.write(AppLanguageController.instance.t(value));
      }
    }
    return sb.toString();
  }
}

/// 全局翻译入口。后续页面接入时，只需把中文文案包进 tr() 并在此词表补英文。
String tr(String zh, {String? en}) => AppLanguageController.instance.t(zh, en: en);

class AppTranslations {
  static const Map<String, String> en = <String, String>{
    // 品牌与术语
    '声镜': 'VoiceMirror',
    '哼作': 'HumCompose',
    '哼作(Beta)': 'HumCompose (Beta)',
    '专业音频工作台': 'Professional Audio Workstation',
    '关于声镜': 'About VoiceMirror',

    // 首页分组
    '录音 · 素材': 'Record · Sources',
    '拆分 · 转换': 'Split · Convert',
    '创作 · 编曲': 'Create · Compose',
    '剪辑 · 混音': 'Edit · Mix',
    '工具 · 检测': 'Tools · Detect',
    '下载 · 设置': 'Downloads · Settings',
    '录音采集、管理与声学分析': 'Capture, manage, and analyze audio',
    '音源拆分与格式转换': 'Stem separation and format conversion',
    'MIDI 编曲与 AI 哼唱创作': 'MIDI composition and humming-to-music',
    '单轨 / 多轨编辑与拼接': 'Single/multi-track editing and comping',
    '乐器工具与听音检测': 'Instrument utilities and ear-training tools',
    '导出文件与偏好设置': 'Exports and preferences',

    // 工作台卡片
    '首页': 'Home',
    '录音': 'Recorder',
    '录音台': 'Recorder',
    '录音库': 'Recordings',
    '音频分析': 'Audio Analysis',
    '音源分离': 'Stem Separation',
    '文件转换': 'File Convert',
    '格式转换': 'Format Convert',
    '编曲': 'Composer',
    '音频处理': 'Audio Editor',
    '多轨处理': 'Multitrack Editor',
    '多轨音频处理': 'Multitrack Editor',
    '拼接台': 'Comping',
    '调音器': 'Tuner',
    '节拍器': 'Metronome',
    '和声检测': 'Harmony Detect',
    '扒谱器': 'Transcriber',
    '下载': 'Downloads',
    '设置': 'Settings',
    '关于': 'About',
    '分析': 'Analysis',
    '转换': 'Convert',
    '单轨': 'Single',
    '多轨': 'Multi',
    '调音': 'Tuner',
    '和声': 'Harmony',
    '扒谱': 'Transcribe',
    '拼接': 'Comp',
    '节拍': 'Beat',

    '多设备多轨原声录制': 'Multi-device multitrack capture',
    '试听分轨 · 重命名 · 导出': 'Preview stems · rename · export',
    '频谱曲线 · 声学指标 · 声音画像（PDF）': 'Spectrum · metrics · voice profile (PDF)',
    '一首歌拆鼓 / 贝斯 / 其他 / 人声': 'Split a song into drums / bass / other / vocals',
    '视频转音频 · 格式转换': 'Video to audio · format conversion',
    '77 种音色 · 卷帘 · 力度/颤音/滑音': '77 instruments · piano roll · velocity / vibrato / glide',
    '哼唱转谱 · 曲风情绪编配 · 多轨 MIDI': 'Hum to score · style & mood arrangement · multitrack MIDI',
    '单轨剪辑 · 变调 · EQ · 修复': 'Single-track edit · pitch · EQ · repair',
    '多轨剪辑 · 混音 · 多声道导出': 'Multitrack edit · mix · multichannel export',
    '多 take 挑段拼接 · 自动交叉淡化': 'Pick takes · automatic crossfade',
    '十二平均律 · 多乐器 · 自定义 A4': 'Equal temperament · multi-instrument · custom A4',
    '后台播放 · 拍号/细分 · Tap 测速': 'Background play · meter / subdivision · tap tempo',
    '和弦识别 · 调性分析 · 录音比对': 'Chord recognition · key analysis · compare recordings',
    '听音记谱 · 钢琴卷帘 · 存编曲/MIDI': 'Transcribe by ear · piano roll · save to Composer/MIDI',
    '导出历史 · 批量任务 · 重命名/分享': 'Export history · batch jobs · rename / share',
    '主题色系 · 夜间模式 · 应用图标': 'Theme · dark mode · app icon',
    '主题色系 · 夜间模式 · 应用图标 · 语言': 'Theme · dark mode · app icon · language',

    // 首页概览
    '工程文件': 'Project Files',
    '个': 'projects',
    '录音中': 'Recording',
    '单轨工程': 'Single-track',
    '多轨工程': 'Multi-track',
    '编曲工程': 'Composition',
    '作者信息 · 仓库链接 · 开源协议 · AI 协助声明': 'Author · Repository · License · AI assistance',

    // 抽屉与顶栏
    '再按一次返回键回到桌面': 'Press back again to exit',
    '录音 · 分析 · 转换 · 处理': 'Record · Analyze · Convert · Process',
    '开源版': 'Open Source',
    '录制中': 'REC',
    '从其他应用收到': 'Received from other apps',
    '全部忽略并清理': 'Ignore all and clean up',
    '单轨编辑': 'Single-track edit',
    '转为音频': 'Convert to audio',
    '导入工程': 'Import project',
    '用其他应用打开': 'Open with another app',
    '用编曲打开': 'Open in Composer',
    '导入预设': 'Import preset',
    '暂不处理': 'Not now',
    '无法打开这个音频': 'Cannot open this audio',
    '工程导入失败': 'Project import failed',
    '无法解析这个 MIDI 文件': 'Cannot parse this MIDI file',
    '预设导入失败': 'Preset import failed',
    '没有可打开这个文件的应用': 'No app available to open this file',
    '这个文件类型暂不支持应用内打开': 'This file type cannot be opened in the app',
    '查看': 'View',
    '录音已自动保存': 'Recording saved automatically',
    '已自动保存到手机「下载」文件夹': 'Saved automatically to Downloads',
    '查看录音': 'View Recording',
    '完成': 'Done',

    // 设置页
    '语言 / Language': 'Language',
    '选择应用界面语言，立即生效并自动保存': 'Choose the display language. Applies immediately and is saved automatically.',
    '简体中文': '简体中文',
    '中文界面 · 品牌名：声镜 / 哼作':
        'Chinese UI · Brand names: VoiceMirror / HumCompose',
    'English': 'English',
    'English UI · VoiceMirror / HumCompose': 'English UI · VoiceMirror / HumCompose',
    '返回': 'Back',
    '主题色系': 'Theme Color',
    '选择整套界面配色；录音键始终保持醒目的橙色。自定义可自选主色并自动派生整套色阶': 'Choose a full UI palette; the record key always stays orange. Custom lets you pick a seed color and derive every shade automatically.',
    '外观模式': 'Appearance',
    '夜间模式使用同色系的深色低亮度工作台，不改变你选的主题色系': 'Dark mode uses a low-brightness version of the same palette without changing your selected theme.',
    '浅色模式': 'Light Mode',
    '明亮白底，适合日间与录音棚环境': 'Bright light surfaces for daytime and studio use',
    '夜间模式': 'Dark Mode',
    '深色低亮度界面，减少暗光环境下的视觉疲劳': 'Low-brightness dark UI to reduce eye strain in dim environments',
    '跟随系统': 'Follow System',
    '随手机系统深浅色自动切换': 'Switch automatically with the system appearance',
    '应用图标': 'App Icon',
    '切换桌面启动图标与界面品牌标记；切换后桌面图标可能需要几秒刷新': 'Switch the launcher icon and in-app brand mark; the launcher may take a few seconds to refresh.',
    '实时预览': 'Live Preview',
    '当前配色在专业工作台中的效果': 'How the current palette looks in a professional workspace',
    '作者 · 仓库链接 · Apache 2.0 · AI 协助声明': 'Author · Repository · Apache 2.0 · AI statement',
    '设置自动保存。主题、夜间模式与图标选择立即生效；自定义主色会同步派生浅色与夜间两套配色。\n声镜 v': 'Settings are saved automatically. Theme, appearance, and icon changes apply immediately; a custom seed derives both light and dark palettes.\nVoiceMirror v',
    '我的主题': 'My theme',
    '点按自选主色，自动派生整套配色': 'Tap to pick a seed color and derive the full palette',
    '自定义主色': 'Custom primary color',
    '自定义主题色': 'Custom Theme Color',
    '选择主色后，应用会用同一色相派生背景、正文、分隔线与夜间配色。': 'Pick a primary color and the app derives backgrounds, text, dividers, and dark-mode colors from the same hue.',
    '主色预览': 'Primary Color Preview',
    '正文与辅助文字会随主色保持可读对比度': 'Body and helper text keep readable contrast with the primary color',
    '色相': 'Hue',
    '饱和度': 'Saturation',
    '明度': 'Brightness',
    '取消': 'Cancel',
    '应用自定义主题': 'Apply Custom Theme',
    '人声精修 · 多轨工作台': 'Vocal Editing · Multitrack Studio',
    '录音键': 'REC',
    '波形 / 频谱 / 音高': 'Waveform / Spectrum / Pitch',

    // 主题与图标名
    '天空蓝': 'Sky Blue',
    '白色 · 天空蓝 · 低饱和蓝 · 橙色录音键（默认）': 'White · sky blue · soft blues · orange record key (default)',
    '青瓷': 'Celadon',
    '米白 · 青瓷绿 · 低饱和松石蓝': 'Warm white · celadon · soft turquoise',
    '暮山紫': 'Dusk Violet',
    '雾白 · 低饱和靛紫 · 暮蓝': 'Mist white · soft indigo · dusk blue',
    '樱霞': 'Cherry Glow',
    '暖白 · 低饱和玫粉 · 暮橘': 'Warm white · soft rose · sunset orange',
    '自定义': 'Custom',
    '我的主色 · 自动派生整套浅色 / 夜间配色': 'My seed color · derives full light / dark palette',
    '晴空声镜': 'Clear Sky VoiceMirror',
    '天空蓝渐变 · 白色声波 · 橙色焦点': 'Sky-blue gradient · white waveform · orange accent',
    '墨夜声镜': 'Ink Night VoiceMirror',
    '深墨蓝 · 青蓝声波 · 冷静专业': 'Deep ink blue · cyan waveform · calm and pro',
    '暖橙声镜': 'Warm Amber VoiceMirror',
    '暖橙渐变 · 米白声波 · 录制氛围': 'Warm amber gradient · cream waveform · recording mood',
    '青瓷声镜': 'Celadon VoiceMirror',
    '青瓷绿渐变 · 白色声波 · 低饱和': 'Celadon gradient · white waveform · soft tone',

    // 关于页
    '版本与更新': 'Version & Update',
    '作者': 'Author',
    '开源仓库': 'Open Source Repository',
    '开源协议': 'Open Source License',
    'AI 协助声明': 'AI Assistance',
    '隐私与离线': 'Privacy & Offline',
    '第三方组件': 'Third-Party Components',
    '当前版本': 'Current version',
    '检查中…': 'Checking…',
    '检查更新': 'Check for Updates',
    '更新源': 'Update Source',
    '复制署名': 'Copy credit',
    '版权署名': 'Copyright credit',
    '打开 GitHub 仓库': 'Open GitHub Repository',
    '打开 Gitee 仓库': 'Open Gitee Repository',
    '复制仓库链接': 'Copy Repository Link',
    '仓库链接': 'Repository link',
    '查看 LICENSE': 'View LICENSE',
    'Apache 2.0 全文': 'Apache 2.0 Text',
    '本项目采用 Apache License 2.0 开源：允许个人与商业使用、修改和分发，包含明确的专利授权条款；再分发时请保留 LICENSE、NOTICE 与版权声明，并在修改过的文件中注明变更。':
        'This project is licensed under Apache License 2.0: personal and commercial use, modification, and distribution are permitted, with an explicit patent grant. When redistributing, keep LICENSE, NOTICE, and copyright notices, and state changes in modified files.',
    '离线 · 不上传': 'Offline · No uploads',
    '正在更新，请稍候再切换更新源': 'Updating in progress. Please wait before switching the source.',
    '切换更新源失败': 'Failed to switch update source',
    '无法开始下载': 'Unable to start download',
    '无法调起系统安装': 'Unable to open system installer',
    '请先允许“安装未知应用”，返回后再点一次安装': 'Please allow "Install unknown apps", then return and tap Install again.',
    '已打开系统安装界面，按提示完成安装': 'System installer opened. Follow the prompts to finish.',
    '检查更新失败，请稍后再试': 'Update check failed. Please try again later.',
    '新版本安装包已下载': 'New version package downloaded',
    '安装': 'Install',
    '下载更新': 'Download Update',
    '发现新版本': 'New version available',
    '已是最新版本': 'Up to date',
    '不自动更新；点击右侧按钮检查': 'No automatic updates; tap the button to check',
    '最新版本': 'latest version',
    '来源': 'Source',
    '安装包': 'Package',

    // 领域术语校正（覆盖自动词表中的机翻不准项）
    ' · 空轨': '· Empty Track',
    '中通鼓': 'Mid Tom',
    '低通鼓': 'Floor Tom',
    '高通鼓': 'High Tom',
    '中邦戈': 'Mid Bongo',
    '低邦戈': 'Low Bongo',
    '高邦戈': 'High Bongo',
    '低音康加': 'Low Conga',
    '高音康加': 'High Conga',
    '简谱': 'Numbered Notation',
    '五线谱 + 简谱': 'Staff + Numbered Notation',
    '五线谱+简谱': 'Staff + Numbered Notation',
    '人性化': 'Humanize',
    '减三和弦': 'Diminished Triad',
    '大三和弦': 'Major Triad',
    'Chorus 合唱 / 镶边': 'Chorus / Flanger',
    '启用合唱（镶边加厚）': 'Enable Chorus (Thickened with Flanging)',
    '单轨试听 · 只播放这一条分轨': 'Solo Audition · Play Only This Track',
    'Phaser 相位': 'Phaser',
    'DeHum 去嗡声': 'DeHum',
    'DeHum 去嗡声 / 交流声': 'DeHum · Hum / AC Hum Removal',
    'DeReverb 去混响': 'DeReverb',
    '声镜哼作': 'VoiceMirror · HumCompose',
  };
}
