import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import '../i18n_text.dart';

import '../hum_job.dart';
import '../about_info.dart';
import '../bridge.dart';
import '../i18n.dart';
import '../composer_projects.dart';
import '../controller.dart';
import '../export_center.dart';
import '../lab_controller.dart';
import '../lab_models.dart';
import '../midi_file.dart';
import '../models.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/jelly.dart';
import 'analysis_screen.dart';
import 'about_screen.dart';
import 'convert_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'audio_process_screen.dart';
import 'multitrack_screen.dart';
import 'session_detail_screen.dart';
import 'settings_screen.dart';
import 'studio_screen.dart';
import 'tuner_screen.dart';
import 'harmony_screen.dart';
import 'composer_screen.dart';
import 'transcriber_screen.dart';
import 'hum_composer_screen.dart';
import 'comping_screen.dart';
import 'metronome_screen.dart';
import 'stem_screen.dart';
import 'download_screen.dart';

class HomeShell extends StatefulWidget {
  final RecorderController controller;
  HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _dest = AppDest.home;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final LabController _lab;
  bool _inboxOpen = false;
  StreamSubscription<SessionSummary>? _savedSub;
  bool _savedSheetOpen = false;
  /// 页面切换的「卡片展开 / 收回」过渡：
  /// 首页点卡片 → 新页面从卡片所在矩形原地放大铺满全屏（首页仍垫在下面）；
  /// 返回首页 → 当前页缩回刚才那张卡片的位置，露出下面的首页卡片；其余页间用轻量上浮。
  late final AnimationController _transCtrl;
  String _transMode = 'none'; // workbench | home | soft | none
  int? _transFrom;
  /// 每个工作台页最近一次是从哪张卡片进入的（用于顶栏「首页」/系统返回时缩回原卡片）。
  final Map<int, Rect> _lastOrigin = <int, Rect>{};
  int _humDoneTick = 0;
  /// 已访问的页面：按需首次构建（避免后台提前初始化调音/和声/编曲等重型模块），
  /// 但每次父级重建时重新构造同类型 Widget，使主题/夜间模式切换能刷新全部已访问页面，
  /// 同时由 Flutter 沿用相同位置的 State（页面内数据、编辑器状态不会丢失）。
  final Set<int> _visited = <int>{};
  /// 回到首页时自增，通知首页后台静默刷新工程数量（不重建页面，避免数字闪成「—」）。
  final ValueNotifier<int> _homeRefresh = ValueNotifier<int>(0);
  /// 已构建页面缓存：切页时只重建「离开/进入」两页（active 状态变化），其余常驻页面不重建。
  final Map<int, Widget> _pageCache = <int, Widget>{};
  /// 首页双击返回退出：记录第一次按返回键的时间。
  DateTime? _lastBackAt;

