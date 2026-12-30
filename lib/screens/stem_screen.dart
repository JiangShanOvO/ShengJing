import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../live_models.dart';
import '../native_files.dart';
import '../stem_separator.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 音源分离：Open-Unmix umxhq 4-stem 端侧 ONNX（MIT），把一首歌分成鼓 / 贝斯 / 其他乐器 / 人声，
/// 全程本机离线推理。结果可直接试听、存到下载目录，或一键导入为多轨工程继续混音。
class StemScreen extends StatefulWidget {
  final bool active;
  final void Function()? onGoMultiTrack;

  const StemScreen({super.key, this.active = true, this.onGoMultiTrack});

  @override
  State<StemScreen> createState() => _StemScreenState();
}

class _StemScreenState extends State<StemScreen> {
  final StemJobController _ctl = StemJobController.instance;
  final ComposerBridge _player = ComposerBridge();

  Map<String, dynamic>? _picked;
  String? _playingKey;
  bool _busy = false;
  bool _importing = false;
  final Set<String> _saved = <String>{};
  String? _msg;

  static const List<Map<String, String>> _stemMeta = <Map<String, String>>[
    <String, String>{'key': 'drums', 'label': '鼓', 'icon': '🥁'},
    <String, String>{'key': 'bass', 'label': '贝斯', 'icon': '🎸'},
    <String, String>{'key': 'other', 'label': '其他乐器', 'icon': '🎹'},
    <String, String>{'key': 'vocals', 'label': '人声', 'icon': '🎤'},
  ];

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ctl.restoreLast();
    });
  }

  @override
  void dispose() {
    _ctl.removeListener(_onChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant StemScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) {
      _stopPlay();
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pick() async {
    if (_busy || _ctl.running) return;
    try {
      final files = await pickStudioAudioFiles(multiple: false);
      if (files == null || files.isEmpty) return;
      setState(() {
        _picked = files.first;
        _saved.clear();
        _msg = null;
      });
    } catch (e) {
      setState(() => _msg = e.toString());
    }
  }

  Future<void> _start() async {
    final p = _picked;
    if (p == null || _busy || _ctl.running) return;
    setState(() {
      _busy = true;
      _msg = null;
      _playingKey = null;
    });
    await _stopPlay();
    final ok = await _ctl.start(path: p['path']?.toString() ?? '', name: p['name']?.toString() ?? '音频');
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) setState(() => _msg = _ctl.lastError);
  }

  Future<void> _cancel() async {
    await _ctl.cancel();
  }

  Future<void> _stopPlay() async {
    if (_playingKey == null) return;
    _playingKey = null;
    try {
      await _player.stopFile();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _togglePlay(String key) async {
    final r = _ctl.result;
    if (r == null) return;
    final path = r.files[key];
    if (path == null || path.isEmpty) return;
    if (_playingKey == key) {
      await _stopPlay();
      return;
    }
    await _stopPlay();
    final res = await _player.playFile(path);
    if (res['ok'] == true) {
      if (mounted) setState(() => _playingKey = key);
    } else {
      if (mounted) setState(() => _msg = '无法试听该分轨');
    }
  }

  Future<void> _saveOne(String key) async {
    final r = _ctl.result;
    if (r == null) return;
    final path = r.files[key];
    if (path == null || path.isEmpty) return;
    final name = '${StemResult.stemLabel(key)}.wav';
    final saved = await NativeFiles.saveToDownloads(path, name: name, mime: 'audio/wav', dir: '声镜/音源分离');
    if (!mounted) return;
    setState(() {
      if (saved != null) _saved.add(key);
      _msg = saved != null ? '已保存「${StemResult.stemLabel(key)}」到下载目录' : '保存失败';
    });
  }

  Future<void> _saveAll() async {
    final r = _ctl.result;
    if (r == null) return;
    var ok = 0;
    for (final key in StemResult.order) {
      final path = r.files[key];
      if (path == null || path.isEmpty) continue;
      final name = '${StemResult.stemLabel(key)}.wav';
      final saved = await NativeFiles.saveToDownloads(path, name: name, mime: 'audio/wav', dir: '声镜/音源分离');
      if (saved != null) {
        ok++;
        _saved.add(key);
      }
    }
    if (!mounted) return;
    setState(() => _msg = ok > 0 ? '已保存 $ok 条分轨到下载目录' : '保存失败');
  }

  Future<void> _importMulti() async {
    final r = _ctl.result;
    if (r == null || _importing) return;
    setState(() {
      _importing = true;
      _msg = null;
    });
    try {
      final files = r.toTrackInputs();
      if (files.isEmpty) throw Exception('没有可导入的分轨');
      final name = _ctl.srcName ?? '分离结果';
      final res = await StudioBridge().createMulti(files, name: '$name · 分离');
      if (!mounted) return;
      setState(() {
        _msg = res['ok'] == true ? '已导入为多轨工程' : (res['error']?.toString() ?? '导入失败');
      });
      if (res['ok'] == true) {
        widget.onGoMultiTrack?.call();
      }
    } catch (e) {
      if (mounted) setState(() => _msg = e.toString());
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = _ctl.job;
    final result = _ctl.result;
    final running = _ctl.running;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _headerCard(),
        const SizedBox(height: 12),
        _sourceCard(),
        if (running) ...[
          const SizedBox(height: 12),
          _progressCard(job!),
        ] else if (result != null) ...[
          const SizedBox(height: 12),
          _resultCard(result),
        ] else if (_ctl.lastError != null && job?.state == StemJobState.error) ...[
          const SizedBox(height: 12),
          _errorCard(),
        ],
      ],
    );
  }

  Widget _headerCard() {
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Row(children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: const Color(0xFFECE9FF), borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.call_split_rounded, size: 20, color: Color(0xFF5B55C9)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('音源分离', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 1),
            Text(
              '本地离线 · 一首歌分成鼓 / 贝斯 / 其他乐器 / 人声',
              style: TextStyle(fontSize: 10.5, color: AppColors.muted, fontWeight: FontWeight.w500),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _sourceCard() {
    final p = _picked;
    final running = _ctl.running;
    final disabled = running || _busy;
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('源音频', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const Spacer(),
          if (p != null && !disabled)
            GestureDetector(
              onTap: _pick,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Text('更换', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.blue700)),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        if (p == null)
          _dashedPickButton(disabled)
        else
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
              child: Icon(Icons.audiotrack_rounded, size: 20, color: AppColors.blue700),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p['name']?.toString() ?? '音频', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 1),
                Text('支持 MP3 / WAV / FLAC / M4A 等', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
              ]),
            ),
          ]),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: (p == null || disabled) ? null : _start,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5B55C9),
            disabledBackgroundColor: AppColors.line,
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
          label: Text(disabled && running ? '分离中…' : '开始分离'),
        ),
        if (_msg != null && !running) ...[
          const SizedBox(height: 8),
          Text(_msg!, style: TextStyle(fontSize: 11.5, color: _msg!.contains('失败') || _msg!.contains('无法') ? AppColors.orangeDeep : AppColors.blue700)),
        ],
      ]),
    );
  }

  Widget _dashedPickButton(bool disabled) {
    return InkWell(
      onTap: disabled ? null : _pick,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 86,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.line, width: 1.2),
          color: AppColors.white,
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.file_upload_outlined, size: 24, color: disabled ? AppColors.line : AppColors.blue700),
          const SizedBox(height: 5),
          Text('选择音频文件', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: disabled ? AppColors.muted : AppColors.blue700)),
        ]),
      ),
    );
  }

  Widget _progressCard(StemJobProgress job) {
    final pct = (job.progress * 100).clamp(0, 100);
    final eta = _etaText(job);
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: const Color(0xFF5B55C9))),
          const SizedBox(width: 10),
          Expanded(
            child: Text('正在分离…', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink)),
          ),
          Text('${pct.toStringAsFixed(0)}%', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: const Color(0xFF5B55C9))),
        ]),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: job.progress.clamp(0.0, 1.0),
          minHeight: 7,
          borderRadius: BorderRadius.circular(4),
          backgroundColor: AppColors.line,
          color: const Color(0xFF5B55C9),
        ),
        const SizedBox(height: 8),
        Text(
          '已分离 ${job.blocks}/${job.totalBlocks > 0 ? job.totalBlocks : '…'} 片段${eta != null ? ' · 预计还需 $eta' : ''}',
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 4),
        Text('可切到其他页面或锁屏，分离会在后台继续', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _cancel,
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.orangeDeep, side: BorderSide(color: AppColors.orangeDeep.withValues(alpha: 0.5))),
          icon: const Icon(Icons.close_rounded, size: 16),
          label: const Text('取消分离'),
        ),
      ]),
    );
  }

  String? _etaText(StemJobProgress job) {
    if (job.blocks <= 0 || job.totalBlocks <= 0 || job.elapsedMs <= 0) return null;
    final per = job.elapsedMs / job.blocks;
    final remain = ((job.totalBlocks - job.blocks) * per).round().clamp(0, 36000000);
    if (remain < 1000) return '${remain}秒';
    if (remain < 60000) return '${(remain / 1000).ceil()}秒';
    return '${(remain / 60000).ceil()}分钟';
  }

  Widget _resultCard(StemResult result) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: const Color(0xFFE6F4EC), borderRadius: BorderRadius.circular(11)),
          child: const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF3E8E5E)),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('分离完成', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 1),
            Text('时长 ${_fmtDur(result.durationSec)} · 4 条分轨', style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ]),
        ),
      ]),
      const SizedBox(height: 12),
      ..._stemMeta.map((m) {
        final key = m['key']!;
        final label = m['label']!;
        final emoji = m['icon']!;
        final path = result.files[key];
        final playing = _playingKey == key;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AppCard(
            radius: 16,
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(children: [
              Text(emoji, style: const TextStyle(fontSize: 18)),
              const SizedBox(width: 8),
              Expanded(child: Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink))),
              IconButton(
                onPressed: (path == null || path.isEmpty) ? null : () => _togglePlay(key),
                icon: Icon(playing ? Icons.stop_circle_rounded : Icons.play_circle_fill_rounded, size: 26, color: playing ? AppColors.orangeDeep : AppColors.blue700),
              ),
              IconButton(
                onPressed: (path == null || path.isEmpty) ? null : () => _saveOne(key),
                icon: Icon(_saved.contains(key) ? Icons.download_done_rounded : Icons.download_rounded, size: 20, color: _saved.contains(key) ? const Color(0xFF3E8E5E) : AppColors.muted),
              ),
            ]),
          ),
        );
      }).toList(),
      const SizedBox(height: 4),
      FilledButton.icon(
        onPressed: _importing ? null : _importMulti,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF5B55C9),
          disabledBackgroundColor: AppColors.line,
          padding: const EdgeInsets.symmetric(vertical: 13),
        ),
        icon: const Icon(Icons.library_add_rounded, size: 18),
        label: Text(_importing ? '导入中…' : '导入为多轨工程'),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: _saveAll,
        icon: const Icon(Icons.download_rounded, size: 17),
        label: const Text('全部保存到下载目录'),
      ),
      if (_msg != null) ...[
        const SizedBox(height: 4),
        Center(child: Text(_msg!, style: TextStyle(fontSize: 11.5, color: _msg!.contains('失败') || _msg!.contains('无法') ? AppColors.orangeDeep : const Color(0xFF3E8E5E)))),
      ],
    ]);
  }

  Widget _errorCard() {
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('分离失败', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.orangeDeep)),
        const SizedBox(height: 6),
        Text(_ctl.lastError ?? '未知错误', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
        const SizedBox(height: 10),
        TextButton(
          onPressed: () {
            _ctl.clearProblem();
            if (mounted) setState(() => _msg = null);
          },
          child: const Text('返回重试'),
        ),
      ]),
    );
  }

  static String _fmtDur(double sec) {
    if (sec.isNaN || sec.isInfinite || sec < 0) sec = 0;
    final m = sec ~/ 60;
    final s = (sec % 60).round();
    return m > 0 ? '$m 分 $s 秒' : '$s 秒';
  }
}
