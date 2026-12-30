import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets/jelly.dart';

/// 声镜主题：以用户最初定义的“白色、天空蓝、低饱和蓝 + 橙色录音键”为默认色系，
/// 同时提供几套低饱和专业工作台色系与夜间模式；所有颜色通过 [AppThemeController] 动态切换。
class AppThemeSpec {
  final String id;
  final String name;
  final String desc;
  final List<Color> preview;
  final Color seed;
  final Color deep;
  final Color tintTop;
  final Color tintMid;
  final Color tintBottom;
  final Color ink;
  final Color inkSoft;
  final Color muted;
  final Color mutedLight;
  final Color darkSeed;
  final Color darkBack;
  final Color darkSurface;
  const AppThemeSpec({
    required this.id,
    required this.name,
    required this.desc,
    required this.preview,
    required this.seed,
    required this.deep,
    required this.tintTop,
    required this.tintMid,
    required this.tintBottom,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.mutedLight,
    required this.darkSeed,
    required this.darkBack,
    required this.darkSurface,
  });
}

class AppThemeSpecs {
  static const List<AppThemeSpec> all = [
    AppThemeSpec(
      id: 'sky',
      name: '天空蓝',
      desc: '白色 · 天空蓝 · 低饱和蓝 · 橙色录音键（默认）',
      preview: [Color(0xFFFFFFFF), Color(0xFFE0F4FF), Color(0xFF168DFF), Color(0xFFFF7A1A)],
      seed: Color(0xFF168DFF),
      deep: Color(0xFF0875E1),
      tintTop: Color(0xFFF8FCFF),
      tintMid: Color(0xFFECF8FF),
      tintBottom: Color(0xFFD9F1FF),
      ink: Color(0xFF0E335A),
      inkSoft: Color(0xFF294F73),
      muted: Color(0xFF6388A8),
      mutedLight: Color(0xFF93B5D1),
      darkSeed: Color(0xFF4FB6FF),
      darkBack: Color(0xFF0A1019),
      darkSurface: Color(0xFF111B2A),
    ),
    AppThemeSpec(
      id: 'celadon',
      name: '青瓷',
      desc: '米白 · 青瓷绿 · 低饱和松石蓝',
      preview: [Color(0xFFFFFFFF), Color(0xFFE2F4F2), Color(0xFF1C9C9A), Color(0xFFFF7A1A)],
      seed: Color(0xFF1C9C9A),
      deep: Color(0xFF117C7D),
      tintTop: Color(0xFFF7FCFB),
      tintMid: Color(0xFFECF8F6),
      tintBottom: Color(0xFFD8F0EC),
      ink: Color(0xFF113A3C),
      inkSoft: Color(0xFF2E5B5D),
      muted: Color(0xFF638A8B),
      mutedLight: Color(0xFF93B6B6),
      darkSeed: Color(0xFF4EC8C3),
      darkBack: Color(0xFF09120F),
      darkSurface: Color(0xFF0F1D1C),
    ),
    AppThemeSpec(
      id: 'violet',
      name: '暮山紫',
      desc: '雾白 · 低饱和靛紫 · 暮蓝',
      preview: [Color(0xFFFFFFFF), Color(0xFFECE9FF), Color(0xFF7264E0), Color(0xFFFF7A1A)],
      seed: Color(0xFF7264E0),
      deep: Color(0xFF5749C6),
      tintTop: Color(0xFFFAF9FF),
      tintMid: Color(0xFFF0EEFF),
      tintBottom: Color(0xFFE1DDFA),
      ink: Color(0xFF221F52),
      inkSoft: Color(0xFF454178),
      muted: Color(0xFF7B77A2),
      mutedLight: Color(0xFFA8A4C8),
      darkSeed: Color(0xFF9B90FF),
      darkBack: Color(0xFF0C0B18),
      darkSurface: Color(0xFF17162A),
    ),
    AppThemeSpec(
      id: 'rose',
      name: '樱霞',
      desc: '暖白 · 低饱和玫粉 · 暮橘',
      preview: [Color(0xFFFFFFFF), Color(0xFFFCEAF0), Color(0xFFD06488), Color(0xFFFF7A1A)],
      seed: Color(0xFFD06488),
      deep: Color(0xFFB3486C),
      tintTop: Color(0xFFFFFAFB),
      tintMid: Color(0xFFFDF0F4),
      tintBottom: Color(0xFFF8DCE6),
      ink: Color(0xFF4A1E31),
      inkSoft: Color(0xFF733B52),
      muted: Color(0xFF9B7488),
      mutedLight: Color(0xFFC3A3B3),
      darkSeed: Color(0xFFFF8FB2),
      darkBack: Color(0xFF150C11),
      darkSurface: Color(0xFF24171E),
    ),
  ];

