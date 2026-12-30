import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'hum_composer_engine.dart';
import 'hum_model.dart';
import 'notation_painter.dart';
import 'error_text.dart';

enum HumJobState { running, done, error, cancelled }

/// 哼作后台生成任务的前端快照（由原生 [HumJobs] 轮询得到）。
class HumJobProgress {
  const HumJobProgress({
    required this.jobId,
    required this.state,
    required this.targetBars,
    required this.barsDone,
    required this.tokens,
    required this.elapsedMs,
    required this.progress,
    required this.chunk,
    required this.chunks,
    this.error,
  });

  final String jobId;
  final HumJobState state;
  final int targetBars;
  final int barsDone;
  final int tokens;
  final int elapsedMs;
  final double progress;
  final int chunk;
  final int chunks;
  final String? error;

  double get tokensPerSec => elapsedMs > 500 ? tokens * 1000.0 / elapsedMs : 0.0;

  /// 粗略剩余时间（按当前平均速度线性外推，仅供参考）。
  int? get etaMs {
    if (state != HumJobState.running || barsDone <= 0 || targetBars <= 0 || elapsedMs <= 0) return null;
    final perBar = elapsedMs / barsDone;
    return ((targetBars - barsDone) * perBar).round().clamp(0, 36000000);
  }

  static HumJobState _parseState(String? s) {
    switch (s) {
      case 'running':
      case 'queued':
        return HumJobState.running;
      case 'done':
        return HumJobState.done;
      case 'cancelled':
        return HumJobState.cancelled;
      default:
        return HumJobState.error;
    }
  }

  static HumJobProgress fromMap(Map m) {
    final elapsed = (m['elapsedMs'] as num?)?.toInt() ?? 0;
    final barsDone = (m['barsDone'] as num?)?.toInt() ?? 0;
    final target = (m['targetBars'] as num?)?.toInt() ?? 0;
    return HumJobProgress(
      jobId: m['jobId']?.toString() ?? '',
      state: _parseState(m['state']?.toString()),
      targetBars: target,
      barsDone: barsDone,
      tokens: (m['tokens'] as num?)?.toInt() ?? 0,
      elapsedMs: elapsed,
      progress: ((m['progress'] as num?)?.toDouble() ?? (target > 0 ? barsDone / target : 0)).clamp(0.0, 1.0),
      chunk: (m['chunk'] as num?)?.toInt() ?? 0,
      chunks: (m['chunks'] as num?)?.toInt() ?? 0,
      error: m['error']?.toString(),
    );
  }
}

class _JobMeta {
  final List<ScoreNote> notes;
  final double bpm;
  final String styleId;
  final String moodId;
  final String title;
  final int trackCount;
  final int targetBars;

  const _JobMeta({
    required this.notes,
    required this.bpm,
    required this.styleId,
    required this.moodId,
    required this.title,
    required this.trackCount,
    required this.targetBars,
  });
}

/// 全局哼作任务控制器：单例 + ChangeNotifier。
/// 页面离开、切到其他 Tab 或退到后台后任务仍在原生线程继续，本控制器持续轮询快照；
/// 回来后直接展示进度/结果，无需重新生成。原生侧由 [HumGenService] 前台服务保活。
class HumJobController extends ChangeNotifier {
  HumJobController._();

  static final HumJobController instance = HumJobController._();
  static const MethodChannel _ch = MethodChannel('chenglu/composer');

  HumJobProgress? _job;
  HumArrangement? _result;
  String? _lastError;

  _JobMeta? _meta;
  String? _jobId;
  Timer? _poll;
  bool _polling = false;
  int _lastFinishedTick = 0;

  HumJobProgress? get job => _job;
  HumArrangement? get result => _result;
  String? get lastError => _lastError;
  bool get running => _job?.state == HumJobState.running;
  bool get hasResult => _result != null;

  /// 每次任务完成（成功）递增，页面可据此判断「新结果」。
  int get finishedTick => _lastFinishedTick;

  /// 启动模型后台生成；返回 false 表示启动失败（[lastError] 给出原因）。
  Future<bool> startModelJob({
    required List<ScoreNote> notes,
    required double bpm,
    required String styleId,
    required String moodId,
    String title = '',
    int maxBars = 8,
    int trackCount = 3,
    double temperature = 0.85,
    int topK = 50,
    double topP = 0.95,
    int seed = 42,
    int maxNewTokens = 1700,
  }) async {
    if (running) return false;
    if (notes.isEmpty) {
      _lastError = '没有可编配的旋律音符';
      notifyListeners();
      return false;
    }
    final List<int> promptIds;
    try {
      promptIds = HumModelEngine.buildPromptIds(
        notes: notes,
        bpm: bpm,
        styleId: styleId,
        moodId: moodId,
        trackCount: trackCount,
      );
    } catch (e) {
      _lastError = friendlyError(e, fallback: '提示编码失败');
      notifyListeners();
      return false;
    }
    final targetBars = maxBars.clamp(1, HumModelEngine.maxBarsLimit);
    try {
      final res = await _ch.invokeMethod<Map>('humJobStart', <String, dynamic>{
        'inputIds': promptIds,
        'maxNewTokens': maxNewTokens.clamp(256, 2400),
        'maxBars': targetBars,
        'temperature': temperature,
        'topK': topK,
        'topP': topP,
        'eosId': HumModelEngine.eosId,
        'seed': seed,
      });
      if (res == null || res['ok'] != true) {
        _lastError = res?['error']?.toString() ?? '无法启动生成任务';
        notifyListeners();
        return false;
      }
      _jobId = res['jobId']?.toString();
      _meta = _JobMeta(
        notes: List<ScoreNote>.from(notes),
        bpm: bpm,
        styleId: styleId,
        moodId: moodId,
        title: title,
        trackCount: trackCount,
        targetBars: targetBars,
      );
      _result = null;
      _lastError = null;
      final chunks = (res['chunks'] as num?)?.toInt() ??
          ((targetBars + HumModelEngine.chunkBars - 1) ~/ HumModelEngine.chunkBars);
      _job = HumJobProgress(
        jobId: _jobId ?? '',
        state: HumJobState.running,
        targetBars: targetBars,
        barsDone: 0,
        tokens: 0,
        elapsedMs: 0,
        progress: 0,
        chunk: 0,
        chunks: chunks,
      );
      notifyListeners();
      _startPolling();
      return true;
    } catch (e) {
      _lastError = friendlyError(e, fallback: '无法启动生成任务');
      notifyListeners();
      return false;
    }
  }

