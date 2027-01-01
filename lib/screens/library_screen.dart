import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../models.dart';
import '../sync_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'multi_device_screen.dart';
import 'session_detail_screen.dart';

class LibraryScreen extends StatefulWidget {
  final RecorderController controller;
  final VoidCallback onGoStudio;

  const LibraryScreen({super.key, required this.controller, required this.onGoStudio});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _loading = true;
  String? _openId;
  String? _busyId;
  List<SyncSessionRow> _multiSessions = const <SyncSessionRow>[];

  void _toast(String msg) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _renameSession(SessionSummary s) async {
    if (_busyId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _openId = null);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (_) => _RenameSessionDialog(initialTitle: s.title),
    );
    final clean = newTitle?.trim() ?? '';
    if (clean.isEmpty || clean == s.title || !mounted) return;
    setState(() => _busyId = s.id);
    final res = await widget.controller.renameSession(s.id, clean);
    if (!mounted) return;
    setState(() => _busyId = null);
    if (res.ok) {
      await widget.controller.refreshSessions();
      _toast('已重命名为「$clean」');
    } else {
      _toast('重命名失败：${res.error ?? '未知错误'}');
    }
  }

  Future<void> _deleteSession(SessionSummary s) async {
    if (_busyId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _openId = null);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条录音？'),
        content: Text('将永久删除「${s.title}」及其 ${s.trackCount} 条分轨，同时移除手机「下载/声镜」中的文件夹、session.json 与 README.txt。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyId = s.id);
    final res = await widget.controller.deleteSession(s.id);
    if (!mounted) return;
    setState(() => _busyId = null);
    if (res.ok) {
      await widget.controller.refreshSessions();
      _toast('录音已删除');
    } else {
      _toast('删除失败：${res.error ?? '未知错误'}');
    }
  }

  @override
  void initState() {
    super.initState();
    _initialLoad();
  }

  Future<void> _loadMultiSessions() async {
    try {
      final r = await SyncBridge.listSessions();
      if (!mounted || r['ok'] != true) return;
      final rows = ((r['sessions'] as List?) ?? const <dynamic>[])
          .whereType<Map>()
          .map((e) => SyncSessionRow.fromMap(e.map((k, v) => MapEntry(k.toString(), v))))
          .toList();
      setState(() => _multiSessions = rows);
    } catch (_) {}
  }

  Future<void> _initialLoad() async {
    try {
      await widget.controller.refreshSessions();
    } catch (_) {}
    await _loadMultiSessions();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _refresh() async {
    HapticFeedback.selectionClick();
    await widget.controller.refreshSessions();
    await _loadMultiSessions();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('已刷新录音库 · ${widget.controller.sessions.length} 条录音')));
  }

  Future<void> _openSession(SessionSummary s) async {
    HapticFeedback.selectionClick();
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SessionDetailScreen(controller: widget.controller, sessionId: s.id, initialTitle: s.title)),
    );
    await widget.controller.refreshSessions();
    if (!mounted) return;
    if (changed == true) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(const SnackBar(content: Text('录音已删除')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final sessions = c.sessions;
        final totalTracks = sessions.fold<int>(0, (sum, s) => sum + s.trackCount);
        final totalBytes = sessions.fold<int>(0, (sum, s) => sum + s.totalBytes);
        final recording = c.phase != RecorderPhase.idle;

        return RefreshIndicator(
          color: AppColors.blue600,
          onRefresh: _refresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('录音库', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.15, letterSpacing: 0.2)),
                          SizedBox(height: 4),
                          Text('按次保存 · 自动存入「下载/声镜」· 可试听、重命名、删除', style: TextStyle(fontSize: 11.8, color: AppColors.muted, height: 1.3)),
                        ],
                      ),
                    ),
                    SoftButton(
                      label: '刷新',
                      icon: Icons.refresh_rounded,
                      dense: true,
                      bg: AppColors.white,
                      fg: AppColors.blue700,
                      onTap: _refresh,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _LibrarySummary(sessionCount: sessions.length, trackCount: totalTracks, totalBytes: totalBytes),
                const SizedBox(height: 10),
                if (_multiSessions.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.devices_rounded, size: 16, color: AppColors.blue700),
                      const SizedBox(width: 6),
                      Text('多机协同会话', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      const SizedBox(width: 6),
                      Expanded(child: Text('点进会话等待设备重连后可申请回传缺失轨道', textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.8, color: AppColors.muted))),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ..._multiSessions.map((s) => _MultiSessionTile(
                        session: s,
                        onTap: () async {
                          await openMultiDevice(context, widget.controller, autoOpenSessionId: s.sessionId);
                          await _loadMultiSessions();
                        },
                      )),
                  const SizedBox(height: 14),
                ],
                if (recording)
                  Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: NoticeBox(text: '录音进行中，结束后这条会话会自动出现在录音库。', tone: 'info', dense: true),
                  ),
                if (_loading && sessions.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 46),
                    child: Center(child: CircularProgressIndicator(color: AppColors.blue600)),
                  )
                else if (sessions.isEmpty)
                  _EmptyLibrary(onGoStudio: widget.onGoStudio)
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
                    child: Row(
                      children: [
                        Text('全部录音', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                        const SizedBox(width: 8),
                        Pill(text: '${sessions.length} 条', bg: AppColors.white, border: AppColors.line, fontSize: 10.5, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
                        const SizedBox(width: 8),
                        Expanded(child: Text('点击查看 · 左滑重命名或删除', textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppColors.muted))),
                      ],
                    ),
                  ),
                  ...sessions.map((s) => _SessionCard(
                        summary: s,
                        opened: _openId == s.id,
                        busy: _busyId == s.id,
                        onTap: () {
                          if (_openId == s.id) {
                            setState(() => _openId = null);
                          } else {
                            _openSession(s);
                          }
                        },
                        onOpenChanged: (open) {
                          if (!mounted) return;
                          if (open) {
                            setState(() => _openId = s.id);
                          } else if (_openId == s.id) {
                            setState(() => _openId = null);
                          }
                        },
                        onRename: () => _renameSession(s),
                        onDelete: () => _deleteSession(s),
                      )),
                  const SizedBox(height: 2),
                  Text(
                    '原始分轨只保存在手机“下载/声镜/<录音名>/”这一个位置，应用内仅保留轻量索引；\n左滑录音条目可快速重命名或删除，点进详情页可试听单轨或整组。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.5),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MultiSessionTile extends StatelessWidget {
  final SyncSessionRow session;
  final VoidCallback onTap;
  const _MultiSessionTile({required this.session, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final uploaded = session.trackCount;
    final total = session.devices.length;
    final missing = session.missingCount;
    final names = session.devices.where((d) => !d.isMaster).map((d) => d.name).join('、');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(11)),
                child: Icon(missing > 0 ? Icons.sync_problem_rounded : Icons.check_circle_outline_rounded, size: 18, color: missing > 0 ? AppColors.orangeDeep : AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(session.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    Text('$uploaded/$total 轨${missing > 0 ? ' · 缺 $missing' : ''}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: missing > 0 ? AppColors.orangeDeep : AppColors.blue700)),
                  ]),
                  const SizedBox(height: 2),
                  Text('${session.timeLabel} · 会话码 ${session.code}${names.isEmpty ? '' : ' · 子设备：$names'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.3, color: AppColors.muted)),
                  const SizedBox(height: 2),
                  Text(session.isOpen ? '会话进行中 · 点此管理设备与对齐' : (missing > 0 ? '点此重新打开会话；原设备连上后可申请回传缺失轨道' : '点此查看会话或创建对齐多轨工程'), style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class _LibrarySummary extends StatelessWidget {
  final int sessionCount;
  final int trackCount;
  final int totalBytes;
  const _LibrarySummary({required this.sessionCount, required this.trackCount, required this.totalBytes});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.white, AppColors.sky50]),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.sky150),
        boxShadow: AppShadows.soft,
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppColors.blue600, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.folder_copy_rounded, size: 22, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('共 $sessionCount 次录音 · $trackCount 条分轨', style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3)),
                const SizedBox(height: 4),
                Text('合计 ${formatBytes(totalBytes)} · 保存位置“下载/声镜”', style: TextStyle(fontSize: 11.6, color: AppColors.muted, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  final VoidCallback onGoStudio;
  const _EmptyLibrary({required this.onGoStudio});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      radius: 24,
      child: Column(
        children: [
          Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
            child: Icon(Icons.library_music_rounded, size: 31, color: AppColors.blue700),
          ),
          const SizedBox(height: 14),
          Text('还没有录音', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(
            '回到录音台，选择设备与规格后按下橙色录音键。\n结束会自动保存到「下载/声镜」，并在这里生成可试听的录音条目。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.55),
          ),
          const SizedBox(height: 18),
          GradientButton(
            label: '去录音台',
            icon: Icons.mic_rounded,
            height: 44,
            fontSize: 13.5,
            onTap: onGoStudio,
          ),
        ],
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  final SessionSummary summary;
  final VoidCallback onTap;
  final bool opened;
  final bool busy;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  const _SessionCard({
    required this.summary,
    required this.onTap,
    required this.opened,
    required this.busy,
    required this.onOpenChanged,
    required this.onRename,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final s = summary;
    String statusText;
    String statusIcon;
    Color statusFg;
    Color statusBg;
    if (s.status == 'completed') {
      statusText = '完整';
      statusIcon = 'ok';
      statusFg = AppColors.ok;
      statusBg = AppColors.okSoft;
    } else if (s.status == 'interrupted' || s.status == 'recording') {
      statusText = '已中断';
      statusIcon = 'warn';
      statusFg = AppColors.warn;
      statusBg = AppColors.warnSoft;
    } else if (s.status == 'error') {
      statusText = '异常';
      statusIcon = 'error';
      statusFg = AppColors.danger;
      statusBg = AppColors.dangerSoft;
    } else {
      statusText = s.status;
      statusIcon = 'info';
      statusFg = AppColors.blue700;
      statusBg = AppColors.sky100;
    }
    return _SwipeRevealCard(
      opened: opened,
      busy: busy,
      onOpenChanged: onOpenChanged,
      onRename: onRename,
      onDelete: onDelete,
      onTap: onTap,
      child: AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
      radius: 22,
      onTap: onTap,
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
                child: Icon(Icons.graphic_eq_rounded, size: 22, color: AppColors.blue700),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    const SizedBox(height: 3),
                    Text(friendlyDateTime(s.createdAtMs), style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.3)),
                    const SizedBox(height: 2),
                    Text(s.formatLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 28,
                height: 28,
                margin: const EdgeInsets.only(top: 6),
                decoration: BoxDecoration(color: AppColors.sky50, shape: BoxShape.circle),
                child: Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.blue700),
              ),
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
                text: '${s.trackCount} 条分轨',
                icon: Icons.layers_rounded,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: formatDurationMs(s.durationMs),
                icon: Icons.schedule_rounded,
                fg: AppColors.muted,
                bg: AppColors.sky50,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: formatBytes(s.totalBytes),
                icon: Icons.sd_storage_outlined,
                fg: AppColors.muted,
                bg: AppColors.sky50,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
              Pill(
                text: statusText,
                icon: statusIcon == 'ok'
                    ? Icons.check_circle_rounded
                    : statusIcon == 'warn'
                        ? Icons.warning_amber_rounded
                        : statusIcon == 'error'
                            ? Icons.error_outline_rounded
                            : Icons.info_outline_rounded,
                fg: statusFg,
                bg: statusBg,
                fontSize: 10.2,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              ),
            ],
          ),
          if (s.downloadPath.isNotEmpty || s.folderName.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.folder_outlined, size: 13, color: AppColors.muted),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    s.downloadPath.isNotEmpty ? s.downloadPath : 'Download/声镜/${s.folderName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.3),
                  ),
                ),
              ],
            ),
          ],
          if (s.error != null && s.error!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('异常：${s.error}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppColors.danger, fontWeight: FontWeight.w500, height: 1.35)),
          ],
        ],
      ),
      ),
    );
  }
}