  static AppThemeSpec byId(String id) => all.firstWhere((s) => s.id == id, orElse: () => all.first);

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t.clamp(0.0, 1.0))!;

  /// 自定义主题：用户只选一个主色，整套浅色/夜间色阶按同一套规则派生，
  /// 保证背景、分隔线、正文对比度与预设主题同样可读。
  static AppThemeSpec customFromSeed(Color seed) {
    const white = Color(0xFFFFFFFF);
    final deep = _mix(seed, const Color(0xFF000000), 0.18);
    final tintTop = _mix(white, seed, 0.035);
    final tintMid = _mix(white, seed, 0.09);
    final tintBottom = _mix(white, seed, 0.17);
    final ink = _mix(seed, const Color(0xFF07131F), 0.72);
    final inkSoft = _mix(seed, const Color(0xFF07131F), 0.54);
    final muted = _mix(seed, const Color(0xFF56657A), 0.46);
    final mutedLight = _mix(seed, white, 0.36);
    final darkSeed = _mix(seed, white, 0.26);
    final darkBack = _mix(const Color(0xFF0A0F16), seed, 0.07);
    final darkSurface = _mix(const Color(0xFF111923), seed, 0.10);
    return AppThemeSpec(
      id: 'custom',
      name: '自定义',
      desc: '我的主色 · 自动派生整套浅色 / 夜间配色',
      preview: [white, tintMid, seed, const Color(0xFFFF7A1A)],
      seed: seed,
      deep: deep,
      tintTop: tintTop,
      tintMid: tintMid,
      tintBottom: tintBottom,
      ink: ink,
      inkSoft: inkSoft,
      muted: muted,
      mutedLight: mutedLight,
      darkSeed: darkSeed,
      darkBack: darkBack,
      darkSurface: darkSurface,
    );
  }
}

/// 应用桌面图标样式（Android 通过 activity-alias 切换，系统启动器会同步更新）。
class AppIconStyle {
  final String id;
  final String name;
  final String desc;
  final Color top;
  final Color bottom;
  final Color accent;
  final Color glyph;
  const AppIconStyle({
    required this.id,
    required this.name,
    required this.desc,
    required this.top,
    required this.bottom,
    required this.accent,
    required this.glyph,
  });
}

class AppIconStyles {
  static const List<AppIconStyle> all = [
    AppIconStyle(
      id: 'sky',
      name: '晴空声镜',
      desc: '天空蓝渐变 · 白色声波 · 橙色焦点',
      top: Color(0xFF6AD5FF),
      bottom: Color(0xFF0E7BF2),
      accent: Color(0xFFFF7A1A),
      glyph: Color(0xFFFFFFFF),
    ),
    AppIconStyle(
      id: 'ink',
      name: '墨夜声镜',
      desc: '深墨蓝 · 青蓝声波 · 冷静专业',
      top: Color(0xFF23334A),
      bottom: Color(0xFF0A111B),
      accent: Color(0xFF4FD8FF),
      glyph: Color(0xFFEAF6FF),
    ),
    AppIconStyle(
      id: 'amber',
      name: '暖橙声镜',
      desc: '暖橙渐变 · 米白声波 · 录制氛围',
      top: Color(0xFFFFB65C),
      bottom: Color(0xFFF06712),
      accent: Color(0xFF2A3547),
      glyph: Color(0xFFFFF9F1),
    ),
    AppIconStyle(
      id: 'celadon',
      name: '青瓷声镜',
      desc: '青瓷绿渐变 · 白色声波 · 低饱和',
      top: Color(0xFF66D6CB),
      bottom: Color(0xFF128C8B),
      accent: Color(0xFFFF7A1A),
      glyph: Color(0xFFFFFFFF),
    ),
  ];

