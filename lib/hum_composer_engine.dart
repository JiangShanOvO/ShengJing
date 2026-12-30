import 'dart:math' as math;

import 'composer_engine.dart';
import 'notation_painter.dart';

/// 哼作 V0.1 的风格预设：哼唱旋律进来后，用同一套音色库自动铺和弦、低音、琶音与鼓。
class HumStyleOption {
  final String id;
  final String name;
  final String desc;
  final String melodyInstrument;
  final String harmonyInstrument;
  final String bassInstrument;
  final String arpInstrument;
  final String drumInstrument;
  final String drumMode;

  const HumStyleOption({
    required this.id,
    required this.name,
    required this.desc,
    required this.melodyInstrument,
    required this.harmonyInstrument,
    required this.bassInstrument,
    required this.arpInstrument,
    required this.drumInstrument,
    required this.drumMode,
  });
}

const List<HumStyleOption> kHumStyles = <HumStyleOption>[
  HumStyleOption(
    id: 'pop',
    name: '流行乐队',
    desc: '明亮钢琴主旋律 · 木吉他和弦 · 指弹贝斯 · 鼓组',
    melodyInstrument: 'piano_bright',
    harmonyInstrument: 'guitar_steel',
    bassInstrument: 'bass_finger',
    arpInstrument: 'pluck',
    drumInstrument: 'drums',
    drumMode: 'kit',
  ),
  HumStyleOption(
    id: 'electronic',
    name: '电子',
    desc: '合成主音 · 铺底 · 合成贝斯 · 合成琶音 · 电子鼓',
    melodyInstrument: 'synthLead',
    harmonyInstrument: 'pad',
    bassInstrument: 'bass_synth',
    arpInstrument: 'synth_arp',
    drumInstrument: 'edrums',
    drumMode: 'dance',
  ),
  HumStyleOption(
    id: 'guofeng',
    name: '古风',
    desc: '竹笛主旋律 · 古筝和弦 · 琵琶琶音 · 弦乐铺底',
    melodyInstrument: 'dizi',
    harmonyInstrument: 'guzheng',
    bassInstrument: 'double_bass',
    arpInstrument: 'pipa',
    drumInstrument: 'percussion',
    drumMode: 'percussion',
  ),
  HumStyleOption(
    id: 'jazz',
    name: '爵士',
    desc: '中音萨克斯主旋律 · 电钢琴和弦 · 行走贝斯 · 摇摆鼓',
    melodyInstrument: 'sax_alt',
    harmonyInstrument: 'epiano',
    bassInstrument: 'bass_finger',
    arpInstrument: 'vibraphone',
    drumInstrument: 'drums',
    drumMode: 'jazz',
  ),
  HumStyleOption(
    id: 'orchestral',
    name: '管弦',
    desc: '小提琴主旋律 · 弦乐组合奏 · 低音提琴 · 竖琴琶音',
    melodyInstrument: 'solo_violin',
    harmonyInstrument: 'strings',
    bassInstrument: 'double_bass',
    arpInstrument: 'harp',
    drumInstrument: 'percussion',
    drumMode: 'orchestral',
  ),
  HumStyleOption(
    id: 'lofi',
    name: '低保真',
    desc: '电钢琴主旋律 · 温暖铺底 · 柔和贝斯 · 复古鼓机',
    melodyInstrument: 'epiano',
    harmonyInstrument: 'pad_warm',
    bassInstrument: 'bass',
    arpInstrument: 'vibraphone',
    drumInstrument: 'edrums',
    drumMode: 'lofi',
  ),
];

/// 哼作 V0.1 的情绪预设：控制速度感、力度、伴奏密度与和弦走向。
class HumMoodOption {
  final String id;
  final String name;
  final String desc;
  final double energy;
  final double velScale;
  final List<int> progression;

  const HumMoodOption({
    required this.id,
    required this.name,
    required this.desc,
    required this.energy,
    required this.velScale,
    required this.progression,
  });
}

