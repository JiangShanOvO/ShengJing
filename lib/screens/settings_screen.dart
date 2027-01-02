import '../i18n_text.dart';

import '../about_info.dart';
import '../i18n.dart';
import '../theme.dart';
import 'about_screen.dart';

/// 设置页：主题色系（含自定义主色）、外观模式（浅色 / 夜间 / 跟随系统）与桌面图标。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = AppThemeController.instance;
    final lang = AppLanguageController.instance;
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[theme, lang]),
      builder: (context, _) {
        final p = theme.palette;
        return Scaffold(
          backgroundColor: AppColors.canvasTop,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: AppColors.ink),
              onPressed: () => Navigator.of(context).pop(),
              tooltip: tr('返回'),
            ),
            title: Text(tr('设置'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink)),
          ),
          body: Container(
            decoration: BoxDecoration(gradient: AppColors.canvasGradient),
            child: SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 34),
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                children: [
                  _sectionTitle('语言 / Language', '选择应用界面语言，立即生效并自动保存'),
                  const SizedBox(height: 10),
                  _ModeCard(
                    key: const ValueKey('settings_lang_zh'),
                    icon: Icons.translate_rounded,
                    title: tr('简体中文'),
                    desc: tr('中文界面 · 品牌名：声镜 / 哼作'),
                    selected: lang.language == AppLanguage.zh,
                    onTap: () => lang.setLanguage(AppLanguage.zh),
                  ),
                  const SizedBox(height: 9),
                  _ModeCard(
                    key: const ValueKey('settings_lang_en'),
                    icon: Icons.language_rounded,
                    title: tr('English'),
                    desc: tr('English UI · VoiceMirror / HumCompose'),
                    selected: lang.language == AppLanguage.en,
                    onTap: () => lang.setLanguage(AppLanguage.en),
                  ),
                  const SizedBox(height: 18),
                  _sectionTitle('主题色系', '选择整套界面配色；录音键始终保持醒目的橙色。自定义可自选主色并自动派生整套色阶'),
                  const SizedBox(height: 10),
                  for (final spec in theme.specs) ...[
                    _ThemeSpecCard(
                      spec: spec,
                      selected: theme.specId == spec.id,
                      isDark: theme.isDark,
                      customSeed: spec.id == 'custom' ? theme.customSeed : null,
                      onTap: spec.id == 'custom'
                          ? () => _openCustomSheet(context, theme)
                          : () => theme.setSpec(spec.id),
                      onEdit: spec.id == 'custom' ? () => _openCustomSheet(context, theme) : null,
                    ),
                    const SizedBox(height: 9),
                  ],
                  const SizedBox(height: 10),
                  _sectionTitle('外观模式', '夜间模式使用同色系的深色低亮度工作台，不改变你选的主题色系'),
                  const SizedBox(height: 10),
                  _ModeCard(
                    icon: Icons.light_mode_rounded,
                    title: tr('浅色模式'),
                    desc: tr('明亮白底，适合日间与录音棚环境'),
                    selected: theme.mode == 'light',
                    onTap: () => theme.setMode('light'),
                  ),
                  const SizedBox(height: 9),
                  _ModeCard(
                    icon: Icons.dark_mode_rounded,
                    title: tr('夜间模式'),
                    desc: tr('深色低亮度界面，减少暗光环境下的视觉疲劳'),
                    selected: theme.mode == 'dark',
                    onTap: () => theme.setMode('dark'),
                  ),
                  const SizedBox(height: 9),
                  _ModeCard(
                    icon: Icons.brightness_auto_rounded,
                    title: tr('跟随系统'),
                    desc: tr('随手机系统深浅色自动切换'),
                    selected: theme.mode == 'system',
                    onTap: () => theme.setMode('system'),
                  ),
                  const SizedBox(height: 18),
                  _sectionTitle('应用图标', '切换桌面启动图标与界面品牌标记；切换后桌面图标可能需要几秒刷新'),
                  const SizedBox(height: 10),
                  _IconPicker(theme: theme),
                  const SizedBox(height: 18),
                  _sectionTitle('实时预览', '当前配色在专业工作台中的效果'),
                  const SizedBox(height: 10),
                  _PreviewCard(palette: p),
                  const SizedBox(height: 18),
                  Material(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('settings_关于'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen())),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(11)),
                              child: Icon(Icons.info_outline_rounded, size: 18, color: AppColors.blue700),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(tr('关于声镜'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                                  const SizedBox(height: 2),
                                  Text(tr('作者 · 仓库链接 · Apache 2.0 · AI 协助声明'), style: TextStyle(fontSize: 10.3, color: AppColors.muted, height: 1.3)),
                                ],
                              ),
                            ),
                            Text('v${AboutInfo.version}', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                            const SizedBox(width: 3),
                            Icon(Icons.chevron_right_rounded, size: 19, color: AppColors.mutedLight),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: AppColors.blue600),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(
                            '设置自动保存。主题、夜间模式与图标选择立即生效；自定义主色会同步派生浅色与夜间两套配色。\n声镜 v${AboutInfo.version} · Apache License 2.0 · 本地离线处理，不上传音频。',
                            en: 'Settings are saved automatically. Theme, appearance, and icon changes apply immediately; a custom seed derives both light and dark palettes.\nVoiceMirror v${AboutInfo.version} · Apache License 2.0 · Local offline processing; audio is never uploaded.',
                          ),
                          style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.55),
                        ),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionTitle(String title, String sub) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr(title), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink)),
      const SizedBox(height: 3),
      Text(tr(sub), style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.45)),
    ]);
  }

  Future<void> _openCustomSheet(BuildContext context, AppThemeController theme) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.ink.withValues(alpha: 0.36),
      builder: (ctx) => _CustomColorSheet(theme: theme),
    );
  }
}