  static AppIconStyle byId(String id) => all.firstWhere((e) => e.id == id, orElse: () => all.first);
}

class AppPalette {
  final AppThemeSpec spec;
  final bool dark;
  // App semantic colors
  final Color white, canvasTop, canvasMid, canvasBottom;
  final Color sky50, sky100, sky150, sky200, sky300, sky400, sky500;
  final Color blue600, blue700, blue800;
  final Color ink, inkSoft, muted, mutedLight;
  final Color line, lineStrong;
  final Color orange, orangeBright, orangeDeep, orangeSoft;
  final Color danger, dangerSoft, warn, warnSoft, ok, okSoft;
  // Workbench / studio colors
  final Color sBg, sBg2, sPanel, sPanel2, sPanel3, sLine, sLineSoft;
  final Color sInk, sSoft, sMuted;
  final Color sCyan, sCyanDeep, sTeal, sAmber, sCoral, sViolet, sGreen, sDanger;
  final Color onAccent, overlay;

  const AppPalette({
    required this.spec,
    required this.dark,
    required this.white,
    required this.canvasTop,
    required this.canvasMid,
    required this.canvasBottom,
    required this.sky50,
    required this.sky100,
    required this.sky150,
    required this.sky200,
    required this.sky300,
    required this.sky400,
    required this.sky500,
    required this.blue600,
    required this.blue700,
    required this.blue800,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.mutedLight,
    required this.line,
    required this.lineStrong,
    required this.orange,
    required this.orangeBright,
    required this.orangeDeep,
    required this.orangeSoft,
    required this.danger,
    required this.dangerSoft,
    required this.warn,
    required this.warnSoft,
    required this.ok,
    required this.okSoft,
    required this.sBg,
    required this.sBg2,
    required this.sPanel,
    required this.sPanel2,
    required this.sPanel3,
    required this.sLine,
    required this.sLineSoft,
    required this.sInk,
    required this.sSoft,
    required this.sMuted,
    required this.sCyan,
    required this.sCyanDeep,
    required this.sTeal,
    required this.sAmber,
    required this.sCoral,
    required this.sViolet,
    required this.sGreen,
    required this.sDanger,
    required this.onAccent,
    required this.overlay,
  });

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t.clamp(0.0, 1.0))!;
  static Color _lighten(Color c, double amount) => _mix(c, const Color(0xFFFFFFFF), amount);
  static Color _darken(Color c, double amount) => _mix(c, const Color(0xFF000000), amount);

  factory AppPalette.fromSpec(AppThemeSpec spec, bool dark) {
    const white = Color(0xFFFFFFFF);
    const orange = Color(0xFFFF7A1A);
    const orangeBright = Color(0xFFFFA542);
    const orangeDeep = Color(0xFFF05E05);
    const danger = Color(0xFFD9564A);
    const warn = Color(0xFFB76A14);
    const ok = Color(0xFF159C8D);
    if (!dark) {
      final seed = spec.seed;
      final deep = spec.deep;
      final line = _mix(white, seed, 0.17);
      final lineSoft = _mix(white, seed, 0.085);
      return AppPalette(
        spec: spec,
        dark: false,
        white: white,
        canvasTop: spec.tintTop,
        canvasMid: spec.tintMid,
        canvasBottom: spec.tintBottom,
        sky50: _mix(white, seed, 0.04),
        sky100: _mix(white, seed, 0.10),
        sky150: _mix(white, seed, 0.18),
        sky200: _mix(white, seed, 0.28),
        sky300: _mix(white, seed, 0.44),
        sky400: _mix(white, seed, 0.64),
        sky500: _mix(white, seed, 0.82),
        blue600: seed,
        blue700: deep,
        blue800: _darken(deep, 0.16),
        ink: spec.ink,
        inkSoft: spec.inkSoft,
        muted: spec.muted,
        mutedLight: spec.mutedLight,
        line: line,
        lineStrong: _mix(white, seed, 0.32),
        orange: orange,
        orangeBright: orangeBright,
        orangeDeep: orangeDeep,
        orangeSoft: const Color(0xFFFFEFE0),
        danger: danger,
        dangerSoft: const Color(0xFFFCECE9),
        warn: warn,
        warnSoft: const Color(0xFFFFF6E5),
        ok: ok,
        okSoft: const Color(0xFFE4F9F5),
        sBg: spec.tintTop,
        sBg2: spec.tintMid,
        sPanel: white,
        sPanel2: _mix(white, seed, 0.035),
        sPanel3: _mix(white, seed, 0.08),
        sLine: line,
        sLineSoft: lineSoft,
        sInk: spec.ink,
        sSoft: spec.inkSoft,
        sMuted: spec.muted,
        sCyan: seed,
        sCyanDeep: deep,
        sTeal: const Color(0xFF0E9F8E),
        sAmber: const Color(0xFFD97A12),
        sCoral: const Color(0xFFD94A55),
        sViolet: const Color(0xFF6C5CE0),
        sGreen: const Color(0xFF0F9D67),
        sDanger: danger,
        onAccent: white,
        overlay: Colors.white.withValues(alpha: 0.82),
      );
    }
    // Dark mode: deep tinted charcoal with brightened accents, still calm and professional.
    final seed = spec.darkSeed;
    final back = spec.darkBack;
    final surface = spec.darkSurface;
    final panel2 = _lighten(surface, 0.045);
    final panel3 = _lighten(surface, 0.085);
    final line = _mix(surface, white, 0.15);
    final lineSoft = _mix(surface, white, 0.075);
    final ink = const Color(0xFFEAF2FA);
    final inkSoft = const Color(0xFFC3D2E2);
    final muted = const Color(0xFF8FA3B8);
    final mutedLight = const Color(0xFFA9BBCD);
    final deep = _darken(seed, 0.14);
    return AppPalette(
      spec: spec,
      dark: true,
      white: surface,
      canvasTop: back,
      canvasMid: _mix(back, surface, 0.55),
      canvasBottom: _mix(back, seed, 0.07),
      sky50: surface,
      sky100: panel2,
      sky150: panel3,
      sky200: _mix(panel3, line, 0.5),
      sky300: _mix(panel3, seed, 0.34),
      sky400: _mix(panel3, seed, 0.52),
      sky500: _mix(surface, seed, 0.72),
      blue600: seed,
      blue700: _lighten(seed, 0.10),
      blue800: _lighten(seed, 0.24),
      ink: ink,
      inkSoft: inkSoft,
      muted: muted,
      mutedLight: mutedLight,
      line: line,
      lineStrong: _mix(surface, white, 0.26),
      orange: const Color(0xFFFF8A2A),
      orangeBright: const Color(0xFFFFAE5C),
      orangeDeep: const Color(0xFFFF9A46),
      orangeSoft: _mix(surface, orange, 0.20),
      danger: const Color(0xFFFF6B72),
      dangerSoft: _mix(surface, danger, 0.18),
      warn: const Color(0xFFFFB454),
      warnSoft: _mix(surface, warn, 0.16),
      ok: const Color(0xFF3FD6C2),
      okSoft: _mix(surface, ok, 0.16),
      sBg: back,
      sBg2: surface,
      sPanel: surface,
      sPanel2: panel2,
      sPanel3: panel3,
      sLine: line,
      sLineSoft: lineSoft,
      sInk: ink,
      sSoft: inkSoft,
      sMuted: muted,
      sCyan: seed,
      sCyanDeep: deep,
      sTeal: const Color(0xFF3FD9C4),
      sAmber: const Color(0xFFFFB454),
      sCoral: const Color(0xFFFF6B78),
      sViolet: const Color(0xFFA997FF),
      sGreen: const Color(0xFF52DD96),
      sDanger: const Color(0xFFFF6B72),
      onAccent: const Color(0xFF07131F),
      overlay: _mix(back, const Color(0xFF000000), 0.35).withValues(alpha: 0.72),
    );
  }
}