const List<HumMoodOption> kHumMoods = <HumMoodOption>[
  HumMoodOption(
    id: 'bright',
    name: '明亮',
    desc: '轻快通透 · I–V–vi–IV',
    energy: 0.82,
    velScale: 0.88,
    progression: <int>[0, 4, 5, 3],
  ),
  HumMoodOption(
    id: 'gentle',
    name: '温柔',
    desc: '舒缓留白 · I–vi–IV–V',
    energy: 0.48,
    velScale: 0.68,
    progression: <int>[0, 5, 3, 4],
  ),
  HumMoodOption(
    id: 'hype',
    name: '热血',
    desc: '驱动推进 · vi–IV–I–V',
    energy: 1.0,
    velScale: 1.0,
    progression: <int>[5, 3, 0, 4],
  ),
  HumMoodOption(
    id: 'melancholy',
    name: '忧郁',
    desc: '内收缓慢 · vi–IV–V–I',
    energy: 0.38,
    velScale: 0.58,
    progression: <int>[5, 3, 4, 0],
  ),
];

HumStyleOption humStyleOf(String id) =>
    kHumStyles.firstWhere((s) => s.id == id, orElse: () => kHumStyles.first);

HumMoodOption humMoodOf(String id) =>
    kHumMoods.firstWhere((m) => m.id == id, orElse: () => kHumMoods.first);

class HumTrackSummary {
  final String name;
  final String instrumentId;
  final String instrumentName;
  final int noteCount;
  final double gain;

  const HumTrackSummary({
    required this.name,
    required this.instrumentId,
    required this.instrumentName,
    required this.noteCount,
    required this.gain,
  });
}

/// 一次哼作编配的完整结果：可直接保存为编曲工程、导出 MIDI 或调用编曲引擎试听。
class HumArrangement {
  final Map<String, dynamic> project;
  final String styleId;
  final String moodId;
  final double bpm;
  final int keyPc;
  final bool minor;
  final String keyName;
  final int bars;
  final double totalBeats;
  final List<String> chords;
  final List<HumTrackSummary> tracks;
  final String modelVersion;

  const HumArrangement({
    required this.project,
    required this.styleId,
    required this.moodId,
    required this.bpm,
    required this.keyPc,
    required this.minor,
    required this.keyName,
    required this.bars,
    required this.totalBeats,
    required this.chords,
    required this.tracks,
    required this.modelVersion,
  });

  int get noteCount => tracks.fold<int>(0, (a, t) => a + t.noteCount);

  /// 旋律轨的拍制音符，供简谱/五线谱 PDF 导出使用。
  List<ScoreNote> get melodyNotes {
    final raw = project['tracks'] is List ? (project['tracks'] as List) : const <dynamic>[];
    if (raw.isEmpty || raw.first is! Map) return <ScoreNote>[];
    final notes = (raw.first as Map)['notes'];
    if (notes is! List) return <ScoreNote>[];
    final out = <ScoreNote>[];
    for (final n in notes) {
      if (n is! Map) continue;
      out.add(ScoreNote(
        (n['start'] as num?)?.toDouble() ?? 0.0,
        (n['dur'] as num?)?.toDouble() ?? 0.5,
        (n['pitch'] as num?)?.toInt() ?? 60,
        (n['vel'] as num?)?.toDouble() ?? 0.8,
      ));
    }
    return out;
  }
}

class _KeyGuess {
  final int tonicPc;
  final bool minor;
  const _KeyGuess(this.tonicPc, this.minor);
}

class _Chord {
  final int rootPc;
  final List<int> tones;
  final String name;
  final int degree;
  const _Chord(this.rootPc, this.tones, this.name, this.degree);
}

/// 哼作 V0.1 本地编配引擎（规则基线版）。
///
/// 输入是人声转出的旋律音符（拍制）、BPM、风格与情绪，输出多轨编曲工程：
/// 主旋律保留全部原始音符（包括连续重复音），伴奏由调性检测 + 情绪和弦走向
/// 自动生成和弦、低音、琶音与鼓组。全程离线、确定性输出。
///
/// 该接口与后续训练好的 HumComposer V0.1 权重推理保持同一输入/输出结构：
/// 先替换 [arrange] 的实现即可，App 侧无需改流程。
class HumComposerEngine {
  HumComposerEngine._();

