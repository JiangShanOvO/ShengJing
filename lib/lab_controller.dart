import 'package:flutter/foundation.dart';

import 'bridge.dart';
import 'lab_models.dart';
import 'models.dart';
import 'error_text.dart';

/// 音频分析 / 文件转换工作台的状态控制器。
/// 独立于 RecorderController，避免与录音状态互相干扰。
class LabController extends ChangeNotifier {
  final RecorderBridge _bridge;
  LabController(this._bridge);

  // ======================== 音频分析 ========================
  final List<LabFile> analysisInputs = <LabFile>[];
  List<LabAnalysis> analyses = <LabAnalysis>[];
  bool analysisBusy = false;
  bool analysisStale = false;
  String? analysisError;
  String? analysisNotice;

  bool get canAnalyze => !analysisBusy && analysisInputs.isNotEmpty;

  void _setAnalysisError(String? msg) {
    analysisError = msg;
  }

  Future<int> importAnalysisAudio() async {
    if (analysisBusy) return 0;
    final res = await _bridge.openDocumentPicker(kind: 'audio', multiple: true);
    if (res['cancelled'] == true) return 0;
    if (res['ok'] != true) {
      _setAnalysisError(res['error']?.toString() ?? '无法打开文件选择器');
      notifyListeners();
      return 0;
    }
    final files = _parsePickerFiles(res);
    final added = addAnalysisFiles(files);
    return added;
  }

  int addAnalysisFiles(List<LabFile> files) {
    var added = 0;
    for (final f in files) {
      if (f.path.isEmpty) continue;
      if (analysisInputs.any((e) => e.path == f.path)) continue;
      analysisInputs.add(f);
      added++;
    }
    if (added > 0) {
      analysisStale = analyses.isNotEmpty;
      analysisError = null;
      analysisNotice = null;
      notifyListeners();
    }
    return added;
  }

  /// 人工选填/修改某个待分析音频的性别基线；已有结果时按新基线重算声音画像。
  Future<void> setAnalysisGender(int index, String gender) async {
    if (analysisBusy) return;
    if (index < 0 || index >= analysisInputs.length) return;
    final g = (gender == 'male' || gender == 'female') ? gender : '';
    if (analysisInputs[index].gender == g) return;
    analysisInputs[index] = analysisInputs[index].copyWithGender(g);
    notifyListeners();
    if (analyses.isNotEmpty && !analysisStale) {
      await runAnalysis();
    }
  }

  void removeAnalysisInput(int index) {
    if (index < 0 || index >= analysisInputs.length) return;
    analysisInputs.removeAt(index);
    if (analyses.isNotEmpty) analysisStale = true;
    notifyListeners();
  }

  void clearAnalysis() {
    if (analysisBusy) return;
    analysisInputs.clear();
    analyses = <LabAnalysis>[];
    analysisError = null;
    analysisNotice = null;
    analysisStale = false;
    notifyListeners();
  }

  Future<void> runAnalysis() async {
    if (analysisBusy || analysisInputs.isEmpty) return;
    analysisBusy = true;
    analysisError = null;
    analysisNotice = '正在解码并计算声学指标…';
    notifyListeners();
    final snapshot = List<LabFile>.from(analysisInputs);
    try {
      final res = await _bridge.analyzeAudio(snapshot.map((f) => f.toNativeArg()).toList(growable: false));
      if (res['ok'] == true && res['files'] is List) {
        final out = <LabAnalysis>[];
        final list = res['files'] as List;
        for (var i = 0; i < list.length; i++) {
          final raw = list[i];
          if (raw is! Map) continue;
          final source = i < snapshot.length ? snapshot[i] : (snapshot.isNotEmpty ? snapshot.first : _fallbackSource(raw));
          out.add(LabAnalysis.fromMap(Map<String, dynamic>.from(raw), source));
        }
        analyses = out;
        analysisStale = false;
        analysisNotice = out.isEmpty ? null : '已完成 ${out.length} 个音频的分析';
        if (out.isEmpty) analysisError = '没有生成分析结果';
      } else {
        analysisError = res['error']?.toString() ?? '音频分析失败';
        analysisNotice = null;
      }
    } catch (e) {
      analysisError = friendlyError(e, fallback: '音频分析失败');
      analysisNotice = null;
    } finally {
      analysisBusy = false;
      notifyListeners();
    }
  }

  LabFile _fallbackSource(Map raw) => LabFile(
        name: raw['name']?.toString() ?? '音频',
        path: '',
        container: 'wav',
        kind: 'audio',
      );

  void clearAnalysisError() {
    analysisError = null;
    notifyListeners();
  }

