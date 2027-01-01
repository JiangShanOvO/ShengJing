import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/export_sheet.dart';
import '../widgets/level_meter.dart';
import '../widgets/sliding_waveform.dart';
import 'health_report_screen.dart';

class SessionDetailScreen extends StatefulWidget {
  final RecorderController controller;
  final String sessionId;
  final String? initialTitle;

  SessionDetailScreen({super.key, required this.controller, required this.sessionId, this.initialTitle});

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  SessionDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _deleting = false;
  bool _renaming = false;

  // Preview playback state (single track or whole group).
  String _playMode = 'idle'; // idle | preparing | playing | paused
  String _playTarget = '';
  int _playPositionMs = 0;
  int _playDurationMs = 0;
  String? _playError;
  List<double> _playSpectrum = <double>[];
  Timer? _playTimer;
  bool _pollingPlayback = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _stopTimer();
    widget.controller.stopPlayback();
    super.dispose();
  }

  void _stopTimer() {
    _playTimer?.cancel();
    _playTimer = null;
  }

  void _startTimer() {
    if (_playTimer != null) return;
    _playTimer = Timer.periodic(Duration(milliseconds: 220), (_) async {
      if (_pollingPlayback || !mounted) return;
      _pollingPlayback = true;
      try {
        final res = await widget.controller.getPlaybackState();
        if (!mounted) return;
        if (res['ok'] == true) _applyPlayback(res);
      } catch (_) {
      } finally {
        _pollingPlayback = false;
      }
    });
  }

  void _applyPlayback(Map<String, dynamic> res) {
    if (!mounted) return;
    final mode = res['mode']?.toString() ?? 'idle';
    final target = res['target']?.toString() ?? '';
    final err = res['error']?.toString();
    final rawSpec = res['spectrum'];
    final spec = rawSpec is List ? rawSpec.whereType<num>().map((e) => e.toDouble()).toList() : <double>[];
    setState(() {
      _playMode = mode;
      _playSpectrum = spec;
      if (mode == 'idle') {
        _playTarget = '';
        _playPositionMs = 0;
        _playDurationMs = 0;
      } else {
        _playTarget = target;
        _playPositionMs = (res['positionMs'] as num?)?.toInt() ?? 0;
        _playDurationMs = (res['durationMs'] as num?)?.toInt() ?? 0;
      }
      if (err != null && err.isNotEmpty) _playError = err;
    });
    if (mode == 'playing' || mode == 'preparing') {
      _startTimer();
    } else {
      _stopTimer();
    }
  }

  bool get _isGroupTarget {
    final d = _detail;
    if (d == null || _playTarget.isEmpty) return false;
    if (_playTarget == 'group') return true;
    return d.tracks.length == 1 && d.tracks.first.id == _playTarget;
  }

  SessionSummary _summaryOf(SessionDetail d) => SessionSummary(
        id: d.id,
        title: d.title,
        createdAtMs: d.createdAtMs,
        durationMs: d.durationMs,
        status: d.status,
        error: d.error,
        trackCount: d.tracks.length,
        totalBytes: d.totalBytes,
        presetName: d.presetName,
        sampleRate: d.sampleRate,
        bitDepth: d.bitDepth,
        channels: d.channels,
        container: d.container,
        autoNamed: d.autoNamed,
        downloadPath: d.downloadPath,
      );

  Future<void> _openHealth(SessionDetail d) async {
    HapticFeedback.selectionClick();
    if (d.tracks.isEmpty) {
      _toast('这次会话没有可体检的分轨文件');
      return;
    }
    await _stopPlayback();
    if (!mounted) return;
    final summary = _summaryOf(d);
    SessionTrack? picked = d.tracks.length == 1 ? d.tracks.first : null;
    if (picked == null) {
      picked = await showModalBottomSheet<SessionTrack>(
        context: context,
        backgroundColor: AppColors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('选择要体检的分轨', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 4),
                Text('简版体检按单条音频文件计算，不做整组混音总线体检', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                const SizedBox(height: 10),
                ...d.tracks.map((t) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SoftButton(
                        label: '${t.downloadName.isNotEmpty ? t.downloadName : t.fileName} · ${(t.durationMs / 1000).toStringAsFixed(1)} s',
                        icon: Icons.fact_check_outlined,
                        bg: AppColors.sky50,
                        fg: AppColors.blue800,
                        onTap: () => Navigator.of(ctx).pop(t),
                      ),
                    )),
              ],
            ),
          ),
        ),
      );
    }
    if (picked == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => HealthReportScreen(recorder: widget.controller, session: summary, track: picked!),
    ));
  }

  Future<void> _openExport(SessionDetail d) async {
    HapticFeedback.selectionClick();
    await _stopPlayback();
    if (!mounted) return;
    final res = await showExportSheet(context, widget.controller, d);
    if (!mounted || res == null) return;
    final folder = res['folder']?.toString() ?? '下载/声镜/导出';
    final count = res['count'] ?? 0;
    final mode = res['mode'] == 'mix' ? '整组混音' : '分轨';
    final container = containerLabel(res['container']?.toString() ?? 'wav');
    _toast('已导出 $count 个$mode文件（$container）→ $folder', long: true);
  }

  Future<void> _load() async {
    setState(() {
      _loading = _detail == null;
      _error = null;
    });
    try {
      final d = await widget.controller.fetchSession(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _toast(String message, {bool long = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message), duration: Duration(seconds: long ? 6 : 3)));
  }

  Future<void> _startPlayback(SessionTrack? track) async {
    final d = _detail;
    if (d == null) return;
    HapticFeedback.lightImpact();
    setState(() {
      _playError = null;
      _playTarget = track?.id ?? 'group';
      _playMode = 'preparing';
      _playPositionMs = 0;
      _playDurationMs = track?.durationMs ?? d.durationMs;
      _playSpectrum = <double>[];
    });
    _startTimer();
    try {
      final res = await widget.controller.playSession(d.id, trackIds: track == null ? null : <String>[track.id]);
      if (!mounted) return;
      if (res['ok'] != true) {
        _stopTimer();
        final msg = res['error']?.toString() ?? '无法播放该音频';
        setState(() {
          _playMode = 'idle';
          _playTarget = '';
          _playError = msg;
        });
        _toast('试听失败：$msg');
        return;
      }
      _applyPlayback(res);
    } catch (e) {
      if (!mounted) return;
      _stopTimer();
      setState(() {
        _playMode = 'idle';
        _playTarget = '';
        _playError = e.toString();
      });
      _toast(friendlyError(e, fallback: '试听失败'));
    }
  }

  Future<void> _resumeOrPause({required bool pause}) async {
    try {
      final res = pause ? await widget.controller.pausePlayback() : await widget.controller.resumePlayback();
      if (!mounted) return;
      if (res['ok'] == true) {
        _applyPlayback(res);
      } else {
        _toast(res['error']?.toString() ?? '操作失败');
      }
    } catch (e) {
      _toast(friendlyError(e, fallback: '播放控制失败'));
    }
  }

  Future<void> _toggleGroup() async {
    if (_isGroupTarget) {
      if (_playMode == 'preparing') return;
      if (_playMode == 'playing') {
        await _resumeOrPause(pause: true);
        return;
      }
      if (_playMode == 'paused') {
        await _resumeOrPause(pause: false);
        return;
      }
    }
    await _startPlayback(null);
  }

  Future<void> _toggleTrack(SessionTrack t) async {
    if (_playTarget == t.id) {
      if (_playMode == 'preparing') return;
      if (_playMode == 'playing') {
        await _resumeOrPause(pause: true);
        return;
      }
      if (_playMode == 'paused') {
        await _resumeOrPause(pause: false);
        return;
      }
    }
    await _startPlayback(t);
  }

  Future<void> _seekPlayback(int ms) async {
    try {
      final res = await widget.controller.seekPlayback(ms);
      if (!mounted) return;
      if (res['ok'] == true) {
        _applyPlayback(res);
      } else {
        _toast(res['error']?.toString() ?? '无法跳转');
      }
    } catch (_) {}
  }

  Future<void> _stopPlayback() async {
    _stopTimer();
    try {
      final res = await widget.controller.stopPlayback();
      if (mounted) _applyPlayback(res);
    } catch (_) {
      if (mounted) {
        setState(() {
          _playMode = 'idle';
          _playTarget = '';
          _playPositionMs = 0;
        });
      }
    }
  }

  Future<void> _rename() async {
    final d = _detail;
    if (d == null || _renaming) return;
    if (_playMode != 'idle') {
      await _stopPlayback();
    }
    if (!mounted) return;
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => _RenameDialog(initialTitle: d.title),
    );
    final clean = newTitle?.trim() ?? '';
    if (clean.isEmpty || clean == d.title) return;
    if (!mounted) return;
    setState(() => _renaming = true);
    final res = await widget.controller.renameSession(widget.sessionId, clean);
    if (!mounted) return;
    setState(() => _renaming = false);
    if (res.ok) {
      await _load();
      if (mounted) _toast('已重命名为「$clean」');
    } else {
      _toast('重命名失败：${res.error ?? '未知错误'}', long: true);
    }
  }

  Future<void> _confirmDelete() async {
    final d = _detail;
    if (d == null || _deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除这条录音？'),
        content: Text('将永久删除「${d.title}」及其 ${d.tracks.length} 条分轨，同时移除手机「下载/声镜」中的文件夹、session.json 与 README.txt。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_playMode != 'idle') await _stopPlayback();
    if (!mounted) return;
    setState(() => _deleting = true);
    final res = await widget.controller.deleteSession(widget.sessionId);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _deleting = false);
      _toast('删除失败：${res.error ?? '未知错误'}');
    }
  }

  void _handleBack() {
    widget.controller.stopPlayback();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final title = d?.title ?? widget.initialTitle ?? '录音详情';
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.controller.stopPlayback();
      },
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: Container(
          decoration: BoxDecoration(gradient: AppColors.canvasGradient),
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Row(
                    children: [
                      CircleIconButton(
                        icon: Icons.arrow_back_rounded,
                        background: Colors.white,
                        foreground: AppColors.ink,
                        onTap: _handleBack,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('录音详情', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.2, letterSpacing: 0.4)),
                            SizedBox(height: 2),
                            Text(
                              d != null ? '${formatDurationMs(d.durationMs)} · ${d.tracks.length} 条分轨' : title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25),
                            ),
                          ],
                        ),
                      ),
                      CircleIconButton(
                        icon: Icons.refresh_rounded,
                        background: Colors.white,
                        foreground: AppColors.blue700,
                        onTap: _load,
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: AppColors.blue600));
    }
    if (_detail == null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 42, color: AppColors.sky400),
              SizedBox(height: 12),
              Text(_error ?? '读取分轨详情失败', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.5)),
              SizedBox(height: 16),
              GradientButton(label: '重试', icon: Icons.refresh_rounded, height: 44, fontSize: 13.5, onTap: _load),
            ],
          ),
        ),
      );
    }
    final d = _detail!;
    final groupAround = _isGroupTarget;
    final groupMode = groupAround ? _playMode : 'idle';
    final groupPos = groupAround ? _playPositionMs : 0;
    final groupDur = groupAround && _playDurationMs > 0 ? _playDurationMs : d.durationMs;
    return RefreshIndicator(
      color: AppColors.blue600,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: EdgeInsets.fromLTRB(20, 8, 20, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DetailHero(
              detail: d,
              renaming: _renaming,
              onRename: _rename,
            ),
            SizedBox(height: 11),
            if (d.error != null && d.error!.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: NoticeBox(text: '录音异常：${d.error}', tone: 'danger'),
              ),
            if (d.isInterrupted && (d.error == null || d.error!.isEmpty))
              Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: NoticeBox(text: '这条录音被系统中断或未正常结束，已保留中断前写入的全部有效样本，请检查各分轨时长是否一致。', tone: 'warn'),
              ),
            _AutoSavedCard(detail: d),
            SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: GradientButton(
                    label: '导出为其他规格 / 格式',
                    icon: Icons.ios_share_rounded,
                    height: 42,
                    fontSize: 12.6,
                    onTap: () => _openExport(d),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  flex: 2,
                  child: SoftButton(
                    label: '录音体检',
                    icon: Icons.fact_check_outlined,
                    dense: true,
                    bg: AppColors.white,
                    fg: AppColors.blue800,
                    onTap: () => _openHealth(d),
                  ),
                ),
              ],
            ),
            SizedBox(height: 12),
            if (d.tracks.isNotEmpty) ...[
              _GroupPlaybackCard(
                trackCount: d.tracks.length,
                mode: groupMode,
                positionMs: groupPos,
                durationMs: groupDur,
                waveform: _aggregateSessionWaveform(d.tracks),
                spectrum: groupAround ? _playSpectrum : <double>[],
                onToggle: _toggleGroup,
                onStop: groupAround && groupMode != 'idle' ? _stopPlayback : null,
                onSeek: _seekPlayback,
              ),
              if (_playError != null && _playError!.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 9),
                  child: NoticeBox(
                    text: '试听不可用：$_playError',
                    tone: 'danger',
                    dense: true,
                    actionText: '知道了',
                    onAction: () => setState(() => _playError = null),
                  ),
                ),
              SizedBox(height: 12),
            ],
            _SourceInfoCard(detail: d),
            SectionHeader(
              title: '分轨文件',
              subtitle: '可单独试听任一轨道，或使用上方「整组试听」',
              padding: EdgeInsets.fromLTRB(2, 18, 2, 10),
              trailing: Pill(text: '${d.tracks.length} 轨', icon: Icons.layers_rounded),
            ),
            if (d.tracks.isEmpty)
              NoticeBox(text: '这次会话没有生成可用的分轨文件。', tone: 'warn')
            else
              ...d.tracks.map((t) {
                final active = _playTarget == t.id;
                return _DetailTrackCard(
                  track: t,
                  playMode: active ? _playMode : 'idle',
                  positionMs: active ? _playPositionMs : 0,
                  durationMs: active && _playDurationMs > 0 ? _playDurationMs : t.durationMs,
                  spectrum: active ? _playSpectrum : const <double>[],
                  onPlayPause: () => _toggleTrack(t),
                  onStop: active && _playMode != 'idle' ? _stopPlayback : null,
                  onSeek: _seekPlayback,
                );
              }),
            const SizedBox(height: 12),
            Center(
              child: TextButton.icon(
                onPressed: _deleting ? null : _confirmDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                icon: _deleting
                    ? SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.danger))
                    : const Icon(Icons.delete_outline_rounded, size: 19),
                label: Text(_deleting ? '正在删除…' : '删除这条录音'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  final String initialTitle;
  const _RenameDialog({required this.initialTitle});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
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

class _DetailHero extends StatelessWidget {
  final SessionDetail detail;
  final bool renaming;
  final VoidCallback onRename;
  const _DetailHero({required this.detail, required this.renaming, required this.onRename});

  @override
  Widget build(BuildContext context) {
    final d = detail;
    final statusText = d.status == 'completed'
        ? '已完成'
        : d.status == 'interrupted'
            ? '已中断'
            : d.status == 'error'
                ? '异常'
                : d.status;
    final statusIcon = d.status == 'completed' ? Icons.check_circle_rounded : Icons.warning_amber_rounded;
    final statusFg = d.status == 'completed' ? AppColors.blue700 : AppColors.warn;
    final statusBg = d.status == 'completed' ? AppColors.sky100 : AppColors.warnSoft;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(17, 16, 17, 15),
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.white, AppColors.sky50]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  friendlyDateTime(d.createdAtMs),
                  style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.2),
                ),
              ),
              Pill(text: statusText, icon: statusIcon, fg: statusFg, bg: statusBg),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(d.title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: SoftButton(
                  label: renaming ? '保存中…' : '重命名',
                  icon: Icons.edit_rounded,
                  dense: true,
                  bg: AppColors.sky50,
                  fg: AppColors.blue700,
                  onTap: renaming ? null : onRename,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Pill(text: d.presetName, bg: AppColors.white, border: AppColors.sky150),
              Pill(
                text: '${formatKhz(d.sampleRate)} · ${bitDepthLabel(d.bitDepth)} · ${channelLabel(d.channels)}',
                bg: AppColors.white,
                border: AppColors.sky150,
              ),
              Pill(text: containerLabel(d.container), bg: AppColors.white, border: AppColors.sky150),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(child: _HeroMetric(label: '总时长', value: formatDurationMs(d.durationMs))),
              Container(width: 1, height: 30, color: AppColors.line),
              Expanded(child: _HeroMetric(label: '分轨', value: '${d.tracks.length} 条')),
              Container(width: 1, height: 30, color: AppColors.line),
              Expanded(child: _HeroMetric(label: '总大小', value: formatBytes(d.totalBytes))),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  final String label;
  final String value;
  const _HeroMetric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2, fontFeatures: [FontFeature.tabularFigures()])),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.2)),
      ],
    );
  }
}