  Future<void> cancel() async {
    final id = _jobId;
    if (id == null) return;
    try {
      await _ch.invokeMethod('humJobCancel', <String, dynamic>{'jobId': id});
    } catch (_) {}
    await _pollOnce();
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
      final res = await _ch.invokeMethod<Map>('humJobStatus', <String, dynamic>{'jobId': id});
      if (res == null || res['ok'] != true) {
        _stopPolling();
        _job = HumJobProgress(
          jobId: id,
          state: HumJobState.error,
          targetBars: _meta?.targetBars ?? _job?.targetBars ?? 0,
          barsDone: _job?.barsDone ?? 0,
          tokens: _job?.tokens ?? 0,
          elapsedMs: _job?.elapsedMs ?? 0,
          progress: _job?.progress ?? 0,
          chunk: _job?.chunk ?? 0,
          chunks: _job?.chunks ?? 0,
          error: res?['error']?.toString() ?? '任务状态丢失',
        );
        _lastError = _job?.error;
        notifyListeners();
        return;
      }
      final snap = HumJobProgress.fromMap(res);
      if (snap.state == HumJobState.running) {
        _job = snap;
        notifyListeners();
        return;
      }
      _stopPolling();
      _job = snap;
      if (snap.state == HumJobState.done) {
        final meta = _meta;
        final rawTokens = res['resultTokens'];
        if (meta == null || rawTokens is! List) {
          _job = HumJobProgress(
            jobId: snap.jobId,
            state: HumJobState.error,
            targetBars: snap.targetBars,
            barsDone: snap.barsDone,
            tokens: snap.tokens,
            elapsedMs: snap.elapsedMs,
            progress: 1,
            chunk: snap.chunks,
            chunks: snap.chunks,
            error: '模型返回 token 缺失',
          );
          _lastError = '模型返回 token 缺失';
        } else {
          try {
            final ids = rawTokens.map((e) => (e as num).toInt()).toList();
            _result = HumModelEngine.arrangementFromTokens(
              ids: ids,
              melody: meta.notes,
              bpm: meta.bpm,
              styleId: meta.styleId,
              moodId: meta.moodId,
              title: meta.title,
              trackCount: meta.trackCount,
            );
            _lastError = null;
            _lastFinishedTick++;
          } catch (e) {
            _lastError = friendlyError(e, fallback: '解码失败');
            _job = HumJobProgress(
              jobId: snap.jobId,
              state: HumJobState.error,
              targetBars: snap.targetBars,
              barsDone: snap.barsDone,
              tokens: snap.tokens,
              elapsedMs: snap.elapsedMs,
              progress: 1,
              chunk: snap.chunks,
              chunks: snap.chunks,
              error: _lastError,
            );
          }
        }
      } else if (snap.state == HumJobState.cancelled) {
        _lastError = null;
      } else {
        _lastError = snap.error ?? '生成失败';
      }
      // 任务结束：通知原生清理结果缓存（结果已解码到 Dart）。
      try { await _ch.invokeMethod('humJobDismiss', <String, dynamic>{'jobId': id}); } catch (_) {}
      notifyListeners();
    } catch (e) {
      _lastError = friendlyError(e, fallback: '查询生成进度失败');
      _job = HumJobProgress(
        jobId: id,
        state: HumJobState.error,
        targetBars: _job?.targetBars ?? 0,
        barsDone: _job?.barsDone ?? 0,
        tokens: _job?.tokens ?? 0,
        elapsedMs: _job?.elapsedMs ?? 0,
        progress: _job?.progress ?? 0,
        chunk: _job?.chunk ?? 0,
        chunks: _job?.chunks ?? 0,
        error: _lastError,
      );
      _stopPolling();
      notifyListeners();
    } finally {
      _polling = false;
    }
  }

  /// 页面消费完旧的失败/取消状态后可清除问题任务（不影响已完成的结果）。
  void clearProblem() {
    if (_job == null) return;
    if (_job!.state != HumJobState.running && _job!.state != HumJobState.done) {
      _job = null;
      _lastError = null;
      notifyListeners();
    }
  }
}
