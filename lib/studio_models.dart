import 'package:flutter/services.dart';

import 'bridge.dart';
import 'lab_models.dart';
import 'models.dart';

/// 「声镜」音频处理引擎桥接（chenglu/studio）。
class StudioBridge {
  static const MethodChannel _ch = MethodChannel('chenglu/studio');

  Future<Map<String, dynamic>> call(String method, [Map<String, dynamic>? args]) async {
    try {
      final dynamic res = await _ch.invokeMethod<dynamic>(method, args);
      return asStringMap(res);
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return <String, dynamic>{'ok': false, 'error': '原生音频处理模块不可用'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> listProjects(String kind) => call('studioListProjects', {'kind': kind});
  Future<Map<String, dynamic>> renameProject(String folder, String name) =>
      call('studioRenameProject', {'folder': folder, 'name': name});
  Future<Map<String, dynamic>> deleteProject(String folder) => call('studioDeleteProject', {'folder': folder});
  Future<Map<String, dynamic>> exportProject(String folder, {String? name}) =>
      call('studioExportProject', {'folder': folder, if (name != null && name.trim().isNotEmpty) 'name': name.trim()});
  Future<Map<String, dynamic>> exportProjectDir(String dir, {required String name}) =>
      call('studioExportProject', {'dir': dir, 'name': name});
  Future<Map<String, dynamic>> importProjectZip() => call('studioImportProject');
  Future<Map<String, dynamic>> importProject(Map<String, dynamic> args) => call('studioImportProject', args);
  Future<Map<String, dynamic>> pitchNotes(String id, String trackId) =>
      call('studioPitchNotes', {'id': id, 'trackId': trackId});
  Future<Map<String, dynamic>> openProject(String folder) => call('studioOpenProject', {'folder': folder});
  Future<Map<String, dynamic>> getProject(String id) => call('studioGetProject', {'id': id});
  Future<Map<String, dynamic>> closeProject(String id) => call('studioCloseProject', {'id': id});
  Future<Map<String, dynamic>> createSingle(List<Map<String, dynamic>> files) =>
      call('studioCreateSingle', {'file': files.first});
  Future<Map<String, dynamic>> createMulti(List<Map<String, dynamic>> files, {String? name}) =>
      call('studioCreateMulti', {'files': files, if (name != null && name.trim().isNotEmpty) 'name': name.trim()});
  Future<Map<String, dynamic>> createSingleFromTrack(String multiId, String trackId) =>
      call('studioCreateSingleFromTrack', {'multiId': multiId, 'trackId': trackId});
  Future<Map<String, dynamic>> projectTracks(String folder) => call('studioProjectTracks', {'folder': folder});
  Future<Map<String, dynamic>> createSingleFromProject(String folder, {String? trackId, bool mixdown = false, String? name}) =>
      call('studioCreateSingleFromProject', {
        'folder': folder,
        if (trackId != null && trackId.isNotEmpty) 'trackId': trackId,
        'mixdown': mixdown,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      });
  Future<Map<String, dynamic>> createMultiFromProject(String folder, {String? trackId, String? name}) =>
      call('studioCreateMultiFromProject', {
        'folder': folder,
        if (trackId != null && trackId.isNotEmpty) 'trackId': trackId,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      });
  Future<Map<String, dynamic>> addProjectTracks(String id, String folder, {String? trackId}) =>
      call('studioAddProjectTracks', {
        'id': id,
        'folder': folder,
        if (trackId != null && trackId.isNotEmpty) 'trackId': trackId,
      });
  Future<Map<String, dynamic>> addTracks(String id, List<Map<String, dynamic>> files) =>
      call('studioAddTracks', {'id': id, 'files': files});
  Future<Map<String, dynamic>> edit(Map<String, dynamic> args) => call('studioEdit', args);
  Future<Map<String, dynamic>> loudness(String id, {String? trackId}) =>
      call('studioLoudness', {'id': id, if (trackId != null && trackId.isNotEmpty) 'trackId': trackId});
  Future<Map<String, dynamic>> autoMaster(String id, {double targetLufs = -14.0, double targetPeak = -1.0, String character = 'balanced'}) =>
      call('studioAutoMaster', {'id': id, 'targetLufs': targetLufs, 'targetPeak': targetPeak, 'character': character});
  Future<Map<String, dynamic>> autoMix(String id) => call('studioAutoMix', {'id': id});
  Future<Map<String, dynamic>> undo(String id) => call('studioUndo', {'id': id});
  Future<Map<String, dynamic>> redo(String id) => call('studioRedo', {'id': id});
  Future<Map<String, dynamic>> updateTrack(Map<String, dynamic> args) => call('studioUpdateTrack', args);
  Future<Map<String, dynamic>> updateMix(String id, List<Map<String, dynamic>> tracks) =>
      call('studioUpdateMix', {'id': id, 'tracks': tracks});
  Future<Map<String, dynamic>> updateBus(String id, {required String action, required String busId, String? name, double? gainDb, bool? mute}) =>
      call('studioUpdateBus', {
        'id': id,
        'action': action,
        'busId': busId,
        if (name != null) 'name': name,
        if (gainDb != null) 'gainDb': gainDb,
        if (mute != null) 'mute': mute,
      });
  Future<Map<String, dynamic>> comp(String id, List<Map<String, dynamic>> segments, {String? name, double crossfadeMs = 8}) =>
      call('studioComp', {
        'id': id,
        'segments': segments,
        'crossfadeMs': crossfadeMs,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      });
  Future<Map<String, dynamic>> removeTrack(String id, String trackId) =>
      call('studioRemoveTrack', {'id': id, 'trackId': trackId});
  Future<Map<String, dynamic>> commitSingleToTrack(String id) => call('studioCommitSingleToTrack', {'id': id});
  Future<Map<String, dynamic>> spectrogram(
    String id,
    String trackId, {
    int cols = 480,
    int rows = 256,
    int fftSize = 2048,
    String window = 'hann',
    String scale = 'log',
    double dbRange = 80,
  }) =>
      call('studioSpectrogram', {
        'id': id,
        'trackId': trackId,
        'cols': cols,
        'rows': rows,
        'fftSize': fftSize,
        'window': window,
        'scale': scale,
        'dbRange': dbRange,
      });
  Future<Map<String, dynamic>> waveform(
    String id,
    String trackId, {
    String? clipId,
    required double startSec,
    required double endSec,
    required int columns,
    bool mix = false,
  }) =>
      call('studioWaveform', {
        'id': id,
        'trackId': trackId,
        if (clipId != null && clipId.isNotEmpty) 'clipId': clipId,
        'startSec': startSec,
        'endSec': endSec,
        'columns': columns,
        'mix': mix,
      });
  Future<Map<String, dynamic>> export(Map<String, dynamic> args) => call('studioExport', args);
  Future<Map<String, dynamic>> getPresets() => call('studioGetPresets');
  Future<Map<String, dynamic>> savePreset(String name, String desc, Map<String, dynamic> chain, {String? category, List<String>? tags}) =>
      call('studioSavePreset', {
        'name': name,
        'desc': desc,
        'chain': chain,
        if (category != null && category.isNotEmpty) 'category': category,
        if (tags != null) 'tags': tags,
      });
  Future<Map<String, dynamic>> renamePreset(String id, String name) => call('studioRenamePreset', {'id': id, 'name': name});
  Future<Map<String, dynamic>> updatePreset(String id, Map<String, dynamic> chain, {String? desc, String? category, List<String>? tags}) =>
      call('studioUpdatePreset', {
        'id': id,
        'chain': chain,
        if (desc != null) 'desc': desc,
        if (category != null) 'category': category,
        if (tags != null) 'tags': tags,
      });
  Future<Map<String, dynamic>> duplicatePreset(String id) => call('studioDuplicatePreset', {'id': id});
  Future<Map<String, dynamic>> importPreset(String json) => call('studioImportPreset', {'json': json});
  Future<Map<String, dynamic>> deletePreset(String id) => call('studioDeletePreset', {'id': id});
  Future<Map<String, dynamic>> preview(Map<String, dynamic> args) => call('studioPreview', args);
  Future<Map<String, dynamic>> previewPause() => call('studioPreviewPause');
  Future<Map<String, dynamic>> previewResume() => call('studioPreviewResume');
  Future<Map<String, dynamic>> previewSeek(double positionSec) => call('studioPreviewSeek', {'positionSec': positionSec});
  Future<Map<String, dynamic>> previewStatus(String id) => call('studioPreviewStatus', {'id': id});
  Future<Map<String, dynamic>> previewStop() => call('studioPreviewStop');
}

/// 调起系统文档选择器选择音频文件；取消返回 null，失败抛异常。
Future<List<Map<String, dynamic>>?> pickStudioAudioFiles({bool multiple = true}) async {
  final res = await RecorderBridge().openDocumentPicker(kind: 'audio', multiple: multiple);
  if (res['cancelled'] == true) return null;
  if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '无法打开文件选择器');
  final raw = res['files'];
  final out = <Map<String, dynamic>>[];
  if (raw is List) {
    for (final e in raw) {
      if (e is Map) out.add(fileEntryToInput(Map<String, dynamic>.from(e)));
    }
  }
  return out;
}

Map<String, dynamic> labFileToInput(LabFile f) => <String, dynamic>{
      'name': f.name,
      'path': f.path,
      'container': f.container,
      'sampleRate': f.sampleRate,
      'channels': f.channels,
      'bitDepth': f.bitDepth,
    };

Map<String, dynamic> fileEntryToInput(Map<String, dynamic> m) => <String, dynamic>{
      'name': m['name']?.toString() ?? '音频',
      'path': m['path']?.toString() ?? '',
      'container': m['container']?.toString() ?? '',
      'sampleRate': (m['sampleRate'] as num?)?.toInt() ?? 0,
      'channels': (m['channels'] as num?)?.toInt() ?? 0,
      'bitDepth': (m['bitDepth'] as num?)?.toInt() ?? 0,
    };

String studioFmtTime(double sec, {bool ms = true}) {
  if (sec.isNaN || sec.isInfinite || sec < 0) sec = 0;
  final totalMs = (sec * 1000).round();
  final m = totalMs ~/ 60000;
  final s = (totalMs % 60000) ~/ 1000;
  final frac = totalMs % 1000;
  if (!ms) return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${frac.toString().padLeft(3, '0')}';
}

String studioFmtShort(double sec) {
  if (sec.isNaN || sec.isInfinite || sec < 0) sec = 0;
  final m = sec ~/ 60;
  final s = sec - m * 60;
  if (m > 0) return '$m分${s.toStringAsFixed(1)}秒';
  return '${s.toStringAsFixed(1)}秒';
}

double dblOf(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

int intOf(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

List<double> peakListOf(Map<String, dynamic> track) {
  final raw = track['peaks'];
  if (raw is List) {
    return raw.map((e) => dblOf(e).clamp(0.0, 1.0)).toList(growable: false);
  }
  return const <double>[];
}

/// 原生按视口返回的真实波形数据。
/// - [mode] == 'peaks'：[data] 每个声道是扁平的 `[min,max,min,max,...]`，按 [startSec]..[endSec] 均匀分 [columns] 列；
/// - [mode] == 'samples'：[data] 每个声道是原始采样值序列，首帧时间 [timelineStartSec]，采样间隔 1/[sampleRate]。
/// 数值为线性幅度（0 dBFS = ±1.0），未做归一化；显示缩放由绘制层仅作用于高度，不改动音频数据。
class StudioWaveDetail {
  final double startSec;
  final double endSec;
  final double timelineStartSec;
  final int columns;
  final int channelCount;
  final int sampleRate;
  final String mode;
  final bool mix;
  final List<List<double>> data;

  const StudioWaveDetail({
    required this.startSec,
    required this.endSec,
    required this.timelineStartSec,
    required this.columns,
    required this.channelCount,
    required this.sampleRate,
    required this.mode,
    required this.mix,
    required this.data,
  });

  bool get isSamples => mode == 'samples';

  double get spanSec => endSec - startSec;

  static StudioWaveDetail? fromResult(Map<String, dynamic> res, {bool mix = false}) {
    if (res['ok'] != true) return null;
    final raw = res['data'];
    if (raw is! List) return null;
    final chans = <List<double>>[];
    for (final ch in raw) {
      if (ch is! List) continue;
      chans.add(ch.map((e) => dblOf(e)).toList(growable: false));
    }
    if (chans.isEmpty) return null;
    final mode = res['mode']?.toString() ?? 'peaks';
    final columns = intOf(res['columns'], mode == 'samples' ? chans.first.length : chans.first.length ~/ 2);
    if (columns <= 0) return null;
    return StudioWaveDetail(
      startSec: dblOf(res['startSec']),
      endSec: dblOf(res['endSec'], dblOf(res['startSec']) + 0.02),
      timelineStartSec: dblOf(res['timelineStartSec'], dblOf(res['startSec'])),
      columns: columns,
      channelCount: intOf(res['channelCount'], chans.length).clamp(1, chans.length).toInt(),
      sampleRate: intOf(res['sampleRate'], 48000).clamp(1000, 384000).toInt(),
      mode: mode,
      mix: res['mix'] == true || mix,
      data: chans,
    );
  }
}

List<Map<String, dynamic>> trackListOf(Map<String, dynamic> project) {
  final raw = project['tracks'];
  if (raw is List) {
    return raw.whereType<Map>().map((e) => asStringMap(e)).toList(growable: false);
  }
  return const <Map<String, dynamic>>[];
}

const List<double> kEqDefaultFreqs = <double>[31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

List<Map<String, dynamic>> defaultEqBands() {
  return List<Map<String, dynamic>>.generate(kEqDefaultFreqs.length, (i) {
    return <String, dynamic>{
      'enabled': true,
      'type': i == 2 ? 'lowshelf' : (i == 9 ? 'highshelf' : 'bell'),
      'freq': kEqDefaultFreqs[i],
      'gainDb': 0.0,
      'q': (i == 2 || i == 9) ? 0.7 : 1.0,
      'slope': 12.0,
      'channel': 'stereo',
    };
  });
}

Map<String, dynamic> defaultEffectChain() => <String, dynamic>{
      'version': 2,
      'highpassHz': 0.0,
      'lowpassHz': 0.0,
      'dehumHz': 0.0,
      'gainDb': 0.0,
      'stereoWidth': 1.0,
      'dcRemove': false,
      'invertPolarity': false,
      'eq': <String, dynamic>{'enabled': false, 'bands': defaultEqBands(), 'outputGainDb': 0.0},
      'dehum': <String, dynamic>{'enabled': false, 'baseHz': 50.0, 'harmonics': 4.0, 'q': 30.0, 'mix': 100.0},
      'denoise': <String, dynamic>{
        'enabled': false, 'mode': 'print', 'strength': 40.0, 'reductionDb': 18.0,
        'floorDb': -40.0, 'smooth': 50.0, 'mix': 100.0,
        'noiseSampleStartSec': 0.0, 'noiseSampleEndSec': 0.3,
      },
      'declick': <String, dynamic>{'enabled': false, 'thresholdDb': -30.0, 'maxWidthMs': 1.5, 'strength': 80.0},
      'dereverb': <String, dynamic>{'enabled': false, 'decay': 50.0, 'dry': 60.0},
      'deesser': <String, dynamic>{
        'enabled': false, 'freqHz': 6500.0, 'thresholdDb': -28.0, 'rangeDb': 6.0,
        'attackMs': 2.0, 'releaseMs': 80.0, 'mode': 'split', 'listen': false,
      },
      'center': <String, dynamic>{'enabled': false, 'centerGain': 1.0, 'sideGain': 0.0},
      'compressor': <String, dynamic>{
        'enabled': false, 'thresholdDb': -20.0, 'ratio': 3.0, 'kneeDb': 6.0,
        'attackMs': 10.0, 'releaseMs': 120.0, 'makeupDb': 0.0, 'hpfHz': 80.0,
        'detector': 'rms', 'mix': 100.0,
      },
      'gate': <String, dynamic>{
        'enabled': false, 'thresholdDb': -45.0, 'rangeDb': -40.0, 'ratio': 2.0,
        'attackMs': 2.0, 'holdMs': 50.0, 'releaseMs': 120.0, 'hysteresisDb': 3.0,
      },
      'limiter': <String, dynamic>{
        'enabled': false, 'ceilingDb': -1.0, 'releaseMs': 100.0, 'lookaheadMs': 4.0,
        'truePeak': true, 'inputGainDb': 0.0,
      },
      'chorus': <String, dynamic>{'enabled': false, 'mix': 25.0, 'depthMs': 3.0, 'delayMs': 12.0, 'rateHz': 0.8},
      'reverb': <String, dynamic>{'enabled': false, 'decaySec': 1.6, 'preDelayMs': 0.0, 'damping': 40.0, 'size': 0.5, 'dryDb': 0.0, 'wetDb': -14.0},
  'distortion': <String, dynamic>{'enabled': false, 'drive': 30.0, 'tone': 50.0, 'mix': 100.0, 'mode': 'soft'},
  'delay': <String, dynamic>{'enabled': false, 'timeMs': 300.0, 'feedback': 30.0, 'mix': 25.0},
  'tremolo': <String, dynamic>{'enabled': false, 'rateHz': 5.0, 'depth': 60.0},
  'phaser': <String, dynamic>{'enabled': false, 'rateHz': 0.5, 'depth': 70.0, 'feedback': 40.0, 'mix': 40.0, 'stages': 4.0},
      'normalize': <String, dynamic>{'enabled': false, 'targetDb': -1.0},
    };

dynamic _cloneChainValue(dynamic dst, dynamic src) {
  if (dst is Map<String, dynamic> && src is Map) {
    final sm = asStringMap(src);
    final out = <String, dynamic>{};
    dst.forEach((k, v) {
      out[k] = sm.containsKey(k) ? _cloneChainValue(v, sm[k]) : _cloneChainValue(v, null);
    });
    return out;
  }
  if (dst is List && src is List) {
    if (dst.isNotEmpty && dst.first is Map<String, dynamic>) {
      return List<Map<String, dynamic>>.generate(dst.length, (i) {
        final base = dst[i] as Map<String, dynamic>;
        return i < src.length
            ? _cloneChainValue(base, src[i]) as Map<String, dynamic>
            : _cloneChainValue(base, null) as Map<String, dynamic>;
      });
    }
    return src.map((e) => e).toList();
  }
  if (dst is double) return src is num ? src.toDouble() : dst;
  if (dst is int) return src is num ? src.toInt() : dst;
  if (dst is bool) return src is bool ? src : dst;
  if (dst is String) return src is String ? src : dst;
  return src ?? dst;
}

/// 把原生预设/自定义 chain 拷贝为可编辑的独立 Map；兼容 v0.0.4/0.0.5 旧结构并迁移到 10 段 EQ。
Map<String, dynamic> cloneChain(dynamic raw) {
  final base = defaultEffectChain();
  if (raw is! Map) return base;
  final m = asStringMap(raw);
  final out = _cloneChainValue(base, m) as Map<String, dynamic>;
  // 旧版 eq 字段迁移：lowShelfDb→125Hz、lowMidDb→250Hz、midDb→1k、presenceDb→4k、airDb→16k
  final rawEq = m['eq'];
  if (rawEq is Map) {
    final re = asStringMap(rawEq);
    final legacyKeys = ['lowShelfDb', 'lowMidDb', 'midDb', 'presenceDb', 'airDb'];
    if (re['bands'] is! List && legacyKeys.any((k) => re[k] is num)) {
      final eq = out['eq'] as Map<String, dynamic>;
      final bands = eq['bands'] as List;
      final map = <int, String>{2: 'lowShelfDb', 3: 'lowMidDb', 5: 'midDb', 7: 'presenceDb', 9: 'airDb'};
      map.forEach((idx, key) {
        if (re[key] is num) (bands[idx] as Map<String, dynamic>)['gainDb'] = (re[key] as num).toDouble();
      });
      if (re['enabled'] == true) eq['enabled'] = true;
    }
    if (re['enabled'] == true && legacyKeys.any((k) => (re[k] is num) && (re[k] as num).abs() > 0.01)) {
      out['eq'] = (out['eq'] as Map<String, dynamic>)..['enabled'] = true;
    }
    final oldFields = re.keys.where((k) => legacyKeys.contains(k)).toList();
    oldFields.forEach((k) => (out['eq'] as Map<String, dynamic>).remove(k));
  }
  // 旧版 dehumHz 迁移
  if (m['dehumHz'] is num && ((m['dehumHz'] as num) == 50 || (m['dehumHz'] as num) == 60)) {
    final dh = out['dehum'] as Map<String, dynamic>;
    dh['enabled'] = true;
    dh['baseHz'] = (m['dehumHz'] as num).toDouble();
  }
  if (m['denoise'] is Map && (raw['denoise'] as Map)['reductionDb'] == null) {
    final dn = out['denoise'] as Map<String, dynamic>;
    if (m['denoise']['strength'] is num) dn['reductionDb'] = ((m['denoise']['strength'] as num) * 0.45).clamp(3.0, 36.0);
  }
  out['version'] = 2;
  return out;
}

List<Map<String, dynamic>> chainEqBands(Map<String, dynamic> chain) {
  final eq = chain['eq'];
  if (eq is Map && eq['bands'] is List) {
    final raw = eq['bands'] as List;
    final out = <Map<String, dynamic>>[];
    final defs = defaultEqBands();
    for (var i = 0; i < defs.length; i++) {
      final b = Map<String, dynamic>.from(defs[i]);
      if (i < raw.length && raw[i] is Map) b.addAll(asStringMap(raw[i]));
      out.add(b);
    }
    return out;
  }
  return defaultEqBands();
}