  void _handleSystemBack() {
    if (_dest != AppDest.home) {
      _navigate(AppDest.home);
      return;
    }
    final now = DateTime.now();
    final last = _lastBackAt;
    if (last != null && now.difference(last).inMilliseconds <= 2200) {
      _lastBackAt = null;
      SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr('再按一次返回键回到桌面')),
        duration: Duration(milliseconds: 1800),
      ));
  }

  Widget _pageAt(int i) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    final cached = _pageCache[i];
    if (cached != null) return cached;
    final Widget w;
    if (i == AppDest.home) {
      w = HomeScreen(key: const ValueKey('home'), refreshSignal: _homeRefresh, controller: widget.controller, onNavigate: _navigate, onNavigateFromRect: _navigateFromRect);
    } else if (i == AppDest.studio) {
      w = StudioScreen(controller: widget.controller);
    } else if (i == AppDest.analysis) {
      w = AnalysisScreen(lab: _lab, recorder: widget.controller, active: _dest == AppDest.analysis);
    } else if (i == AppDest.convert) {
      w = ConvertScreen(lab: _lab, recorder: widget.controller);
    } else if (i == AppDest.process) {
      w = AudioProcessScreen(controller: widget.controller);
    } else if (i == AppDest.multiProcess) {
      w = MultiTrackProcessScreen(controller: widget.controller);
    } else if (i == AppDest.library) {
      w = LibraryScreen(controller: widget.controller, onGoStudio: () => _navigate(AppDest.studio));
    } else if (i == AppDest.tuner) {
      w = TunerScreen(active: _dest == AppDest.tuner);
    } else if (i == AppDest.harmony) {
      w = HarmonyScreen(active: _dest == AppDest.harmony);
    } else if (i == AppDest.composer) {
      w = ComposerScreen();
    } else if (i == AppDest.transcriber) {
      w = TranscriberScreen(active: _dest == AppDest.transcriber);
    } else if (i == AppDest.comping) {
      w = CompingScreen(active: _dest == AppDest.comping);
    } else if (i == AppDest.metronome) {
      w = MetronomeScreen(active: _dest == AppDest.metronome);
    } else if (i == AppDest.humComposer) {
      w = HumComposerScreen(active: _dest == AppDest.humComposer, onNavigate: _navigate);
    } else if (i == AppDest.stem) {
      w = StemScreen(active: _dest == AppDest.stem, onGoMultiTrack: () => _navigate(AppDest.multiProcess));
    } else if (i == AppDest.downloads) {
      w = DownloadScreen(lab: _lab, recorder: widget.controller);
    } else {
      w = const SizedBox.shrink();
    }
    _pageCache[i] = w;
    return w;
  }

  /// 页面舞台：所有已访问页面常驻（离屏用 Offstage + TickerMode 暂停动画，保留状态）。
  /// 转场时同时显示旧页与新页：首页→工作台时首页垫底、新页从卡片矩形展开；
  /// 返回首页时首页铺底、旧页缩回卡片矩形。
  /// 顶栏纳入转场：与进入页同向的淡入 + 轻微下滑，让整页（含顶栏）一起动，
  /// 接近「设置 / 关于」整条路由入场的观感，而不是顶栏静止、只有内容区动。
  Widget _topBarHost(Widget topBar) {
    return AnimatedBuilder(
      animation: _transCtrl,
      child: topBar,
      builder: (context, child) {
        if (_transMode == 'none') return child!;
        final t = _transCtrl.value;
        final op = _incomingOpacity(t);
        final slide = 0.05 * (1.0 - Curves.easeOutQuart.transform(t.clamp(0.0, 1.0)));
        return Opacity(
          opacity: op,
          child: Transform.translate(offset: Offset(0, -slide * 56), child: child),
        );
      },
    );
  }

  Widget _buildStage() {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final from = _transFrom;
      final children = <Widget>[];
      final visible = <int>{_dest, if (from != null) from};
      for (var i = 0; i < _titles.length; i++) {
        if (!_visited.contains(i) || visible.contains(i)) continue;
        children.add(_pageHost(i, visible: false, size: size, ignore: true));
      }
      if (from != null && _transMode == 'home') {
        // 返回首页：首页在下跟着一起弹回 1.0，旧页在上等比缩回卡片。
        children.add(_pageHost(_dest, visible: true, size: size, ignore: true));
        children.add(_pageHost(from, visible: true, size: size, ignore: true, outgoing: true));
      } else {
        if (from != null) {
          // 旧页（首页）在下跟着缩放/下沉，新页在上从落点等比展开。
          children.add(_pageHost(from, visible: true, size: size, ignore: true, outgoing: true));
        }
        children.add(_pageHost(_dest, visible: true, size: size, ignore: from != null));
      }
      return Stack(fit: StackFit.expand, children: children);
    });
  }

  Widget _pageHost(int i, {required bool visible, required Size size, required bool ignore, bool outgoing = false}) {
    final page = _pageAt(i);
    final matrixFn = !visible ? null : (outgoing ? _outgoingMatrix : _incomingMatrix);
    return KeyedSubtree(
      key: ValueKey<int>(i),
      child: Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: visible,
          child: AnimatedBuilder(
            // 离屏页面不监听动画控制器，避免转场时后台页面陪跑重建。
            animation: visible ? _transCtrl : const AlwaysStoppedAnimation<double>(1.0),
            // 每页自带不透明画布底色：缩放时页面是完整的实心面，不会透出底下的页面。
            child: RepaintBoundary(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: AppColors.canvasGradient),
                child: page,
              ),
            ),
            builder: (context, child) {
              final t = _transCtrl.value;
              final m = matrixFn == null ? Matrix4.identity() : matrixFn(size, t);
              final op = !visible || _transMode == 'none'
                  ? 1.0
                  : (outgoing ? _outgoingOpacity(t) : _incomingOpacity(t));
              return Transform(
                transform: m,
                child: Opacity(
                  opacity: op,
                  child: IgnorePointer(ignoring: ignore, child: child),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// 以 pivot 为锚点对整页做等比缩放：pivot 所在的页面像素在缩放中保持不动。
  /// 页面坐标系与舞台坐标系一致（整页铺满舞台），所以锚点直接用舞台局部坐标。
  Matrix4 _zoomMatrix(Size page, Offset pivot, double scale, double wobble) {
    if (page.width <= 0 || page.height <= 0) return Matrix4.identity();
    final sx = scale * (1.0 + 0.032 * wobble);
    final sy = scale * (1.0 - 0.038 * wobble);
    return Matrix4.identity()
      ..translate(pivot.dx, pivot.dy)
      ..scale(sx, sy)
      ..translate(-pivot.dx, -pivot.dy);
  }

  /// 与「设置 / 关于」页（MaterialPageRoute + JellyPageTransitionsBuilder）完全一致的转场：
  /// 新页淡入 + 轻微上滑 + 0.955→1.0 布丁曲线放大（末尾约 4% 过冲回弹）；
  /// 旧页轻微缩小（1.0→0.985）并略淡（1.0→0.86）；返回时整个过程反向播放。
  /// 首页卡片、左侧栏、抽屉、顶栏返回全部共用这一套逻辑。
  Matrix4 _jellyEnterMatrix(Size size, double u) {
    final tt = u.clamp(0.0, 1.0);
    final slide = 0.05 * (1.0 - Curves.easeOutQuart.transform(tt));
    final scale = 0.955 + 0.045 * Curves.easeOutBack.transform(tt);
    final c = size.center(Offset.zero) + Offset(0, slide * size.height);
    return _zoomMatrix(size, c, scale, 0);
  }

  Matrix4 _jellySecondaryMatrix(Size size, double u) {
    final tt = u.clamp(0.0, 1.0);
    final scale = 1.0 - 0.015 * Curves.easeOutCubic.transform(tt);
    return _zoomMatrix(size, size.center(Offset.zero), scale, 0);
  }

  double _jellyEnterOpacity(double u) => Curves.easeOutCubic.transform(u.clamp(0.0, 1.0));
  double _jellySecondaryOpacity(double u) => 1.0 - 0.14 * Curves.easeOutCubic.transform(u.clamp(0.0, 1.0));

  Matrix4 _incomingMatrix(Size size, double t) {
    if (_transMode == 'none') return Matrix4.identity();
    if (_transMode == 'home') {
      // 返回：底下的首页作为「次级页」从 0.985 / 0.86 恢复。
      return _jellySecondaryMatrix(size, 1.0 - t);
    }
    return _jellyEnterMatrix(size, t);
  }

  double _incomingOpacity(double t) {
    if (_transMode == 'home') return _jellySecondaryOpacity(1.0 - t);
    return _jellyEnterOpacity(t);
  }

  Matrix4 _outgoingMatrix(Size size, double t) {
    if (_transMode == 'none') return Matrix4.identity();
    if (_transMode == 'home') {
      // 返回：离开的工作台页反向播放进入动画（淡出 + 下滑 + 缩回 0.955）。
      return _jellyEnterMatrix(size, 1.0 - t);
    }
    // 进入工作台：底下的首页作为次级页缩到 0.985 并略淡。
    return _jellySecondaryMatrix(size, t);
  }

  double _outgoingOpacity(double t) {
    if (_transMode == 'home') return _jellyEnterOpacity(1.0 - t);
    return _jellySecondaryOpacity(t);
  }

  static List<String> _titles = <String>[
    '首页',
    '录音',
    '音频分析',
    '文件转换',
    '音频处理',
    '多轨音频处理',
    '录音库',
    '调音器',
    '和声检测',
    '编曲',
    '扒谱器',
    '拼接台',
    '节拍器',
    '哼作(Beta)',
    '音源分离',
    '下载',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _visited.add(AppDest.home);
    AppThemeController.instance.addListener(_onThemeChanged);
    AppLanguageController.instance.addListener(_onLanguageChanged);
    _lab = LabController(RecorderBridge());
    _savedSub = widget.controller.savedStream.listen(_onSaved);
    _transCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), value: 1.0);
    _transCtrl.addStatusListener(_onTransStatus);    _humDoneTick = HumJobController.instance.finishedTick;
    HumJobController.instance.addListener(_onHumJobChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkInbox());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkInbox();
  }

  Future<void> _checkInbox() async {
    if (!mounted || _inboxOpen) return;
    List<InboxItem> items;
    try {
      items = await ExportCenter.inboxList();
    } catch (_) {
      return;
    }
    if (!mounted || items.isEmpty || _inboxOpen) return;
    _inboxOpen = true;
    try {
      await _showInboxSheet(items);
    } finally {
      _inboxOpen = false;
    }
  }

  Future<void> _showInboxSheet(List<InboxItem> items) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.ink.withValues(alpha: 0.36),
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: EdgeInsets.fromLTRB(16, 10, 16, 18 + MediaQuery.paddingOf(ctx).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 12),
              Text(tr('从其他应用收到 ${items.length} 个文件', en: 'Received ${items.length} file(s) from another app'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(height: 4),
              Text(tr('文件已复制到声镜本地暂存区，选择要进入的工作台；关闭则保留到下次。', en: 'Files were copied to VoiceMirror\'s local inbox. Choose where to open them, or close to keep them for next time.'), style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.45)),
              const SizedBox(height: 10),
              for (final it in items) _inboxCard(ctx, it),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    final ids = items.map((e) => e.id).toList();
                    await ExportCenter.inboxAck(ids);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: Text(tr('全部忽略并清理')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inboxCard(BuildContext ctx, InboxItem it) {
    final actions = <(String, String, IconData)>[];
    if (it.isAudio) {
      actions.addAll([
        ('single', '单轨编辑', Icons.tune_rounded),
        ('analyze', '音频分析', Icons.troubleshoot_rounded),
        ('convert', '格式转换', Icons.swap_horiz_rounded),
      ]);
    } else if (it.isVideo) {
      actions.add(('video', '转为音频', Icons.swap_horiz_rounded));
    } else if (it.isZip) {
      actions.add(('zip', '导入工程', Icons.folder_zip_outlined));
    } else if (it.isPdf) {
      actions.add(('external', '用其他应用打开', Icons.open_in_new_rounded));
    } else if (it.isMidi) {
      actions.add(('midi', '用编曲打开', Icons.piano_rounded));
    } else if (it.isPreset) {
      actions.add(('preset', '导入预设', Icons.tune_rounded));
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.insert_drive_file_outlined, size: 18, color: AppColors.blue700),
            const SizedBox(width: 7),
            Expanded(child: Text(it.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink))),
            Text(fmtBytes(it.size), style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
          ]),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in actions)
                SoftButton(label: tr(a.$2), icon: a.$3, dense: true, onTap: () async {
                  Navigator.of(ctx).pop();
                  await _handleInboxAction(it, a.$1);
                }),
              SoftButton(label: tr('暂不处理'), dense: true, bg: AppColors.white, fg: AppColors.muted, onTap: () => Navigator.of(ctx).pop()),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleInboxAction(InboxItem it, String action) async {
    final input = it.audioInput;
    try {
      if (action == 'single') {
        final res = await StudioBridge().createSingle(<Map<String, dynamic>>[input]);
        if (res['ok'] == true) {
          await ExportCenter.inboxAck([it.id]);
          if (!mounted) return;
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => StudioEditorScreen(bridge: StudioBridge(), initialProject: res, fromEntry: true),
          ));
        } else {
          _inboxToast(res['error']?.toString() ?? tr('无法打开这个音频'));
        }
      } else if (action == 'analyze') {
        _lab.clearAnalysis();
        _lab.addAnalysisFiles(<LabFile>[LabFile(name: it.displayName, path: it.localPath, container: it.ext, kind: 'audio', size: it.size)]);
        await ExportCenter.inboxAck([it.id]);
        _navigate(AppDest.analysis);
      } else if (action == 'convert' || action == 'video') {
        _lab.setConvertMode(action == 'video' ? 'video' : 'audio');
        _lab.addConvertFiles(<LabFile>[LabFile(name: it.displayName, path: it.localPath, container: it.ext, kind: action == 'video' ? 'video' : 'audio', size: it.size)]);
        await ExportCenter.inboxAck([it.id]);
        _navigate(AppDest.convert);
      } else if (action == 'zip') {
        final res = await StudioBridge().importProject(<String, dynamic>{'path': it.localPath});
        if (res['ok'] == true) {
          await ExportCenter.inboxAck([it.id]);
          _inboxToast(tr(
            '已导入「${res['name'] ?? '工程'}」到工程库，可在对应工作台打开',
            en: 'Imported "${res['name'] ?? 'Project'}" into your projects. Open it from the matching workspace.',
          ));
        } else {
          _inboxToast(res['error']?.toString() ?? tr('工程导入失败'));
        }
      } else if (action == 'midi') {
        final bytes = await File(it.localPath).readAsBytes();
        final parsed = midiBytesToComposer(bytes, name: it.displayName);
        if (parsed == null) {
          _inboxToast(tr('无法解析这个 MIDI 文件'));
        } else {
          final dir = await createComposerProject(parsed['name']?.toString() ?? '导入 MIDI');
          await File('$dir/project.json').writeAsString(const JsonEncoder.withIndent('  ').convert(parsed), flush: true);
          await ExportCenter.inboxAck([it.id]);
          if (!mounted) return;
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ComposerOpenPage(dirPath: dir, fallbackName: parsed['name']?.toString() ?? '导入 MIDI'),
          ));
        }
      } else if (action == 'preset') {
        final content = await File(it.localPath).readAsString();
        final res = await StudioBridge().importPreset(content);
        if (res['ok'] == true) {
          await ExportCenter.inboxAck([it.id]);
          _inboxToast(tr(
            '已导入预设「${res['name'] ?? it.displayName}」，可在「音频处理 → 效果机架 → 预设库」中使用',
            en: 'Imported preset "${res['name'] ?? it.displayName}". Use it in Audio Editor → Effects Rack → Presets.',
          ));
        } else {
          _inboxToast(res['error']?.toString() ?? tr('预设导入失败'));
        }
      } else if (action == 'external') {
        final res = await ExportCenter.inboxOpenExternal(it.id);
        if (res['ok'] == true) {
          await ExportCenter.inboxAck([it.id]);
        } else {
          _inboxToast(res['error']?.toString() ?? tr('没有可打开这个文件的应用'));
        }
      } else {
        _inboxToast(tr('这个文件类型暂不支持应用内打开'));
      }
    } catch (e) {
      _inboxToast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _inboxToast(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating, backgroundColor: AppColors.ink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))));
  }

  void _onHumJobChanged() {
    if (!mounted) return;
    final ctrl = HumJobController.instance;
    if (ctrl.finishedTick != _humDoneTick) {
      _humDoneTick = ctrl.finishedTick;
      final r = ctrl.result;
      if (r != null && _dest != AppDest.humComposer) {
        HapticFeedback.mediumImpact();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            content: Text(tr(
              '哼作编配完成 · ${r.bars} 小节 / ${r.tracks.length} 轨，已保留结果',
              en: 'HumCompose finished · ${r.bars} bars / ${r.tracks.length} tracks. Result saved.',
            )),
            duration: const Duration(milliseconds: 4200),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(label: tr('查看'), onPressed: () => _navigate(AppDest.humComposer)),
          ));
      }
    }
    // 顶栏的哼作进度胶囊自己监听 HumJobController，这里不再整壳 setState，
    // 避免后台轮询（320ms 一次）反复重建全部页面导致转场/滚动掉帧。
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _homeRefresh.dispose();
    HumJobController.instance.removeListener(_onHumJobChanged);
    _transCtrl.dispose();
    AppThemeController.instance.removeListener(_onThemeChanged);
    AppLanguageController.instance.removeListener(_onLanguageChanged);
    _savedSub?.cancel();
    _lab.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (!mounted) return;
    // 主题/夜间切换：清缓存让常驻页面重建以应用新配色。
    _pageCache.clear();
    setState(() {});
  }

  void _onLanguageChanged() {
    if (!mounted) return;
    // 语言切换：同样清缓存，让已访问过的常驻页面按新语言重建标题与文案。
    _pageCache.clear();
    setState(() {});
  }

  void _onSaved(SessionSummary s) {
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showSavedSheet(s);
    });
  }

  Future<void> _showSavedSheet(SessionSummary s) async {
    if (_savedSheetOpen) return;
    _savedSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.ink.withValues(alpha: 0.36),
        builder: (ctx) => _SavedSheet(
          summary: s,
          onView: () {
            Navigator.of(ctx).pop();
            _openDetail(s);
          },
          onClose: () => Navigator.of(ctx).pop(),
        ),
      );
    } finally {
      _savedSheetOpen = false;
    }
    if (mounted) widget.controller.refreshSessions();
  }

  Future<void> _openDetail(SessionSummary s) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SessionDetailScreen(controller: widget.controller, sessionId: s.id, initialTitle: s.title)),
    );
    await widget.controller.refreshSessions();
  }

  void _onTransStatus(AnimationStatus s) {
    if (s == AnimationStatus.completed && _transFrom != null && mounted) {
      final from = _transFrom;
      // 转场结束才失效离开页缓存：让缩回/展开期间旧页保持原实例（不重建、不闪内容），
      // 结束后离屏重建一次，把 tuner/analysis 等页面的 active 置回 false 并释放原生资源。
      if (from != null && from != AppDest.home) _pageCache.remove(from);
      setState(() {
        _transFrom = null;
        _transMode = 'none';
      });
    }
  }

  void _navigateFromRect(int index, Rect? rect, Offset? point) => _navigate(index, originRect: rect, originPoint: point);

  void _beginTransition(int from, int to, {Rect? originRect, Offset? originPoint, required String mode}) {
    if (from == to) return;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce || !mounted) {
      if (from != AppDest.home) _pageCache.remove(from);
      _transMode = 'none';
      _transFrom = null;
      return;
    }
    _transMode = mode;
    // 若上一段转场还没走完就被新跳转打断，先把更早的离屏旧页失效掉，避免残留 active 状态。
    final prevFrom = _transFrom;
    if (prevFrom != null && prevFrom != from && prevFrom != to && prevFrom != AppDest.home) {
      _pageCache.remove(prevFrom);
    }
    _transFrom = from;
    _transCtrl.duration = const Duration(milliseconds: 300);
    _transCtrl.forward(from: 0);
  }

  void _navigate(int index, {Rect? originRect, Offset? originPoint}) {
    if (index < 0 || index >= _titles.length) return;
    _lastBackAt = null;
    _visited.add(index);
    if (index == AppDest.home) {
      if (_dest != index) {
        final old = _dest;
        final rect = _lastOrigin[old];
        _beginTransition(old, index, originRect: rect, mode: (rect != null && old != AppDest.home) ? 'home' : 'soft');
        // 旧页缓存留到转场结束再失效（见 _onTransStatus）：缩回动画期间显示原页面实例，不重建不闪。
        setState(() => _dest = index);
        _homeRefresh.value++;
        HapticFeedback.selectionClick();
      }
      return;
    }
    if (_dest != index) {
      final old = _dest;
      final hasOrigin = originPoint != null || (originRect != null && originRect.width > 0 && originRect.height > 0);
      if (hasOrigin && originRect != null) _lastOrigin[index] = originRect;
      // 首页卡片、左侧栏、抽屉、页内入口全部走同一套转场逻辑：从点击处等比展开 + 背景跟随 + 布丁回弹。
      _beginTransition(old, index, originRect: hasOrigin ? originRect : null, originPoint: hasOrigin ? originPoint : null, mode: hasOrigin ? 'workbench' : 'soft');
      // 只重建进入页（active 置 true）；离开页连同其后台资源等转场结束再收尾，展开时旧页保持原样垫底。
      _pageCache.remove(index);
      setState(() => _dest = index);
      HapticFeedback.selectionClick();
    } else if (index == AppDest.home) {
      _homeRefresh.value++;
    }
    if (index == AppDest.library) {
      widget.controller.refreshSessions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.white,
      drawerScrimColor: AppColors.ink.withValues(alpha: 0.34),
      drawer: _AppDrawer(
        controller: widget.controller,
        dest: _dest,
        onSelect: _navigate,
      ),
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.canvasGradient),
        child: SafeArea(
          bottom: false,
          child: landscape
              ? Row(children: [
                  _LandscapeRail(
                    dest: _dest,
                    recording: widget.controller.phase != RecorderPhase.idle,
                    onSelect: _navigate,
                    onSettings: _openSettings,
                  ),
                  Expanded(
                    child: Column(children: [
                      _topBarHost(_TopBar(
                        title: tr(_titles[_dest]),
                        controller: widget.controller,
                        onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                        onHome: _dest == AppDest.home ? null : () => _navigate(AppDest.home),
                        dense: true,
                      )),
                      Expanded(child: _buildStage()),
                    ]),
                  ),
                ])
              : Column(
                  children: [
                    _topBarHost(_TopBar(
                      title: tr(_titles[_dest]),
                      controller: widget.controller,
                      onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      onHome: _dest == AppDest.home ? null : () => _navigate(AppDest.home),
                    )),
                    Expanded(child: _buildStage()),
                  ],
                ),
        ),
      ),
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsScreen()));
  }
}