class _ThemeSpecCard extends StatelessWidget {
  final AppThemeSpec spec;
  final bool selected;
  final bool isDark;
  final Color? customSeed;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  const _ThemeSpecCard({
    required this.spec,
    required this.selected,
    required this.isDark,
    required this.onTap,
    this.customSeed,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final isCustom = spec.id == 'custom';
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('theme_spec_${spec.id}'),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.8 : 1),
            boxShadow: selected ? AppShadows.soft : const [],
          ),
          child: Row(children: [
            Container(
              width: 58,
              height: 58,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: isCustom && customSeed == null
                  ? Icon(Icons.palette_rounded, size: 28, color: AppColors.blue600)
                  : Stack(children: [
                      Align(
                        alignment: Alignment.topLeft,
                        child: Container(width: 25, height: 25, decoration: BoxDecoration(color: spec.preview[0], borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.line))),
                      ),
                      Align(
                        alignment: Alignment.topRight,
                        child: Container(width: 25, height: 25, decoration: BoxDecoration(color: spec.preview[1], borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.line))),
                      ),
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: Container(width: 25, height: 25, decoration: BoxDecoration(color: spec.preview[2], borderRadius: BorderRadius.circular(8))),
                      ),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Container(width: 25, height: 25, decoration: BoxDecoration(color: spec.preview[3], borderRadius: BorderRadius.circular(8))),
                      ),
                    ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(tr(spec.name), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink))),
                  if (spec.id == 'sky') ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(20)),
                      child: Text(tr('我的主题'), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
                    ),
                  ],
                ]),
                const SizedBox(height: 3),
                Text(
                  isCustom ? (customSeed == null ? tr('点按自选主色，自动派生整套配色') : _hex(customSeed!) + ' · ${tr(spec.desc)}') : tr(spec.desc),
                  style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.35),
                ),
              ]),
            ),
            if (onEdit != null)
              IconButton(
                key: const ValueKey('theme_custom_edit'),
                tooltip: tr('自定义主色'),
                onPressed: onEdit,
                icon: Icon(Icons.colorize_rounded, size: 18, color: AppColors.blue700),
              )
            else
              const SizedBox(width: 6),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? AppColors.blue600 : Colors.transparent,
                border: Border.all(color: selected ? AppColors.blue600 : AppColors.lineStrong, width: 1.4),
              ),
              child: selected ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
            ),
          ]),
        ),
      ),
    );
  }

  static String _hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
}