  static const String version = 'V0.1';

  static const List<int> _majorScale = <int>[0, 2, 4, 5, 7, 9, 11];
  static const List<int> _minorScale = <int>[0, 2, 3, 5, 7, 8, 10];
  static const List<double> _majorProfile = <double>[6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
  static const List<double> _minorProfile = <double>[6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];
  static const List<String> _pcNames = <String>['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

  static final RegExp _unsafeName = RegExp(r'[\\/:*?"<>|]');

  static HumArrangement arrange({
    required List<ScoreNote> notes,
    required double bpm,
    required String styleId,
    required String moodId,
    String title = '',
  }) {
    if (notes.isEmpty) throw ArgumentError('没有可编配的旋律音符');
    final style = humStyleOf(styleId);
    final mood = humMoodOf(moodId);
    final safeBpm = bpm.isFinite ? bpm.clamp(40.0, 220.0).toDouble() : 100.0;

    // 旋律完整保留（只做排序/非法值保护，不去重、不合并连续同音）。
    final melody = <ScoreNote>[];
    for (final n in notes) {
      final s = n.start.isFinite ? math.max(0.0, n.start) : 0.0;
      var d = n.dur.isFinite ? n.dur : 0.5;
      if (d < 0.08) d = 0.08;
      final p = n.pitch.clamp(21, 108);
      final v = n.vel.isFinite ? n.vel.clamp(0.15, 1.0).toDouble() : 0.8;
      melody.add(ScoreNote(s, d, p, v));
    }
    melody.sort((a, b) {
      final c = a.start.compareTo(b.start);
      if (c != 0) return c;
      return a.pitch.compareTo(b.pitch);
    });

    var maxEnd = 0.0;
    for (final n in melody) {
      final e = n.start + n.dur;
      if (e > maxEnd) maxEnd = e;
    }
    final bars = math.max(1, (maxEnd / 4.0 - 1e-9).ceil());
    final totalBeats = bars * 4.0;

    final key = _detectKey(melody);
    final scale = key.minor ? _minorScale : _majorScale;
    final chords = <_Chord>[];
    for (var b = 0; b < bars; b++) {
      final degree = mood.progression[b % mood.progression.length] % 7;
      chords.add(_buildChord(key.tonicPc, scale, degree, seventh: style.id == 'jazz'));
    }

    final melodyNotes = <Map<String, dynamic>>[];
    for (final n in melody) {
      melodyNotes.add(<String, dynamic>{
        'start': _r4(n.start),
        'dur': _r4(math.max(0.08, n.dur)),
        'pitch': n.pitch,
        'vel': _r4((n.vel * (0.78 + 0.22 * mood.velScale)).clamp(0.2, 1.0)),
      });
    }

    final harmonyNotes = <Map<String, dynamic>>[];
    final bassNotes = <Map<String, dynamic>>[];
    final arpNotes = <Map<String, dynamic>>[];
    final drumNotes = <Map<String, dynamic>>[];

    for (var b = 0; b < bars; b++) {
      final chord = chords[b];
      final barStart = b * 4.0;
      final variation = b % 4;
      _addHarmony(harmonyNotes, chord, barStart, mood, style, variation);
      _addBass(bassNotes, chord, barStart, mood, style, variation);
      _addArp(arpNotes, chord, barStart, mood, style, variation);
      _addDrums(drumNotes, barStart, mood, style, b);
    }

    final tracks = <Map<String, dynamic>>[
      _track('hum_t0_melody', '主旋律', style.melodyInstrument, 0.92, -0.12, melodyNotes),
      _track('hum_t1_harmony', '和声伴奏', style.harmonyInstrument, _harmonyGain(mood, style), 0.2, harmonyNotes),
      _track('hum_t2_bass', '低音', style.bassInstrument, _bassGain(mood), 0.0, bassNotes),
      _track('hum_t3_arp', '琶音织体', style.arpInstrument, _arpGain(mood), 0.28, arpNotes),
      _track('hum_t4_drums', '节奏鼓组', style.drumInstrument, _drumGain(mood), 0.0, drumNotes),
    ];

    final safeTitle = title.trim().isEmpty ? '哼作编配' : '${title.trim()} · 哼作编配';
    final project = <String, dynamic>{
      'version': 1,
      'name': safeTitle.replaceAll(_unsafeName, '-'),
      'bpm': _r4(safeBpm),
      'steps': ((totalBeats * 2).ceil()).clamp(8, 512),
      'masterGain': 0.9,
      'hummage': <String, dynamic>{
        'version': version,
        'style': style.id,
        'mood': mood.id,
        'keyPc': key.tonicPc,
        'minor': key.minor,
        'bars': bars,
        'chords': chords.map((c) => c.name).toList(growable: false),
      },
      'tracks': tracks,
    };

    final summaries = <HumTrackSummary>[];
    for (final t in tracks) {
      final info = composerInstrumentOf(t['instrument']?.toString() ?? 'piano');
      summaries.add(HumTrackSummary(
        name: t['name']?.toString() ?? '',
        instrumentId: info.id,
        instrumentName: info.name,
        noteCount: (t['notes'] as List).length,
        gain: (t['gain'] as num?)?.toDouble() ?? 0.8,
      ));
    }

    final keyName = '${_pcNames[key.tonicPc % 12]} ${key.minor ? '小调' : '大调'}';
    return HumArrangement(
      project: project,
      styleId: style.id,
      moodId: mood.id,
      bpm: safeBpm,
      keyPc: key.tonicPc,
      minor: key.minor,
      keyName: keyName,
      bars: bars,
      totalBeats: totalBeats,
      chords: chords.map((c) => c.name).toList(growable: false),
      tracks: summaries,
      modelVersion: version,
    );
  }

  static Map<String, dynamic> _track(
    String id,
    String name,
    String instrumentId,
    double gain,
    double pan,
    List<Map<String, dynamic>> notes,
  ) {
    final info = composerInstrumentOf(instrumentId);
    return <String, dynamic>{
      'id': id,
      'name': '$name · ${info.name}',
      'instrument': info.id,
      'gain': _r4(gain),
      'pan': _r4(pan),
      'mute': false,
      'solo': false,
      'notes': notes,
    };
  }

  static double _harmonyGain(HumMoodOption mood, HumStyleOption style) {
    var g = 0.48 + 0.12 * mood.energy;
    if (style.id == 'orchestral' || style.id == 'guofeng') g *= 0.95;
    return g.clamp(0.32, 0.7).toDouble();
  }

  static double _bassGain(HumMoodOption mood) => (0.62 + 0.16 * mood.energy).clamp(0.52, 0.84).toDouble();

  static double _arpGain(HumMoodOption mood) {
    if (mood.id == 'melancholy') return 0.34;
    if (mood.id == 'hype') return 0.52;
    return 0.42 + 0.06 * mood.energy;
  }

  static double _drumGain(HumMoodOption mood) {
    if (mood.id == 'gentle') return 0.46;
    if (mood.id == 'melancholy') return 0.4;
    if (mood.id == 'hype') return 0.8;
    return 0.64;
  }

  static double _r4(double v) => (v * 10000).round() / 10000.0;

  static int _clampPitch(int p) => p.clamp(24, 108);

  static void _addNote(List<Map<String, dynamic>> out, double start, double dur, int pitch, double vel) {
    out.add(<String, dynamic>{
      'start': _r4(start),
      'dur': _r4(math.max(0.06, dur)),
      'pitch': _clampPitch(pitch),
      'vel': _r4(vel.clamp(0.12, 1.0)),
    });
  }

  static void _addHarmony(
    List<Map<String, dynamic>> out,
    _Chord chord,
    double barStart,
    HumMoodOption mood,
    HumStyleOption style,
    int variation,
  ) {
    // 和弦排列在 C3–C5 之间，避免盖住主旋律。
    final base = 48 + chord.rootPc;
    final pitches = <int>[base];
    final third = chord.tones.length > 1 ? (chord.tones[1] - chord.tones[0]) % 12 : 4;
    final fifth = chord.tones.length > 2 ? (chord.tones[2] - chord.tones[0]) % 12 : 7;
    pitches.add(base + (third == 0 ? 4 : third));
    pitches.add(base + (fifth == 0 ? 7 : fifth));
    if (style.id == 'jazz') {
      pitches.add(base + 10);
    } else if (style.id == 'guofeng') {
      pitches.add(base + 12);
    }

    final hits = <List<double>>[];
    switch (mood.id) {
      case 'gentle':
        hits.add(<double>[0.0, 3.85]);
        break;
      case 'melancholy':
        hits.add(<double>[0.0, 3.7]);
        if (variation == 3) hits.add(<double>[2.5, 1.35]);
        break;
      case 'hype':
        hits.add(<double>[0.0, 0.46]);
        hits.add(<double>[1.0, 0.46]);
        hits.add(<double>[2.0, 0.46]);
        hits.add(<double>[3.0, 0.46]);
        break;
      default: // bright
        hits.add(<double>[0.0, 1.85]);
        if (variation.isOdd) {
          hits.add(<double>[2.0, 1.85]);
        } else {
          hits.add(<double>[1.5, 0.9]);
          hits.add(<double>[2.75, 1.1]);
        }
    }

    for (var h = 0; h < hits.length; h++) {
      final off = hits[h][0];
      final dur = hits[h][1];
      for (var i = 0; i < pitches.length; i++) {
        final v = mood.velScale * (0.78 - i * 0.045) * (h == 0 ? 1.0 : 0.9);
        _addNote(out, barStart + off, dur, pitches[i], v);
      }
    }
  }

  static void _addBass(
    List<Map<String, dynamic>> out,
    _Chord chord,
    double barStart,
    HumMoodOption mood,
    HumStyleOption style,
    int variation,
  ) {
    final root = 36 + chord.rootPc; // E2–D#3 附近
    final fifth = root + 7;
    final octave = root + 12;

    void add(double off, double dur, int pitch, double vel) => _addNote(out, barStart + off, dur, pitch, vel * mood.velScale);

    if (style.drumMode == 'jazz') {
      // 简化行走贝斯：根音 → 五音 → 根音高八度 → 三音
      final third = root + ((chord.tones.length > 1 ? (chord.tones[1] - chord.tones[0]) % 12 : 4));
      add(0.0, 0.92, root, 0.85);
      add(1.0, 0.92, fifth, 0.8);
      add(2.0, 0.92, _clampPitch(octave), 0.82);
      add(3.0, 0.92, _clampPitch(third), 0.78);
      return;
    }

    switch (mood.id) {
      case 'gentle':
        add(0.0, 3.8, root, 0.75);
        if (variation == 2) add(2.5, 1.2, fifth, 0.58);
        break;
      case 'melancholy':
        add(0.0, 3.75, root, 0.72);
        add(2.5, 1.3, fifth, 0.52);
        break;
      case 'hype':
        for (var i = 0; i < 8; i++) {
          final p = i == 5 ? octave : (i.isOdd ? root : root);
          add(i * 0.5, 0.4, p, i == 0 ? 0.9 : (i.isOdd ? 0.7 : 0.82));
        }
        break;
      default: // bright
        add(0.0, 1.75, root, 0.84);
        add(2.0, 0.9, root, 0.74);
        add(3.0, 0.85, fifth, 0.7);
        if (variation == 3) add(3.5, 0.42, octave, 0.64);
    }
  }

  static void _addArp(
    List<Map<String, dynamic>> out,
    _Chord chord,
    double barStart,
    HumMoodOption mood,
    HumStyleOption style,
    int variation,
  ) {
    final base = 55 + chord.rootPc;
    final third = chord.tones.length > 1 ? (chord.tones[1] - chord.tones[0]) % 12 : 4;
    final fifth = chord.tones.length > 2 ? (chord.tones[2] - chord.tones[0]) % 12 : 7;
    final tones = <int>[
      base,
      base + (third == 0 ? 4 : third),
      base + (fifth == 0 ? 7 : fifth),
      base + 12,
    ];

    late final double step;
    late List<int> pattern;
    late final double dur;
    late final double velBase;
    if (style.id == 'orchestral') {
      // 竖琴：整小节分解和弦，不过分密集。
      step = 0.5;
      pattern = <int>[0, 1, 2, 3, 2, 1, 2, 1];
      dur = 0.46;
      velBase = 0.58;
    } else if (mood.id == 'gentle') {
      step = 1.0;
      pattern = <int>[0, 2, 1, 2];
      dur = 0.9;
      velBase = 0.62;
    } else if (mood.id == 'hype') {
      step = 0.25;
      pattern = <int>[0, 1, 2, 3, 2, 1, 0, 1, 2, 3, 2, 1, 2, 3, 2, 1];
      dur = 0.21;
      velBase = 0.68;
    } else if (mood.id == 'melancholy') {
      step = 1.0;
      pattern = <int>[0, 1, 2, 1];
      dur = 0.92;
      velBase = 0.54;
    } else {
      step = 0.5;
      pattern = <int>[0, 1, 2, 3, 2, 1, 2, 1];
      dur = 0.43;
      velBase = 0.65;
    }
    if (style.id == 'jazz') {
      pattern = const <int>[0, 1, 2, 3, 2, 1, 2, 1];
    }

    for (var i = 0; i < pattern.length; i++) {
      final off = i * step;
      if (off >= 4.0) break;
      final accented = i % (step <= 0.25 ? 4 : 2) == 0;
      final v = mood.velScale * velBase * (accented ? 1.0 : 0.78) * ((variation == 3 && i.isOdd) ? 0.9 : 1.0);
      _addNote(out, barStart + off, math.min(dur, 4.0 - off), tones[pattern[i] % tones.length], v);
    }
  }

  static void _addDrums(
    List<Map<String, dynamic>> out,
    double barStart,
    HumMoodOption mood,
    HumStyleOption style,
    int barIndex,
  ) {
    final drumInfo = composerInstrumentOf(style.drumInstrument);
    if (!drumInfo.drum) return;
    final energy = mood.energy;
    final scale = (0.55 + 0.45 * energy) * mood.velScale;

    void hit(double off, int pitch, double vel) {
      _addNote(out, barStart + off, 0.25, pitch, vel * scale);
    }

    switch (style.drumMode) {
      case 'dance':
        // 四踩 + 反拍开镲 + 拍手。
        for (var i = 0; i < 4; i++) {
          hit(i.toDouble(), 36, 0.96);
          hit(i + 0.5, i == 3 ? 46 : 42, 0.58);
        }
        hit(1.0, 39, 0.75);
        hit(3.0, 39, 0.75);
        if (barIndex % 8 == 0) hit(0.0, 49, 0.65);
        break;
      case 'lofi':
        hit(0.0, 36, 0.86);
        hit(2.5, 36, 0.66);
        hit(1.0, 38, 0.62);
        hit(3.0, 38, 0.66);
        for (var i = 0; i < 8; i++) {
          if (i == 3 || i == 7) continue;
          hit(i * 0.5, 42, i.isEven ? 0.44 : 0.34);
        }
        hit(1.75, 37, 0.4);
        break;
      case 'jazz':
        // 摇摆感：反拍偏后一点，踩镲走 ride 节奏。
        hit(0.0, 42, 0.58);
        hit(0.67, 42, 0.4);
        hit(1.33, 42, 0.42);
        hit(2.0, 42, 0.55);
        hit(2.67, 42, 0.4);
        hit(3.33, 42, 0.42);
        hit(0.0, 36, 0.62);
        hit(2.67, 36, 0.58);
        hit(1.33, 38, 0.5);
        hit(3.33, 38, 0.52);
        break;
      case 'percussion':
        // 古风 / 管弦：用打击乐组做稀疏点缀。
        hit(0.0, 36, 0.72);
        hit(1.5, 38, 0.42);
        hit(2.5, 42, 0.36);
        hit(3.0, 46, 0.36);
        if (barIndex % 4 == 3) hit(3.5, 42, 0.3);
        break;
      case 'orchestral':
        hit(0.0, 36, 0.8);
        hit(2.0, 36, 0.58);
        if (barIndex % 4 == 0) hit(0.0, 49, 0.5);
        if (barIndex % 4 == 3) {
          hit(3.0, 38, 0.42);
          hit(3.5, 38, 0.36);
        }
        break;
      default: // kit
        hit(0.0, 36, 0.95);
        hit(2.0, 36, 0.82);
        if (mood.id == 'hype') {
          hit(1.5, 36, 0.72);
          hit(3.5, 36, 0.7);
        } else if (mood.id == 'gentle' || mood.id == 'melancholy') {
          hit(1.0, 37, 0.46);
          hit(3.0, 37, 0.5);
        } else {
          hit(1.0, 38, 0.8);
          hit(3.0, 38, 0.82);
        }
        for (var i = 0; i < 8; i++) {
          final off = i * 0.5;
          if (mood.id == 'gentle' || mood.id == 'melancholy') {
            if (i.isEven) hit(off, 42, 0.34);
          } else {
            hit(off, i == 7 ? 46 : 42, i.isEven ? 0.54 : 0.42);
          }
        }
        if (barIndex % 8 == 0) hit(0.0, 49, 0.62);
    }
  }

  static _Chord _buildChord(int tonicPc, List<int> scale, int degree, {bool seventh = false}) {
    int semitone(int deg) => scale[deg % 7] + 12 * (deg ~/ 7);
    final rootRel = semitone(degree);
    final thirdRel = semitone(degree + 2);
    final fifthRel = semitone(degree + 4);
    final rootPc = (tonicPc + rootRel) % 12;
    final thirdPc = (tonicPc + thirdRel) % 12;
    final fifthPc = (tonicPc + fifthRel) % 12;
    final thirdInterval = (thirdPc - rootPc + 12) % 12;
    final fifthInterval = (fifthPc - rootPc + 12) % 12;
    var suffix = thirdInterval == 4 ? '' : 'm';
    if (fifthInterval == 6) suffix = 'dim';
    if (fifthInterval == 8) suffix = 'aug';
    if (seventh && suffix.isEmpty) suffix = '7';
    final tones = <int>[rootPc, thirdPc, fifthPc];
    if (seventh) {
      // 属七 / 小七都落在根音上方 10 或 11 个半音，这里统一加小七度，听感更稳。
      tones.add((rootPc + 10) % 12);
    }
    return _Chord(rootPc, tones, '${_pcNames[rootPc % 12]}$suffix', degree);
  }

  static _KeyGuess _detectKey(List<ScoreNote> notes) {
    final hist = List<double>.filled(12, 0.0);
    for (final n in notes) {
      final pc = ((n.pitch % 12) + 12) % 12;
      hist[pc] += math.max(0.25, n.dur);
    }
    var bestScore = -1e9;
    var bestPc = 0;
    var bestMinor = false;
    for (var tonic = 0; tonic < 12; tonic++) {
      for (final minor in const <bool>[false, true]) {
        final profile = minor ? _minorProfile : _majorProfile;
        final rotated = List<double>.generate(12, (i) => profile[(i - tonic + 12) % 12]);
        final score = _pearson(hist, rotated);
        if (score > bestScore) {
          bestScore = score;
          bestPc = tonic;
          bestMinor = minor;
        }
      }
    }
    // 旋律音符太少或完全无音高差异时，回归 C 大调的稳定基线。
    final total = hist.fold<double>(0, (a, b) => a + b);
    if (total < 1e-6) return const _KeyGuess(0, false);
    return _KeyGuess(bestPc, bestMinor);
  }

  static double _pearson(List<double> a, List<double> b) {
    var ma = 0.0, mb = 0.0;
    for (var i = 0; i < a.length; i++) {
      ma += a[i];
      mb += b[i];
    }
    ma /= a.length;
    mb /= b.length;
    var num = 0.0, da = 0.0, db = 0.0;
    for (var i = 0; i < a.length; i++) {
      final x = a[i] - ma;
      final y = b[i] - mb;
      num += x * y;
      da += x * x;
      db += y * y;
    }
    final den = math.sqrt(da * db);
    return den <= 1e-12 ? 0.0 : num / den;
  }
}
