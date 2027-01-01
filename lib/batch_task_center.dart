import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'bridge.dart';
import 'export_center.dart';
import 'stem_separator.dart';

class BatchTask {
  final String id;
  final String type; // convert | analyze | separate
  final String title;
  final String inputName;
  final String inputPath;
  final String inputContainer;
  final Map<String, dynamic> options;
  String status; // pending | running | done | failed | canceled
  double progress;
  String message;
  final int createdAt;
  int updatedAt;

  BatchTask({
    required this.id,
    required this.type,
    required this.title,
    required this.inputName,
    required this.inputPath,
    required this.inputContainer,
    required this.options,
    this.status = 'pending',
    this.progress = 0,
    this.message = '',
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'type': type,
        'title': title,
        'inputName': inputName,
        'inputPath': inputPath,
        'inputContainer': inputContainer,
        'options': options,
        'status': status,
        'progress': progress,
        'message': message,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory BatchTask.fromJson(Map<String, dynamic> m) => BatchTask(
        id: m['id']?.toString() ?? '',
        type: m['type']?.toString() ?? 'convert',
        title: m['title']?.toString() ?? '批量任务',
        inputName: m['inputName']?.toString() ?? '音频',
        inputPath: m['inputPath']?.toString() ?? '',
        inputContainer: m['inputContainer']?.toString() ?? '',
        options: m['options'] is Map ? Map<String, dynamic>.from(m['options'] as Map) : <String, dynamic>{},
        status: m['status']?.toString() ?? 'pending',
        progress: (m['progress'] as num?)?.toDouble() ?? 0,
        message: m['message']?.toString() ?? '',
        createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

/// 统一批量任务队列（0.2.3）：持久化、串行执行、失败可重试、可取消。
/// 首版先覆盖「批量转换」「批量分析」；所有任务都在本机离线完成。
class BatchTaskCenter extends ChangeNotifier {
  BatchTaskCenter._();
  static final BatchTaskCenter instance = BatchTaskCenter._();

  final RecorderBridge _bridge = RecorderBridge();
  final List<BatchTask> tasks = <BatchTask>[];
  bool _loaded = false;
  bool _running = false;
  bool _cancelRequested = false;
  Timer? _saveDebounce;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await ExportCenter.tasksLoad();
      final arr = jsonDecode(raw);
      if (arr is List) {
        for (final e in arr) {
          if (e is Map) {
            final t = BatchTask.fromJson(Map<String, dynamic>.from(e));
            // 应用重启后没有真正在跑的任务，不能假装仍在运行。
            if (t.status == 'running') {
              t.status = 'pending';
              t.progress = 0;
              t.message = '等待继续';
            }
            tasks.add(t);
          }
        }
      }
    } catch (_) {}
    notifyListeners();
    if (tasks.any((t) => t.status == 'pending')) unawaited(_pump());
  }

  void _persist() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 250), () {
      try {
        ExportCenter.tasksSave(jsonEncode(tasks.map((t) => t.toJson()).toList()));
      } catch (_) {}
    });
  }

  String _id() => '${DateTime.now().microsecondsSinceEpoch}';

  BatchTask addConvert({
    required String name,
    required String path,
    required String container,
    required Map<String, dynamic> options,
  }) {
    final t = BatchTask(
      id: _id(),
      type: 'convert',
      title: '转换 · ${options['label'] ?? options['container'] ?? 'WAV'}',
      inputName: name,
      inputPath: path,
      inputContainer: container,
      options: Map<String, dynamic>.from(options),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    tasks.insert(0, t);
    _persist();
    notifyListeners();
    unawaited(_pump());
    return t;
  }

  BatchTask addAnalyze({required String name, required String path, required String container}) {
    final t = BatchTask(
      id: _id(),
      type: 'analyze',
      title: '分析 · 声学体检',
      inputName: name,
      inputPath: path,
      inputContainer: container,
      options: <String, dynamic>{},
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    tasks.insert(0, t);
    _persist();
    notifyListeners();
    unawaited(_pump());
    return t;
  }

  BatchTask addSeparate({required String name, required String path, required String container}) {
    final t = BatchTask(
      id: _id(),
      type: 'separate',
      title: '音源分离 · 4 轨',
      inputName: name,
      inputPath: path,
      inputContainer: container,
      options: <String, dynamic>{},
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    tasks.insert(0, t);
    _persist();
    notifyListeners();
    unawaited(_pump());
    return t;
  }

  void retry(String id) {
    final t = _find(id);
    if (t == null) return;
    t.status = 'pending';
    t.progress = 0;
    t.message = '等待重试';
    t.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _persist();
    notifyListeners();
    unawaited(_pump());
  }

  void cancel(String id) {
    final t = _find(id);
    if (t == null) return;
    if (t.status == 'running') {
      _cancelRequested = true;
      t.message = '正在取消（当前原生步骤结束后生效）';
    } else if (t.status == 'pending') {
      t.status = 'canceled';
      t.message = '已取消';
    }
    t.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _persist();
    notifyListeners();
  }

  void remove(String id) {
    final t = _find(id);
    if (t == null) return;
    if (t.status == 'running') return;
    tasks.remove(t);
    _persist();
    notifyListeners();
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.status == 'done' || t.status == 'failed' || t.status == 'canceled');
    _persist();
    notifyListeners();
  }

  void clearAllPending() {
    tasks.removeWhere((t) => t.status == 'pending');
    _persist();
    notifyListeners();
  }

  BatchTask? _find(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        BatchTask? next;
        for (final t in tasks.reversed) {
          if (t.status == 'pending') {
            next = t;
            break;
          }
        }
        if (next == null) break;
        await _run(next);
      }
    } finally {
      _running = false;
      _cancelRequested = false;
    }
  }

  Future<void> _run(BatchTask t) async {
    t.status = 'running';
    t.progress = 0.05;
    t.message = t.type == 'convert' ? '正在转换…' : '正在解码并计算指标…';
    t.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _cancelRequested = false;
    _persist();
    notifyListeners();
    try {
      if (t.inputPath.isEmpty) throw Exception('源文件路径为空');
      if (t.type == 'convert') {
        await _runConvert(t);
      } else if (t.type == 'separate') {
        await _runSeparate(t);
      } else {
        await _runAnalyze(t);
      }
      if (_cancelRequested) {
        t.status = 'canceled';
        t.progress = 0;
        t.message = '已取消（可能已生成部分输出）';
      } else {
        t.status = 'done';
        t.progress = 1;
      }
    } catch (e) {
      if (_cancelRequested) {
        t.status = 'canceled';
        t.progress = 0;
        t.message = '已取消';
      } else {
        t.status = 'failed';
        t.message = e.toString().replaceFirst('Exception: ', '');
      }
    }
    t.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _persist();
    notifyListeners();
  }

  Map<String, dynamic> _inputArg(BatchTask t) => <String, dynamic>{
        'name': t.inputName,
        'path': t.inputPath,
        'container': t.inputContainer,
        'sampleRate': 0,
        'channels': 0,
        'bitDepth': 0,
      };

  Future<void> _runConvert(BatchTask t) async {
    final o = t.options;
    final res = await _bridge.convertAudio(<String, dynamic>{
      'items': <Map<String, dynamic>>[_inputArg(t)],
      'container': o['container'] ?? 'wav',
      'sampleRate': (o['sampleRate'] as num?)?.toInt() ?? 48000,
      'bitDepth': (o['bitDepth'] as num?)?.toInt() ?? 24,
      'bitrateKbps': (o['bitrateKbps'] as num?)?.toInt() ?? 0,
      'channels': (o['channels'] as num?)?.toInt() ?? 2,
    });
    if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '转换失败');
    final errors = res['errors'];
    if (errors is List && errors.isNotEmpty) throw Exception(errors.join('；'));
    t.progress = 0.8;
    t.message = '转换完成，正在刷新下载记录…';
    notifyListeners();
    try {
      await ExportCenter.list();
    } catch (_) {}
    final files = res['files'];
    if (files is List && files.isNotEmpty) {
      final first = files.first;
      if (first is Map) {
        t.message = '已输出到 ${first['path'] ?? first['name'] ?? '下载/声镜/转换'}';
      } else {
        t.message = '转换完成';
      }
    } else {
      t.message = '转换完成，已保存到下载/声镜/转换';
    }
  }

  Future<void> _runSeparate(BatchTask t) async {
    final stem = StemJobController.instance;
    final started = await stem.start(path: t.inputPath, name: t.inputName);
    if (!started) throw Exception(stem.lastError ?? '无法启动音源分离任务（可能已有分离任务在运行）');
    t.message = '正在分离 4 轨…';
    notifyListeners();
    final deadline = DateTime.now().add(const Duration(minutes: 20));
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (_cancelRequested) {
        await stem.cancel();
        return;
      }
      final job = stem.job;
      if (job == null) continue;
      t.progress = (0.05 + job.progress.clamp(0.0, 1.0) * 0.85).toDouble();
      t.message = '正在分离 4 轨… ${(job.progress.clamp(0.0, 1.0) * 100).round()}%（块 ${job.blocks}/${job.totalBlocks}）';
      notifyListeners();
      if (job.state == StemJobState.done) {
        t.progress = 0.95;
        final res = stem.result;
        t.message = res == null ? '音源分离完成' : '音源分离完成，已输出到 ${res.dir}';
        try {
          await ExportCenter.list();
        } catch (_) {}
        return;
      }
      if (job.state == StemJobState.cancelled) return;
      if (job.state == StemJobState.error) {
        throw Exception(job.error ?? stem.lastError ?? '音源分离失败');
      }
      if (DateTime.now().isAfter(deadline)) throw Exception('音源分离超时，请检查音频长度或内存');
    }
  }

  Future<void> _runAnalyze(BatchTask t) async {
    final res = await _bridge.analyzeAudio(<Map<String, dynamic>>[_inputArg(t)]);
    if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '分析失败');
    final files = res['files'];
    if (files is! List || files.isEmpty) throw Exception('没有生成分析结果');
    final raw = files.first;
    if (raw is! Map) throw Exception('分析结果格式异常');
    final metrics = raw['metrics'];
    String summary = '分析完成';
    if (metrics is List) {
      final parts = <String>[];
      for (final e in metrics) {
        if (e is! Map) continue;
        final label = e['label']?.toString() ?? '';
        final value = e['value']?.toString() ?? '';
        if (label.contains('时长') || label.contains('响度') || label.contains('峰值') || label.contains('削波')) {
          parts.add('$label $value');
        }
        if (parts.length >= 3) break;
      }
      if (parts.isNotEmpty) summary = '分析完成：${parts.join(' · ')}';
    }
    t.progress = 0.9;
    t.message = summary;
  }
}
