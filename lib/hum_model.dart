import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'composer_engine.dart';
import 'hum_composer_engine.dart';
import 'notation_painter.dart';

/// 哼作 V0.2 训练模型（约 58.7M 参数，d_model=768 / 12 头 / 8 层）的 Dart 侧协议层：
/// 负责把 App 的旋律音符编码成模型 token、调用 Android 原生 ONNX Runtime 做
/// 自回归生成，再把生成的 token 解码成声镜的编曲工程。
///
/// 词表与 D:\哼作\src\tokenizer.py 保持一致（479 个 token）。
/// 长曲（>16 小节）由原生侧按 16 小节分段采样后拼接（见 HumModel.kt / HumJobs）。
class HumModelEngine {
  HumModelEngine._();

  static const MethodChannel _ch = MethodChannel('chenglu/composer');
  static const String modelVersion = 'V0.2-model';
  static const int maxBarsLimit = 64;
  static const int chunkBars = 16;
  static const int eosId = 2;

  static const List<String> styleIds = <String>['pop', 'electronic', 'guofeng', 'jazz', 'orchestral', 'lofi'];
  static const List<String> moodIds = <String>['bright', 'gentle', 'hype', 'melancholy'];
  static const List<String> instrumentIds = <String>[
    'piano', 'epiano', 'bass', 'synthLead', 'pad', 'pluck', 'strings', 'drums',
    'piano_bright', 'piano_soft', 'epiano_wurli', 'harpsichord', 'organ', 'pipe_organ',
    'accordion', 'celesta', 'music_box', 'glockenspiel', 'vibraphone', 'marimba',
    'xylophone', 'strings_soft', 'solo_violin', 'solo_viola', 'solo_cello', 'double_bass',
    'pizzicato', 'harp', 'guitar_nylon', 'guitar_steel', 'guitar_elec', 'guitar_dist',
    'guitar_muted', 'ukulele', 'banjo', 'bass_finger', 'bass_synth', 'flute', 'piccolo',
    'clarinet', 'oboe', 'bassoon', 'sax_alt', 'sax_tenor', 'trumpet', 'trombone',
    'french_horn', 'tuba', 'harmonica', 'ocarina', 'dizi', 'xiao', 'shakuhachi', 'guzheng',
    'pipa', 'erhu', 'sitar', 'kalimba', 'steel_drum', 'koto', 'pan_flute', 'synth_supersaw',
    'synth_square', 'synth_tri', 'synth_sine', 'synth_fm_bell', 'synth_reese', 'synth_acid',
    'synth_choir', 'synth_arp', 'synth_brass', 'synth_glass', 'pad_warm', 'choir_aah',
    'choir_ooh', 'edrums', 'percussion',
  ];

