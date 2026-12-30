import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../about_info.dart';
import '../composer_projects.dart';
import '../controller.dart';
import '../models.dart';
import '../home_counts.dart';
import '../studio_models.dart';
import '../workbench_cache.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'about_screen.dart';
import 'settings_screen.dart';

/// 左侧抽屉目的地标识。
class AppDest {
  static int home = 0;
  static int studio = 1;
  static int analysis = 2;
  static int convert = 3;
  static int process = 4;
  static int multiProcess = 5;
  static int library = 6;
  static int tuner = 7;
  static int harmony = 8;
  static int composer = 9;
  static int transcriber = 10;
  static int comping = 11;
  static int metronome = 12;
  static int humComposer = 13;
  static int stem = 14;
}

class HomeScreen extends StatefulWidget {
  final RecorderController controller;
  final ValueChanged<int> onNavigate;
  /// 带卡片屏幕矩形跳转：用于「卡片原地展开成页面」的转场起点。
  final void Function(int dest, Rect? rect, Offset? point)? onNavigateFromRect;
  /// 回到首页时由外壳自增：触发后台静默刷新（不重建页面、不清空旧数字）。
  final ValueListenable<int>? refreshSignal;

  HomeScreen({super.key, required this.controller, required this.onNavigate, this.onNavigateFromRect, this.refreshSignal});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // 首帧直接显示上次缓存数量，不再出现「—」占位。
  bool _countsLoading = false;
  int _singleProjects = HomeCounts.single;
  int _multiProjects = HomeCounts.multi;
  int _composerProjects = HomeCounts.composer;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onRefreshSignal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.refreshSessions();
      _loadProjectCounts();
    });
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    super.dispose();
  }

  void _onRefreshSignal() {
    _loadProjectCounts();
    widget.controller.refreshSessions();
  }

  /// 三个工程目录并行读取，比串行少 2/3 等待；数量没变时不重绘。
  Future<void> _loadProjectCounts() async {
    final bridge = StudioBridge();
    final results = await Future.wait<int>(<Future<int>>[
      () async {
        try {
          final r = await bridge.listProjects('single');
          if (r['ok'] == true) {
            final list = (r['projects'] as List? ?? const []).whereType<Map>().map((e) => asStringMap(e)).toList();
            WorkbenchCache.setStudioProjects('single', list);
            return list.length;
          }
        } catch (_) {}
        return _singleProjects;
      }(),
      () async {
        try {
          final r = await bridge.listProjects('multi');
          if (r['ok'] == true) {
            final list = (r['projects'] as List? ?? const []).whereType<Map>().map((e) => asStringMap(e)).toList();
            WorkbenchCache.setStudioProjects('multi', list);
            return list.length;
          }
        } catch (_) {}
        return _multiProjects;
      }(),
      () async {
        try {
          final list = await listComposerProjects();
          WorkbenchCache.setComposerProjects(list);
          return list.length;
        } catch (_) {
          return _composerProjects;
        }
      }(),
    ]);
    if (!mounted) return;
    final single = results[0];
    final multi = results[1];
    final composer = results[2];
    final changed = single != HomeCounts.single || multi != HomeCounts.multi || composer != HomeCounts.composer;
    if (changed) {
      HomeCounts.single = single;
      HomeCounts.multi = multi;
      HomeCounts.composer = composer;
      HomeCounts.save();
    }
    if (!mounted) return;
    if (!changed && !_countsLoading) return;
    setState(() {
      _singleProjects = single;
      _multiProjects = multi;
      _composerProjects = composer;
      _countsLoading = false;
    });
  }

  Future<void> _refreshAll() async {
    await Future.wait<void>([
      widget.controller.refreshSessions(),
      _loadProjectCounts(),
    ]);
  }

  void _go(int dest, Rect? rect, [Offset? point]) {
    final f = widget.onNavigateFromRect;
    if (f != null) {
      f(dest, rect, point);
    } else {
      widget.onNavigate(dest);
    }
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  }

  void _openAbout() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final sessions = c.sessions;
        final totalTracks = sessions.fold<int>(0, (a, s) => a + s.trackCount);
        final totalBytes = sessions.fold<int>(0, (a, s) => a + s.totalBytes);
        final recording = c.phase != RecorderPhase.idle;

        return RefreshIndicator(
          color: AppColors.blue600,
          backgroundColor: AppColors.white,
          onRefresh: _refreshAll,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 30),
            physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ProjectOverviewCard(
                  loading: _countsLoading,
                  single: _singleProjects,
                  multi: _multiProjects,
                  composer: _composerProjects,
                  recordingCount: sessions.length,
                  trackCount: totalTracks,
                  totalBytes: totalBytes,
                  recording: recording,
                ),
                _ToolSection(
                  title: '录音 · 素材',
                  subtitle: '录音采集、管理与声学分析',
                  children: [
                    _ToolTile(
                      title: '录音台',
                      subtitle: '多设备多轨原声录制',
                      icon: Icons.mic_rounded,
                      accent: AppColors.orangeDeep,
                      accentSoft: AppColors.orangeSoft,
                      tag: 'REC',
                      onTapWithRect: (rect, point) => _go(AppDest.studio, rect),
                    ),
                    _ToolTile(
                      title: '录音库',
                      subtitle: '试听分轨 · 重命名 · 导出',
                      icon: Icons.library_music_rounded,
                      accent: AppColors.blue700,
                      accentSoft: AppColors.sky100,
                      tag: 'LIB',
                      onTapWithRect: (rect, point) => _go(AppDest.library, rect),
                    ),
                    _ToolTile(
                      title: '音频分析',
                      subtitle: '频谱曲线 · 声学指标 · 声音画像（PDF）',
                      icon: Icons.troubleshoot_rounded,
                      accent: AppColors.blue700,
                      accentSoft: AppColors.sky100,
                      tag: 'LAB',
                      onTapWithRect: (rect, point) => _go(AppDest.analysis, rect),
                    ),
                  ],
                ),
                _ToolSection(
                  title: '拆分 · 转换',
                  subtitle: '音源拆分与格式转换',
                  children: [
                    _ToolTile(
                      title: '音源分离',
                      subtitle: '一首歌拆鼓 / 贝斯 / 其他 / 人声',
                      icon: Icons.account_tree_rounded,
                      accent: const Color(0xFF5B55C9),
                      accentSoft: const Color(0xFFECE9FF),
                      tag: 'STEM',
                      onTapWithRect: (rect, point) => _go(AppDest.stem, rect),
                    ),
                    _ToolTile(
                      title: '文件转换',
                      subtitle: '视频转音频 · 格式转换',
                      icon: Icons.swap_horiz_rounded,
                      accent: const Color(0xFF546E8A),
                      accentSoft: const Color(0xFFE9F0F7),
                      tag: 'CONV',
                      onTapWithRect: (rect, point) => _go(AppDest.convert, rect),
                    ),
                  ],
                ),
                _ToolSection(
                  title: '创作 · 编曲',
                  subtitle: 'MIDI 编曲与 AI 哼唱创作',
                  children: [
                    _ToolTile(
                      title: '编曲',
                      subtitle: '77 种音色 · 卷帘 · 力度/颤音/滑音',
                      icon: Icons.piano_rounded,
                      accent: const Color(0xFFB04E7A),
                      accentSoft: const Color(0xFFFCEAF2),
                      tag: 'MIDI',
                      onTapWithRect: (rect, point) => _go(AppDest.composer, rect),
                    ),
                    _ToolTile(
                      title: '哼作(Beta)',
                      subtitle: '哼唱转谱 · 曲风情绪编配 · 多轨 MIDI',
                      icon: Icons.record_voice_over_rounded,
                      accent: const Color(0xFF1D8F8A),
                      accentSoft: const Color(0xFFE3F5F4),
                      tag: 'HUM',
                      onTapWithRect: (rect, point) => _go(AppDest.humComposer, rect),
                    ),
                  ],
                ),
                _ToolSection(
                  title: '剪辑 · 混音',
                  subtitle: '单轨 / 多轨编辑与拼接',
                  children: [
                    _ToolTile(
                      title: '音频处理',
                      subtitle: '单轨剪辑 · 变调 · EQ · 修复',
                      icon: Icons.tune_rounded,
                      accent: const Color(0xFF1C8F8C),
                      accentSoft: const Color(0xFFE2F4F2),
                      tag: 'EDIT',
                      onTapWithRect: (rect, point) => _go(AppDest.process, rect),
                    ),
                    _ToolTile(
                      title: '多轨处理',
                      subtitle: '多轨剪辑 · 混音 · 多声道导出',
                      icon: Icons.graphic_eq_rounded,
                      accent: const Color(0xFF5B55C9),
                      accentSoft: const Color(0xFFECE9FF),
                      tag: 'MIX',
                      onTapWithRect: (rect, point) => _go(AppDest.multiProcess, rect),
                    ),
                    _ToolTile(
                      title: '拼接台',
                      subtitle: '多 take 挑段拼接 · 自动交叉淡化',
                      icon: Icons.call_split_rounded,
                      accent: const Color(0xFF7A5AC8),
                      accentSoft: const Color(0xFFEFEAFF),
                      tag: 'COMP',
                      onTapWithRect: (rect, point) => _go(AppDest.comping, rect),
                    ),
                  ],
                ),
                _ToolSection(
                  title: '工具 · 检测',
                  subtitle: '乐器工具与听音检测',
                  children: [
                    _ToolTile(
                      title: '调音器',
                      subtitle: '十二平均律 · 多乐器 · 自定义 A4',
                      icon: Icons.ssid_chart_rounded,
                      accent: const Color(0xFF3E8E5E),
                      accentSoft: const Color(0xFFE6F4EC),
                      tag: 'TUNE',
                      onTapWithRect: (rect, point) => _go(AppDest.tuner, rect),
                    ),
                    _ToolTile(
                      title: '节拍器',
                      subtitle: '后台播放 · 拍号/细分 · Tap 测速',
                      icon: Icons.timer_outlined,
                      accent: const Color(0xFFC2603E),
                      accentSoft: const Color(0xFFFFEEDF),
                      tag: 'BEAT',
                      onTapWithRect: (rect, point) => _go(AppDest.metronome, rect),
                    ),
                    _ToolTile(
                      title: '和声检测',
                      subtitle: '和弦识别 · 调性分析 · 录音比对',
                      icon: Icons.queue_music_rounded,
                      accent: const Color(0xFFB06A1E),
                      accentSoft: const Color(0xFFFFF1DC),
                      tag: 'CHORD',
                      onTapWithRect: (rect, point) => _go(AppDest.harmony, rect),
                    ),
                    _ToolTile(
                      title: '扒谱器',
                      subtitle: '听音记谱 · 钢琴卷帘 · 存编曲/MIDI',
                      icon: Icons.assignment_outlined,
                      accent: const Color(0xFF2A7B9B),
                      accentSoft: const Color(0xFFE3F3FA),
                      tag: 'SCORE',
                      onTapWithRect: (rect, point) => _go(AppDest.transcriber, rect),
                    ),
                  ],
                ),
                _ToolSection(
                  title: '设置 · 关于',
                  subtitle: '偏好设置与版本信息',
                  children: [
                    _ToolTile(
                      title: '设置',
                      subtitle: '主题色系 · 夜间模式 · 应用图标',
                      icon: Icons.settings_rounded,
                      accent: const Color(0xFF5F6B7A),
                      accentSoft: const Color(0xFFEEF2F6),
                      tag: 'SET',
                      onTap: _openSettings,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _AboutEntryCard(onTap: _openAbout),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 首页分区：标题 + 自适应列数的工作台网格。
class _ToolSection extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> children;
  const _ToolSection({required this.title, required this.subtitle, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: title, subtitle: subtitle, padding: const EdgeInsets.fromLTRB(2, 20, 2, 9)),
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final columns = w >= 780 ? 4 : (w >= 600 ? 3 : 2);
            final aspect = columns >= 4 ? 1.48 : (columns == 3 ? 1.42 : 1.34);
            return GridView.count(
              crossAxisCount: columns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 11,
              crossAxisSpacing: 11,
              childAspectRatio: aspect,
              children: children,
            );
          },
        ),
      ],
    );
  }
}

