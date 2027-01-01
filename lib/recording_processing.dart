/// 0.2.3 录音台实时处理链的 Dart 配置模型，与原生 ProcConfig 字段一一对应。
class RecordingProcessingConfig {
  final bool totalEnabled;
  final bool saveProcessed;
  final bool gainEnabled;
  final double gainDb;
  final bool denoiseEnabled;
  final int denoiseLevel; // 1 轻 / 2 中 / 3 强
  final double? noiseFloorDb;
  final bool eqEnabled;
  final double eqHighpassHz;
  final double eqLowShelfHz;
  final double eqLowShelfDb;
  final double eqHighShelfHz;
  final double eqHighShelfDb;
  final bool reverbEnabled;
  final double reverbMix;
  final double reverbDecayMs;
  final double reverbPredelayMs;
  final double reverbSize;

  const RecordingProcessingConfig({
    this.totalEnabled = true,
    this.saveProcessed = false,
    this.gainEnabled = false,
    this.gainDb = 0.0,
    this.denoiseEnabled = false,
    this.denoiseLevel = 1,
    this.noiseFloorDb,
    this.eqEnabled = false,
    this.eqHighpassHz = 80.0,
    this.eqLowShelfHz = 200.0,
    this.eqLowShelfDb = 0.0,
    this.eqHighShelfHz = 6000.0,
    this.eqHighShelfDb = 0.0,
    this.reverbEnabled = false,
    this.reverbMix = 0.18,
    this.reverbDecayMs = 800.0,
    this.reverbPredelayMs = 15.0,
    this.reverbSize = 0.5,
  });

  bool get anyModuleEnabled => gainEnabled || denoiseEnabled || eqEnabled || reverbEnabled;
  bool get effective => totalEnabled && anyModuleEnabled;
  bool get shouldSaveProcessed => effective && saveProcessed;

  /// 当前监听听到的是处理声还是原声（仅在耳返监听开启时有意义）。
  String monitorLabel(bool monitorOn) {
    if (!monitorOn) return '耳返未开启';
    if (!effective) return '耳返监听：原声';
    return '耳返监听：处理声';
  }

  RecordingProcessingConfig copyWith({
    bool? totalEnabled,
    bool? saveProcessed,
    bool? gainEnabled,
    double? gainDb,
    bool? denoiseEnabled,
    int? denoiseLevel,
    Object? noiseFloorDb = _sentinel,
    bool? eqEnabled,
    double? eqHighpassHz,
    double? eqLowShelfHz,
    double? eqLowShelfDb,
    double? eqHighShelfHz,
    double? eqHighShelfDb,
    bool? reverbEnabled,
    double? reverbMix,
    double? reverbDecayMs,
    double? reverbPredelayMs,
    double? reverbSize,
  }) {
    return RecordingProcessingConfig(
      totalEnabled: totalEnabled ?? this.totalEnabled,
      saveProcessed: saveProcessed ?? this.saveProcessed,
      gainEnabled: gainEnabled ?? this.gainEnabled,
      gainDb: gainDb ?? this.gainDb,
      denoiseEnabled: denoiseEnabled ?? this.denoiseEnabled,
      denoiseLevel: denoiseLevel ?? this.denoiseLevel,
      noiseFloorDb: identical(noiseFloorDb, _sentinel) ? this.noiseFloorDb : noiseFloorDb as double?,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqHighpassHz: eqHighpassHz ?? this.eqHighpassHz,
      eqLowShelfHz: eqLowShelfHz ?? this.eqLowShelfHz,
      eqLowShelfDb: eqLowShelfDb ?? this.eqLowShelfDb,
      eqHighShelfHz: eqHighShelfHz ?? this.eqHighShelfHz,
      eqHighShelfDb: eqHighShelfDb ?? this.eqHighShelfDb,
      reverbEnabled: reverbEnabled ?? this.reverbEnabled,
      reverbMix: reverbMix ?? this.reverbMix,
      reverbDecayMs: reverbDecayMs ?? this.reverbDecayMs,
      reverbPredelayMs: reverbPredelayMs ?? this.reverbPredelayMs,
      reverbSize: reverbSize ?? this.reverbSize,
    );
  }

  Map<String, dynamic> toNativeMap() => <String, dynamic>{
        'totalEnabled': totalEnabled,
        'saveProcessed': saveProcessed,
        'gain': <String, dynamic>{'enabled': gainEnabled, 'db': gainDb},
        'denoise': <String, dynamic>{
          'enabled': denoiseEnabled,
          'level': denoiseLevel,
          'noiseFloorDb': noiseFloorDb,
        },
        'eq': <String, dynamic>{
          'enabled': eqEnabled,
          'highpassHz': eqHighpassHz,
          'lowShelfHz': eqLowShelfHz,
          'lowShelfDb': eqLowShelfDb,
          'highShelfHz': eqHighShelfHz,
          'highShelfDb': eqHighShelfDb,
        },
        'reverb': <String, dynamic>{
          'enabled': reverbEnabled,
          'mix': reverbMix,
          'decayMs': reverbDecayMs,
          'predelayMs': reverbPredelayMs,
          'size': reverbSize,
        },
      };