class _CustomColorSheet extends StatefulWidget {
  final AppThemeController theme;
  const _CustomColorSheet({required this.theme});

  @override
  State<_CustomColorSheet> createState() => _CustomColorSheetState();
}

class _CustomColorSheetState extends State<_CustomColorSheet> {
  late HSVColor _hsv;
  static const _swatches = <Color>[
    Color(0xFF168DFF),
    Color(0xFF3B82F6),
    Color(0xFF0EA5A5),
    Color(0xFF10B981),
    Color(0xFF84CC16),
    Color(0xFFEAB308),
    Color(0xFFF97316),
    Color(0xFFEF4444),
    Color(0xFFE85D8D),
    Color(0xFFA855F7),
    Color(0xFF7264E0),
    Color(0xFF64748B),
  ];

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.theme.customSeed);
  }

  Color get _color => _hsv.toColor();

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final previewSpec = AppThemeSpecs.customFromSeed(_color);
    return Container(
      padding: EdgeInsets.fromLTRB(18, 10, 18, 14 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: AppColors.line),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 14),
            Row(children: [
              Text(tr('自定义主题色'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(color: _color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20), border: Border.all(color: _color.withValues(alpha: 0.45))),
                child: Text('#${_color.toARGB32().toRadixString(16).substring(2).toUpperCase()}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: previewSpec.deep)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(tr('选择主色后，应用会用同一色相派生背景、正文、分隔线与夜间配色。'), style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.4)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(gradient: LinearGradient(colors: [previewSpec.tintTop, previewSpec.tintMid, previewSpec.tintBottom]), borderRadius: BorderRadius.circular(18), border: Border.all(color: previewSpec.tintBottom)),
              child: Row(children: [
                Container(width: 44, height: 44, decoration: BoxDecoration(color: _color, borderRadius: BorderRadius.circular(13))),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('主色预览'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: previewSpec.ink)),
                    const SizedBox(height: 2),
                    Text(tr('正文与辅助文字会随主色保持可读对比度'), style: TextStyle(fontSize: 10.5, color: previewSpec.muted)),
                  ]),
                ),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: _color, borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.graphic_eq_rounded, size: 18, color: Colors.white),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in _swatches)
                GestureDetector(
                  onTap: () => setState(() => _hsv = HSVColor.fromColor(c)),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(color: (_color.toARGB32() == c.toARGB32()) ? AppColors.ink : AppColors.line, width: (_color.toARGB32() == c.toARGB32()) ? 2.4 : 1),
                    ),
                    child: _color.toARGB32() == c.toARGB32() ? const Icon(Icons.check_rounded, size: 17, color: Colors.white) : null,
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            _slider(tr('色相'), _hsv.hue, 0, 360, (v) => setState(() => _hsv = _hsv.withHue(v)), '${_hsv.hue.round()}°'),
            _slider(tr('饱和度'), _hsv.saturation, 0.15, 1.0, (v) => setState(() => _hsv = _hsv.withSaturation(v)), '${(_hsv.saturation * 100).round()}%'),
            _slider(tr('明度'), _hsv.value, 0.35, 1.0, (v) => setState(() => _hsv = _hsv.withValue(v)), '${(_hsv.value * 100).round()}%'),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), side: BorderSide(color: AppColors.lineStrong), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15))),
                  child: Text(tr('取消'), style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  key: const ValueKey('theme_custom_apply'),
                  onPressed: () async {
                    await theme.setCustomSeed(_color);
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15))),
                  child: Text(tr('应用自定义主题')),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> onChanged, String readout) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        SizedBox(width: 44, child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.inkSoft))),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(activeTrackColor: _color, thumbColor: _color, inactiveTrackColor: AppColors.sky150, trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8)),
            child: Slider(value: value.clamp(min, max).toDouble(), min: min, max: max, onChanged: onChanged),
          ),
        ),
        SizedBox(width: 42, child: Text(readout, textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]),
    );
  }
}