/// 主题控制器：负责色系 / 外观模式状态、原生持久化与系统栏样式。
class AppThemeController extends ChangeNotifier {
  AppThemeController._();
  static final AppThemeController instance = AppThemeController._();
  static const MethodChannel _prefs = MethodChannel('chenglu/prefs');

  String _specId = 'sky';
  String _mode = 'light'; // light | dark | system
  Color _customSeed = const Color(0xFF168DFF);
  String _appIconId = 'sky';
  Brightness _platformBrightness = Brightness.light;
  bool _loaded = false;
  AppPalette? _cache;
  String _cacheKey = '';

  String get specId => _specId;
  String get mode => _mode;
  Color get customSeed => _customSeed;
  String get appIconId => _appIconId;
  AppIconStyle get iconStyle => AppIconStyles.byId(_appIconId);
  AppThemeSpec get customSpec => AppThemeSpecs.customFromSeed(_customSeed);
  List<AppThemeSpec> get specs => [...AppThemeSpecs.all, customSpec];
  AppThemeSpec get spec => _specId == 'custom' ? customSpec : AppThemeSpecs.byId(_specId);
  bool get isDark => _mode == 'dark' || (_mode == 'system' && _platformBrightness == Brightness.dark);
  AppPalette get palette {
    final key = '$_specId:${isDark ? 'd' : 'l'}:${_specId == 'custom' ? _customSeed.toARGB32() : 0}';
    if (_cache == null || _cacheKey != key) {
      _cache = AppPalette.fromSpec(spec, isDark);
      _cacheKey = key;
    }
    return _cache!;
  }

  Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final res = await _prefs.invokeMethod<dynamic>('getPrefs');
      if (res is Map) {
        final s = res['theme_spec']?.toString();
        final m = res['theme_mode']?.toString();
        final seed = res['theme_custom_seed']?.toString();
        final icon = res['app_icon']?.toString();
        if (s != null && (s == 'custom' || AppThemeSpecs.all.any((e) => e.id == s))) _specId = s;
        if (m == 'light' || m == 'dark' || m == 'system') _mode = m!;
        if (seed != null) {
          final raw = seed.startsWith('#') ? seed.substring(1) : seed;
          final parsed = int.tryParse(raw, radix: 16) ?? int.tryParse(seed);
          if (parsed != null) _customSeed = Color(parsed | 0xFF000000);
        }
        if (icon != null && AppIconStyles.all.any((e) => e.id == icon)) _appIconId = icon;
      }
    } catch (_) {
      // 测试环境或旧版本原生壳没有该通道时使用默认天空蓝浅色主题
    }
    try {
      _platformBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    } catch (_) {}
    _invalidate();
  }

  void _invalidate() {
    _cache = null;
    notifyListeners();
    _applySystemUi();
  }

  Future<void> setSpec(String id) async {
    if ((id != 'custom' && !AppThemeSpecs.all.any((e) => e.id == id)) || _specId == id) return;
    _specId = id;
    _invalidate();
    await _save();
  }

  Future<void> setCustomSeed(Color color) async {
    _customSeed = color;
    _specId = 'custom';
    _invalidate();
    await _save();
  }

  Future<void> setAppIcon(String id) async {
    if (!AppIconStyles.all.any((e) => e.id == id)) return;
    final changed = _appIconId != id;
    _appIconId = id;
    notifyListeners();
    try {
      await _prefs.invokeMethod('setPref', {'key': 'app_icon', 'value': id});
    } catch (_) {}
    if (changed) {
      try {
        await _prefs.invokeMethod('setAppIcon', {'id': id});
      } catch (_) {}
    }
  }

  Future<void> setMode(String mode) async {
    if (!const ['light', 'dark', 'system'].contains(mode) || _mode == mode) return;
    _mode = mode;
    _invalidate();
    await _save();
  }

  Future<void> setNightMode(bool enabled) => setMode(enabled ? 'dark' : 'light');

  void syncPlatformBrightness(Brightness b) {
    if (_platformBrightness == b) return;
    _platformBrightness = b;
    if (_mode == 'system') _invalidate();
  }

  Future<void> _save() async {
    try {
      await _prefs.invokeMethod('setPref', {'key': 'theme_spec', 'value': _specId});
      await _prefs.invokeMethod('setPref', {'key': 'theme_mode', 'value': _mode});
      await _prefs.invokeMethod('setPref', {'key': 'theme_custom_seed', 'value': _customSeed.toARGB32().toRadixString(16)});
    } catch (_) {}
  }

  void _applySystemUi() {
    final p = palette;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: p.dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: p.dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: p.dark ? p.canvasTop : Colors.white,
      systemNavigationBarIconBrightness: p.dark ? Brightness.light : Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ));
  }
}

