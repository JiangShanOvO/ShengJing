import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'error_text.dart';

enum StemJobState { running, done, error, cancelled }

/// 音源分离结果：4 条 stem 的本地 WAV 路径（顺序 drums/bass/other/vocals）。
class StemResult {
  const StemResult({
    required this.dir,
    required this.files,
    required this.durationSec,
  });

  final String dir;
  final Map<String, String> files;
  final double durationSec;

  static const List<String> order = <String>['drums', 'bass', 'other', 'vocals'];

  String? get drums => files['drums'];
  String? get bass => files['bass'];
  String? get other => files['other'];
  String? get vocals => files['vocals'];

  List<Map<String, dynamic>> toTrackInputs() {
    final out = <Map<String, dynamic>>[];
    for (final key in order) {
      final p = files[key];
      if (p == null || p.isEmpty) continue;
      out.add(<String, dynamic>{
        'name': '${_stemLabel(key)}.wav',
        'path': p,
        'container': 'wav',
        'sampleRate': 44100,
        'channels': 2,
        'bitDepth': 16,
      });
    }
    return out;
  }

  static String _stemLabel(String key) {
    switch (key) {
      case 'drums':
        return '鼓';
      case 'bass':
        return '贝斯';
      case 'other':
        return '其他乐器';
      case 'vocals':
        return '人声';
      default:
        return key;
    }
  }

  static String stemLabel(String key) => _stemLabel(key);