/// 列表卡片左滑（手指向左滑）露出右侧「重命名 / 删除」按钮。
/// 只处理水平拖动，不干扰列表垂直滚动与卡片点击。
class _SwipeRevealCard extends StatefulWidget {
  final Widget child;
  final bool opened;
  final bool busy;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onTap;

  const _SwipeRevealCard({
    required this.child,
    required this.opened,
    required this.busy,
    required this.onOpenChanged,
    required this.onRename,
    required this.onDelete,
    required this.onTap,
  });

  @override
  State<_SwipeRevealCard> createState() => _SwipeRevealCardState();
}

class _SwipeRevealCardState extends State<_SwipeRevealCard> with SingleTickerProviderStateMixin {
  static const double _actionWidth = 148;
  late final AnimationController _slide;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 190), value: widget.opened ? 1.0 : 0.0);
  }

  @override
  void didUpdateWidget(covariant _SwipeRevealCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.opened != widget.opened) {
      final target = widget.opened ? 1.0 : 0.0;
      final alreadyHeadingThere = _slide.isAnimating &&
          ((_slide.status == AnimationStatus.forward && target == 1.0) || (_slide.status == AnimationStatus.reverse && target == 0.0));
      if (!alreadyHeadingThere) _animateTo(widget.opened);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _animateTo(bool open) {
    _slide.animateTo(open ? 1.0 : 0.0, duration: const Duration(milliseconds: 190), curve: Curves.easeOutCubic);
  }

  void _onDragStart(DragStartDetails details) {
    _slide.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (widget.busy) return;
    final next = (_slide.value - details.delta.dx / _actionWidth).clamp(0.0, 1.0).toDouble();
    if ((next - _slide.value).abs() > 0.0001) _slide.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    if (widget.busy) {
      _animateTo(false);
      if (widget.opened) widget.onOpenChanged(false);
      return;
    }
    final v = details.primaryVelocity ?? 0;
    final bool open;
    if (v < -320) {
      open = true;
    } else if (v > 320) {
      open = false;
    } else {
      open = _slide.value >= 0.42;
    }
    _animateTo(open);
    if (open != widget.opened) {
      if (open) HapticFeedback.selectionClick();
      widget.onOpenChanged(open);
    }
  }

  void _onDragCancel() {
    _animateTo(widget.opened);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: AnimatedBuilder(
        animation: _slide,
        builder: (context, _) {
          final offset = _slide.value * _actionWidth;
          final showActions = _slide.value > 0.005;
          return Stack(
            children: [
              if (showActions)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: _actionWidth,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 8, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SwipeActionButton(
                            icon: Icons.edit_rounded,
                            label: '重命名',
                            fg: AppColors.blue700,
                            bg: AppColors.sky100,
                            onTap: widget.busy ? null : widget.onRename,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _SwipeActionButton(
                            icon: Icons.delete_outline_rounded,
                            label: '删除',
                            fg: AppColors.danger,
                            bg: AppColors.dangerSoft,
                            onTap: widget.busy ? null : widget.onDelete,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(-offset, 0),
                child: GestureDetector(
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  onHorizontalDragCancel: _onDragCancel,
                  child: widget.child,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SwipeActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;
  final VoidCallback? onTap;

  const _SwipeActionButton({required this.icon, required this.label, required this.fg, required this.bg, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: fg.withValues(alpha: 0.12), width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          splashColor: fg.withValues(alpha: 0.12),
          highlightColor: fg.withValues(alpha: 0.06),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: fg.withValues(alpha: 0.14), blurRadius: 8, offset: const Offset(0, 2))],
                  ),
                  child: Icon(icon, size: 17, color: fg),
                ),
                const SizedBox(height: 7),
                Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg, height: 1.2, letterSpacing: 0.2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RenameSessionDialog extends StatefulWidget {
  final String initialTitle;
  const _RenameSessionDialog({required this.initialTitle});

  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _controller.text.trim();
    if (t.isNotEmpty) Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名录音'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '新名称会同步更新「下载/声镜」里的文件夹与分轨文件名，并退出自动编号（后续新录音继续按现有编号顺延）。',
            style: TextStyle(fontSize: 12, color: AppColors.inkSoft, height: 1.45),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 50,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '输入新名称'),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}