  static const List<int> _majorScale = <int>[0, 2, 4, 5, 7, 9, 11];
  static const List<int> _minorScale = <int>[0, 2, 3, 5, 7, 8, 10];
  static const List<double> _majorProfile = <double>[6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
  static const List<double> _minorProfile = <double>[6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];
  static const List<String> _pcNames = <String>['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
  static final RegExp _unsafeName = RegExp(r'[\\/:*?"<>|]');

  static final List<String> _tokens = _buildVocabulary();
  static final Map<String, int> _tokenToId = <String, int>{
    for (var i = 0; i < _tokens.length; i++) _tokens[i]: i,
  };

  static List<String> _buildVocabulary() {
    final out = <String>[];
    out.addAll(<String>['<PAD>', '<BOS>', '<EOS>', '<SEP>', '<MELODY>', '<TRACKS>', '<BAR>', '<TRACK_END>', '<UNK>']);
    out.addAll(styleIds.map((s) => '<STYLE_$s>'));
    out.addAll(moodIds.map((m) => '<MOOD_$m>'));
    for (var b = 40; b <= 220; b++) {
      out.add('<BPM_$b>');
    }
    for (var pc = 0; pc < 12; pc++) {
      out.add('<KEY_${pc}_major>');
      out.add('<KEY_${pc}_minor>');
    }
    out.addAll(instrumentIds.map((i) => '<INST_$i>'));
    for (var i = 0; i < 5; i++) {
      out.add('<TRACK_$i>');
    }
    for (var i = 0; i < 16; i++) {
      out.add('<POS_$i>');
    }
    for (var p = 24; p <= 108; p++) {
      out.add('<P_$p>');
    }
    for (var d = 1; d <= 64; d++) {
      out.add('<D_$d>');
    }
    for (var v = 1; v <= 8; v++) {
      out.add('<V_$v>');
    }
    return out;
  }

  static int get vocabSize => _tokens.length;
  static int idOf(String token) => _tokenToId[token] ?? _tokenToId['<UNK>']!;

  /// 把界面输入的音符标准化成模型提示 token（与 Python build_prompt_tokens 一致）。
  static List<int> buildPromptIds({
    required List<ScoreNote> notes,
    required double bpm,
    required String styleId,
    required String moodId,
    int trackCount = 3,
  }) {
    if (notes.isEmpty) throw ArgumentError('没有可编配的旋律音符');
    final safeBpm = (bpm.isFinite ? bpm : 100.0).clamp(40.0, 220.0).round();
    final safeStyle = styleIds.contains(styleId) ? styleId : 'pop';
    final safeMood = moodIds.contains(moodId) ? moodId : 'bright';
    final sorted = List<ScoreNote>.from(notes)
      ..sort((a, b) {
        final c = a.start.compareTo(b.start);
        return c != 0 ? c : a.pitch.compareTo(b.pitch);
      });
    final key = _detectKey(sorted);
    // V0.2 训练数据里旋律段固定为 16 小节（音符通常集中在前几小节，后面是空小节），
    // 所以提示里的旋律段必须补齐到 16 个 <BAR>；只给 2~4 小节的短提示属于分布外，
    // 模型会提前 EOS 并丢掉伴奏轨（在桌面用真机权重验证过）。
    const bars = 16;
    final limitSteps = bars * 16;
    final byBar = List<List<Map<String, int>>>.generate(bars, (_) => <Map<String, int>>[]);
    for (final n in sorted) {
      final step = math.max(0, (n.start * 4.0).round());
      if (step >= limitSteps) continue;
      final bar = step ~/ 16;
      final pitch = n.pitch.clamp(24, 108);
      final durSteps = math.max(1, math.min(64, (n.dur * 4.0).round()));
      final velBin = math.max(1, math.min(8, (n.vel * 8.0).round()));
      byBar[bar].add(<String, int>{
        'step': step,
        'pos': step % 16,
        'pitch': pitch,
        'dur': durSteps,
        'vel': velBin,
      });
    }
    final ids = <int>[
      idOf('<BOS>'),
      idOf('<STYLE_$safeStyle>'),
      idOf('<MOOD_$safeMood>'),
      idOf('<BPM_$safeBpm>'),
      idOf('<KEY_${key.tonicPc}_${key.minor ? 'minor' : 'major'}>'),
      idOf('<MELODY>'),
    ];
    for (var b = 0; b < bars; b++) {
      ids.add(idOf('<BAR>'));
      final events = byBar[b]..sort((x, y) {
          final c = x['pos']!.compareTo(y['pos']!);
          return c != 0 ? c : x['pitch']!.compareTo(y['pitch']!);
        });
      for (final e in events) {
        ids.add(idOf('<POS_${e['pos']}>'));
        ids.add(idOf('<P_${e['pitch']}>'));
        ids.add(idOf('<D_${e['dur']}>'));
        ids.add(idOf('<V_${e['vel']}>'));
      }
    }
    ids.add(idOf('<SEP>'));
    ids.add(idOf('<TRACKS>'));
    // 前三条与 V0.1 训练分布一致；第四条用于 V0.2 最多 4 条伴奏轨的选择。
    const instMap = <String, List<String>>{
      'pop': <String>['guitar_steel', 'piano', 'bass_finger', 'drums'],
      'electronic': <String>['synthLead', 'pad', 'bass_synth', 'drums'],
      'guofeng': <String>['dizi', 'guzheng', 'bass_finger', 'drums'],
      'jazz': <String>['epiano', 'piano', 'double_bass', 'drums'],
      'orchestral': <String>['solo_violin', 'strings', 'double_bass', 'drums'],
      'lofi': <String>['epiano', 'pad_warm', 'bass_synth', 'drums'],
    };
    final insts = instMap[safeStyle] ?? instMap['pop']!;
    final count = trackCount.clamp(1, 4);
    for (var i = 0; i < count; i++) {
      ids.add(idOf('<TRACK_$i>'));
      ids.add(idOf('<INST_${insts[i % insts.length]}>'));
    }
    // V0.2 训练时轨道定义由模型自己续写：若提示停在 <INST_x>，模型会把定义补到 4 条再写正文，
    // 2/3 件伴奏时正文轨号会漂到 2/3 并被解码过滤掉，只剩 1 条伴奏轨。
    // 预填正文起始 <BAR> 把模型锚定到「写第 1 小节」，实测 1~4 件都会严格按定义写出对应轨数。
    ids.add(idOf('<BAR>'));
    return ids;
  }

  /// 调用原生模型推理并转换为声镜编曲结果；失败时抛异常，由页面决定回退规则基线。
  static Future<HumArrangement> arrange({
    required List<ScoreNote> notes,
    required double bpm,
    required String styleId,
    required String moodId,
    String title = '',
    int maxBars = 8,
    int trackCount = 3,
    int maxNewTokens = 1800,
    double temperature = 0.85,
    int topK = 50,
    double topP = 0.95,
    int seed = 42,
  }) async {
    final promptIds = buildPromptIds(notes: notes, bpm: bpm, styleId: styleId, moodId: moodId, trackCount: trackCount);
    // 界面可选择生成小节数（4/8/16/32/64 或 1~64 自定义）；哼唱旋律超过 16 小节时截断到 16。
    final targetBars = math.max(1, math.min(maxBarsLimit, math.max(maxBars, 1)));
    // 原生侧按 16 小节一段生成，maxNewTokens 为每段上限（16 小节实测约 1100~1700 token）。
    final requestTokens = maxNewTokens.clamp(256, 2400);
    final res = await _ch.invokeMethod<Map>('humModelGenerate', <String, dynamic>{
      'inputIds': promptIds,
      'maxNewTokens': requestTokens,
      'maxBars': targetBars,
      'temperature': temperature,
      'topK': topK,
      'topP': topP,
      'eosId': eosId,
      'seed': seed,
    });
    if (res == null) throw Exception('模型没有返回结果');
    if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '模型推理失败');
    final rawTokens = res['tokens'];
    if (rawTokens is! List) throw Exception('模型返回 token 格式错误');
    final ids = rawTokens.map((e) => (e as num).toInt()).toList();
    return arrangementFromTokens(
      ids: ids,
      melody: notes,
      bpm: bpm,
      styleId: styleId,
      moodId: moodId,
      title: title,
      trackCount: trackCount,
    );
  }

  /// 把模型 token（提示 + 生成）解码成声镜编曲结果；同步校验/失败时抛异常。
  static HumArrangement arrangementFromTokens({
    required List<int> ids,
    required List<ScoreNote> melody,
    required double bpm,
    required String styleId,
    required String moodId,
    String title = '',
    int trackCount = 3,
  }) =>
      _decodeAndBuild(
        ids: ids,
        melody: melody,
        bpm: bpm,
        styleId: styleId,
        moodId: moodId,
        title: title,
        trackCount: trackCount,
      );

  static HumArrangement _decodeAndBuild({
    required List<int> ids,
    required List<ScoreNote> melody,
    required double bpm,
    required String styleId,
    required String moodId,
    required String title,
    int trackCount = 3,
  }) {
    final tokens = ids.map((id) => (id >= 0 && id < _tokens.length) ? _tokens[id] : '<UNK>').toList();
    final tracksIdx = tokens.indexOf('<TRACKS>');
    if (tracksIdx < 0) throw Exception('模型输出里没有 <TRACKS> 段');
    final defs = <int, String>{};
    var pos = tracksIdx + 1;
    while (pos + 1 < tokens.length && tokens[pos].startsWith('<TRACK_') && tokens[pos + 1].startsWith('<INST_')) {
      final idx = _parseIntSuffix(tokens[pos], '<TRACK_', 0);
      final inst = tokens[pos + 1].substring('<INST_'.length, tokens[pos + 1].length - 1);
      defs[idx] = inst;
      pos += 2;
      if (pos < tokens.length && tokens[pos] == '<TRACK_END>') pos++;
    }
    final trackEvents = <int, List<Map<String, int>>>{};
    var bar = -1;
    var maxBar = -1;
    var curTrack = -1;
    final pending = <String, int>{};
    for (; pos < tokens.length; pos++) {
      final t = tokens[pos];
      if (t == '<EOS>') break;
      if (t == '<BAR>') {
        bar++;
        if (bar > maxBar) maxBar = bar;
        curTrack = -1;
        pending.clear();
        continue;
      }
      if (bar < 0) continue;
      if (t.startsWith('<TRACK_')) {
        final idx = _parseIntSuffix(t, '<TRACK_', -1);
        if (idx >= 0 && pos + 1 < tokens.length && tokens[pos + 1].startsWith('<INST_')) {
          // 模型在正文里又补写了轨道定义：视为新的轨道定义（更新乐器并切到该轨），不要把它当噪音丢掉。
          final inst = tokens[pos + 1].substring('<INST_'.length, tokens[pos + 1].length - 1);
          defs[idx] = inst;
          curTrack = idx;
          pending.clear();
          pos++;
          continue;
        }
        curTrack = idx;
        pending.clear();
        continue;
      }
      if (t == '<TRACK_END>') {
        curTrack = -1;
        pending.clear();
        continue;
      }
      if (curTrack < 0) continue;
      if (t.startsWith('<POS_')) {
        pending['pos'] = _parseIntSuffix(t, '<POS_', 0);
      } else if (t.startsWith('<P_')) {
        pending['pitch'] = _parseIntSuffix(t, '<P_', 60);
      } else if (t.startsWith('<D_')) {
        pending['dur'] = _parseIntSuffix(t, '<D_', 1);
      } else if (t.startsWith('<V_')) {
        pending['vel'] = _parseIntSuffix(t, '<V_', 6);
        if (pending.containsKey('pos') && pending.containsKey('pitch') && pending.containsKey('dur')) {
          trackEvents.putIfAbsent(curTrack, () => <Map<String, int>>[]).add(<String, int>{
            'step': bar * 16 + pending['pos']!,
            'dur': math.max(1, math.min(64, pending['dur']!)),
            'pitch': math.max(24, math.min(108, pending['pitch']!)),
            'vel': math.max(1, math.min(8, pending['vel']!)),
          });
        }
        pending.clear();
      }
    }

    final safeBpm = (bpm.isFinite ? bpm : 100.0).clamp(40.0, 220.0).toDouble();
    // 原始哼唱旋律完整保留，模型生成的音轨作为伴奏追加在后面。
    var originalBars = 1;
    for (final n in melody) {
      final end = n.start + math.max(0.08, n.dur);
      originalBars = math.max(originalBars, (end / 4.0 - 1e-9).ceil());
    }
    final modelBars = math.max(1, maxBar + 1);
    final bars = math.max(1, math.min(maxBarsLimit, math.max(originalBars, modelBars)));
    final limitSteps = bars * 16;

    final style = humStyleOf(styleIds.contains(styleId) ? styleId : 'pop');
    final mood = humMoodOf(moodIds.contains(moodId) ? moodId : 'bright');
    final key = _detectKey(melody);

    final melodyNotes = <Map<String, dynamic>>[];
    for (final n in melody) {
      final s = n.start.isFinite ? math.max(0.0, n.start) : 0.0;
      final d = n.dur.isFinite ? math.max(0.08, n.dur) : 0.25;
      final p = n.pitch.clamp(21, 108);
      final v = n.vel.isFinite ? n.vel.clamp(0.15, 1.0).toDouble() : 0.8;
      melodyNotes.add(<String, dynamic>{
        'start': _r4(s),
        'dur': _r4(d),
        'pitch': p,
        'vel': _r4(v),
      });
    }

    final tracks = <Map<String, dynamic>>[
      _makeTrack('hum_model_t0_melody', '主旋律 · 哼唱', style.melodyInstrument, 0.9, -0.1, melodyNotes),
    ];
    final desired = trackCount.clamp(1, 4);
    String safeInst(String? raw) {
      final v = raw ?? '';
      final id = instrumentIds.contains(v) ? v : 'piano';
      return composerInstrumentOf(id).id;
    }
    var streams = <Map<String, dynamic>>[];
    for (final idx in trackEvents.keys.toList()..sort()) {
      final evs = trackEvents[idx]!.where((e) => e['step']! < limitSteps).toList();
      if (evs.isEmpty) continue;
      streams.add(<String, dynamic>{'events': evs, 'inst': safeInst(defs[idx])});
    }
    if (streams.isEmpty) throw Exception('模型没有生成可用的伴奏音轨');
    // 模型漂移写多了轨道：合并回用户要求的条数，不丢音符。
    if (streams.length > desired) {
      final merged = List<Map<String, dynamic>>.generate(desired, (i) => streams[i]);
      for (var i = desired; i < streams.length; i++) {
        (merged[i % desired]['events'] as List).addAll(streams[i]['events'] as List);
      }
      streams = merged;
    }
    // 模型只出了部分轨（偶发只写 1 条，或正文轨号漂移导致剩余轨为空）时，
    // 用规则基线引擎补齐缺失声部，得到真正的多声部编配，而不是把一条轨按音高拆成假多轨。
    if (streams.length < desired) {
      _fillMissingStreamsWithRule(streams, desired, melody, bpm, styleId, moodId);
    }
    var added = 0;
    for (final st in streams) {
      final evs = st['events'] as List<Map<String, int>>;
      if (evs.isEmpty) continue;
      final info = composerInstrumentOf(st['inst'] as String);
      final notes = <Map<String, dynamic>>[];
      for (final e in evs) {
        notes.add(<String, dynamic>{
          'start': _r4(e['step']! / 4.0),
          'dur': _r4(e['dur']! / 4.0),
          'pitch': e['pitch']!,
          'vel': _r4((e['vel']! / 8.0).clamp(0.2, 1.0)),
        });
      }
      final gain = info.id == 'drums' || info.id == 'edrums' || info.id == 'percussion'
          ? 0.72
          : (info.id.contains('bass') || info.id == 'double_bass' ? 0.78 : 0.68);
      tracks.add(_makeTrack(
        'hum_model_t${added + 1}_${info.id}',
        '模型伴奏 ${added + 1}',
        info.id,
        gain,
        added.isEven ? 0.18 : -0.18,
        notes,
      ));
      added++;
    }
    if (added == 0) throw Exception('模型没有生成可用的伴奏音轨');

    final scale = key.minor ? _minorScale : _majorScale;
    final chords = <String>[];
    for (var b = 0; b < bars; b++) {
      final d = mood.progression[b % mood.progression.length] % 7;
      final root = (key.tonicPc + scale[d]) % 12;
      final third = (scale[(d + 2) % 7] - scale[d] + 12) % 12;
      chords.add('${_pcNames[root]}${third == 3 ? 'm' : ''}');
    }

    final totalBeats = bars * 4.0;
    final safeTitle = title.trim().isEmpty ? '哼作编配' : '${title.trim()} · 哼作编配';
    final project = <String, dynamic>{
      'version': 1,
      'name': safeTitle.replaceAll(_unsafeName, '-'),
      'bpm': _r4(safeBpm),
      'steps': ((totalBeats * 2).ceil()).clamp(8, maxBarsLimit * 8),
      'masterGain': 0.9,
      'hummage': <String, dynamic>{
        'version': modelVersion,
        'engine': 'model',
        'style': style.id,
        'mood': mood.id,
        'keyPc': key.tonicPc,
        'minor': key.minor,
        'bars': bars,
        'chords': chords,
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
    return HumArrangement(
      project: project,
      styleId: style.id,
      moodId: mood.id,
      bpm: safeBpm,
      keyPc: key.tonicPc,
      minor: key.minor,
      keyName: '${_pcNames[key.tonicPc % 12]} ${key.minor ? '小调' : '大调'}',
      bars: bars,
      totalBeats: totalBeats,
      chords: chords,
      tracks: summaries,
      modelVersion: modelVersion,
    );
  }

  /// 模型只生成部分伴奏轨时，用规则基线引擎补齐缺失声部。
  ///
  /// 策略：保留模型已有轨（模型优先），缺失轨从规则基线的和声/低音/琶音/鼓组里
  /// 按「乐器去重」顺序补齐，得到真正的多声部编配；规则基线不可用或仍不足时，
  /// 再退回按音高拆分（保底，避免只剩 1 条伴奏轨）。
  static void _fillMissingStreamsWithRule(
    List<Map<String, dynamic>> streams,
    int desired,
    List<ScoreNote> melody,
    double bpm,
    String styleId,
    String moodId,
  ) {
    try {
      final rule = HumComposerEngine.arrange(notes: melody, bpm: bpm, styleId: styleId, moodId: moodId);
      final ruleTracks = (rule.project['tracks'] as List? ?? const <dynamic>[])
          .skip(1) // 跳过规则基线的主旋律轨（模型已保留自己的主旋律）
          .whereType<Map<String, dynamic>>()
          .toList();
      final used = <String>{for (final s in streams) s['inst'] as String};
      for (final rt in ruleTracks) {
        if (streams.length >= desired) break;
        final rawInst = rt['instrument']?.toString() ?? '';
        final inst = composerInstrumentOf(instrumentIds.contains(rawInst) ? rawInst : 'piano').id;
        if (used.contains(inst)) continue; // 与模型已有轨乐器重复则跳过
        final notes = (rt['notes'] as List? ?? const <dynamic>[]).whereType<Map<String, dynamic>>().toList();
        if (notes.isEmpty) continue;
        final evs = <Map<String, int>>[];
        for (final n in notes) {
          final start = (n['start'] as num?)?.toDouble() ?? 0.0;
          final dur = (n['dur'] as num?)?.toDouble() ?? 0.0;
          final pitch = (n['pitch'] as num?)?.toInt() ?? 60;
          final vel = (n['vel'] as num?)?.toDouble() ?? 0.8;
          if (dur < 0.06) continue;
          evs.add(<String, int>{
            'step': math.max(0, (start * 4.0).round()),
            'dur': math.max(1, math.min(64, (dur * 4.0).round())),
            'pitch': pitch.clamp(24, 108),
            'vel': math.max(1, math.min(8, (vel * 8.0).round())),
          });
        }
        if (evs.isEmpty) continue;
        streams.add(<String, dynamic>{'events': evs, 'inst': inst});
        used.add(inst);
      }
    } catch (_) {
      // 规则基线不可用：交给下方的拆轨保底处理。
    }

    // 规则基线仍不足时，退回按音高拆分（保底，避免只剩 1 条伴奏轨）。
    const splitPool = <String>['bass_finger', 'piano', 'guitar_steel', 'epiano', 'pad', 'strings', 'double_bass'];
    var guardSplit = 0;
    while (streams.length < desired && guardSplit < 4) {
      guardSplit++;
      var bi = 0;
      for (var i = 1; i < streams.length; i++) {
        if ((streams[i]['events'] as List).length > (streams[bi]['events'] as List).length) bi = i;
      }
      final evs = streams[bi]['events'] as List<Map<String, int>>;
      if (evs.length < 2) break;
      final sorted = List<Map<String, int>>.from(evs)..sort((a, b) => a['pitch']!.compareTo(b['pitch']!));
      final mid = sorted.length ~/ 2;
      final low = sorted.sublist(0, mid);
      final high = sorted.sublist(mid);
      final used = streams.map((s) => s['inst'] as String).toSet();
      final avgLow = low.fold<int>(0, (a, e) => a + e['pitch']!) / low.length;
      String pick(bool wantBass) {
        final ordered = wantBass ? const ['bass_finger', 'double_bass', 'bass_synth', ...splitPool] : splitPool;
        for (final id in ordered) {
          if (!instrumentIds.contains(id)) continue;
          final cid = composerInstrumentOf(id).id;
          if (!used.contains(cid)) return cid;
        }
        return wantBass ? 'bass_finger' : 'piano';
      }
      final lowInst = pick(avgLow < 55);
      final highInst = pick(false);
      streams[bi] = <String, dynamic>{'events': high, 'inst': highInst};
      streams.add(<String, dynamic>{'events': low, 'inst': lowInst});
    }
  }

  static Map<String, dynamic> _makeTrack(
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

  static double _r4(double v) => (v * 10000).round() / 10000.0;

  static int _parseIntSuffix(String token, String prefix, int fallback) {
    if (!token.startsWith(prefix) || !token.endsWith('>')) return fallback;
    return int.tryParse(token.substring(prefix.length, token.length - 1)) ?? fallback;
  }

  static _ModelKey _detectKey(List<ScoreNote> notes) {
    final hist = List<double>.filled(12, 0.0);
    for (final n in notes) {
      final pc = ((n.pitch % 12) + 12) % 12;
      hist[pc] += math.max(0.25, n.dur);
    }
    final total = hist.fold<double>(0.0, (a, b) => a + b);
    if (total < 1e-6) return const _ModelKey(0, false);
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
    return _ModelKey(bestPc, bestMinor);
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

class _ModelKey {
  final int tonicPc;
  final bool minor;
  const _ModelKey(this.tonicPc, this.minor);
}