  factory RecordingProcessingConfig.fromNativeMap(Map<String, dynamic> m) {
    Map<String, dynamic> sub(String k) => m[k] is Map ? Map<String, dynamic>.from(m[k] as Map) : <String, dynamic>{};
    bool b(dynamic v, bool def) => v is bool ? v : (v is num ? v != 0 : def);
    double d(dynamic v, double def) => v is num ? v.toDouble() : def;
    final g = sub('gain');
    final dn = sub('denoise');
    final eq = sub('eq');
    final rv = sub('reverb');
    return RecordingProcessingConfig(
      totalEnabled: b(m['totalEnabled'], true),
      saveProcessed: b(m['saveProcessed'], false),
      gainEnabled: b(g['enabled'], false),
      gainDb: d(g['db'], 0.0),
      denoiseEnabled: b(dn['enabled'], false),
      denoiseLevel: (dn['level'] is num ? (dn['level'] as num).toInt() : 1).clamp(1, 3),
      noiseFloorDb: dn['noiseFloorDb'] is num ? (dn['noiseFloorDb'] as num).toDouble() : null,
      eqEnabled: b(eq['enabled'], false),
      eqHighpassHz: d(eq['highpassHz'], 80.0),
      eqLowShelfHz: d(eq['lowShelfHz'], 200.0),
      eqLowShelfDb: d(eq['lowShelfDb'], 0.0),
      eqHighShelfHz: d(eq['highShelfHz'], 6000.0),
      eqHighShelfDb: d(eq['highShelfDb'], 0.0),
      reverbEnabled: b(rv['enabled'], false),
      reverbMix: d(rv['mix'], 0.18),
      reverbDecayMs: d(rv['decayMs'], 800.0),
      reverbPredelayMs: d(rv['predelayMs'], 15.0),
      reverbSize: d(rv['size'], 0.5),
    );
  }

  Map<String, dynamic> toJson() => toNativeMap();
  factory RecordingProcessingConfig.fromJson(Map<String, dynamic> m) => RecordingProcessingConfig.fromNativeMap(m);

  String get summaryLine {
    if (!effective) return totalEnabled ? '全部旁通' : '总开关关闭';
    final parts = <String>[];
    if (gainEnabled) parts.add('增益 ${gainDb >= 0 ? '+' : ''}${gainDb.toStringAsFixed(1)} dB');
    if (denoiseEnabled) parts.add('降噪 ${denoiseLevel == 1 ? '轻' : denoiseLevel == 2 ? '中' : '强'}');
    if (eqEnabled) parts.add('EQ');
    if (reverbEnabled) parts.add('混响 ${(reverbMix * 100).round()}%');
    return parts.join(' → ');
  }
}

const Object _sentinel = Object();

/// 环境检测返回的单个模块建议。
class EnvSuggestion {
  final String key; // denoise / gain / eq / reverb
  final bool available;
  final String title;
  final String measured;
  final String reason;
  final Map<String, dynamic> raw;

  const EnvSuggestion({
    required this.key,
    required this.available,
    required this.title,
    required this.measured,
    required this.reason,
    required this.raw,
  });

  factory EnvSuggestion.fromMap(String key, dynamic raw) {
    final m = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return EnvSuggestion(
      key: key,
      available: m['available'] == true,
      title: m['title']?.toString() ?? '未检测',
      measured: m['measured']?.toString() ?? '—',
      reason: m['reason']?.toString() ?? '',
      raw: m,
    );
  }
}

class EnvProbeResult {
  final bool ok;
  final String? error;
  final String deviceLabel;
  final double capturedSec;
  final bool hasQuiet;
  final bool hasSpeech;
  final bool hasClapRegion;
  final double? quietRmsDb;
  final double? snrDb;
  final double? speechRmsDb;
  final double? peakDb;
  final double? humDb;
  final int? humHz;
  final double? lowRumblePct;
  final bool clapDetected;
  final double? rt60Ms;
  final String clapNote;
  final String disclaimer;
  final List<String> warnings;
  final Map<String, EnvSuggestion> suggestions;
  final Map<String, dynamic> raw;

  const EnvProbeResult({
    required this.ok,
    required this.error,
    required this.deviceLabel,
    required this.capturedSec,
    required this.hasQuiet,
    required this.hasSpeech,
    required this.hasClapRegion,
    required this.quietRmsDb,
    required this.snrDb,
    required this.speechRmsDb,
    required this.peakDb,
    required this.humDb,
    required this.humHz,
    required this.lowRumblePct,
    required this.clapDetected,
    required this.rt60Ms,
    required this.clapNote,
    required this.disclaimer,
    required this.warnings,
    required this.suggestions,
    required this.raw,
  });

  factory EnvProbeResult.fromMap(Map<String, dynamic> m) {
    double? d(dynamic v) => v is num ? v.toDouble() : null;
    final sg = <String, EnvSuggestion>{};
    if (m['suggestions'] is Map) {
      (m['suggestions'] as Map).forEach((k, v) {
        sg[k.toString()] = EnvSuggestion.fromMap(k.toString(), v);
      });
    }
    final w = <String>[];
    if (m['warnings'] is List) {
      for (final e in m['warnings'] as List) {
        w.add(e.toString());
      }
    }
    return EnvProbeResult(
      ok: m['ok'] == true,
      error: m['error']?.toString(),
      deviceLabel: m['deviceLabel']?.toString() ?? '',
      capturedSec: d(m['capturedSec']) ?? 0,
      hasQuiet: m['hasQuiet'] == true,
      hasSpeech: m['hasSpeech'] == true,
      hasClapRegion: m['hasClapRegion'] == true,
      quietRmsDb: d(m['quietRmsDb']),
      snrDb: d(m['snrDb']),
      speechRmsDb: d(m['speechRmsDb']),
      peakDb: d(m['peakDb']),
      humDb: d(m['humDb']),
      humHz: (m['humHz'] as num?)?.toInt(),
      lowRumblePct: d(m['lowRumblePct']),
      clapDetected: m['clapDetected'] == true,
      rt60Ms: d(m['rt60Ms']),
      clapNote: m['clapNote']?.toString() ?? '',
      disclaimer: m['disclaimer']?.toString() ?? '本结果由本机信号处理估算，仅参考。',
      warnings: w,
      suggestions: sg,
      raw: m,
    );
  }
}