class _AutoSavedCard extends StatelessWidget {
  final SessionDetail detail;
  const _AutoSavedCard({required this.detail});

  @override
  Widget build(BuildContext context) {
    final path = detail.downloadPath.isNotEmpty ? detail.downloadPath : 'Download/声镜/${detail.title}';
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
      decoration: BoxDecoration(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.sky150),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
            child: Icon(Icons.download_done_rounded, size: 18, color: AppColors.blue700),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('已自动保存到手机「下载」文件夹', style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.3)),
                const SizedBox(height: 3),
                Text(path, style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.35)),
                const SizedBox(height: 3),
                Text(
                  '全部分轨原文件、session.json 与 README.txt 只保存在这一处；录音结束未在应用私有目录保留副本。',
                  style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.42),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupPlaybackCard extends StatelessWidget {
  final int trackCount;
  final String mode;
  final int positionMs;
  final int durationMs;
  final List<double> waveform;
  final List<double> spectrum;
  final VoidCallback onToggle;
  final VoidCallback? onStop;
  final ValueChanged<int> onSeek;

  const _GroupPlaybackCard({
    required this.trackCount,
    required this.mode,
    required this.positionMs,
    required this.durationMs,
    this.waveform = const <double>[],
    this.spectrum = const <double>[],
    required this.onToggle,
    required this.onStop,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final playing = mode == 'playing';
    final paused = mode == 'paused';
    final preparing = mode == 'preparing';
    final active = playing || paused || preparing;
    final label = preparing
        ? '正在准备整组播放…'
        : playing
            ? '暂停整组'
            : paused
                ? '继续播放整组'
                : '播放整组';
    final icon = playing ? Icons.pause_rounded : Icons.play_arrow_rounded;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
      radius: 22,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: active ? AppColors.skyButtonGradient : null,
                  color: active ? null : AppColors.sky100,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.multitrack_audio_rounded, size: 22, color: active ? Colors.white : AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('整组试听', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    const SizedBox(height: 2),
                    Text(
                      '同时播放全部 $trackCount 条分轨 · 各轨独立声部同步',
                      style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.3),
                    ),
                  ],
                ),
              ),
              if (active)
                Pill(
                  text: playing ? '播放中' : paused ? '已暂停' : '准备中',
                  fg: playing ? AppColors.blue700 : AppColors.muted,
                  bg: playing ? AppColors.sky100 : AppColors.sky50,
                  fontSize: 10,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SlidingWaveform(
            waveform: waveform,
            durationMs: durationMs,
            positionMs: positionMs,
            live: false,
            active: playing || preparing,
            onSeek: active ? onSeek : null,
            height: 88,
            windowSeconds: 12,
            emptyHint: '双指缩放时间窗 · 拖动音轨或进度条定位',
          ),
          const SizedBox(height: 8),
          SpectrumMeter(
            title: '回放频谱',
            statusLabel: playing ? 'PLAYING' : paused ? 'PAUSED' : active ? 'READY' : 'IDLE',
            spectrum: spectrum,
            active: playing,
            height: 38,
          ),
          const SizedBox(height: 4),
          _PlaybackProgress(
            positionMs: positionMs,
            durationMs: durationMs,
            enabled: active,
            onSeek: onSeek,
            accent: AppColors.blue600,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: label,
                  icon: icon,
                  loading: preparing,
                  height: 44,
                  fontSize: 13.4,
                  onTap: preparing ? null : onToggle,
                ),
              ),
              if (onStop != null) ...[
                const SizedBox(width: 9),
                SoftButton(
                  label: '停止',
                  icon: Icons.stop_rounded,
                  dense: false,
                  bg: AppColors.white,
                  fg: AppColors.blue800,
                  onTap: onStop,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _PlaybackProgress extends StatefulWidget {
  final int positionMs;
  final int durationMs;
  final bool enabled;
  final ValueChanged<int> onSeek;
  final Color accent;

  const _PlaybackProgress({
    required this.positionMs,
    required this.durationMs,
    required this.enabled,
    required this.onSeek,
    required this.accent,
  });

  @override
  State<_PlaybackProgress> createState() => _PlaybackProgressState();
}

class _PlaybackProgressState extends State<_PlaybackProgress> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final maxMs = widget.durationMs > 0 ? widget.durationMs : 1;
    final pos = (widget.positionMs).clamp(0, maxMs).toDouble();
    final value = (_dragValue ?? pos).clamp(0.0, maxMs.toDouble()).toDouble();
    final shownMs = value.round();
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4.2,
            activeTrackColor: widget.accent,
            inactiveTrackColor: AppColors.sky150,
            thumbColor: widget.enabled ? widget.accent : AppColors.sky300,
            overlayColor: widget.accent.withValues(alpha: 0.14),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
            trackShape: const RoundedRectSliderTrackShape(),
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: Slider(
            min: 0,
            max: maxMs.toDouble(),
            value: value,
            onChanged: widget.enabled
                ? (v) => setState(() => _dragValue = v)
                : null,
            onChangeEnd: widget.enabled
                ? (v) {
                    setState(() => _dragValue = null);
                    widget.onSeek(v.round());
                  }
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Text(
                formatDurationMs(shownMs),
                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: widget.enabled ? AppColors.blue700 : AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const Spacer(),
              Text(
                formatDurationMs(maxMs),
                style: TextStyle(fontSize: 10.8, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SourceInfoCard extends StatelessWidget {
  final SessionDetail detail;
  const _SourceInfoCard({required this.detail});

  @override
  Widget build(BuildContext context) {
    final d = detail;
    final policy = d.processingPolicy.isNotEmpty ? d.processingPolicy : '应用层不做任何音频处理，原始 PCM 直写文件。';
    final split = d.splitPolicy.isNotEmpty ? d.splitPolicy : '每条输入流独立写入文件；双麦阵列与外接多路输入拆分为独立单声道分轨。';
    final device = [d.deviceManufacturer, d.deviceModel].where((e) => e.isNotEmpty).join(' ');
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      shadow: false,
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_rounded, size: 17, color: AppColors.blue700),
              SizedBox(width: 7),
              Text('原声直录 · 处理策略与设备信息', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ],
          ),
          const SizedBox(height: 9),
          _InfoLine(label: '处理策略', text: policy),
          const SizedBox(height: 6),
          _InfoLine(label: '分轨策略', text: split),
          if (device.isNotEmpty || d.androidRelease.isNotEmpty) ...[
            const SizedBox(height: 6),
            _InfoLine(
              label: '录音设备',
              text: [
                if (device.isNotEmpty) device,
                if (d.androidRelease.isNotEmpty) 'Android ${d.androidRelease}',
                if (d.sdk > 0) 'API ${d.sdk}',
              ].join(' · '),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '分轨命名、实际录制规格与源流归属详见同目录的 session.json；README.txt 说明如何导入 DAW 与校验分轨。',
            style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final String label;
  final String text;
  const _InfoLine({required this.label, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 54,
          child: Text(label, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.42)),
        ),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 11.3, color: AppColors.inkSoft, height: 1.42)),
        ),
      ],
    );
  }
}

class _DetailTrackCard extends StatelessWidget {
  final SessionTrack track;
  final String playMode; // idle | preparing | playing | paused
  final int positionMs;
  final int durationMs;
  final List<double> spectrum;
  final VoidCallback onPlayPause;
  final VoidCallback? onStop;
  final ValueChanged<int> onSeek;

  const _DetailTrackCard({
    required this.track,
    required this.playMode,
    required this.positionMs,
    required this.durationMs,
    this.spectrum = const <double>[],
    required this.onPlayPause,
    required this.onStop,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final t = track;
    final peakLevel = normalizeDb(t.peakDbfs);
    final sourceLine = [
      categoryName(t.category),
      if (t.sourceName.isNotEmpty) t.sourceName,
    ].join(' · ');
    final playing = playMode == 'playing';
    final paused = playMode == 'paused';
    final preparing = playMode == 'preparing';
    final active = playing || paused || preparing;
    final playLabel = preparing
        ? '准备中…'
        : playing
            ? '暂停'
            : paused
                ? '继续'
                : '试听此轨';
    final playIcon = playing ? Icons.pause_rounded : Icons.play_arrow_rounded;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      margin: const EdgeInsets.only(bottom: 10),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: active ? AppColors.blue600 : AppColors.sky100, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  t.index.toString().padLeft(2, '0'),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? Colors.white : AppColors.blue700, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.4, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                        ),
                        if (t.isSplitChannel) ...[
                          const SizedBox(width: 6),
                          Pill(text: '${t.streamChannel} 声道', fontSize: 9.4, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(sourceLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.3)),
                    const SizedBox(height: 2),
                    Text(t.formatLine, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SlidingWaveform(
            waveform: t.waveform,
            durationMs: t.durationMs,
            positionMs: active ? positionMs : 0,
            live: false,
            active: playing,
            onSeek: active ? onSeek : null,
            height: 72,
            windowSeconds: 10,
          ),
          const SizedBox(height: 6),
          if (active) ...[
            SpectrumMeter(
              title: '本轨回放频谱',
              statusLabel: playing ? 'PLAYING' : paused ? 'PAUSED' : 'READY',
              spectrum: spectrum,
              active: playing,
              height: 34,
            ),
            const SizedBox(height: 8),
          ],
          SegmentedLevelMeter(level: peakLevel, hold: 0, enabled: true, height: 7, segments: 28),
          const SizedBox(height: 7),
          Wrap(
            spacing: 10,
            runSpacing: 3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('峰值 ${dbfsText(t.peakDbfs)}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.blue700, fontFeatures: [FontFeature.tabularFigures()])),
              Text('时长 ${formatDurationMs(t.durationMs)}', style: TextStyle(fontSize: 11, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
              Text(formatBytes(t.bytes), style: TextStyle(fontSize: 11, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          if (t.routedDevice.isNotEmpty || t.routedOk) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(t.routedOk ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded, size: 13, color: t.routedOk ? AppColors.ok : AppColors.warn),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    t.routedDevice.isNotEmpty ? '实际路由：${t.routedDevice}' : '已通过路由校验',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.3),
                  ),
                ),
              ],
            ),
          ],
          if (t.error != null && t.error!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('异常：${t.error}', style: TextStyle(fontSize: 11.2, color: AppColors.danger, fontWeight: FontWeight.w600, height: 1.35)),
          ],
          if (t.warnings.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(t.warnings.join('\n'), style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.4)),
          ],
          const SizedBox(height: 9),
          Container(height: 1, color: AppColors.line),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.insert_drive_file_outlined, size: 14, color: AppColors.muted),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  t.baseName.isEmpty ? '未命名分轨' : t.baseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.25),
                ),
              ),
              if (t.downloadPath.isNotEmpty) ...[
                const SizedBox(width: 6),
                Icon(Icons.download_done_rounded, size: 14, color: AppColors.ok),
              ],
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              _TrackPlayButton(
                label: playLabel,
                icon: playIcon,
                active: active,
                playing: playing,
                loading: preparing,
                onTap: preparing ? null : onPlayPause,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  active ? (playing ? '正在试听此轨' : paused ? '已暂停' : '正在准备播放') : '单轨试听 · 只播放这一条分轨',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.3),
                ),
              ),
              if (onStop != null) ...[
                const SizedBox(width: 6),
                SoftButton(
                  label: '停止',
                  icon: Icons.stop_rounded,
                  dense: true,
                  bg: AppColors.white,
                  fg: AppColors.blue800,
                  onTap: onStop,
                ),
              ],
            ],
          ),
          if (active) ...[
            const SizedBox(height: 4),
            _PlaybackProgress(
              positionMs: positionMs,
              durationMs: durationMs > 0 ? durationMs : t.durationMs,
              enabled: true,
              onSeek: onSeek,
              accent: AppColors.blue600,
            ),
          ],
        ],
      ),
    );
  }
}

