import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'bridge.dart';
import 'composer_projects.dart';
import 'lab_controller.dart';
import 'lab_models.dart';
import 'models.dart';

/// 0.2.3 录音库简版体检：复用音频分析引擎（analysisVersion 1.1），按文件信息缓存。
const String kHealthAnalysisVersion = '1.1';
const String kHealthDisclaimer = '本报告由本机信号处理估算，仅用于录音质量参考，不代表听感审美或临床诊断。';

class HealthReport {
  final String cacheKey;
  final String sourceName;
  final String verdict;
  final String createdAt;
  final List<Map<String, String>> metrics;
  final List<String> suggestions;
  final String eventSummary;
  final int eventCount;

  const HealthReport({
    required this.cacheKey,
    required this.sourceName,
    required this.verdict,
    required this.createdAt,
    required this.metrics,
    required this.suggestions,
    required this.eventSummary,
    required this.eventCount,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cacheKey': cacheKey,
        'sourceName': sourceName,
        'verdict': verdict,
        'createdAt': createdAt,
        'metrics': metrics,
        'suggestions': suggestions,
        'eventSummary': eventSummary,
        'eventCount': eventCount,
      };

  factory HealthReport.fromJson(Map<String, dynamic> m) {
    final ms = <Map<String, String>>[];
    if (m['metrics'] is List) {
      for (final e in m['metrics'] as List) {
        if (e is Map) {
          ms.add({
            'label': e['label']?.toString() ?? '',
            'value': e['value']?.toString() ?? '—',
            'hint': e['hint']?.toString() ?? '',
          });
        }
      }
    }
    final sg = <String>[];
    if (m['suggestions'] is List) {
      for (final e in m['suggestions'] as List) {
        sg.add(e.toString());
      }
    }
    return HealthReport(
      cacheKey: m['cacheKey']?.toString() ?? '',
      sourceName: m['sourceName']?.toString() ?? '未命名录音',
      verdict: m['verdict']?.toString() ?? '—',
      createdAt: m['createdAt']?.toString() ?? '',
      metrics: ms,
      suggestions: sg,
      eventSummary: m['eventSummary']?.toString() ?? '',
      eventCount: (m['eventCount'] as num?)?.toInt() ?? 0,
    );
  }

  /// 以文件路径 + 大小 + 修改时间 + 算法版本组成缓存键；文件变化后自动失效。
  static String keyFor(String path, int bytes, String name) {
    var mtime = 0;
    try {
      if (path.isNotEmpty && !path.startsWith('content://')) {
        final f = File(path);
        if (f.existsSync()) mtime = f.lastModifiedSync().millisecondsSinceEpoch;
      }
    } catch (_) {}
    return '$path|$bytes|$mtime|$name|$kHealthAnalysisVersion';
  }

  static String _fmtDur(double sec) {
    final s = sec.round();
    if (s < 60) return '$s 秒';
    final m = s ~/ 60;
    final r = s % 60;
    return '$m 分 ${r.toString().padLeft(2, '0')} 秒';
  }

  static HealthReport fromAnalysis(LabAnalysis a, String cacheKey) {
    final metrics = <Map<String, String>>[];
    void add(String label, String value, String hint) {
      metrics.add({'label': label, 'value': value, 'hint': hint});
    }

    final sampleKhz = a.sampleRate > 0 ? '${(a.sampleRate / 1000).toStringAsFixed(a.sampleRate % 1000 == 0 ? 0 : 1)} kHz' : '—';
    final channels = a.sourceChannels > 0 ? '${a.sourceChannels} 声道' : '—';
    add('时长 · 格式', '${_fmtDur(a.durationSec)} · ${a.format}', '$sampleKhz · $channels');
    add('采样峰值', a.display('peakDbfs'), '建议 ≤ -1 dBFS，留出余量');
    add('真峰值', a.display('truePeakDb'), '建议 ≤ -1 dBTP');
    add('综合响度', a.display('lufsIntegrated'), '人声约 -18 ~ -14 LUFS');
    add('语音有效电平', a.display('speechDbfs'), '排除停顿后的有效语音');
    add('信噪比 SNR', a.display('snrDb'), '≥35 干净；<20 偏吵');
    add('本底噪声', a.display('noiseDbfs'), '越安静越低');
    add('削波帧比例', a.display('clipPct'), '应为 0%');
    add('直流偏移', a.display('dcOffsetPct'), '<0.1% FS 正常');
    add('低频嗡声比', a.display('humDb'), '越高越可能有电源嗡声');

    final bal = a.value('stereoBalanceDb');
    if (bal != null) add('左右声道平衡', a.display('stereoBalanceDb'), '接近 0 dB 为平衡');
    final lra = a.value('lraLu');
    if (lra != null) add('响度范围 LRA', a.display('lraLu'), '语音 4–12 LU 较自然');

    final peak = a.value('peakDbfs') ?? 0;
    final snr = a.value('snrDb');
    final lufs = a.value('lufsIntegrated');
    final speech = a.value('speechDbfs');
    final clip = a.value('clipPct') ?? 0;
    final dc = a.value('dcOffsetPct') ?? 0;
    final hum = a.value('humDb');
    final corr = a.value('stereoCorrelation');
    final events = a.value('issueEventCount')?.round() ?? 0;
    final eventSummary = a.display('issueEvents');

    // 建议按严重度（3 高 / 2 中 / 1 低）排序，最多 3 条
    final scored = <MapEntry<int, String>>[];
    if (clip > 0.01) {
      scored.add(const MapEntry(3, '存在削波：调低输入增益后重录，或进入单轨处理修复削波段'));
    }
    if (corr != null && corr < -0.1) {
      scored.add(const MapEntry(3, '左右声道疑似反相：检查线材、转接头或声像设置，避免单声道回放抵消变薄'));
    }
    if (snr != null && snr < 20) {
      scored.add(const MapEntry(3, '信噪比偏低（环境偏吵）：换安静位置重录，或在单轨处理中开启降噪'));
    } else if (snr != null && snr < 30) {
      scored.add(const MapEntry(2, '信噪比一般：留意环境底噪，必要时开启降噪'));
    }
    if (peak > -0.5) {
      scored.add(const MapEntry(2, '峰值接近满刻度：降低输入增益，保留 3–6 dB 峰值余量'));
    }
    if ((lufs != null && lufs < -24) || (speech != null && speech < -24)) {
      scored.add(const MapEntry(2, '录音电平偏低：提高输入增益，避免后期放大底噪'));
    }
    if (dc > 0.5) {
      scored.add(const MapEntry(2, '存在直流偏移：检查输入设备，或在后期开启高通滤波'));
    }
    if (hum != null && hum > -20) {
      scored.add(const MapEntry(2, '低频嗡声偏明显：检查电源、充电器、空调或线材屏蔽'));
    }
    if (events > 0 && eventSummary.isNotEmpty && !eventSummary.startsWith('未发现')) {
      scored.add(MapEntry(1, '发现 ${events} 处可定位问题（$eventSummary），建议按时间点回听复核'));
    }
    scored.sort((x, y) => y.key.compareTo(x.key));
    final suggestions = scored.take(3).map((e) => e.value).toList(growable: false);

    final severe = scored.any((e) => e.key >= 3);
    final verdict = severe
        ? '存在明显问题，建议处理后再用'
        : (suggestions.isNotEmpty ? '有 ${suggestions.length} 项建议处理' : '可直接使用');

    return HealthReport(
      cacheKey: cacheKey,
      sourceName: a.fileName,
      verdict: verdict,
      createdAt: _now(),
      metrics: metrics.take(10).toList(growable: false),
      suggestions: suggestions,
      eventSummary: eventSummary,
      eventCount: events,
    );
  }

  static String _now() {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  Map<String, dynamic> toPdfJson() => <String, dynamic>{
        'title': '声镜 · 录音体检报告',
        'sourceName': sourceName,
        'verdict': verdict,
        'createdAt': createdAt,
        'metrics': metrics,
        'suggestions': suggestions,
        'disclaimer': kHealthDisclaimer,
      };
}

class HealthReportStore {
  static Map<String, Map<String, dynamic>>? _mem;
  static File? _file;

  static Future<File?> _cacheFile() async {
    if (_file != null) return _file;
    try {
      final root = await composerRoot();
      final dir = Directory('$root/reports');
      await dir.create(recursive: true);
      _file = File('${dir.path}/health_reports.json');
      return _file;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _load() async {
    if (_mem != null) return;
    _mem = <String, Map<String, dynamic>>{};
    final f = await _cacheFile();
    if (f == null || !await f.exists()) return;
    try {
      final raw = jsonDecode(await f.readAsString());
      if (raw is Map) {
        raw.forEach((k, v) {
          if (v is Map) _mem![k.toString()] = Map<String, dynamic>.from(v);
        });
      }
    } catch (_) {}
  }

  static Future<void> _save() async {
    final f = await _cacheFile();
    if (f == null || _mem == null) return;
    try {
      await f.writeAsString(jsonEncode(_mem));
    } catch (_) {}
  }

  static Future<HealthReport?> get(String key) async {
    await _load();
    final raw = _mem![key];
    if (raw == null) return null;
    try {
      return HealthReport.fromJson(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> put(HealthReport r) async {
    await _load();
    _mem![r.cacheKey] = r.toJson();
    // 只保留最近 80 条，避免缓存文件无限增长
    if (_mem!.length > 80) {
      final keys = _mem!.keys.toList();
      for (final k in keys.take(_mem!.length - 80)) {
        _mem!.remove(k);
      }
    }
    await _save();
  }

  static Future<void> clear() async {
    _mem = <String, Map<String, dynamic>>{};
    await _save();
  }
}

class HealthReportService {
  /// 优先读缓存；未命中则运行一次原生分析并写入缓存。
  static Future<HealthReport> loadOrCompute({
    required SessionSummary session,
    required SessionTrack track,
    bool force = false,
  }) async {
    final file = LabController.fromLibraryTrack(session, track);
    final key = HealthReport.keyFor(file.path, track.bytes, file.name);
    if (!force) {
      final cached = await HealthReportStore.get(key);
      if (cached != null) return cached;
    }

    final res = await RecorderBridge().analyzeAudio([file.toNativeArg()]);
    if (res['ok'] != true || res['files'] is! List || (res['files'] as List).isEmpty) {
      throw Exception(res['error']?.toString() ?? '分析失败，无法生成体检报告');
    }
    final raw = Map<String, dynamic>.from((res['files'] as List).first as Map);
    final analysis = LabAnalysis.fromMap(raw, file);
    final report = HealthReport.fromAnalysis(analysis, key);
    await HealthReportStore.put(report);
    return report;
  }

  static Future<Map<String, dynamic>> exportPdf(HealthReport report) async {
    final res = await RecorderBridge().exportHealthPdf(jsonEncode(report.toPdfJson()));
    return res;
  }
}
