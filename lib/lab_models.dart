import 'dart:convert';

import 'models.dart';

/// 导入/选中的音频或视频文件（来源：系统文件选择器 content URI 或录音库里的 Download 路径）。
class LabFile {
  final String name;
  final String path;
  final String container;
  final String kind; // audio | video
  final int size;
  final int sampleRate;
  final int channels;
  final int bitDepth;
  final String? sourceTitle;
  final String? librarySessionId;
  final String? libraryTrackId;
  /// 人工选填的性别基线：'' 未选择 / 'male' 男 / 'female' 女（仅用于画像估算，不做自动性别推断）
  final String gender;

  const LabFile({
    required this.name,
    required this.path,
    required this.container,
    required this.kind,
    this.size = 0,
    this.sampleRate = 0,
    this.channels = 0,
    this.bitDepth = 0,
    this.sourceTitle,
    this.librarySessionId,
    this.libraryTrackId,
    this.gender = '',
  });

  LabFile copyWithGender(String g) => LabFile(
        name: name,
        path: path,
        container: container,
        kind: kind,
        size: size,
        sampleRate: sampleRate,
        channels: channels,
        bitDepth: bitDepth,
        sourceTitle: sourceTitle,
        librarySessionId: librarySessionId,
        libraryTrackId: libraryTrackId,
        gender: g,
      );

  LabFile copyWithName(String newName) => LabFile(
        name: newName,
        path: path,
        container: container,
        kind: kind,
        size: size,
        sampleRate: sampleRate,
        channels: channels,
        bitDepth: bitDepth,
        sourceTitle: sourceTitle,
        librarySessionId: librarySessionId,
        libraryTrackId: libraryTrackId,
        gender: gender,
      );

  String get ext {
    final i = name.lastIndexOf('.');
    if (i >= 0 && i < name.length - 1) return name.substring(i + 1).toLowerCase();
    final j = path.lastIndexOf('.');
    if (j >= 0 && j < path.length - 1 && !path.startsWith('content://')) {
      return path.substring(j + 1).toLowerCase();
    }
    return container.toLowerCase();
  }

  bool get isVideo => kind == 'video' || container == 'video' || const {'mp4', 'mov', 'mkv', 'webm', '3gp', 'm4v', 'avi', 'ts'}.contains(ext);

  String get kindLabel {
    if (isVideo) return '视频';
    final extUpper = ext.toUpperCase();
    if (extUpper.isNotEmpty && extUpper.length <= 5) return extUpper;
    return containerLabel(container);
  }

  Map<String, dynamic> toNativeArg() => <String, dynamic>{
        'name': name,
        'path': path,
        'container': container,
        'sampleRate': sampleRate,
        'channels': channels,
        'bitDepth': bitDepth,
        'gender': gender,
      };

  static String detectContainer(String name, {String? mime}) {
    final lower = name.toLowerCase();
    final ext = lower.contains('.') ? lower.split('.').last : '';
    switch (ext) {
      case 'wav':
        return 'wav';
      case 'flac':
        return 'flac';
      case 'mp3':
        return 'mp3';
      case 'm4a':
        return 'm4a';
      case 'aac':
        return 'aac';
      case 'ogg':
      case 'opus':
      case 'oga':
        return 'ogg';
      case 'pcm':
      case 'raw':
        return 'pcm';
      case 'mp4':
      case 'm4v':
      case 'mov':
      case 'mkv':
      case 'webm':
      case '3gp':
      case '3g2':
      case 'avi':
      case 'ts':
      case 'flv':
      case 'wmv':
        return 'video';
    }
    if (mime != null && mime.startsWith('video/')) return 'video';
    return 'video';
  }