/// 横屏时的左侧紧凑导航栏（图标 + 小标签），避免底部导航占用宝贵的高度。
class _LandscapeRail extends StatelessWidget {
  final int dest;
  final bool recording;
  final ValueChanged<int> onSelect;
  final VoidCallback onSettings;
  _LandscapeRail({required this.dest, required this.recording, required this.onSelect, required this.onSettings});

  static List<_DrawerEntry> _items = <_DrawerEntry>[
    _DrawerEntry(AppDest.home, '首页', Icons.home_rounded),
    _DrawerEntry(AppDest.studio, '录音', Icons.mic_rounded, recordingAware: true),
    _DrawerEntry(AppDest.analysis, '分析', Icons.troubleshoot_rounded),
    _DrawerEntry(AppDest.convert, '转换', Icons.swap_horiz_rounded),
    _DrawerEntry(AppDest.process, '单轨', Icons.tune_rounded),
    _DrawerEntry(AppDest.multiProcess, '多轨', Icons.graphic_eq_rounded),
    _DrawerEntry(AppDest.library, '录音库', Icons.library_music_rounded),
    _DrawerEntry(AppDest.tuner, '调音', Icons.ssid_chart_rounded),
    _DrawerEntry(AppDest.harmony, '和声', Icons.queue_music_rounded),
    _DrawerEntry(AppDest.composer, '编曲', Icons.piano_rounded),
    _DrawerEntry(AppDest.transcriber, '扒谱', Icons.assignment_outlined),
    _DrawerEntry(AppDest.comping, '拼接', Icons.call_split_rounded),
    _DrawerEntry(AppDest.metronome, '节拍', Icons.timer_outlined),
    _DrawerEntry(AppDest.humComposer, '哼作(Beta)', Icons.record_voice_over_rounded),
    _DrawerEntry(AppDest.stem, '音源分离', Icons.call_split_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 62,
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.92),
        border: Border(right: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        right: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            for (final e in _items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Tooltip(
                  message: tr(e.label),
                  child: Material(
                    color: dest == e.dest ? AppColors.sky100 : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onSelect(e.dest),
                      child: SizedBox(
                        width: 50,
                        height: 36,
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Stack(clipBehavior: Clip.none, children: [
                            Icon(e.icon, size: 18, color: dest == e.dest ? AppColors.blue700 : AppColors.muted),
                            if (e.recordingAware && recording)
                              Positioned(
                                right: -3,
                                top: -2,
                                child: Container(width: 7, height: 7, decoration: BoxDecoration(color: AppColors.orange, shape: BoxShape.circle)),
                              ),
                          ]),
                          SizedBox(height: 1),
                          Text(
                            tr(e.label),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 8.4,
                              fontWeight: dest == e.dest ? FontWeight.w800 : FontWeight.w600,
                              color: dest == e.dest ? AppColors.blue800 : AppColors.muted,
                              height: 1.1,
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            // 下载入口固定在设置上方（0.2.3）
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Tooltip(
                message: tr('下载'),
                child: Material(
                  color: dest == AppDest.downloads ? AppColors.sky100 : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const ValueKey('rail_下载'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onSelect(AppDest.downloads),
                    child: SizedBox(
                      width: 50,
                      height: 42,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.folder_open_rounded, size: 19, color: dest == AppDest.downloads ? AppColors.blue700 : AppColors.muted),
                        SizedBox(height: 1),
                        Text(tr('下载'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.4, fontWeight: FontWeight.w600, color: dest == AppDest.downloads ? AppColors.blue800 : AppColors.muted, height: 1.1)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Tooltip(
                message: tr('设置'),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onSettings,
                    child: SizedBox(
                      width: 50,
                      height: 42,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.settings_rounded, size: 19, color: AppColors.muted),
                        SizedBox(height: 1),
                        Text(tr('设置'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.4, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.1)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Tooltip(
                message: tr('关于'),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const ValueKey('rail_关于'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen())),
                    child: SizedBox(
                      width: 50,
                      height: 40,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.info_outline_rounded, size: 18, color: AppColors.muted),
                        SizedBox(height: 1),
                        Text(tr('关于'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.4, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.1)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final String title;
  final RecorderController controller;
  final VoidCallback onMenu;
  final VoidCallback? onHome;
  final bool dense;
  _TopBar({required this.title, required this.controller, required this.onMenu, this.onHome, this.dense = false});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[controller, HumJobController.instance]),
      builder: (context, _) {
        final recording = controller.phase != RecorderPhase.idle;
        final humJob = HumJobController.instance.job;
        final humRunning = humJob != null && humJob.state == HumJobState.running;
        return Padding(
          padding: dense ? EdgeInsets.fromLTRB(10, 2, 10, 2) : EdgeInsets.fromLTRB(10, 6, 10, 4),
          child: SizedBox(
            height: dense ? 38 : 44,
            child: Row(
              children: [
                Material(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('open_drawer_button'),
                    onTap: onMenu,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.line),
                        boxShadow: AppShadows.soft,
                      ),
                      child: Icon(Icons.menu_rounded, size: 23, color: AppColors.blue800),
                    ),
                  ),
                ),
                SizedBox(width: 10),
                BrandMark(size: 26),
                SizedBox(width: 7),
                Text(AppLanguageController.instance.appName, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: 0.6)),
                SizedBox(width: 7),
                Container(width: 3, height: 3, decoration: BoxDecoration(color: AppColors.mutedLight, shape: BoxShape.circle)),
                SizedBox(width: 7),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.2),
                  ),
                ),
                if (onHome != null) ...[
                  const SizedBox(width: 6),
                  Material(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('topbar_back_home'),
                      onTap: onHome,
                      child: Container(
                        height: dense ? 32 : 36,
                        padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 9),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.home_rounded, size: 16, color: AppColors.blue700),
                          const SizedBox(width: 3),
                          Text(tr('首页'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (humRunning) ...[
                  const SizedBox(width: 6),
                  Container(
                    key: const ValueKey('topbar_hum_progress'),
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.sky100,
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: AppColors.sky200),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(
                        width: 9,
                        height: 9,
                        child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.blue700),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${AppLanguageController.instance.humName} ${humJob.barsDone}/${humJob.targetBars}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.blue800),
                      ),
                    ]),
                  ),
                ],
                if (recording)
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(100), border: Border.all(color: AppColors.orange.withValues(alpha: 0.25))),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(width: 6, height: 6, child: DecoratedBox(decoration: BoxDecoration(color: AppColors.orange, shape: BoxShape.circle))),
                        SizedBox(width: 5),
                        Text(tr('录音中'), style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
                      ],
                    ),
                  )
                else if (!humRunning)
                  Text('v${AboutInfo.version}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.mutedLight, letterSpacing: 0.2)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DrawerEntry {
  final int dest;
  final String label;
  final IconData icon;
  final bool recordingAware;
  _DrawerEntry(this.dest, this.label, this.icon, {this.recordingAware = false});
}

class _AppDrawer extends StatelessWidget {
  final RecorderController controller;
  final int dest;
  final ValueChanged<int> onSelect;
  _AppDrawer({required this.controller, required this.dest, required this.onSelect});

  // 与首页分组保持一致；首页单独置顶，下载/设置固定在抽屉底部。
  static List<_DrawerEntry> _entries = <_DrawerEntry>[
    _DrawerEntry(AppDest.home, '首页', Icons.home_rounded),
    _DrawerEntry(AppDest.studio, '录音', Icons.mic_rounded, recordingAware: true),
    _DrawerEntry(AppDest.library, '录音库', Icons.library_music_rounded),
    _DrawerEntry(AppDest.analysis, '音频分析', Icons.troubleshoot_rounded),
    _DrawerEntry(AppDest.stem, '音源分离', Icons.call_split_rounded),
    _DrawerEntry(AppDest.convert, '文件转换', Icons.swap_horiz_rounded),
    _DrawerEntry(AppDest.composer, '编曲', Icons.piano_rounded),
    _DrawerEntry(AppDest.humComposer, '哼作(Beta)', Icons.record_voice_over_rounded),
    _DrawerEntry(AppDest.process, '音频处理', Icons.tune_rounded),
    _DrawerEntry(AppDest.multiProcess, '多轨音频处理', Icons.graphic_eq_rounded),
    _DrawerEntry(AppDest.comping, '拼接台', Icons.call_split_rounded),
    _DrawerEntry(AppDest.tuner, '调音器', Icons.ssid_chart_rounded),
    _DrawerEntry(AppDest.metronome, '节拍器', Icons.timer_outlined),
    _DrawerEntry(AppDest.harmony, '和声检测', Icons.queue_music_rounded),
    _DrawerEntry(AppDest.transcriber, '扒谱器', Icons.assignment_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Drawer(
      width: 306,
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(28))),
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final recording = controller.phase != RecorderPhase.idle;
          return LayoutBuilder(builder: (context, box) {
            final compact = box.maxHeight < 600;
            final tileH = compact ? 40.0 : 44.0;
            return Column(
            children: [
              if (compact)
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 10, 16, 8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.sky100, AppColors.sky150]),
                    borderRadius: BorderRadius.only(bottomRight: Radius.circular(22)),
                  ),
                  child: Row(children: [
                    BrandMark(size: 30),
                    const SizedBox(width: 9),
                    Text(AppLanguageController.instance.appName, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.1, letterSpacing: 0.8)),
                    const Spacer(),
                    _aboutPill(context, fontSize: 9.5),
                  ]),
                )
              else
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(18, 18 + MediaQuery.paddingOf(context).top, 18, 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.sky100, AppColors.sky150],
                  ),
                  borderRadius: BorderRadius.only(bottomRight: Radius.circular(28)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        BrandMark(size: 44),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(AppLanguageController.instance.appName, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.1, letterSpacing: 1.0)),
                              SizedBox(height: 3),
                              Text(tr('专业音频工作台'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.2)),
                            ],
                          ),
                        ),
                        _aboutPill(context),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(color: AppColors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.sky150)),
                      child: Row(
                        children: [
                          Icon(Icons.auto_awesome_rounded, size: 14, color: AppColors.blue700),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(tr('录音 · 分析 · 转换 · 处理'), style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: AppColors.blue800, height: 1.3)),
                          ),
                          Text(tr('开源版'), style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Builder(builder: (context) {
                  final byDest = <int, _DrawerEntry>{for (final e in _entries) e.dest: e};
                  Widget tile(int dest) => _tile(context, byDest[dest]!, recording, tileH: tileH);
                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(10, compact ? 6 : 12, 10, compact ? 6 : 10),
                    physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        tile(AppDest.home),
                        const _DrawerDivider(label: '录音 · 素材'),
                        tile(AppDest.studio),
                        tile(AppDest.library),
                        tile(AppDest.analysis),
                        const _DrawerDivider(label: '拆分 · 转换'),
                        tile(AppDest.stem),
                        tile(AppDest.convert),
                        const _DrawerDivider(label: '创作 · 编曲'),
                        tile(AppDest.composer),
                        tile(AppDest.humComposer),
                        const _DrawerDivider(label: '剪辑 · 混音'),
                        tile(AppDest.process),
                        tile(AppDest.multiProcess),
                        tile(AppDest.comping),
                        const _DrawerDivider(label: '工具 · 检测'),
                        tile(AppDest.tuner),
                        tile(AppDest.metronome),
                        tile(AppDest.harmony),
                        tile(AppDest.transcriber),
                      ],
                    ),
                  );
                }),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(10, 8, 10, 8 + bottom),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Expanded(
                      child: _bottomTile(
                        context,
                        label: '下载',
                        icon: Icons.folder_open_rounded,
                        selected: dest == AppDest.downloads,
                        onTap: () {
                          Navigator.of(context).pop();
                          onSelect(AppDest.downloads);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _bottomTile(
                        context,
                        label: '设置',
                        icon: Icons.settings_rounded,
                        selected: false,
                        onTap: () {
                          final nav = Navigator.of(context);
                          nav.pop();
                          nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          });
        },
      ),
    );
  }

  Widget _aboutPill(BuildContext context, {double fontSize = 10}) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(100),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('drawer_关于'),
        borderRadius: BorderRadius.circular(100),
        onTap: () {
          final nav = Navigator.of(context);
          nav.pop();
          nav.push(MaterialPageRoute<void>(builder: (_) => const AboutScreen()));
        },
        child: Pill(
          text: '${tr('关于')}·v${AboutInfo.version}',
          fg: AppColors.blue700,
          bg: AppColors.white,
          border: AppColors.sky150,
          fontSize: fontSize,
        ),
      ),
    );
  }

  Widget _bottomTile(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return JellyPress(
      pressScale: 0.97,
      releaseDamping: 15,
      child: Material(
        color: selected ? AppColors.sky100 : AppColors.sky50,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('drawer_$label'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? AppColors.sky200 : AppColors.line),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: selected ? AppColors.blue700 : AppColors.muted),
                const SizedBox(width: 6),
                Text(
                  tr(label),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? AppColors.blue800 : AppColors.inkSoft,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, _DrawerEntry e, bool recording, {double tileH = 44}) {
    final selected = dest == e.dest;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: JellyPress(
        pressScale: 0.97,
        releaseDamping: 15,
        child: Material(
        color: selected ? AppColors.sky100 : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('drawer_${e.label}'),
          onTap: () {
            Navigator.of(context).pop();
            onSelect(e.dest);
          },
          child: Container(
            height: tileH,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: selected ? Border.all(color: AppColors.sky200) : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: selected ? AppColors.white : AppColors.sky50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(e.icon, size: 18, color: selected ? AppColors.blue700 : AppColors.muted),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr(e.label),
                    style: TextStyle(
                      fontSize: 13.8,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected ? AppColors.blue800 : AppColors.inkSoft,
                      height: 1.2,
                    ),
                  ),
                ),
                if (e.recordingAware && recording) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(100)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(width: 5, height: 5, child: DecoratedBox(decoration: BoxDecoration(color: AppColors.orange, shape: BoxShape.circle))),
                        SizedBox(width: 4),
                        Text(tr('录制中'), style: TextStyle(fontSize: 9.2, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
                      ],
                    ),
                  ),
                ] else if (selected)
                  Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.blue700),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _DrawerDivider extends StatelessWidget {
  final String label;
  const _DrawerDivider({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 3),
      child: Row(
        children: [
          Flexible(child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.mutedLight, letterSpacing: 0.3))),
          const SizedBox(width: 8),
          Expanded(child: Divider(height: 1, color: AppColors.line)),
        ],
      ),
    );
  }
}