/// 全应用语义色板（动态读取当前主题）。
class AppColors {
  static AppPalette get _p => AppThemeController.instance.palette;
  static Color get white => _p.white;
  static Color get canvasTop => _p.canvasTop;
  static Color get canvasMid => _p.canvasMid;
  static Color get canvasBottom => _p.canvasBottom;

  static Color get sky50 => _p.sky50;
  static Color get sky100 => _p.sky100;
  static Color get sky150 => _p.sky150;
  static Color get sky200 => _p.sky200;
  static Color get sky300 => _p.sky300;
  static Color get sky400 => _p.sky400;
  static Color get sky500 => _p.sky500;

  static Color get blue600 => _p.blue600;
  static Color get blue700 => _p.blue700;
  static Color get blue800 => _p.blue800;

  static Color get ink => _p.ink;
  static Color get inkSoft => _p.inkSoft;
  static Color get muted => _p.muted;
  static Color get mutedLight => _p.mutedLight;

  static Color get line => _p.line;
  static Color get lineStrong => _p.lineStrong;

  static Color get orange => _p.orange;
  static Color get orangeBright => _p.orangeBright;
  static Color get orangeDeep => _p.orangeDeep;
  static Color get orangeSoft => _p.orangeSoft;

  static Color get danger => _p.danger;
  static Color get dangerSoft => _p.dangerSoft;
  static Color get warn => _p.warn;
  static Color get warnSoft => _p.warnSoft;
  static Color get ok => _p.ok;
  static Color get okSoft => _p.okSoft;
  static Color get onAccent => _p.onAccent;