  Future<Map<String, dynamic>> exportAnalysisPdf({bool share = false}) async {
    if (analyses.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '还没有可导出的分析结果'};
    }
    final payload = encodeAnalysisReportPayload(analyses);
    final res = await _bridge.exportAnalysisPdf(payload, share: share);
    if (res['ok'] == true) {
      analysisNotice = share
          ? 'PDF 已保存到手机下载目录，并已打开系统分享'
          : 'PDF 已保存到 ${res['path'] ?? '手机下载目录'}';
      notifyListeners();
    } else {
      analysisError = res['error']?.toString() ?? '导出 PDF 失败';
      notifyListeners();
    }
    return res;
  }

  // ======================== 文件转换 ========================
  String convertMode = 'video'; // video | audio
  final List<LabFile> videoQueue = <LabFile>[];
  final List<LabFile> audioQueue = <LabFile>[];
  bool convertBusy = false;
  String? convertError;
  ConvertResult? lastConvertResult;

  RecorderSpec convertSpec = const RecorderSpec(
    id: 'convert_target',
    name: '转换输出规格',
    desc: '',
    tag: '',
    sampleRate: 48000,
    bitDepth: 24,
    channels: 2,
    container: 'wav',
    bitrateKbps: 0,
    isCustom: true,
  );

  List<LabFile> get convertQueue => convertMode == 'video' ? videoQueue : audioQueue;
  bool get canConvert => !convertBusy && convertQueue.isNotEmpty;

  void setConvertMode(String mode) {
    if (mode != 'video' && mode != 'audio') return;
    if (convertMode == mode) return;
    convertMode = mode;
    convertError = null;
    notifyListeners();
  }

  void updateConvertSpec(RecorderSpec spec) {
    convertSpec = spec.copyWith(isCustom: true).normalized();
    notifyListeners();
  }

  Future<int> importConvertFiles() async {
    if (convertBusy) return 0;
    final res = await _bridge.openDocumentPicker(kind: convertMode, multiple: true);
    if (res['cancelled'] == true) return 0;
    if (res['ok'] != true) {
      convertError = res['error']?.toString() ?? '无法打开文件选择器';
      notifyListeners();
      return 0;
    }
    final files = _parsePickerFiles(res);
    return addConvertFiles(files);
  }

  int addConvertFiles(List<LabFile> files) {
    final queue = convertQueue;
    var added = 0;
    for (final f in files) {
      if (f.path.isEmpty) continue;
      if (queue.any((e) => e.path == f.path)) continue;
      queue.add(f);
      added++;
    }
    if (added > 0) {
      convertError = null;
      notifyListeners();
    }
    return added;
  }

  void removeConvertItem(int index) {
    final queue = convertQueue;
    if (index < 0 || index >= queue.length) return;
    queue.removeAt(index);
    notifyListeners();
  }

  /// 重命名待转换文件（仅改显示名与输出文件名前缀，不改动源文件）。
  void renameConvertItem(int index, String newName) {
    if (convertBusy) return;
    final queue = convertQueue;
    if (index < 0 || index >= queue.length) return;
    final clean = newName.trim();
    if (clean.isEmpty) return;
    final old = queue[index];
    final ext = old.ext;
    final lower = clean.toLowerCase();
    final withExt = ext.isEmpty || lower.endsWith('.$ext') ? clean : '$clean.$ext';
    queue[index] = old.copyWithName(withExt);
    convertError = null;
    notifyListeners();
  }

  void clearConvertQueue() {
    if (convertBusy) return;
    convertQueue.clear();
    convertError = null;
    notifyListeners();
  }

  Future<void> runConvert() async {
    if (convertBusy) return;
    final queue = List<LabFile>.from(convertQueue);
    if (queue.isEmpty) return;
    convertBusy = true;
    convertError = null;
    notifyListeners();
    try {
      final spec = convertSpec.normalized();
      final res = await _bridge.convertAudio(<String, dynamic>{
        'items': queue.map((f) {
          final m = f.toNativeArg();
          // 录音库里的 RAW PCM 音轨有原始规格，导入的普通文件则留 0 让原生按扩展名解析
          return m;
        }).toList(growable: false),
        'container': spec.container,
        'sampleRate': spec.sampleRate,
        'bitDepth': spec.bitDepth,
        'bitrateKbps': spec.isLossy ? spec.bitrateKbps : 0,
        'channels': spec.channels,
      });
      if (res['ok'] == true) {
        lastConvertResult = ConvertResult.fromMap(res);
        if (lastConvertResult!.errors.isNotEmpty) {
          convertError = '部分文件未能转换：${lastConvertResult!.errors.join('；')}';
        }
      } else {
        convertError = res['error']?.toString() ?? '转换失败';
      }
    } catch (e) {
      convertError = friendlyError(e, fallback: '转换失败');
    } finally {
      convertBusy = false;
      notifyListeners();
    }
  }

  void clearConvertError() {
    convertError = null;
    notifyListeners();
  }

  List<LabFile> _parsePickerFiles(Map<String, dynamic> res) {
    final out = <LabFile>[];
    final raw = res['files'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(LabFile.fromPicker(Map<String, dynamic>.from(e)));
      }
    }
    return out;
  }

  /// 将录音库选中的分轨包装为 LabFile。
  static LabFile fromLibraryTrack(SessionSummary session, SessionTrack track) {
    final name = track.downloadName.isNotEmpty
        ? track.downloadName
        : (track.fileName.isNotEmpty ? track.fileName : '${session.title}_${track.name}');
    return LabFile(
      name: name,
      path: track.downloadPath,
      container: track.container,
      kind: 'audio',
      size: track.bytes,
      sampleRate: track.sampleRate,
      channels: track.channels,
      bitDepth: track.bitDepth,
      sourceTitle: session.title,
      librarySessionId: session.id,
      libraryTrackId: track.id,
    );
  }
}