/// 首页顶部工程概览：单轨 / 多轨 / 编曲工程数量与录音库概况。
class _ProjectOverviewCard extends StatelessWidget {
  final bool loading;
  final int single;
  final int multi;
  final int composer;
  final int recordingCount;
  final int trackCount;
  final int totalBytes;
  final bool recording;
  const _ProjectOverviewCard({
    required this.loading,
    required this.single,
    required this.multi,
    required this.composer,
    required this.recordingCount,
    required this.trackCount,
    required this.totalBytes,
    required this.recording,
  });

  @override
  Widget build(BuildContext context) {
    final total = single + multi + composer;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(AppColors.blue600, Colors.white, 0.22)!, AppColors.blue600, AppColors.blue700],
        ),
        boxShadow: [BoxShadow(color: AppColors.blue700.withValues(alpha: 0.26), blurRadius: 24, offset: const Offset(0, 12))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -30,
            top: -38,
            child: Container(width: 142, height: 142, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.10))),
          ),
          Positioned(
            right: 42,
            bottom: -56,
            child: Container(width: 112, height: 112, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.07))),
          ),
          LayoutBuilder(
            builder: (context, cons) {
              final wide = cons.maxWidth >= 620;
              final titleRow = Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(13)),
                    child: const Icon(Icons.folder_copy_rounded, size: 21, color: Colors.white),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('工程文件', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.78), letterSpacing: 0.3)),
                        const SizedBox(height: 2),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(loading ? '—' : '$total', style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: Colors.white, height: 1.05)),
                            const SizedBox(width: 5),
                            Text('个', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.78))),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: recording ? AppColors.orange : Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(recording ? Icons.fiber_manual_record_rounded : Icons.library_music_rounded, size: 12, color: Colors.white),
                        const SizedBox(width: 4),
                        Text(recording ? '录音中' : '录音 $recordingCount 条', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white)),
                      ],
                    ),
                  ),
                ],
              );
              final statsRow = Row(
                children: [
                  Expanded(child: _MiniStat(label: '单轨工程', value: loading ? '—' : '$single', icon: Icons.tune_rounded)),
                  const SizedBox(width: 8),
                  Expanded(child: _MiniStat(label: '多轨工程', value: loading ? '—' : '$multi', icon: Icons.graphic_eq_rounded)),
                  const SizedBox(width: 8),
                  Expanded(child: _MiniStat(label: '编曲工程', value: loading ? '—' : '$composer', icon: Icons.piano_rounded)),
                ],
              );
              final footerBox = Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Row(
                  children: [
                    Icon(Icons.sd_storage_rounded, size: 14, color: Colors.white.withValues(alpha: 0.8)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '录音 $recordingCount 条 · 分轨 $trackCount 轨 · 占用 ${totalBytes > 0 ? formatBytes(totalBytes) : '0 B'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.92), height: 1.2),
                      ),
                    ),
                  ],
                ),
              );
              if (wide) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 5, child: titleRow),
                      const SizedBox(width: 20),
                      Expanded(
                        flex: 7,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [statsRow, const SizedBox(height: 8), footerBox],
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(17, 16, 17, 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [titleRow, const SizedBox(height: 13), statsRow, const SizedBox(height: 10), footerBox],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _MiniStat({required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 11.5, color: Colors.white.withValues(alpha: 0.78)),
              const SizedBox(width: 3),
              Expanded(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.78))),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(value, maxLines: 1, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white, height: 1.05)),
        ],
      ),
    );
  }
}

