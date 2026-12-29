import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../about_info.dart';
import '../bridge.dart';
import '../controller.dart';
import '../lab_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
import 'comping_screen.dart';
import 'metronome_screen.dart';

class HomeShell extends StatefulWidget {
  final RecorderController controller;
  HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _dest = AppDest.home;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final LabController _lab;
  StreamSubscription<SessionSummary>? _savedSub;
  bool _savedSheetOpen = false;
  /// 已访问的页面：按需首次构建（避免后台提前初始化调音/和声/编曲等重型模块），
  /// 但每次父级重建时重新构造同类型 Widget，使主题/夜间模式切换能刷新全部已访问页面，
  /// 同时由 Flutter 沿用相同位置的 State（页面内数据、编辑器状态不会丢失）。
  final Set<int> _visited = <int>{};
  /// 首页回到前台时自增，强制重建以刷新工程数量统计。
  int _homeEpoch = 0;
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
      ..showSnackBar(const SnackBar(
        content: Text('再按一次返回键回到桌面'),
        duration: Duration(milliseconds: 1800),
      ));
  }

  Widget _pageAt(int i) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    if (i == AppDest.home) return HomeScreen(key: ValueKey('home_$_homeEpoch'), controller: widget.controller, onNavigate: _navigate);
    if (i == AppDest.studio) return StudioScreen(controller: widget.controller);
    if (i == AppDest.analysis) return AnalysisScreen(lab: _lab, recorder: widget.controller, active: _dest == AppDest.analysis);
    if (i == AppDest.convert) return ConvertScreen(lab: _lab, recorder: widget.controller);
    if (i == AppDest.process) return AudioProcessScreen(controller: widget.controller);
    if (i == AppDest.multiProcess) return MultiTrackProcessScreen(controller: widget.controller);
    if (i == AppDest.library) return LibraryScreen(controller: widget.controller, onGoStudio: () => _navigate(AppDest.studio));
    if (i == AppDest.tuner) return TunerScreen(active: _dest == AppDest.tuner);
    if (i == AppDest.harmony) return HarmonyScreen(active: _dest == AppDest.harmony);
    if (i == AppDest.composer) return ComposerScreen();
    if (i == AppDest.transcriber) return TranscriberScreen(active: _dest == AppDest.transcriber);
    if (i == AppDest.comping) return CompingScreen(active: _dest == AppDest.comping);
    if (i == AppDest.metronome) return MetronomeScreen(active: _dest == AppDest.metronome);
    return const SizedBox.shrink();
  }

  List<Widget> get _content => <Widget>[
        for (var i = 0; i < _titles.length; i++) _pageAt(i),
      ];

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
  ];

  @override
  void initState() {
    super.initState();
    _visited.add(AppDest.home);
    AppThemeController.instance.addListener(_onThemeChanged);
    _lab = LabController(RecorderBridge());
    _savedSub = widget.controller.savedStream.listen(_onSaved);
  }

  @override
  void dispose() {
    AppThemeController.instance.removeListener(_onThemeChanged);
    _savedSub?.cancel();
    _lab.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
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

  void _navigate(int index) {
    if (index < 0 || index >= _titles.length) return;
    _lastBackAt = null;
    _visited.add(index);
    if (index == AppDest.home) {
      if (_dest != index) HapticFeedback.selectionClick();
      // 首页每次进入都重建并重新读取工程文件数量，避免显示旧缓存。
      _homeEpoch++;
      setState(() => _dest = index);
      widget.controller.refreshSessions();
      return;
    }
    if (_dest != index) {
      HapticFeedback.selectionClick();
      setState(() => _dest = index);
    }
    if (index == AppDest.library) {
      widget.controller.refreshSessions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final content = _content;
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
                      _TopBar(
                        title: _titles[_dest],
                        controller: widget.controller,
                        onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                        onHome: _dest == AppDest.home ? null : () => _navigate(AppDest.home),
                        dense: true,
                      ),
                      Expanded(child: IndexedStack(index: _dest, children: content)),
                    ]),
                  ),
                ])
              : Column(
                  children: [
                    _TopBar(
                      title: _titles[_dest],
                      controller: widget.controller,
                      onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      onHome: _dest == AppDest.home ? null : () => _navigate(AppDest.home),
                    ),
                    Expanded(
                      child: IndexedStack(
                        index: _dest,
                        children: content,
                      ),
                    ),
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
                  message: e.label,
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
                            e.label,
                            maxLines: 1,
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
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Tooltip(
                message: '设置',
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
                        Text('设置', style: TextStyle(fontSize: 8.4, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.1)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2),
              child: Tooltip(
                message: '关于',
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
                        Text('关于', style: TextStyle(fontSize: 8.4, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.1)),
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
      animation: controller,
      builder: (context, _) {
        final recording = controller.phase != RecorderPhase.idle;
        return Padding(
          padding: dense ? EdgeInsets.fromLTRB(10, 2, 10, 2) : EdgeInsets.fromLTRB(12, 6, 14, 4),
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
                Text('声镜', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: 0.6)),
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
                        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.home_rounded, size: 16, color: AppColors.blue700),
                          const SizedBox(width: 3),
                          Text('首页', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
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
                        Text('录音中', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
                      ],
                    ),
                  )
                else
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

  static List<_DrawerEntry> _entries = <_DrawerEntry>[
    _DrawerEntry(AppDest.home, '首页', Icons.home_rounded),
    _DrawerEntry(AppDest.studio, '录音', Icons.mic_rounded, recordingAware: true),
    _DrawerEntry(AppDest.analysis, '音频分析', Icons.troubleshoot_rounded),
    _DrawerEntry(AppDest.convert, '文件转换', Icons.swap_horiz_rounded),
    _DrawerEntry(AppDest.process, '音频处理', Icons.tune_rounded),
    _DrawerEntry(AppDest.multiProcess, '多轨音频处理', Icons.graphic_eq_rounded),
    _DrawerEntry(AppDest.library, '录音库', Icons.library_music_rounded),
    _DrawerEntry(AppDest.tuner, '调音器', Icons.ssid_chart_rounded),
    _DrawerEntry(AppDest.harmony, '和声检测', Icons.queue_music_rounded),
    _DrawerEntry(AppDest.composer, '编曲', Icons.piano_rounded),
    _DrawerEntry(AppDest.transcriber, '扒谱器', Icons.assignment_outlined),
    _DrawerEntry(AppDest.comping, '拼接台', Icons.call_split_rounded),
    _DrawerEntry(AppDest.metronome, '节拍器', Icons.timer_outlined),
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
                    Text('声镜', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.1, letterSpacing: 0.8)),
                    const Spacer(),
                    Pill(text: 'v${AboutInfo.version}', fg: AppColors.blue700, bg: AppColors.white, border: AppColors.sky150, fontSize: 9.5),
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
                              Text('声镜', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.1, letterSpacing: 1.0)),
                              SizedBox(height: 3),
                              Text('专业音频工作台', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.2)),
                            ],
                          ),
                        ),
                        Pill(text: 'v${AboutInfo.version}', fg: AppColors.blue700, bg: AppColors.white, border: AppColors.sky150, fontSize: 10),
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
                            child: Text('录音 · 分析 · 转换 · 处理', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: AppColors.blue800, height: 1.3)),
                          ),
                          Text('开源版', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(10, compact ? 6 : 12, 10, compact ? 6 : 10),
                  physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                  children: compact
                      ? [
                          ..._entries.map((e) => _tile(context, e, recording, tileH: tileH)),
                          _settingsTile(context, tileH: tileH),
                          _aboutTile(context, tileH: tileH),
                        ]
                      : [
                          ..._entries.take(4).map((e) => _tile(context, e, recording)),
                          const _DrawerDivider(label: '专业处理 · 音频工作站'),
                          ..._entries.skip(4).take(2).map((e) => _tile(context, e, recording)),
                          const _DrawerDivider(label: '录音资料'),
                          ..._entries.skip(6).take(1).map((e) => _tile(context, e, recording)),
                          const _DrawerDivider(label: '音乐工具 · 调音 / 编曲 / 扒谱 / 节拍'),
                          ..._entries.skip(7).map((e) => _tile(context, e, recording)),
                          const _DrawerDivider(label: '偏好与信息'),
                          _settingsTile(context),
                          _aboutTile(context),
                        ],
                ),
              ),
              if (!compact)
                Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottom),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.folder_outlined, size: 15, color: AppColors.blue600),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '录音与分析报告只保存一份到手机「下载」；处理工程自动存于应用专属目录、导出写入「下载/声镜/导出」。全部本机离线处理，不上传云端。',
                        style: TextStyle(fontSize: 10.2, color: AppColors.muted, height: 1.45),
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

  Widget _settingsTile(BuildContext context, {double tileH = 44}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('drawer_设置'),
          onTap: () {
            Navigator.of(context).pop();
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
          },
          child: Container(
            height: tileH,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10)),
                child: Icon(Icons.settings_rounded, size: 18, color: AppColors.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text('设置', style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.2)),
              ),
              Text('主题 · 夜间模式', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppColors.mutedLight)),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.mutedLight),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _aboutTile(BuildContext context, {double tileH = 44}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('drawer_关于'),
          onTap: () {
            Navigator.of(context).pop();
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen()));
          },
          child: Container(
            height: tileH,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10)),
                child: Icon(Icons.info_outline_rounded, size: 18, color: AppColors.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text('关于', style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.2)),
              ),
              Text('v${AboutInfo.version} · 开源协议', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppColors.mutedLight)),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.mutedLight),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, _DrawerEntry e, bool recording, {double tileH = 44}) {
    final selected = dest == e.dest;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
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
                    e.label,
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
                        Text('录制中', style: TextStyle(fontSize: 9.2, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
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
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.mutedLight, letterSpacing: 0.3))),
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
                    Text('录音已自动保存', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                    const SizedBox(height: 4),
                    Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.3)),
                    const SizedBox(height: 4),
                    Text(
                      '${s.trackCount} 条分轨 · ${formatDurationMs(s.durationMs)} · ${formatBytes(s.totalBytes)}',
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
                      Text('已自动保存到手机「下载」文件夹', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.4)),
                      const SizedBox(height: 3),
                      Text(
                        path,
                        style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.35),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '每条分轨独立成文件，同目录附带 session.json 与 REpDME.txt。只保存这一份，不再在应用私有目录保留副本；可在录音库中试听、重命名或删除。',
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
                  label: '查看录音',
                  icon: Icons.layers_rounded,
                  height: 47,
                  fontSize: 13.6,
                  onTap: onView,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Sheetpction(
                  label: '完成',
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
