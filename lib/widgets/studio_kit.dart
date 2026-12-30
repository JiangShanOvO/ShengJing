import 'dart:ui' show FontFeature;

import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../models.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../workbench_cache.dart';
import 'common.dart';
import 'jelly.dart';
import 'project_import_picker.dart';
import 'project_library_kit.dart';

/// 工程卡片的「⋮」操作菜单（单轨 / 多轨 / 编曲共用，保证子菜单视觉与顺序完全一致）。
Future<void> showProjectActionSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required VoidCallback onExport,
  required VoidCallback onRename,
  required VoidCallback onDelete,
}) {
  return showStudioSheet<void>(
    context,
    title: title,
    subtitle: subtitle,
    child: Builder(builder: (sheetCtx) {
      Widget action(IconData icon, String label, VoidCallback onTap, {bool danger = false}) {
        final c = danger ? StudioColors.danger : StudioColors.ink;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: StudioColors.panel,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                Navigator.pop(sheetCtx);
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                child: Row(children: [
                  Icon(icon, size: 19, color: c),
                  const SizedBox(width: 10),
                  Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c)),
                ]),
              ),
            ),
          ),
        );
      }

      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          action(Icons.archive_outlined, '导出工程文件（ZIP）', onExport),
          action(Icons.edit_rounded, '重命名', onRename),
          action(Icons.delete_forever_rounded, '删除工程', onDelete, danger: true),
        ]),
      );
    }),
  );
}

/// 专业音频工作区色板：跟随应用主题（默认白色 / 天空蓝 / 低饱和蓝 + 橙色提示；夜间自动切换深色）。
class StudioColors {
  static AppPalette get _p => AppThemeController.instance.palette;
  static Color get bg => _p.sBg;
  static Color get bg2 => _p.sBg2;
  static Color get panel => _p.sPanel;
  static Color get panel2 => _p.sPanel2;
  static Color get panel3 => _p.sPanel3;
  static Color get line => _p.sLine;
  static Color get lineStrong => _p.sLine;
  static Color get lineSoft => _p.sLineSoft;
  static Color get ink => _p.sInk;
  static Color get soft => _p.sSoft;
  static Color get muted => _p.sMuted;
  static Color get cyan => _p.sCyan;
  static Color get cyanDeep => _p.sCyanDeep;
  static Color get teal => _p.sTeal;
  static Color get amber => _p.sAmber;
  static Color get coral => _p.sCoral;
  static Color get violet => _p.sViolet;
  static Color get green => _p.sGreen;
  static Color get danger => _p.sDanger;
  static Color get onAccent => _p.onAccent;
  static Color get overlay => _p.overlay;

  static LinearGradient get bgGrad => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_p.sBg, _p.sBg2, _p.sBg],
      );

  static LinearGradient get cyanGrad => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.lerp(_p.sCyan, Colors.white, 0.30)!, _p.sCyanDeep],
      );
}

class StudioSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? border;
  final double radius;
  final VoidCallback? onTap;
  StudioSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.color,
    this.border,
    this.radius = 18,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? StudioColors.panel,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border ?? StudioColors.line, width: 1),
        boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: child,
    );
    if (onTap == null) return content;
    return Material(color: Colors.transparent, child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, child: content));
  }
}

class StudioIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;
  final double size;
  final String? tooltip;
  final Color? color;
  final bool compact;
  StudioIcon({super.key, required this.icon, this.onTap, this.active = false, this.size = 20, this.tooltip, this.color, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final w = Container(
      width: compact ? 32 : 38,
      height: compact ? 32 : 38,
      decoration: BoxDecoration(
        color: active ? StudioColors.cyan.withValues(alpha: 0.16) : Colors.transparent,
        borderRadius: BorderRadius.circular(compact ? 10 : 12),
        border: Border.all(color: active ? StudioColors.cyan.withValues(alpha: 0.5) : Colors.transparent),
      ),
      child: Icon(icon, size: size, color: color ?? (active ? StudioColors.cyan : StudioColors.soft)),
    );
    final t = onTap == null ? w : InkWell(borderRadius: BorderRadius.circular(compact ? 10 : 12), onTap: onTap, child: w);
    return tooltip == null ? t : Tooltip(message: tooltip!, child: t);
  }
}

class StudioButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;
  final bool compact;
  final Color? color;
  StudioButton({super.key, required this.label, this.icon, this.onTap, this.primary = false, this.compact = false, this.color});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return JellyPress(
      enabled: enabled,
      pressScale: 0.93,
      child: Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14, vertical: compact ? 7 : 10),
            decoration: BoxDecoration(
              gradient: primary ? StudioColors.cyanGrad : null,
              color: primary ? null : (color ?? StudioColors.panel3).withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: primary ? Colors.transparent : StudioColors.line),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Icon(icon, size: compact ? 14 : 16, color: primary ? StudioColors.onAccent : StudioColors.ink),
                  SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w700,
                    color: primary ? StudioColors.onAccent : StudioColors.ink,
                    letterSpacing: 0.2,
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class StudioChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback? onTap;
  final Color? accent;
  final IconData? icon;
  StudioChip({super.key, required this.label, this.active = false, this.onTap, this.accent, this.icon});

  @override
  Widget build(BuildContext context) {
    final a = accent ?? StudioColors.cyan;
    return JellyPress(
      enabled: onTap != null,
      pressScale: 0.9,
      child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: active ? a.withValues(alpha: 0.18) : StudioColors.panel2,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? a.withValues(alpha: 0.65) : StudioColors.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 13, color: active ? a : StudioColors.soft), SizedBox(width: 4)],
            Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: active ? a : StudioColors.soft)),
          ]),
        ),
      ),
      ),
    );
  }
}

/// 专业参数滑杆：标题 + 当前值（可点击数字输入）+ 细滑轨 + 范围显示。
class ParamSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final int decimals;
  final String unit;
  final String? hint;
  final ValueChanged<double>? onChanged;
  final Color? accent;
  final bool enabled;
  ParamSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    this.decimals = 1,
    this.unit = '',
    this.hint,
    this.onChanged,
    this.accent,
    this.enabled = true,
  });

  String _fmt(double v) {
    if (decimals <= 0) return v.round().toString();
    return v.toStringAsFixed(decimals);
  }

  Future<void> _editNumber(BuildContext context) async {
    if (onChanged == null) return;
    final ctrl = TextEditingController(text: _fmt(value));
    final res = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: StudioColors.panel,
        title: Text(label, style: TextStyle(color: StudioColors.ink, fontSize: 16, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.numberWithOptions(decimal: true, signed: true),
          style: TextStyle(color: StudioColors.ink),
          decoration: InputDecoration(hintText: '${_fmt(min)} ~ ${_fmt(max)} $unit', suffixText: unit),
          onSubmitted: (v) => Navigator.pop(ctx, double.tryParse(v.trim())),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim())), child: Text('确定')),
        ],
      ),
    );
    if (res != null) onChanged!.call(res.clamp(min, max).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final a = accent ?? StudioColors.cyan;
    final disabled = !enabled || onChanged == null;
    return Opacity(
      opacity: disabled ? 0.45 : 1,
      child: Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: StudioColors.ink))),
            if (hint != null) ...[
              Flexible(child: Text(hint!, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: StudioColors.muted))),
              SizedBox(width: 6),
            ],
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: disabled ? null : () => _editNumber(context),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: a.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(7)),
                child: Text('${_fmt(value)}$unit', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: a, fontFeatures: [FontFeature.tabularFigures()])),
              ),
            ),
          ]),
          SizedBox(
            height: 26,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                activeTrackColor: a,
                inactiveTrackColor: StudioColors.line,
                thumbColor: a,
                overlayColor: a.withValues(alpha: 0.18),
                thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
                trackShape: RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                onChanged: disabled ? null : (v) => onChanged!(v),
              ),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(_fmt(min), style: TextStyle(fontSize: 9, color: StudioColors.muted)),
            Text(_fmt(max), style: TextStyle(fontSize: 9, color: StudioColors.muted)),
          ]),
        ]),
      ),
    );
  }
}