class _SavedSheet extends StatelessWidget {
  final SessionSummary summary;
  final VoidCallback onView;
  final VoidCallback onClose;

  const _SavedSheet({
    required this.summary,
    required this.onView,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final path = s.downloadPath.isNotEmpty ? s.downloadPath : 'Download/声镜/${s.title}';
    return Container(
      padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: [BoxShadow(color: Color(0x262C9DFF), blurRadius: 36, offset: Offset(0, -8))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
                child: Icon(Icons.check_rounded, size: 29, color: AppColors.blue700),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('录音已自动保存'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                    const SizedBox(height: 4),
                    Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.3)),
                    const SizedBox(height: 4),
                    Text(
                      tr(
                        '${s.trackCount} 条分轨 · ${formatDurationMs(s.durationMs)} · ${formatBytes(s.totalBytes)}',
                        en: '${s.trackCount} tracks · ${formatDurationMs(s.durationMs)} · ${formatBytes(s.totalBytes)}',
                      ),
                      style: TextStyle(fontSize: 11.6, color: AppColors.muted, height: 1.3, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    const SizedBox(height: 2),
                    Text(s.formatLine, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.sky150)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(Icons.download_done_rounded, size: 17, color: AppColors.blue700),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('已自动保存到手机「下载」文件夹'), style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.4)),
                      const SizedBox(height: 3),
                      Text(
                        path,
                        style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.35),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        tr(
                          '每条分轨独立成文件，同目录附带 session.json 与 REpDME.txt。只保存这一份，不再在应用私有目录保留副本；可在录音库中试听、重命名或删除。',
                          en: 'Each track is saved as its own file, with session.json and REpDME.txt in the same folder. This is the only copy; preview, rename, or delete it in Recordings.',
                        ),
                        style: TextStyle(fontSize: 11.1, color: AppColors.inkSoft, height: 1.45),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: tr('查看录音'),
                  icon: Icons.layers_rounded,
                  height: 47,
                  fontSize: 13.6,
                  onTap: onView,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Sheetpction(
                  label: tr('完成'),
                  icon: Icons.check_rounded,
                  onTap: onClose,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Sheetpction extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _Sheetpction({required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 43,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.lineStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: AppColors.blue700),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: AppColors.blue800)),
            ],
          ),
        ),
      ),
    );
  }
}
