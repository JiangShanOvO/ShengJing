import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chenglu_recorder/composer_engine.dart';
import 'package:chenglu_recorder/midi_file.dart';

Map<String, dynamic> _demo() => <String, dynamic>{
      'name': 'midi unit',
      'bpm': 120.0,
      'steps': 16,
      'masterGain': 0.9,
      'tracks': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 't1',
          'name': 'Piano 1',
          'instrument': 'piano',
          'gain': 0.85,
          'pan': 0.0,
          'mute': false,
          'solo': false,
          'notes': <Map<String, dynamic>>[
            <String, dynamic>{'start': 0.0, 'dur': 1.0, 'pitch': 60, 'vel': 0.9},
            <String, dynamic>{'start': 2.0, 'dur': 0.5, 'pitch': 67, 'vel': 0.8},
          ],
        },
        <String, dynamic>{
          'id': 't2',
          'name': 'Drums 2',
          'instrument': 'drums',
          'gain': 0.9,
          'pan': 0.0,
          'mute': false,
          'solo': false,
          'notes': <Map<String, dynamic>>[
            <String, dynamic>{'start': 0.0, 'dur': 0.5, 'pitch': 36, 'vel': 0.95},
            <String, dynamic>{'start': 1.0, 'dur': 0.5, 'pitch': 38, 'vel': 0.8},
          ],
        },
      ],
    };

void main() {
  test('composer -> MIDI -> composer roundtrip keeps tracks, notes, pitch, dur and bpm', () {
    final bytes = composerToMidiBytes(_demo());
    // 'MThd'
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'MThd');
    expect(midiBpmOf(bytes), closeTo(120.0, 0.05));
    final back = midiBytesToComposer(bytes, name: 'roundtrip');
    expect(back, isNotNull);
    final tracks = back!['tracks'] as List;
    expect(tracks.length, 2);
    final t0 = Map<String, dynamic>.from(tracks[0] as Map);
    final notes0 = t0['notes'] as List;
    expect(notes0.length, 2);
    expect((notes0[0]['pitch'] as int), 60);
    expect((notes0[0]['start'] as num).toDouble(), closeTo(0.0, 0.01));
    expect((notes0[0]['dur'] as num).toDouble(), closeTo(1.0, 0.01));
    expect((notes0[1]['pitch'] as int), 67);
    expect((notes0[1]['start'] as num).toDouble(), closeTo(2.0, 0.01));
    // 第 2 轨是鼓：通道 9，解析后应识别为鼓组乐器
    final t1 = Map<String, dynamic>.from(tracks[1] as Map);
    expect(composerInstrumentOf(t1['instrument'].toString()).drum, isTrue);
    expect((t1['notes'] as List).length, 2);
    expect(((back['bpm'] as num).toDouble()), closeTo(120.0, 0.5));
    expect((back['steps'] as int) >= 8, isTrue);
  });

  test('midiBytesToComposer rejects non-MIDI data', () {
    expect(midiBytesToComposer(Uint8List.fromList(List<int>.filled(32, 7))), isNull);
  });

  test('format 0 single-track MIDI is parsed too', () {
    // 手工构造一个 format 0 的极简 MIDI：tempo 120，一个 C4 在 0 拍处 1 拍长
    // MThd: format 0, 1 track, 480 tpq
    final midi = <int>[
      0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x01, 0xE0,
      // MTrk
      0x4D, 0x54, 0x72, 0x6B,
      // len placeholder
      0x00, 0x00, 0x00, 0x00,
      // 0: tempo 500000us (120bpm)
      0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,
      // 0: program 0
      0x00, 0xC0, 0x00,
      // 0: note on 60 vel 100
      0x00, 0x90, 0x3C, 0x64,
      // 480: note off
      0x83, 0x60, 0x80, 0x3C, 0x00,
      // end of track
      0x00, 0xFF, 0x2F, 0x00,
    ];
    final bodyLen = midi.length - 22;
    midi[18] = (bodyLen >> 24) & 0xFF;
    midi[19] = (bodyLen >> 16) & 0xFF;
    midi[20] = (bodyLen >> 8) & 0xFF;
    midi[21] = bodyLen & 0xFF;
    final p = midiBytesToComposer(Uint8List.fromList(midi), name: 'fmt0');
    expect(p, isNotNull);
    final tracks = p!['tracks'] as List;
    expect(tracks.length, 1);
    final notes = (tracks[0] as Map)['notes'] as List;
    expect(notes.length, 1);
    expect((notes[0]['pitch'] as int), 60);
    expect((notes[0]['dur'] as num).toDouble(), closeTo(1.0, 0.01));
    expect(((p['bpm'] as num).toDouble()), closeTo(120.0, 0.1));
  });

  test('quantize snaps note edges to grid and trims same-pitch collisions', () {
    final track = <String, dynamic>{
      'notes': <Map<String, dynamic>>[
        <String, dynamic>{'start': 0.13, 'dur': 0.40, 'pitch': 60, 'vel': 0.8}, // → 0.25 .. 0.5? end 0.53 → 0.5 → dur .25
        <String, dynamic>{'start': 0.47, 'dur': 0.30, 'pitch': 60, 'vel': 0.8}, // → 0.5 .. 0.75
        <String, dynamic>{'start': 1.01, 'dur': 0.49, 'pitch': 62, 'vel': 0.8}, // → 1.0 .. 1.5
      ],
    };
    final changed = quantizeComposerTrack(track, grid: 0.25);
    expect(changed, greaterThan(0));
    final notes = track['notes'] as List;
    for (final n in notes) {
      final s = (n['start'] as num).toDouble();
      final e = s + (n['dur'] as num).toDouble();
      expect((s * 4 - (s * 4).round()).abs(), lessThan(1e-6));
      expect((e * 4 - (e * 4).round()).abs(), lessThan(1e-6));
    }
    // 同音高第一条被裁短，不能与第二条重叠
    final a = notes[0];
    final b = notes[1];
    final aEnd = (a['start'] as num).toDouble() + (a['dur'] as num).toDouble();
    expect(aEnd <= (b['start'] as num).toDouble() + 1e-6, isTrue);
    // 再量化一次不应再有变化
    expect(quantizeComposerTrack(track, grid: 0.25), 0);
  });

  test('humanize is deterministic with seed and stays within bounds', () {
    Map<String, dynamic> make() => <String, dynamic>{
          'notes': <Map<String, dynamic>>[
            for (var i = 0; i < 8; i++)
              <String, dynamic>{'start': i * 0.5, 'dur': 0.5, 'pitch': 60 + i, 'vel': 0.8},
          ],
        };
    final a = make();
    final b = make();
    final n = humanizeComposerTrack(a, timingBeats: 0.02, velRange: 0.06, seed: 42);
    humanizeComposerTrack(b, timingBeats: 0.02, velRange: 0.06, seed: 42);
    expect(n, 8);
    final na = a['notes'] as List;
    final nb = b['notes'] as List;
    for (var i = 0; i < 8; i++) {
      final sa = (na[i]['start'] as num).toDouble();
      final sb = (nb[i]['start'] as num).toDouble();
      expect(sa, closeTo(sb, 1e-9));
      expect((sa - i * 0.5).abs() <= 0.02 + 1e-9, isTrue);
      final v = (na[i]['vel'] as num).toDouble();
      expect(v >= 0.15 && v <= 1.0, isTrue);
      expect((v - 0.8).abs() <= 0.06 + 1e-9, isTrue);
    }
  });
}