  static LinearGradient get canvasGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [canvasTop, canvasMid, canvasBottom],
        stops: const [0.0, 0.55, 1.0],
      );

  static LinearGradient get skyButtonGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.lerp(blue600, Colors.white, 0.28)!, blue700],
      );

  static LinearGradient get brandGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.lerp(blue600, Colors.white, 0.42)!, blue600],
      );

  static LinearGradient get orangeGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_p.orangeBright, _p.orangeDeep],
      );
}

/// 首页工作台的分组强调色（随主题色系派生）。
class AppHomeTone {
  final Color accent;
  final Color soft;
  const AppHomeTone(this.accent, this.soft);
}

/// 首页 6 个分组：全部使用当前主题主色的同一色相（蓝主题就是整套蓝、紫主题就是整套紫），
/// 分组之间只靠饱和度与明度拉开层次，组内卡片再做细微的明度/饱和度偏移；
/// 整页会随「主题色系 + 分组」联动。
class AppHomeTones {
  AppHomeTones._();

  /// 6 个分组相对参考饱和度的系数（越大越浓）。最小也保留 0.55，保证始终是清晰的彩色而不是发灰。
  static const List<double> groupSat = <double>[1.0, 0.82, 0.96, 0.72, 0.88, 0.55];

  /// 6 个分组相对参考明度的偏移。
  static const List<double> groupLight = <double>[0.0, 0.05, -0.03, 0.08, -0.05, 0.02];

  static AppHomeTone group(int g, {int index = 0, int count = 1}) {
    final p = AppColors._p;
    final dark = p.dark;
    final base = HSLColor.fromColor(p.blue600);
    final gi = g.clamp(0, groupSat.length - 1);
    final spread = count > 1 ? (index - (count - 1) / 2) : 0.0;
    final h = base.hue;
    // 参考饱和度直接取主题主色的饱和度（只做轻度限幅），避免派生色发灰。
    final refSat = base.saturation.clamp(dark ? 0.62 : 0.62, 0.96);
    final s = (refSat * groupSat[gi] * (1.0 - spread * 0.035)).clamp(dark ? 0.40 : 0.45, 0.96);
    final baseL = dark ? 0.65 : 0.44;
    // 明度：先按分组偏移，再叠组内位置的小幅错落（奇偶交替 ±0.02）。
    final jitter = index.isEven ? 0.016 : -0.012;
    final l = (baseL + groupLight[gi] + jitter + spread * 0.012).clamp(dark ? 0.54 : 0.36, dark ? 0.74 : 0.52);
    final accent = HSLColor.fromAHSL(1, h, s, l).toColor();
    final soft = dark ? Color.lerp(p.white, accent, 0.22)! : Color.lerp(const Color(0xFFFFFFFF), accent, 0.16)!;
    return AppHomeTone(accent, soft);
  }
}