class _AboutEntryCard extends StatefulWidget {
  final VoidCallback onTap;
  const _AboutEntryCard({required this.onTap});

  @override
  State<_AboutEntryCard> createState() => _AboutEntryCardState();
}

class _AboutEntryCardState extends State<_AboutEntryCard> {
  bool _pressed = false;

  void _onHighlight(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppThemeController.instance.isDark;
    final onTap = widget.onTap;
    return AnimatedScale(
      scale: _pressed ? 0.965 : 1.0,
      duration: Duration(milliseconds: _pressed ? 90 : 320),
      curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
      child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: dark
              ? [Color.alphaBlend(AppColors.blue600.withValues(alpha: 0.18), AppColors.white), AppColors.white]
              : [Color.lerp(AppColors.white, AppColors.sky100, 0.72)!, AppColors.white],
        ),
        border: Border.all(color: AppColors.blue600.withValues(alpha: dark ? 0.24 : 0.14)),
        boxShadow: [BoxShadow(color: dark ? Colors.black.withValues(alpha: 0.24) : AppColors.blue700.withValues(alpha: 0.08), blurRadius: 18, offset: const Offset(0, 7))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('home_关于'),
          onTap: onTap,
          onHighlightChanged: _onHighlight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
            child: Row(
              children: [
                BrandMark(size: 42),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('关于声镜', style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.15)),
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.blue600.withValues(alpha: dark ? 0.24 : 0.10),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: Text('v${AboutInfo.version}', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: AppColors.blue800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${AboutInfo.author} · Apache 2.0 · GitHub ${AboutInfo.authorHandle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.1, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.3),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '作者信息 · 仓库链接 · 开源协议 · AI 协助声明',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w500, color: AppColors.mutedLight, height: 1.3),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: AppColors.blue600.withValues(alpha: dark ? 0.24 : 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.blue700),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _ToolTile extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final Color accentSoft;
  final String tag;
  final VoidCallback? onTap;
  /// 需要「从卡片展开」转场时使用：回调携带卡片当前屏幕矩形。
  final void Function(Rect? rect, Offset? point)? onTapWithRect;
  const _ToolTile({required this.title, required this.subtitle, required this.icon, required this.accent, required this.accentSoft, this.tag = '', this.onTap, this.onTapWithRect});

  @override
  State<_ToolTile> createState() => _ToolTileState();
}

class _ToolTileState extends State<_ToolTile> {
  bool _pressed = false;
  Offset? _downPoint;

  void _onHighlight(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final subtitle = widget.subtitle;
    final icon = widget.icon;
    final accent = widget.accent;
    final accentSoft = widget.accentSoft;
    final tag = widget.tag;
    final onTap = widget.onTap;
    final onTapWithRect = widget.onTapWithRect;
    final dark = AppThemeController.instance.isDark;
    final fg = dark ? Color.lerp(accent, Colors.white, 0.32)! : accent;
    final cardTop = dark ? Color.alphaBlend(accent.withValues(alpha: 0.18), AppColors.white) : Color.lerp(AppColors.white, accentSoft, 0.62)!;
    final cardBottom = AppColors.white;
    final borderColor = fg.withValues(alpha: dark ? 0.22 : 0.14);
    final shadowColor = dark ? Colors.black.withValues(alpha: 0.26) : accent.withValues(alpha: 0.13);
    final iconTop = dark ? Color.alphaBlend(accent.withValues(alpha: 0.46), AppColors.white) : Color.lerp(accentSoft, Colors.white, 0.30)!;
    final iconBottom = dark ? Color.alphaBlend(accent.withValues(alpha: 0.24), AppColors.white) : accentSoft;

    // 布丁手感：由 InkWell 自己的高亮状态驱动轻陷/回弹，不再用外层 Listener 旁路监听，
    // 避免手势竞争导致「点一下没反应、要多点几次」；按下 90ms 轻陷，松手 320ms 带一点软糯过冲回弹。
    return AnimatedScale(
      scale: _pressed ? 0.955 : 1.0,
      duration: Duration(milliseconds: _pressed ? 90 : 320),
      curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
      child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [cardTop, cardBottom]),
        border: Border.all(color: borderColor, width: 1),
        boxShadow: [BoxShadow(color: shadowColor, blurRadius: 18, offset: const Offset(0, 7))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTapDown: (d) => _downPoint = d.globalPosition,
          onTap: () {
            if (onTapWithRect != null) {
              // 取卡片此刻在屏幕上的真实矩形（包含按压时的轻微缩放），作为页面展开的起点。
              Rect? rect;
              final ro = context.findRenderObject();
              if (ro is RenderBox && ro.hasSize) {
                final tl = ro.localToGlobal(Offset.zero);
                final br = ro.localToGlobal(Offset(ro.size.width, ro.size.height));
                rect = Rect.fromPoints(tl, br);
              }
              onTapWithRect(rect, _downPoint);
            } else {
              onTap?.call();
            }
          },
          onHighlightChanged: _onHighlight,
          splashColor: fg.withValues(alpha: 0.10),
          highlightColor: fg.withValues(alpha: 0.05),
          child: Stack(
            children: [
              // 右上与右下角的柔和光斑，让卡片有层次但不打扰文字
              Positioned(
                right: -20,
                top: -24,
                child: Container(width: 78, height: 78, decoration: BoxDecoration(shape: BoxShape.circle, color: fg.withValues(alpha: dark ? 0.12 : 0.08))),
              ),
              Positioned(
                right: 20,
                bottom: -30,
                child: Container(width: 52, height: 52, decoration: BoxDecoration(shape: BoxShape.circle, color: fg.withValues(alpha: dark ? 0.07 : 0.055))),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                child: Container(
                  width: 54,
                  height: 3,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [fg.withValues(alpha: 0.85), fg.withValues(alpha: 0.0)]),
                    borderRadius: const BorderRadius.only(topRight: Radius.circular(4), bottomRight: Radius.circular(4)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final showTag = tag.isNotEmpty && constraints.maxWidth >= 118;
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [iconTop, iconBottom]),
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: fg.withValues(alpha: dark ? 0.30 : 0.18)),
                                boxShadow: [BoxShadow(color: accent.withValues(alpha: dark ? 0.30 : 0.20), blurRadius: 10, offset: const Offset(0, 4))],
                              ),
                              child: Icon(icon, size: 21, color: fg),
                            ),
                            if (showTag) ...[
                              const SizedBox(width: 7),
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: fg.withValues(alpha: dark ? 0.16 : 0.095),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: fg.withValues(alpha: dark ? 0.18 : 0.10)),
                                  ),
                                  child: Text(
                                    tag,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.clip,
                                    style: TextStyle(fontSize: 7.8, fontWeight: FontWeight.w800, color: fg, letterSpacing: 0.55, height: 1.05),
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: fg.withValues(alpha: dark ? 0.18 : 0.10),
                                shape: BoxShape.circle,
                                border: Border.all(color: fg.withValues(alpha: dark ? 0.20 : 0.12)),
                              ),
                              child: Icon(Icons.arrow_outward_rounded, size: 14, color: fg),
                            ),
                          ],
                        );
                      },
                    ),
                    const Spacer(),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.16, letterSpacing: 0.1),
                    ),
                    const SizedBox(height: 2.5),
                    Row(
                      children: [
                        Container(width: 3.5, height: 3.5, decoration: BoxDecoration(color: fg.withValues(alpha: 0.85), shape: BoxShape.circle)),
                        const SizedBox(width: 4.5),
                        Expanded(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w500, color: AppColors.muted, height: 1.25),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
