import 'dart:convert';

import 'package:chenglu_recorder/hum_composer_engine.dart';
import 'package:chenglu_recorder/midi_file.dart';
import 'package:chenglu_recorder/notation_painter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HumComposerEngine V0.1', () {
    test('连续两个同音在编配结果中仍是两个独立音符', () {
      final notes = <ScoreNote>[
        ScoreNote(0, 1, 64, 0.8),
        ScoreNote(1, 1, 64, 0.8),
        ScoreNote(2, 1, 67, 0.8),
      ];
      final r = HumComposerEngine.arrange(notes: notes, bpm: 100, styleId: 'pop', moodId: 'bright');
      final melody = ((r.project['tracks'] as List).first as Map)['notes'] as List;
      final mi = melody.where((n) => (n as Map)['pitch'] == 64).toList();
      expect(mi.length, 2);
      expect((mi[0] as Map)['start'], 0);
      expect((mi[1] as Map)['start'], 1);
    });

    test('所有曲风与情绪都能生成完整五轨工程，并可导出有效 MIDI', () {
      final notes = <ScoreNote>[
        ScoreNote(0, 1, 60, 0.8),
        ScoreNote(1, 0.5, 62, 0.75),
        ScoreNote(1.5, 0.5, 64, 0.75),
        ScoreNote(2, 1, 67, 0.8),
        ScoreNote(3, 0.5, 65, 0.7),
        ScoreNote(3.5, 0.5, 64, 0.7),
      ];
      for (final s in kHumStyles) {
        for (final m in kHumMoods) {
          final r = HumComposerEngine.arrange(notes: notes, bpm: 110, styleId: s.id, moodId: m.id, title: '测试');
          expect(r.tracks.length, 5, reason: '${s.id}/${m.id} 应为五轨');
          expect(r.bars, 1);
          expect(r.chords.length, 1);
          expect(r.modelVersion, 'V0.1');
          final tracks = r.project['tracks'] as List;
          for (final t in tracks) {
            final tm = t as Map;
            final ns = tm['notes'] as List;
            expect(ns, isNotEmpty, reason: '${s.id}/${m.id} 的 ${tm['name']} 不应为空');
            for (final raw in ns) {
              final n = raw as Map;
              final pitch = n['pitch'] as int;
              final start = n['start'] as double;
              final dur = n['dur'] as double;
              expect(pitch, inInclusiveRange(21, 108));
              expect(start, greaterThanOrEqualTo(0));
              expect(dur, greaterThan(0));
            }
          }
          int countOf(int index) => ((tracks[index] as Map)['notes'] as List).length;
          expect(countOf(0), notes.length, reason: '旋律轨应完整保留所有输入音符');
          expect(r.noteCount, greaterThan(notes.length));
          // 工程可被 JSON 序列化（保存为编曲工程的前提）
          final encoded = jsonEncode(r.project);
          expect(encoded.length, greaterThan(20));
          // 标准 MIDI 可写出并读回
          final bytes = composerToMidiBytes(r.project);
          expect(String.fromCharCodes(bytes.sublist(0, 4)), 'MThd');
          final parsed = midiBytesToComposer(bytes);
          expect(parsed, isNotNull);
          expect((parsed!['tracks'] as List).length, 5);
        }
      }
    });

    test('调性检测与情绪会改变编配织体', () {
      final notes = <ScoreNote>[
        ScoreNote(0, 1, 60, 0.8),
        ScoreNote(1, 1, 64, 0.8),
        ScoreNote(2, 1, 67, 0.8),
        ScoreNote(3, 1, 72, 0.8),
      ];
      final bright = HumComposerEngine.arrange(notes: notes, bpm: 100, styleId: 'pop', moodId: 'bright');
      final gentle = HumComposerEngine.arrange(notes: notes, bpm: 100, styleId: 'pop', moodId: 'gentle');
      final hype = HumComposerEngine.arrange(notes: notes, bpm: 100, styleId: 'electronic', moodId: 'hype');
      expect(bright.keyPc, 0);
      expect(bright.minor, false);
      expect(bright.keyName, 'C 大调');
      expect(bright.chords.first, 'C');
      int countOf(HumArrangement r, int i) => ((r.project['tracks'] as List)[i] as Map)['notes'].length as int;
      expect(countOf(hype, 3), greaterThan(countOf(gentle, 3)));
      expect(countOf(bright, 1), greaterThan(countOf(gentle, 1)));
      final names = (hype.project['tracks'] as List).map((t) => (t as Map)['instrument']).toList();
      expect(names, containsAll(<String>['synthLead', 'pad', 'bass_synth', 'synth_arp', 'edrums']));
    });

    test('空旋律会抛出可识别错误', () {
      expect(
        () => HumComposerEngine.arrange(notes: const <ScoreNote>[], bpm: 100, styleId: 'pop', moodId: 'bright'),
        throwsArgumentError,
      );
    });
  });
}