class _IconPicker extends StatelessWidget {
  final AppThemeController theme;
  const _IconPicker({required this.theme});

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 9,
      crossAxisSpacing: 9,
      childAspectRatio: 1.9,
      children: [
        for (final s in AppIconStyles.all)
          Material(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('app_icon_${s.id}'),
              onTap: () async {
                await theme.setAppIcon(s.id);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(
                    '已切换桌面图标为「${s.name}」；若桌面暂未刷新，返回桌面等待片刻即可',
                    en: 'Launcher icon changed to "${tr(s.name)}"; if the home screen has not refreshed yet, wait a moment after returning.',
                  ))));
                }
              },
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.appIconId == s.id ? AppColors.blue600 : AppColors.line, width: theme.appIconId == s.id ? 1.8 : 1),
                ),
                child: Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [s.top, s.bottom])),
                    child: Stack(alignment: Alignment.center, children: [
                      Container(width: 27, height: 27, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: s.glyph.withValues(alpha: 0.34), width: 1.3))),
                      Icon(Icons.graphic_eq_rounded, size: 21, color: s.glyph),
                      Positioned(right: 6, top: 6, child: Container(width: 7, height: 7, decoration: BoxDecoration(color: s.accent, shape: BoxShape.circle))),
                    ]),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(tr(s.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(tr(s.desc), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.3, color: AppColors.muted, height: 1.25)),
                    ]),
                  ),
                  if (theme.appIconId == s.id) Icon(Icons.check_circle_rounded, size: 17, color: AppColors.blue600),
                ]),
              ),
            ),
          ),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String desc;
  final bool selected;
  final VoidCallback onTap;
  const _ModeCard({super.key, required this.icon, required this.title, required this.desc, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.6 : 1),
          ),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: selected ? AppColors.sky100 : AppColors.sky50, borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, size: 19, color: selected ? AppColors.blue700 : AppColors.muted),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(desc, style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.35)),
              ]),
            ),
            if (selected) Icon(Icons.check_circle_rounded, size: 20, color: AppColors.blue600),
          ]),
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  final AppPalette palette;
  const _PreviewCard({required this.palette});

  @override
  Widget build(BuildContext context) {
    final bars = [0.25, 0.55, 0.9, 0.4, 0.72, 1.0, 0.62, 0.36, 0.8, 0.5, 0.3, 0.66, 0.42, 0.22];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.sPanel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.sLine),
        boxShadow: AppShadows.card,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(gradient: LinearGradient(colors: [palette.sCyan, palette.sCyanDeep]), borderRadius: BorderRadius.circular(11)),
            child: Icon(Icons.graphic_eq_rounded, size: 19, color: palette.onAccent),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('人声精修 · 多轨工作台'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: palette.sInk)),
              const SizedBox(height: 2),
              Text('0:42.380 / 03:18 · 48 kHz · 24-bit', style: TextStyle(fontSize: 9.8, color: palette.sMuted)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: palette.orangeSoft, borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: palette.orange, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Text(tr('录音键'), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: palette.orangeDeep)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: palette.sPanel2, borderRadius: BorderRadius.circular(12), border: Border.all(color: palette.sLineSoft)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            for (final h in bars)
              Expanded(
                child: Center(
                  child: Container(
                    width: 3,
                    height: 44 * h,
                    decoration: BoxDecoration(color: palette.sCyan.withValues(alpha: 0.35 + 0.55 * h), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(color: palette.sPanel3, borderRadius: BorderRadius.circular(10), border: Border.all(color: palette.sLine)),
              child: Text(tr('波形 / 频谱 / 音高'), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: palette.sSoft)),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: palette.sCyan, borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.play_arrow_rounded, size: 22, color: palette.onAccent),
          ),
          const SizedBox(width: 8),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: palette.sPanel3, borderRadius: BorderRadius.circular(12), border: Border.all(color: palette.sLine)),
            child: Icon(Icons.mic_rounded, size: 18, color: palette.orange),
          ),
        ]),
      ]),
    );
  }
}