Future<double?> showNumberDialog(BuildContext context, String title, double value, {double? min, double? max, String unit = ''}) async {
  final ctrl = TextEditingController(text: value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2));
  return showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: StudioColors.panel,
      title: Text(title, style: TextStyle(color: StudioColors.ink, fontSize: 16, fontWeight: FontWeight.w700)),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.numberWithOptions(decimal: true, signed: true),
        style: TextStyle(color: StudioColors.ink),
        decoration: InputDecoration(hintText: '${min ?? ''} ~ ${max ?? ''}'.trim(), suffixText: unit),
        onSubmitted: (v) => Navigator.pop(ctx, double.tryParse(v.trim())),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text('取消')),
        TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim())), child: Text('确定')),
      ],
    ),
  ).then((v) {
    if (v == null) return null;
    return v.clamp(min ?? -1e9, max ?? 1e9).toDouble();
  });
}

Future<String?> showRenameDialog(BuildContext context, String initial, {String title = '重命名'}) async {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: StudioColors.panel,
      title: Text(title, style: TextStyle(color: StudioColors.ink, fontSize: 17, fontWeight: FontWeight.w700)),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: 40,
        style: TextStyle(color: StudioColors.ink),
        decoration: InputDecoration(hintText: '输入新名称'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text('取消')),
        TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text('保存')),
      ],
    ),
  );
}

Future<bool> showConfirmDialog(BuildContext context, {required String title, required String message, String confirmText = '确定', bool danger = false}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: StudioColors.panel,
      title: Text(title, style: TextStyle(color: StudioColors.ink, fontSize: 17, fontWeight: FontWeight.w700)),
      content: Text(message, style: TextStyle(color: StudioColors.soft, fontSize: 13, height: 1.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmText, style: TextStyle(color: danger ? StudioColors.danger : StudioColors.cyan, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
  return res == true;
}

/// 深色底部面板容器：统一圆角、拖动条、标题与滚动。
class StudioSheet extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget>? trailing;
  final double maxHeightFactor;
  StudioSheet({super.key, required this.title, this.subtitle, required this.child, this.trailing, this.maxHeightFactor = 0.88});

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return Container(
      constraints: BoxConstraints(maxHeight: h * maxHeightFactor),
      decoration: BoxDecoration(
        color: StudioColors.bg2,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: StudioColors.line), left: BorderSide(color: StudioColors.line), right: BorderSide(color: StudioColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: 10),
          Container(width: 38, height: 4, decoration: BoxDecoration(color: StudioColors.line, borderRadius: BorderRadius.circular(4))),
          Padding(
            padding: EdgeInsets.fromLTRB(18, 12, 10, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: StudioColors.ink, letterSpacing: 0.2)),
                  if (subtitle != null) ...[
                    SizedBox(height: 2),
                    Text(subtitle!, style: TextStyle(fontSize: 11, color: StudioColors.muted, height: 1.4)),
                  ],
                ]),
              ),
              ...?trailing,
              StudioIcon(icon: Icons.close_rounded, onTap: () => Navigator.pop(context)),
            ]),
          ),
          Divider(height: 1, color: StudioColors.lineSoft),
          Flexible(child: child),
        ]),
      ),
    );
  }
}

Future<T?> showStudioSheet<T>(BuildContext context, {required String title, String? subtitle, List<Widget>? trailing, required Widget child, double maxHeightFactor = 0.88}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StudioSheet(title: title, subtitle: subtitle, trailing: trailing, maxHeightFactor: maxHeightFactor, child: child),
  );
}

/// 左滑露出操作按钮（重命名/删除）的列表卡片。
class SwipeActionTile extends StatefulWidget {
  final Widget child;
  final String primaryLabel;
  final IconData primaryIcon;
  final Color? primaryColor;
  final VoidCallback onPrimary;
  final String secondaryLabel;
  final IconData secondaryIcon;
  final Color? secondaryColor;
  final VoidCallback onSecondary;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  SwipeActionTile({
    super.key,
    required this.child,
    this.primaryLabel = '重命名',
    this.primaryIcon = Icons.drive_file_rename_outline_rounded,
    this.primaryColor,
    required this.onPrimary,
    this.secondaryLabel = '删除',
    this.secondaryIcon = Icons.delete_outline_rounded,
    this.secondaryColor,
    required this.onSecondary,
    this.onTap,
    this.onLongPress,
  });