class AppShadows {
  static List<BoxShadow> get card => [
        BoxShadow(color: AppColors.blue600.withValues(alpha: _pDark ? 0.10 : 0.09), blurRadius: 22, offset: const Offset(0, 9)),
        BoxShadow(color: AppColors.blue600.withValues(alpha: _pDark ? 0.05 : 0.06), blurRadius: 4, offset: const Offset(0, 1)),
      ];
  static List<BoxShadow> get soft => [
        BoxShadow(color: AppColors.blue600.withValues(alpha: _pDark ? 0.07 : 0.07), blurRadius: 12, offset: const Offset(0, 4)),
      ];
  static List<BoxShadow> get orange => [
        BoxShadow(color: AppColors.orange.withValues(alpha: _pDark ? 0.36 : 0.32), blurRadius: 24, offset: const Offset(0, 10)),
        BoxShadow(color: AppColors.orange.withValues(alpha: 0.18), blurRadius: 6, offset: const Offset(0, 2)),
      ];
  static bool get _pDark => AppThemeController.instance.isDark;
}

class AppTheme {
  static ThemeData light() => current();
  static ThemeData dark() => current();

  /// 按当前主题控制器生成 ThemeData（亮/暗自适应）。
  static ThemeData current() {
    final p = AppColors._p;
    final brightness = p.dark ? Brightness.dark : Brightness.light;
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: p.canvasTop,
      colorScheme: ColorScheme.fromSeed(
        seedColor: p.blue600,
        brightness: brightness,
      ).copyWith(
        primary: p.blue600,
        onPrimary: p.dark ? p.onAccent : Colors.white,
        primaryContainer: p.sky100,
        onPrimaryContainer: p.ink,
        secondary: p.sky400,
        onSecondary: p.ink,
        secondaryContainer: p.sky100,
        onSecondaryContainer: p.ink,
        surface: p.white,
        onSurface: p.ink,
        onSurfaceVariant: p.muted,
        outline: p.lineStrong,
        outlineVariant: p.line,
        error: p.danger,
        onError: Colors.white,
      ),
      splashColor: p.sky200.withValues(alpha: 0.32),
      highlightColor: Colors.transparent,
      hoverColor: p.sky50,
      // 全平台统一的果冻感页面转场（淡入 + 轻微上滑 + 弹性放大）
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: JellyPageTransitionsBuilder(),
          TargetPlatform.iOS: JellyPageTransitionsBuilder(),
          TargetPlatform.macOS: JellyPageTransitionsBuilder(),
          TargetPlatform.windows: JellyPageTransitionsBuilder(),
          TargetPlatform.linux: JellyPageTransitionsBuilder(),
          TargetPlatform.fuchsia: JellyPageTransitionsBuilder(),
        },
      ),
    );

    final textTheme = base.textTheme.copyWith(
      displayLarge: TextStyle(fontSize: 46, fontWeight: FontWeight.w600, color: p.ink, height: 1.05, letterSpacing: -1.2),
      displayMedium: TextStyle(fontSize: 38, fontWeight: FontWeight.w600, color: p.ink, height: 1.08, letterSpacing: -1.0),
      headlineMedium: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: p.ink, height: 1.2, letterSpacing: -0.4),
      headlineSmall: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: p.ink, height: 1.25, letterSpacing: -0.2),
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.ink, height: 1.3),
      titleMedium: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.ink, height: 1.35),
      titleSmall: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink, height: 1.35),
      bodyLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: p.inkSoft, height: 1.5),
      bodyMedium: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w400, color: p.inkSoft, height: 1.48),
      bodySmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: p.muted, height: 1.42),
      labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink, height: 1.2, letterSpacing: 0.1),
      labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted, height: 1.2, letterSpacing: 0.2),
      labelSmall: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: p.muted, height: 1.2, letterSpacing: 0.3),
    );

    return base.copyWith(
      textTheme: textTheme,
      dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: p.ink,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.sky50,
        hintStyle: TextStyle(color: p.mutedLight, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.line)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.blue600, width: 1.6)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.dark ? p.sPanel3 : p.ink,
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 98),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalBackgroundColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.blue600,
          foregroundColor: p.dark ? p.onAccent : Colors.white,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          minimumSize: const Size(0, 48),
          elevation: 0,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.blue700,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }
}