  factory LabFile.fromPicker(Map<String, dynamic> m) {
    final name = m['name']?.toString() ?? '音频文件';
    final mime = m['mime']?.toString();
    return LabFile(
      name: name,
      path: m['path']?.toString() ?? '',
      container: (m['container']?.toString().isNotEmpty == true)
          ? m['container'].toString()
          : detectContainer(name, mime: mime),
      kind: m['kind']?.toString() ?? 'audio',
      size: (m['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class LabMetric {
  final String key;
  final String group;
  final String label;
  final String unit;
  final String display;
  final double? value;
  final String range;
  final String note;

  const LabMetric({
    required this.key,
    required this.group,
    required this.label,
    required this.unit,
    required this.display,
    required this.value,
    required this.range,
    required this.note,
  });

  factory LabMetric.fromMap(Map<String, dynamic> m) {
    return LabMetric(
      key: m['key']?.toString() ?? '',
      group: m['group']?.toString() ?? '',
      label: m['label']?.toString() ?? '',
      unit: m['unit']?.toString() ?? '',
      display: m['display']?.toString() ?? '—',
      value: (m['value'] as num?)?.toDouble(),
      range: m['range']?.toString() ?? '',
      note: m['note']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'key': key,
        'group': group,
        'label': label,
        'unit': unit,
        'display': display,
        'value': value,
        'range': range,
        'note': note,
      };
}

class LabScores {
  final double recording;
  final double? stability;
  final double? closure;
  final double brightness;
  final double resonance;
  final double overall;

  const LabScores({
    required this.recording,
    required this.stability,
    required this.closure,
    required this.brightness,
    required this.resonance,
    required this.overall,
  });

  factory LabScores.fromMap(Map<String, dynamic> m) {
    double? n(String k) => (m[k] as num?)?.toDouble();
    return LabScores(
      recording: n('recording') ?? 0,
      stability: n('stability'),
      closure: n('closure'),
      brightness: n('brightness') ?? 0,
      resonance: n('resonance') ?? 0,
      overall: n('overall') ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'recording': recording,
        'stability': stability,
        'closure': closure,
        'brightness': brightness,
        'resonance': resonance,
        'overall': overall,
      };
}

class LabVoiceTrait {
  final String label;
  final String desc;
  const LabVoiceTrait({required this.label, required this.desc});
}

/// 声音画像：基于声学指标的启发式估计（男女倾向、年龄感、音色、腔体、位置、声带厚薄、粗细、明暗、气声、六维图）。
class LabVoiceProfile {
  final String gender;
  final String genderShort;
  final int? genderConfidence;
  final String genderBasis;
  final String ageLabel;
  final String ageRange;
  final int? ageConfidence;
  final String ageBasis;
  final LabVoiceTrait timbre;
  final LabVoiceTrait cavity;
  final LabVoiceTrait placement;
  final LabVoiceTrait foldThickness;
  final LabVoiceTrait coarseness;
  final LabVoiceTrait brightness;
  final LabVoiceTrait breathiness;
  final String placementShort;
  final List<String> radarLabels;
  final List<double> radarValues;
  final String summary;
  final String disclaimer;

  const LabVoiceProfile({
    required this.gender,
    required this.genderShort,
    required this.genderConfidence,
    required this.genderBasis,
    required this.ageLabel,
    required this.ageRange,
    required this.ageConfidence,
    required this.ageBasis,
    required this.timbre,
    required this.cavity,
    required this.placement,
    required this.foldThickness,
    required this.coarseness,
    required this.brightness,
    required this.breathiness,
    required this.placementShort,
    required this.radarLabels,
    required this.radarValues,
    required this.summary,
    required this.disclaimer,
  });

  static Map<String, dynamic> _map(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }

  static LabVoiceTrait _trait(dynamic raw) {
    final m = _map(raw);
    return LabVoiceTrait(
      label: m['label']?.toString() ?? '—',
      desc: m['desc']?.toString() ?? '',
    );
  }

  factory LabVoiceProfile.fromMap(Map<String, dynamic> m) {
    final g = _map(m['gender']);
    final a = _map(m['age']);
    final pl = _map(m['placement']);
    final rd = _map(m['radar']);
    final labels = <String>[];
    if (rd['labels'] is List) {
      for (final e in (rd['labels'] as List)) {
        labels.add(e.toString());
      }
    }
    final values = <double>[];
    if (rd['values'] is List) {
      for (final e in (rd['values'] as List)) {
        values.add((e as num?)?.toDouble() ?? 0.0);
      }
    }
    return LabVoiceProfile(
      gender: g['label']?.toString() ?? '—',
      genderShort: g['short']?.toString() ?? g['label']?.toString() ?? '—',
      genderConfidence: (g['confidence'] as num?)?.toInt(),
      genderBasis: g['basis']?.toString() ?? '',
      ageLabel: a['label']?.toString() ?? '—',
      ageRange: a['range']?.toString() ?? '—',
      ageConfidence: (a['confidence'] as num?)?.toInt(),
      ageBasis: a['basis']?.toString() ?? '',
      timbre: _trait(m['timbre']),
      cavity: _trait(m['cavity']),
      placement: _trait(m['placement']),
      foldThickness: _trait(m['foldThickness']),
      coarseness: _trait(m['coarseness']),
      brightness: _trait(m['brightness']),
      breathiness: _trait(m['breathiness']),
      placementShort: pl['short']?.toString() ?? pl['label']?.toString() ?? '—',
      radarLabels: labels,
      radarValues: values,
      summary: m['summary']?.toString() ?? '',
      disclaimer: m['disclaimer']?.toString() ?? '',
    );
  }
}

class LabAnalysis {
  final LabFile source;
  final String fileName;
  final String format;
  final int sampleRate;
  final int sourceChannels;
  final double durationSec;
  final List<LabMetric> metrics;
  final LabScores scores;
  final List<double> ltasHz;
  final List<double> ltasDb;
  final List<double> f0T;
  final List<double> f0Hz;
  final List<double> f1T;
  final List<double> f1Hz;
  final List<double> f2T;
  final List<double> f2Hz;
  final List<double> f3T;
  final List<double> f3Hz;
  final List<double> f4T;
  final List<double> f4Hz;
  final List<double> h1h2T;
  final List<double> h1h2Series;
  final List<double> h1a1T;
  final List<double> h1a1Series;
  final List<double> h1a3T;
  final List<double> h1a3Series;
  final List<double> waveform;
  final List<List<double>> spectrogramCols;
  final int spectrogramRows;
  final Map<String, double> bands;
  final List<String> warnings;
  final LabVoiceProfile? profile;
  /// 0.2.3：五类可定位问题事件（削波/疑似喷麦/齿音/低频嗡声/电平突增），字段：
  /// type,label,startMs,endMs,severity,detail。
  final List<Map<String, dynamic>> events;
  final Map<String, dynamic> stereo;
  final Map<String, LabMetric> _index;

  LabAnalysis({
    required this.source,
    required this.fileName,
    required this.format,
    required this.sampleRate,
    required this.sourceChannels,
    required this.durationSec,
    required this.metrics,
    required this.scores,
    required this.ltasHz,
    required this.ltasDb,
    required this.f0T,
    required this.f0Hz,
    this.f1T = const <double>[],
    this.f1Hz = const <double>[],
    this.f2T = const <double>[],
    this.f2Hz = const <double>[],
    this.f3T = const <double>[],
    this.f3Hz = const <double>[],
    this.f4T = const <double>[],
    this.f4Hz = const <double>[],
    this.h1h2T = const <double>[],
    this.h1h2Series = const <double>[],
    this.h1a1T = const <double>[],
    this.h1a1Series = const <double>[],
    this.h1a3T = const <double>[],
    this.h1a3Series = const <double>[],
    required this.waveform,
    required this.spectrogramCols,
    required this.spectrogramRows,
    required this.bands,
    required this.warnings,
    this.profile,
    this.events = const <Map<String, dynamic>>[],
    this.stereo = const <String, dynamic>{},
  }) : _index = {for (final m in metrics) m.key: m};

  LabMetric? metric(String key) => _index[key];
  double? value(String key) => _index[key]?.value;
  String display(String key) => _index[key]?.display ?? '—';

  List<String> get groups {
    final out = <String>[];
    for (final m in metrics) {
      if (!out.contains(m.group)) out.add(m.group);
    }
    return out;
  }

  static List<double> _doubleList(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => (e as num?)?.toDouble() ?? 0.0).toList(growable: false);
    }
    return const <double>[];
  }

  factory LabAnalysis.fromMap(Map<String, dynamic> m, LabFile source) {
    final metricList = <LabMetric>[];
    final rawMetrics = m['metrics'];
    if (rawMetrics is List) {
      for (final e in rawMetrics) {
        if (e is Map) metricList.add(LabMetric.fromMap(Map<String, dynamic>.from(e)));
      }
    }
    final scores = LabScores.fromMap(
      m['scores'] is Map ? Map<String, dynamic>.from(m['scores'] as Map) : <String, dynamic>{},
    );
    final spec = m['spectrogram'];
    final cols = <List<double>>[];
    int rows = 64;
    if (spec is Map) {
      rows = (spec['rows'] as num?)?.toInt() ?? 64;
      final rawCols = spec['cols'];
      if (rawCols is List) {
        for (final c in rawCols) {
          cols.add(_doubleList(c));
        }
      }
    }
    final bands = <String, double>{};
    if (m['bands'] is Map) {
      (m['bands'] as Map).forEach((k, v) {
        if (v is num) bands[k.toString()] = v.toDouble();
      });
    }
    final warnings = <String>[];
    if (m['warnings'] is List) {
      for (final w in (m['warnings'] as List)) {
        warnings.add(w.toString());
      }
    }
    final events = <Map<String, dynamic>>[];
    if (m['events'] is List) {
      for (final e in (m['events'] as List)) {
        if (e is Map) events.add(Map<String, dynamic>.from(e));
      }
    }
    final stereo = m['stereo'] is Map ? Map<String, dynamic>.from(m['stereo'] as Map) : const <String, dynamic>{};
    return LabAnalysis(
      source: source,
      fileName: m['name']?.toString() ?? source.name,
      format: m['format']?.toString() ?? source.kindLabel,
      sampleRate: (m['sampleRate'] as num?)?.toInt() ?? source.sampleRate,
      sourceChannels: (m['sourceChannels'] as num?)?.toInt() ?? source.channels,
      durationSec: (m['durationSec'] as num?)?.toDouble() ?? 0,
      metrics: metricList,
      scores: scores,
      ltasHz: _doubleList(m['ltasHz']),
      ltasDb: _doubleList(m['ltasDb']),
      f0T: _doubleList(m['f0T']),
      f0Hz: _doubleList(m['f0Hz']),
      f1T: _doubleList(m['f1T']),
      f1Hz: _doubleList(m['f1Hz']),
      f2T: _doubleList(m['f2T']),
      f2Hz: _doubleList(m['f2Hz']),
      f3T: _doubleList(m['f3T']),
      f3Hz: _doubleList(m['f3Hz']),
      f4T: _doubleList(m['f4T']),
      f4Hz: _doubleList(m['f4Hz']),
      h1h2T: _doubleList(m['h1h2T']),
      h1h2Series: _doubleList(m['h1h2DbSeries']),
      h1a1T: _doubleList(m['h1a1T']),
      h1a1Series: _doubleList(m['h1a1DbSeries']),
      h1a3T: _doubleList(m['h1a3T']),
      h1a3Series: _doubleList(m['h1a3DbSeries']),
      waveform: _doubleList(m['waveform']),
      spectrogramCols: cols,
      spectrogramRows: rows,
      bands: bands,
      warnings: warnings,
      profile: m['profile'] is Map ? LabVoiceProfile.fromMap(Map<String, dynamic>.from(m['profile'] as Map)) : null,
      events: events,
      stereo: stereo,
    );
  }

  List<double> _safeJson(List<double> list) => list.map((v) => v.isFinite ? v : 0.0).toList(growable: false);

  /// 传给原生 PDF 绘制引擎的字段（不包含体积较大的频谱图矩阵）。
  Map<String, dynamic> toReportJson() => <String, dynamic>{
        'name': fileName,
        'format': format,
        'gender': source.gender,
        'durationSec': durationSec,
        'sampleRate': sampleRate,
        'metrics': metrics.map((m) => m.toJson()).toList(growable: false),
        'scores': scores.toJson(),
        'ltasHz': ltasHz,
        'ltasDb': ltasDb,
        'f0T': f0T,
        'f0Hz': f0Hz,
        'f1T': _safeJson(f1T),
        'f1Hz': _safeJson(f1Hz),
        'f2T': _safeJson(f2T),
        'f2Hz': _safeJson(f2Hz),
        'f3T': _safeJson(f3T),
        'f3Hz': _safeJson(f3Hz),
        'f4T': _safeJson(f4T),
        'f4Hz': _safeJson(f4Hz),
        'h1h2T': _safeJson(h1h2T),
        'h1h2DbSeries': _safeJson(h1h2Series),
        'h1a1T': _safeJson(h1a1T),
        'h1a1DbSeries': _safeJson(h1a1Series),
        'h1a3T': _safeJson(h1a3T),
        'h1a3DbSeries': _safeJson(h1a3Series),
        'waveform': _safeJson(waveform),
        'profile': profile == null ? null : <String, dynamic>{
          'gender': {'label': profile!.gender, 'short': profile!.genderShort, 'confidence': profile!.genderConfidence, 'basis': profile!.genderBasis},
          'age': {'label': profile!.ageLabel, 'range': profile!.ageRange, 'confidence': profile!.ageConfidence, 'basis': profile!.ageBasis},
          'timbre': {'label': profile!.timbre.label, 'desc': profile!.timbre.desc},
          'cavity': {'label': profile!.cavity.label, 'desc': profile!.cavity.desc},
          'placement': {'label': profile!.placement.label, 'short': profile!.placementShort, 'desc': profile!.placement.desc},
          'foldThickness': {'label': profile!.foldThickness.label, 'desc': profile!.foldThickness.desc},
          'coarseness': {'label': profile!.coarseness.label, 'desc': profile!.coarseness.desc},
          'brightness': {'label': profile!.brightness.label, 'desc': profile!.brightness.desc},
          'breathiness': {'label': profile!.breathiness.label, 'desc': profile!.breathiness.desc},
          'radar': {'labels': profile!.radarLabels, 'values': profile!.radarValues},
          'summary': profile!.summary,
          'disclaimer': profile!.disclaimer,
        },
        'bands': bands,
      };
}

class ConvertedFile {
  final String name;
  final String sourceName;
  final String path;
  final int bytes;

  const ConvertedFile({required this.name, required this.sourceName, required this.path, required this.bytes});

  factory ConvertedFile.fromMap(Map<String, dynamic> m) => ConvertedFile(
        name: m['name']?.toString() ?? '输出文件',
        sourceName: m['sourceName']?.toString() ?? '',
        path: m['path']?.toString() ?? '',
        bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      );
}

class ConvertResult {
  final String folder;
  final int count;
  final List<ConvertedFile> files;
  final List<String> errors;
  final String container;
  final int sampleRate;
  final int bitDepth;
  final int bitrateKbps;
  final int channels;

  const ConvertResult({
    required this.folder,
    required this.count,
    required this.files,
    required this.errors,
    required this.container,
    required this.sampleRate,
    required this.bitDepth,
    required this.bitrateKbps,
    required this.channels,
  });

  factory ConvertResult.fromMap(Map<String, dynamic> m) {
    final files = <ConvertedFile>[];
    if (m['files'] is List) {
      for (final e in (m['files'] as List)) {
        if (e is Map) files.add(ConvertedFile.fromMap(Map<String, dynamic>.from(e)));
      }
    }
    final errs = <String>[];
    if (m['errors'] is List) {
      for (final e in (m['errors'] as List)) {
        errs.add(e.toString());
      }
    }
    return ConvertResult(
      folder: m['folder']?.toString() ?? '',
      count: (m['count'] as num?)?.toInt() ?? files.length,
      files: files,
      errors: errs,
      container: m['container']?.toString() ?? 'wav',
      sampleRate: (m['sampleRate'] as num?)?.toInt() ?? 0,
      bitDepth: (m['bitDepth'] as num?)?.toInt() ?? 0,
      bitrateKbps: (m['bitrateKbps'] as num?)?.toInt() ?? 0,
      channels: (m['channels'] as num?)?.toInt() ?? 1,
    );
  }
}

String encodeAnalysisReportPayload(List<LabAnalysis> analyses, {String title = '声镜音频对比分析报告'}) {
  final now = DateTime.now();
  String d(int n) => n.toString().padLeft(2, '0');
  final created = '${now.year}-${d(now.month)}-${d(now.day)} ${d(now.hour)}:${d(now.minute)}';
  return jsonEncode(<String, dynamic>{
    'title': title,
    'createdAt': created,
    'files': analyses.map((a) => a.toReportJson()).toList(growable: false),
  });
}