class _TrackPlayButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final bool playing;
  final bool loading;
  final VoidCallback? onTap;

  const _TrackPlayButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.playing,
    required this.loading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = playing ? AppColors.blue600 : (active ? AppColors.sky100 : Colors.white);
    final fg = playing ? Colors.white : AppColors.blue700;
    return Material(
      color: bg,
      shape: StadiumBorder(
        side: BorderSide(color: active ? AppColors.blue600 : AppColors.lineStrong, width: active ? 1.3 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
              else
                Icon(icon, size: 17, color: fg),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: fg, height: 1.1)),
            ],
          ),
        ),
      ),
    );
  }
}
List<double> _aggregateSessionWaveform(List<SessionTrack> tracks) {
  var len = 0;
  for (final t in tracks) {
    if (t.waveform.length > len) len = t.waveform.length;
  }
  if (len == 0) return const <double>[];
  final out = List<double>.filled(len, 0);
  for (final t in tracks) {
    final w = t.waveform;
    if (w.isEmpty) continue;
    for (var i = 0; i < len; i++) {
      final idx = w.length == len ? i : ((i / (len - 1)) * (w.length - 1)).round().clamp(0, w.length - 1);
      if (w[idx] > out[i]) out[i] = w[idx];
    }
  }
  return out;
}