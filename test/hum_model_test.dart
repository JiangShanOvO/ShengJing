import 'package:flutter_test/flutter_test.dart';
import 'package:chenglu_recorder/hum_model.dart';
import 'package:chenglu_recorder/notation_painter.dart';

void main() {
  test('V0.2 vocabulary and prompt ids pad melody section to 16 bars', () {
    expect(HumModelEngine.vocabSize, 479);
    expect(HumModelEngine.modelVersion, 'V0.2-model');
    expect(HumModelEngine.maxBarsLimit, 64);
    const pitches = <int>[60, 62, 64, 67, 65, 64, 62, 60, 64, 67, 72, 67, 65, 64, 62, 60];
    final notes = <ScoreNote>[];
    for (var i = 0; i < pitches.length; i++) {
      // Python 默认样例：step = i*2（16 分音符网格），dur = 2，vel = 6。
      notes.add(ScoreNote(i * 0.5, 0.5, pitches[i], 6 / 8));
    }
    final ids = HumModelEngine.buildPromptIds(
      notes: notes,
      bpm: 100,
      styleId: 'pop',
      moodId: 'bright',
    );
    expect(ids, const <int>[
      1, 9, 15, 79, 200, 4, 6,
      306, 358, 408, 476,
      308, 360, 408, 476,
      310, 362, 408, 476,
      312, 365, 408, 476,
      314, 363, 408, 476,
      316, 362, 408, 476,
      318, 360, 408, 476,
      320, 358, 408, 476,
      6,
      306, 362, 408, 476,
      308, 365, 408, 476,
      310, 370, 408, 476,
      312, 365, 408, 476,
      314, 363, 408, 476,
      316, 362, 408, 476,
      318, 360, 408, 476,
      320, 358, 408, 476,
      // V0.2：旋律段补齐到 16 个 <BAR>（后 14 个为空小节），与训练分布一致。
      6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
      3, 5,
      301, 253, 302, 224, 303, 259,
      // 轨道定义后预填正文起始 <BAR>，把模型锚定到第 1 小节（修复 2/3 件伴奏只出 1 轨）。
      6,
    ]);
  });

  test('V0.2 decodes 64-bar outputs and raises project steps to 512', () {
    const pitches = <int>[60, 62, 64, 67];
    final notes = <ScoreNote>[
      for (var i = 0; i < pitches.length; i++) ScoreNote(i * 0.5, 0.5, pitches[i], 0.75),
    ];
    final ids = HumModelEngine.buildPromptIds(
      notes: notes,
      bpm: 100,
      styleId: 'pop',
      moodId: 'bright',
      trackCount: 3,
    );
    final barId = HumModelEngine.idOf('<BAR>');
    final t0 = HumModelEngine.idOf('<TRACK_0>');
    final end = HumModelEngine.idOf('<TRACK_END>');
    final pos = HumModelEngine.idOf('<POS_0>');
    final pitch = HumModelEngine.idOf('<P_60>');
    final dur = HumModelEngine.idOf('<D_4>');
    final vel = HumModelEngine.idOf('<V_6>');
    final out = <int>[...ids];
    for (var b = 0; b < 64; b++) {
      out.addAll(<int>[t0, pos, pitch, dur, vel, end]);
      if (b < 63) out.add(barId);
    }
    final r = HumModelEngine.arrangementFromTokens(
      ids: out,
      melody: notes,
      bpm: 100,
      styleId: 'pop',
      moodId: 'bright',
      trackCount: 1,
    );
    expect(r.bars, 64);
    expect(r.modelVersion, 'V0.2-model');
    expect(r.project['steps'], 512);
    expect(r.tracks.length, 2); // 主旋律 + 1 条模型伴奏
    expect(r.tracks[1].noteCount, 64);
  });

  test('V0.2 clamps over-long bars to 64', () {
    final notes = <ScoreNote>[ScoreNote(0, 0.5, 60, 0.75)];
    final ids = HumModelEngine.buildPromptIds(notes: notes, bpm: 100, styleId: 'pop', moodId: 'bright');
    final barId = HumModelEngine.idOf('<BAR>');
    final t0 = HumModelEngine.idOf('<TRACK_0>');
    final end = HumModelEngine.idOf('<TRACK_END>');
    final out = <int>[...ids];
    for (var b = 0; b < 80; b++) {
      out.addAll(<int>[t0, HumModelEngine.idOf('<POS_0>'), HumModelEngine.idOf('<P_60>'), HumModelEngine.idOf('<D_4>'), HumModelEngine.idOf('<V_6>'), end]);
      if (b < 79) out.add(barId);
    }
    final r = HumModelEngine.arrangementFromTokens(ids: out, melody: notes, bpm: 100, styleId: 'pop', moodId: 'bright', trackCount: 1);
    expect(r.bars, 64);
    expect(r.project['steps'], 512);
    expect(r.tracks[1].noteCount, 64);
  });

  test('V0.2 decodes all 3 accompaniment tracks (2/3-track regression)', () {
    final notes = <ScoreNote>[
      for (var i = 0; i < 8; i++) ScoreNote(i * 0.5, 0.5, 60 + i, 0.75),
    ];
    final ids = HumModelEngine.buildPromptIds(
      notes: notes,
      bpm: 100,
      styleId: 'pop',
      moodId: 'bright',
      trackCount: 3,
    );
    final barId = HumModelEngine.idOf('<BAR>');
    final end = HumModelEngine.idOf('<TRACK_END>');
    final pos = HumModelEngine.idOf('<POS_0>');
    final pitch = HumModelEngine.idOf('<P_60>');
    final dur = HumModelEngine.idOf('<D_4>');
    final vel = HumModelEngine.idOf('<V_6>');
    final out = <int>[...ids];
    for (var b = 0; b < 24; b++) {
      for (var t = 0; t < 3; t++) {
        out.addAll(<int>[HumModelEngine.idOf('<TRACK_$t>'), pos, pitch + t, dur, vel, end]);
      }
      if (b < 23) out.add(barId);
    }
    final r = HumModelEngine.arrangementFromTokens(
      ids: out,
      melody: notes,
      bpm: 100,
      styleId: 'pop',
      moodId: 'bright',
      trackCount: 3,
    );
    expect(r.bars, 24);
    expect(r.tracks.length, 4); // 主旋律 + 3 条伴奏
    expect(r.tracks[1].noteCount, 24);
    expect(r.tracks[2].noteCount, 24);
    expect(r.tracks[3].noteCount, 24);
  });
}