  @override
  State<SwipeActionTile> createState() => _SwipeActionTileState();
}

class _SwipeActionTileState extends State<SwipeActionTile> with SingleTickerProviderStateMixin {
  static double _actionWidth = 72;
  static double _reveal = _actionWidth * 2;
  late final AnimationController _ac = AnimationController(vsync: this, duration: Duration(milliseconds: 180));
  double _offset = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    final from = _offset;
    final tween = Tween<double>(begin: from, end: target);
    _ac.stop();
    _ac.value = 0;
    void listener() => setState(() => _offset = tween.evaluate(_ac));
    _ac.addListener(listener);
    _ac.forward().whenComplete(() => _ac.removeListener(listener));
  }

  void _onDragUpdate(DragUpdateDetails d) {
    setState(() {
      _dragging = true;
      _offset = (_offset + d.delta.dx).clamp(-_reveal - 12.0, 0.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    setState(() => _dragging = false);
    final v = d.primaryVelocity ?? 0;
    if (v < -260 || _offset < -_reveal * 0.38) {
      _animateTo(-_reveal);
    } else {
      _animateTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: EdgeInsets.only(bottom: 10),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(children: [
          Positioned.fill(
            child: Container(
              color: StudioColors.panel2,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                _actionButton(
                  width: _actionWidth,
                  color: widget.primaryColor ?? StudioColors.cyan,
                  icon: widget.primaryIcon,
                  label: widget.primaryLabel,
                  onTap: () {
                    _animateTo(0);
                    widget.onPrimary();
                  },
                ),
                _actionButton(
                  width: _actionWidth,
                  color: widget.secondaryColor ?? StudioColors.danger,
                  icon: widget.secondaryIcon,
                  label: widget.secondaryLabel,
                  onTap: () {
                    _animateTo(0);
                    widget.onSecondary();
                  },
                ),
              ]),
            ),
          ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onTap: () {
                if (_offset < -8) {
                  _animateTo(0);
                } else {
                  widget.onTap?.call();
                }
              },
              onLongPress: widget.onLongPress,
              child: AbsorbPointer(absorbing: _dragging, child: widget.child),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _actionButton({required double width, required Color color, required IconData icon, required String label, required VoidCallback onTap}) {
    return Material(
      color: color,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: 82,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: Colors.white, size: 21),
            SizedBox(height: 4),
            Text(label, style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

/// 工程库入口：被单轨/多轨入口共用；视觉与交互对齐「录音库」。
/// 包含工程列表、左滑重命名/删除、从文件导入新建、导入工程 ZIP、导出工程 ZIP。
class StudioProjectLibrary extends StatefulWidget {
  final StudioBridge bridge;
  final String kind; // single | multi
  final String title;
  final String subtitle;
  final IconData icon;
  final Future<void> Function(List<Map<String, dynamic>> files) onCreateFiles;
  final Future<Map<String, dynamic>?> Function()? onPickFromRecordings;
  final void Function(Map<String, dynamic> project, bool fromEntry) onOpenProject;
  final bool Function()? isOpening;
  final Color? accent;
  final int refreshToken;
  StudioProjectLibrary({
    super.key,
    required this.bridge,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onCreateFiles,
    required this.onOpenProject,
    this.onPickFromRecordings,
    this.isOpening,
    this.accent,
    this.refreshToken = 0,
  });

  @override
  State<StudioProjectLibrary> createState() => _StudioProjectLibraryState();
}

class _StudioProjectLibraryState extends State<StudioProjectLibrary> {
  List<Map<String, dynamic>> _projects = [];
  bool _loading = true;
  bool _creating = false;
  bool _importingProject = false;
  bool _importingFromProject = false;
  String? _error;
  String? _openId;

  @override
  void initState() {
    super.initState();
    // 先用首页/上次进入时留下的缓存直接出工程卡片（不闪转圈），再后台静默刷新。
    final cached = WorkbenchCache.studioProjects(widget.kind);
    if (cached != null) {
      _projects = cached;
      _loading = false;
    }
    _refresh();
  }

  @override
  void didUpdateWidget(covariant StudioProjectLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _refresh();
  }

  Future<void> _refresh() async {
    if (mounted && (_loading || _error != null)) setState(() => _error = null);
    final res = await widget.bridge.listProjects(widget.kind);
    if (!mounted) return;
    if (res['ok'] == true) {
      final list = (res['projects'] as List? ?? const []).whereType<Map>().map((e) => asStringMap(e)).toList();
      WorkbenchCache.setStudioProjects(widget.kind, list);
      final changed = _loading || _error != null || !WorkbenchCache.sameStudio(_projects, list);
      if (changed) {
        setState(() {
          _loading = false;
          _error = null;
          _projects = list;
        });
      }
    } else if (_projects.isEmpty) {
      // 有缓存时读取失败就保留旧卡片，不把页面切到错误卡；只有空库才展示错误与重试。
      setState(() {
        _loading = false;
        _error = res['error']?.toString() ?? '读取工程失败';
      });
    }
  }

  Future<void> _importFiles() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final files = await pickStudioAudioFiles(multiple: widget.kind == 'multi');
      if (files == null || files.isEmpty) return;
      await widget.onCreateFiles(files);
      await _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '导入失败'))));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _importProjectZip() async {
    if (_importingProject) return;
    setState(() => _importingProject = true);
    try {
      final res = await widget.bridge.importProjectZip();
      if (!mounted) return;
      if (res['cancelled'] == true) return;
      if (res['ok'] != true) {
        final msg = res['error']?.toString() ?? '导入失败';
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('无法导入工程文件'),
            content: Text(msg, style: const TextStyle(fontSize: 12.5, height: 1.5)),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
          ),
        );
        return;
      }
      final kind = res['kind']?.toString() ?? widget.kind;
      final name = res['name']?.toString() ?? '未命名工程';
      await _refresh();
      if (!mounted) return;
      if (kind != widget.kind) {
        final where = kind == 'composer' ? '编曲' : (kind == 'multi' ? '多轨混音' : '单轨精修');
        final libName = kind == 'composer' ? '编曲' : (kind == 'multi' ? '多轨音频处理' : '音频处理');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入工程「$name」到「$where」，请到左侧抽屉的「$libName」查看')));
        return;
      }
      final folder = res['folder']?.toString() ?? '';
      if (folder.isNotEmpty) {
        await _openFolder(folder, successMessage: '已导入工程「$name」');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入工程「$name」')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '导入工程失败'))));
    } finally {
      if (mounted) setState(() => _importingProject = false);
    }
  }

  Future<void> _importFromProject() async {
    if (_importingFromProject || _creating) return;
    setState(() => _importingFromProject = true);
    try {
      final singleTarget = widget.kind == 'single';
      final picked = await pickProjectForImport(
        context,
        bridge: widget.bridge,
        title: '从工程导入',
        subtitle: singleTarget ? '从单轨 / 多轨 / 编曲工程创建新的单轨工程；不会修改原工程' : '从单轨 / 多轨 / 编曲工程创建新的多轨工程；不会修改原工程',
      );
      if (!mounted || picked == null) return;
      final choice = await pickImportChoice(context, widget.bridge, picked, targetMode: singleTarget ? 'single' : 'multi');
      if (!mounted || choice == null) return;
      setState(() => _creating = true);
      final res = singleTarget
          ? await createSingleFromImport(widget.bridge, choice)
          : await createMultiFromImport(widget.bridge, choice);
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      widget.onOpenProject(asStringMap(res), true);
      final what = picked.kindLabel;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(singleTarget ? '已从$what「${picked.name}」导入为新的单轨工程' : '已从$what「${picked.name}」导入 ${choice.importCount} 条音轨为新多轨工程'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '从工程导入失败'))));
    } finally {
      if (mounted) {
        setState(() {
          _importingFromProject = false;
          _creating = false;
        });
      }
    }
  }

  Future<void> _openFolder(String folder, {String? successMessage}) async {
    final res = await widget.bridge.openProject(folder);
    if (!mounted) return;
    if (res['ok'] == true) {
      if (successMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(successMessage)));
      }
      widget.onOpenProject(asStringMap(res), true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('打开失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _rename(Map<String, dynamic> p) async {
    final name = await showRenameDialog(context, p['name']?.toString() ?? '', title: '重命名工程');
    if (name == null || name.trim().isEmpty) return;
    final res = await widget.bridge.renameProject(p['folder']?.toString() ?? '', name.trim());
    if (!mounted) return;
    if (res['ok'] == true) {
      if (res['projects'] is List) {
        setState(() => _projects = (res['projects'] as List).whereType<Map>().map((e) => asStringMap(e)).toList());
      } else {
        await _refresh();
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已重命名')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('重命名失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _delete(Map<String, dynamic> p) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除工程？',
      message: '将删除「${p['name'] ?? '未命名工程'}」的工程文件、编辑历史与自动保存记录。录音库中的原始录音不会被删除，操作不可恢复。',
      confirmText: '删除',
      danger: true,
    );
    if (!ok) return;
    final res = await widget.bridge.deleteProject(p['folder']?.toString() ?? '');
    if (!mounted) return;
    if (res['ok'] == true) {
      if (res['projects'] is List) {
        setState(() => _projects = (res['projects'] as List).whereType<Map>().map((e) => asStringMap(e)).toList());
      } else {
        await _refresh();
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('工程已删除')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _export(Map<String, dynamic> p) async {
    final name = p['name']?.toString() ?? '工程';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('正在打包导出「$name」的工程文件…')));
    final res = await widget.bridge.exportProject(p['folder']?.toString() ?? '', name: name);
    if (!mounted) return;
    if (res['ok'] == true) {
      final path = res['path']?.toString() ?? 'Download/声镜/工程导出';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已导出工程文件'),
          content: Text('工程包含 project.json 与全部音轨文件，已打包为 ZIP：\n$path', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _open(Map<String, dynamic> p) async {
    final res = await widget.bridge.openProject(p['folder']?.toString() ?? '');
    if (!mounted) return;
    if (res['ok'] == true) {
      widget.onOpenProject(asStringMap(res), true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('打开失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _showItemActions(Map<String, dynamic> p) {
    return showProjectActionSheet(
      context,
      title: p['name']?.toString() ?? '工程',
      subtitle: '${p['kind'] == 'multi' ? '多轨工程' : '单轨工程'} · ${p['trackCount'] ?? 1} 轨 · ${studioFmtShort(dblOf(p['durationSec']))}',
      onExport: () => _export(p),
      onRename: () => _rename(p),
      onDelete: () => _delete(p),
    );
  }

  String _fmtUpdated(String raw) {
    if (raw.isEmpty) return '';
    return raw.length >= 16 ? raw.substring(0, 16).replaceAll('T', ' ') : raw;
  }

  int get _totalTracks => _projects.fold<int>(0, (sum, p) => sum + intOf(p['trackCount'], 1));

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.blue600,
      onRefresh: _refresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProjectLibraryHeader(title: widget.title, subtitle: widget.subtitle, onRefresh: _refresh),
            const SizedBox(height: 14),
            ProjectSummaryBanner(
              icon: widget.icon,
              title: '共 ${_projects.length} 个工程 · $_totalTracks 条音轨',
              subtitle: '工程自动保存在本机 · 支持导出 / 导入工程 ZIP',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: GradientButton(
                    label: widget.kind == 'multi' ? '导入多条音频' : '导入音频新建工程',
                    icon: Icons.add_rounded,
                    height: 46,
                    fontSize: 13,
                    loading: _creating,
                    onTap: _creating ? null : _importFiles,
                  ),
                ),
                const SizedBox(width: 8),
                _outlinedAction(
                  key: const ValueKey('studio_import_project'),
                  icon: Icons.folder_open_rounded,
                  label: '导入工程文件',
                  busy: _importingProject,
                  onTap: _importingProject ? null : _importProjectZip,
                ),
              ],
            ),
            if (widget.onPickFromRecordings != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SoftButton(
                      label: '从录音库选择',
                      icon: Icons.library_music_rounded,
                      bg: AppColors.sky100,
                      fg: AppColors.blue700,
                      onTap: () async {
                        final file = await widget.onPickFromRecordings!.call();
                        if (file == null || !mounted) return;
                        setState(() => _creating = true);
                        try {
                          await widget.onCreateFiles([file]);
                          await _refresh();
                        } catch (e) {
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '导入失败'))));
                        } finally {
                          if (mounted) setState(() => _creating = false);
                        }
                      },
                    ),
                    SoftButton(
                      key: const ValueKey('studio_import_from_project'),
                      label: _importingFromProject ? '正在导入工程…' : '从工程导入',
                      icon: Icons.library_books_rounded,
                      bg: AppColors.sky100,
                      fg: AppColors.blue700,
                      onTap: (_importingFromProject || _creating) ? null : _importFromProject,
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: SoftButton(
                  key: const ValueKey('studio_import_from_project'),
                  label: _importingFromProject ? '正在导入工程…' : '从工程导入',
                  icon: Icons.library_books_rounded,
                  bg: AppColors.sky100,
                  fg: AppColors.blue700,
                  onTap: (_importingFromProject || _creating) ? null : _importFromProject,
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 46),
                child: Center(child: CircularProgressIndicator(color: AppColors.blue600)),
              )
            else if (_error != null)
              ProjectErrorCard(message: _error!, onRetry: _refresh)
            else if (_projects.isEmpty)
              ProjectEmptyCard(
                icon: widget.icon,
                title: '还没有工程',
                description: '导入${widget.kind == 'multi' ? '多条' : '一段'}音频新建工程，或用「从工程导入」选择已有的单轨 / 多轨 / 编曲工程，也可导入之前导出的工程 ZIP 继续编辑；所有修改都会自动保存。',
                actions: [
                  SoftButton(
                    label: '导入工程文件',
                    icon: Icons.folder_open_rounded,
                    bg: AppColors.sky100,
                    fg: AppColors.blue700,
                    onTap: _importingProject ? null : _importProjectZip,
                  ),
                  SoftButton(
                    label: '从工程导入',
                    icon: Icons.library_books_rounded,
                    bg: AppColors.sky100,
                    fg: AppColors.blue700,
                    onTap: _importingFromProject ? null : _importFromProject,
                  ),
                ],
              )
            else ...[
              ProjectSectionBar(title: '全部工程', countText: '${_projects.length} 个'),
              ..._projects.map((p) {
                final id = p['folder']?.toString() ?? p['id']?.toString() ?? '';
                return SwipeRevealCard(
                  key: ValueKey('studio_project_$id'),
                  opened: _openId == id,
                  onOpenChanged: (open) => setState(() => _openId = open ? id : null),
                  onRename: () => _rename(p),
                  onDelete: () => _delete(p),
                  onTap: () => _open(p),
                  child: _projectCard(p),
                );
              }),
              const SizedBox(height: 2),
              Text(
                '左滑工程卡片可快速重命名或删除，长按卡片或点 ⋮ 可导出工程文件（ZIP）；\n点「从工程导入」可直接选用已有的单轨 / 多轨 / 编曲工程；\n导出的工程 ZIP 可通过「导入工程文件」恢复到工程库继续编辑。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _outlinedAction({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool busy = false,
  }) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Material(
        key: key,
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue700))
                else
                  Icon(icon, size: 18, color: AppColors.blue700),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.blue700)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _projectCard(Map<String, dynamic> p) {
    final multi = p['kind'] == 'multi';
    final dur = dblOf(p['durationSec']);
    final rate = intOf(p['sampleRate'], 48000);
    final tracks = intOf(p['trackCount'], 1);
    final updated = _fmtUpdated(p['updatedAt']?.toString() ?? '');
    final rateLabel = '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz';
    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
      radius: 22,
      onTap: () => _open(p),
      onLongPress: () => _showItemActions(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(14)),
                child: Icon(multi ? Icons.view_timeline_rounded : Icons.graphic_eq_rounded, size: 22, color: AppColors.blue700),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p['name']?.toString() ?? '未命名工程',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    if (updated.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text('更新于 $updated', style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.3)),
                    ],
                    const SizedBox(height: 2),
                    Text('${multi ? '多轨' : '单轨'} · $tracks 轨 · ${studioFmtShort(dur)} · $rateLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                  ],
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: '导出 / 重命名 / 删除',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                padding: EdgeInsets.zero,
                onPressed: () => _showItemActions(p),
                icon: Icon(Icons.more_vert_rounded, size: 19, color: AppColors.muted),
              ),
              Container(
                width: 28,
                height: 28,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(color: AppColors.sky50, shape: BoxShape.circle),
                child: Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.blue700),
              ),
              const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 10),
          Container(height: 1, color: AppColors.line),
          const SizedBox(height: 9),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Pill(
                text: multi ? '多轨工程' : '单轨工程',
                icon: multi ? Icons.layers_rounded : Icons.graphic_eq_rounded,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: '$tracks 条音轨',
                icon: Icons.view_timeline_rounded,
                fg: AppColors.muted,
                bg: AppColors.sky50,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: studioFmtShort(dur),
                icon: Icons.schedule_rounded,
                fg: AppColors.muted,
                bg: AppColors.sky50,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: rateLabel,
                icon: Icons.tune_rounded,
                fg: AppColors.muted,
                bg: AppColors.sky50,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 常驻波高滑块条：点按标签打开精调弹层，拖动滑块直接改显示波高，点按复位回 1.0×。
/// 只改变波形显示高度，不修改音频数值、不写入工程、不触发波形重取。
class StudioWaveAmpBar extends StatelessWidget {
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onReset;
  final VoidCallback? onOpenSheet;
  final Color? accent;
  final bool compact;
  const StudioWaveAmpBar({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.25,
    this.max = 8.0,
    this.onReset,
    this.onOpenSheet,
    this.accent,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = this.accent ?? StudioColors.cyan;
    final v = value.clamp(min, max).toDouble();
    final active = (v - 1.0).abs() > 0.01;
    return Container(
      height: compact ? 30 : 34,
      padding: const EdgeInsets.only(left: 9, right: 4),
      decoration: BoxDecoration(
        color: StudioColors.panel,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: active ? accent.withValues(alpha: 0.45) : StudioColors.line),
      ),
      child: Row(children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onOpenSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.unfold_more_rounded, size: 15, color: accent),
              const SizedBox(width: 4),
              Text('波高 ${v.toStringAsFixed(1)}×',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SizedBox(
            height: compact ? 26 : 30,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: accent,
                inactiveTrackColor: accent.withValues(alpha: 0.18),
                thumbColor: accent,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                overlayColor: accent.withValues(alpha: 0.18),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: v,
                min: min,
                max: max,
                semanticFormatterCallback: (x) => '波高 ${x.toStringAsFixed(1)} 倍',
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onReset,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: Text('复位', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: active ? accent : StudioColors.muted)),
          ),
        ),
      ]),
    );
  }
}