  static StemResult? fromMap(Map<dynamic, dynamic>? m) {
    if (m == null) return null;
    final files = m['files'];
    final dir = m['dir']?.toString() ?? '';
    if (files is! Map) return null;
    final parsed = <String, String>{};
    for (final e in files.entries) {
      final k = e.key?.toString();
      final v = e.value?.toString();
      if (k != null && v != null && v.isNotEmpty) parsed[k] = v;
    }
    if (parsed.isEmpty) return null;
    return StemResult(
      dir: dir,
      files: parsed,
      durationSec: (m['durationSec'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// 音源分离后台任务快照。
class StemJobProgress {
  const StemJobProgress({
    required this.jobId,
    required this.state,
    required this.progress,
    required this.blocks,
    required this.totalBlocks,
    required this.elapsedMs,
    this.error,
  });

  final String jobId;
  final StemJobState state;
  final double progress;
  final int blocks;
  final int totalBlocks;
  final int elapsedMs;
  final String? error;

  static StemJobState _parseState(String? s) {
    switch (s) {
      case 'running':
      case 'queued':
        return StemJobState.running;
      case 'done':
        return StemJobState.done;
      case 'cancelled':
        return StemJobState.cancelled;
      default:
        return StemJobState.error;
    }
  }

  static StemJobProgress fromMap(Map m) {
    return StemJobProgress(
      jobId: m['jobId']?.toString() ?? '',
      state: _parseState(m['state']?.toString()),
      progress: ((m['progress'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0),
      blocks: (m['blocks'] as num?)?.toInt() ?? 0,
      totalBlocks: (m['totalBlocks'] as num?)?.toInt() ?? 0,
      elapsedMs: (m['elapsedMs'] as num?)?.toInt() ?? 0,
      error: m['error']?.toString(),
    );
  }
}

/// 全局音源分离控制器：单例 + ChangeNotifier，页面离开后任务仍在原生线程继续并持续轮询。
class StemJobController extends ChangeNotifier {
  StemJobController._();

  static final StemJobController instance = StemJobController._();
  static const MethodChannel _ch = MethodChannel('chenglu/stem');

  StemJobProgress? _job;
  StemResult? _result;
  String? _lastError;
  String? _srcName;

  String? _jobId;
  Timer? _poll;
  bool _polling = false;
  int _finishedTick = 0;

  StemJobProgress? get job => _job;
  StemResult? get result => _result;
  String? get lastError => _lastError;
  String? get srcName => _srcName;
  bool get running => _job?.state == StemJobState.running;
  bool get hasResult => _result != null;
  int get finishedTick => _finishedTick;

  /// 启动分离；[path] 为本地路径或 content:// URI，[name] 为显示名。
  Future<bool> start({required String path, required String name}) async {
    if (running) return false;
    if (path.isEmpty) {
      _lastError = '没有选择音频文件';
      notifyListeners();
      return false;
    }
    try {
      final res = await _ch.invokeMethod<Map>('stemJobStart', <String, dynamic>{'path': path, 'name': name});
      if (res == null || res['ok'] != true) {
        _lastError = res?['error']?.toString() ?? '无法启动分离任务';
        notifyListeners();
        return false;
      }
      _jobId = res['jobId']?.toString();
      _result = null;
      _lastError = null;
      _srcName = name;
      _job = StemJobProgress(
        jobId: _jobId ?? '',
        state: StemJobState.running,
        progress: 0,
        blocks: 0,
        totalBlocks: 0,
        elapsedMs: 0,
      );
      notifyListeners();
      _startPolling();
      return true;
    } catch (e) {
      _lastError = friendlyError(e, fallback: '无法启动分离任务');
      notifyListeners();
      return false;
    }
  }

  Future<void> cancel() async {
    final id = _jobId;
    if (id == null) return;
    try {
      await _ch.invokeMethod('stemJobCancel', <String, dynamic>{'jobId': id});
    } catch (_) {}
    await _pollOnce();
  }

  /// 尝试恢复上次（进程内/落盘）完成的结果。
  Future<bool> restoreLast() async {
    try {
      final res = await _ch.invokeMethod<Map>('stemLastResult');
      if (res == null || res['state'] != 'done') return false;
      final r = StemResult.fromMap(res);
      if (r == null) return false;
      _result = r;
      _srcName = res['name']?.toString();
      _job = StemJobProgress(
        jobId: res['jobId']?.toString() ?? '',
        state: StemJobState.done,
        progress: 1,
        blocks: 0,
        totalBlocks: 0,
        elapsedMs: 0,
      );
      _jobId = _job?.jobId;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 320), (_) => _pollOnce());
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> _pollOnce() async {
    if (_polling) return;
    final id = _jobId;
    if (id == null) return;
    _polling = true;
    try {
      final res = await _ch.invokeMethod<Map>('stemJobStatus', <String, dynamic>{'jobId': id});
      if (res == null || res['ok'] != true) {
        _stopPolling();
        _job = StemJobProgress(
          jobId: id,
          state: StemJobState.error,
          progress: _job?.progress ?? 0,
          blocks: _job?.blocks ?? 0,
          totalBlocks: _job?.totalBlocks ?? 0,
          elapsedMs: _job?.elapsedMs ?? 0,
          error: res?['error']?.toString() ?? '任务状态丢失',
        );
        _lastError = _job?.error;
        notifyListeners();
        return;
      }
      final snap = StemJobProgress.fromMap(res);
      if (snap.state == StemJobState.running) {
        _job = snap;
        notifyListeners();
        return;
      }
      _stopPolling();
      _job = snap;
      if (snap.state == StemJobState.done) {
        final r = StemResult.fromMap(res);
        if (r == null) {
          _job = StemJobProgress(jobId: snap.jobId, state: StemJobState.error, progress: 1, blocks: snap.blocks, totalBlocks: snap.totalBlocks, elapsedMs: snap.elapsedMs, error: '结果解析失败');
          _lastError = '结果解析失败';
        } else {
          _result = r;
          _lastError = null;
          _finishedTick++;
        }
      } else if (snap.state == StemJobState.cancelled) {
        _lastError = null;
      } else {
        _lastError = snap.error ?? '分离失败';
      }
      // 任务结束：清理原生状态（结果文件仍在 externalFilesDir，Dart 侧已拿到路径）。
      try { await _ch.invokeMethod('stemJobDismiss', <String, dynamic>{'jobId': id}); } catch (_) {}
      notifyListeners();
    } catch (e) {
      _lastError = friendlyError(e, fallback: '查询分离进度失败');
      _job = StemJobProgress(
        jobId: id,
        state: StemJobState.error,
        progress: _job?.progress ?? 0,
        blocks: _job?.blocks ?? 0,
        totalBlocks: _job?.totalBlocks ?? 0,
        elapsedMs: _job?.elapsedMs ?? 0,
        error: _lastError,
      );
      _stopPolling();
      notifyListeners();
    } finally {
      _polling = false;
    }
  }

  /// 清除问题任务（失败/取消），不影响已完成结果。
  void clearProblem() {
    if (_job == null) return;
    if (_job!.state != StemJobState.running && _job!.state != StemJobState.done) {
      _job = null;
      _lastError = null;
      notifyListeners();
    }
  }

  /// 清空当前结果（用户处理完后）。
  void clearResult() {
    _result = null;
    _job = null;
    _jobId = null;
    _lastError = null;
    notifyListeners();
  }
}