/// 深色工作台页面骨架：背景渐变 + 自定义顶栏 + 安全区。
class StudioWorkbenchScaffold extends StatelessWidget {
  final Widget body;
  final Widget? topBar;
  final Widget? bottomBar;
  final bool safeTop;
  const StudioWorkbenchScaffold({super.key, required this.body, this.topBar, this.bottomBar, this.safeTop = true});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StudioColors.bg,
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: BoxDecoration(gradient: StudioColors.bgGrad),
        child: SafeArea(
          top: safeTop,
          bottom: false,
          child: Column(children: [
            if (topBar != null) topBar!,
            Expanded(child: body),
            if (bottomBar != null) SafeArea(top: false, child: bottomBar!),
          ]),
        ),
      ),
    );
  }
}

/// 通用顶栏：返回、标题/副标题、右侧动作。
class StudioTopBar extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final bool showBack;
  const StudioTopBar({super.key, required this.title, this.subtitle, this.actions = const [], this.onBack, this.showBack = true});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
      child: Row(children: [
        if (showBack) StudioIcon(icon: Icons.arrow_back_ios_new_rounded, size: 18, onTap: onBack ?? () => Navigator.pop(context)),
        if (showBack) const SizedBox(width: 2) else const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: StudioColors.ink)),
            if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: StudioColors.muted)),
          ]),
        ),
        ...actions,
      ]),
    );
  }
}
