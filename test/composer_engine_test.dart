import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chenglu_recorder/composer_engine.dart';

void main() {
  test('composer renders stereo 16-bit WAV with audible signal and no prefix crash', () async {
    final project = <String, dynamic>{
      'name': 'unit',
      'bpm': 120.0,
      'steps': 8,
      'masterGain': 0.9,
      'tracks': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 't1',
          'name': 'Piano',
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
          'name': 'Drums',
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
    final bytes = await renderComposerWav(project);
    expect(bytes.length, greaterThan(44));
    final data = ByteData.sublistView(bytes);
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
    expect(data.getUint16(22, Endian.little), 2); // stereo
    expect(data.getUint32(24, Endian.little), kComposerRate);
    expect(data.getUint16(34, Endian.little), 16); // 16-bit
    // 头部声明的 data 大小应与实际字节一致
    final dataSize = data.getUint32(40, Endian.little);
    expect(dataSize, bytes.length - 44);
    // 必须有真实音频信号（非全静音）
    var peak = 0;
    for (var i = 44; i + 1 < bytes.length; i += 2) {
      final v = data.getInt16(i, Endian.little).abs();
      if (v > peak) peak = v;
    }
    expect(peak, greaterThan(1000));
  });

  test('expression: velocity scales level, vibrato and glide change the rendered waveform', () async {
    Map<String, dynamic> project(Map<String, dynamic> note, {double? velOverride}) => <String, dynamic>{
          'bpm': 120.0,
          'steps': 8,
          'masterGain': 0.9,
          'tracks': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'lead',
              'instrument': 'synthLead',
              'gain': 0.85,
              'pan': 0.0,
              'notes': <Map<String, dynamic>>[
                <String, dynamic>{'start': 0.0, 'dur': 0.5, 'pitch': 72, 'vel': 0.9},
                if (velOverride != null)
                  <String, dynamic>{'start': 0.5, 'dur': 1.0, 'pitch': 60, 'vel': velOverride}
                else
                  note,
              ],
            },
          ],
        };
    int peakOf(Uint8List bytes) {
      final data = ByteData.sublistView(bytes);
      var peak = 0;
      for (var i = 44; i + 1 < bytes.length; i += 2) {
        final v = data.getInt16(i, Endian.little).abs();
        if (v > peak) peak = v;
      }
      return peak;
    }

    // 力度：同样音符 vel 0.95 的峰值应显著高于 vel 0.2（归一化前比例通过低力度的整体能量体现）
    final loud = await renderComposerWav(project(const <String, dynamic>{}, velOverride: 0.95));
    final soft = await renderComposerWav(project(const <String, dynamic>{}, velOverride: 0.2));
    expect(peakOf(loud), greaterThan(1000));
    // 单独测试力度：只保留一个音的工程（避免第一音 0.9 归一化掩盖差异）
    Map<String, dynamic> single(double vel) => <String, dynamic>{
          'bpm': 120.0,
          'steps': 8,
          'masterGain': 0.5,
          'tracks': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'lead',
              'instrument': 'piano',
              'gain': 0.85,
              'pan': 0.0,
              'notes': <Map<String, dynamic>>[
                <String, dynamic>{'start': 0.0, 'dur': 1.0, 'pitch': 60, 'vel': vel},
              ],
            },
          ],
        };
    expect(peakOf(await renderComposerWav(single(0.95))), greaterThan(peakOf(await renderComposerWav(single(0.15))) * 3));

    // 颤音 + 滑音：与直音音频不同且可正常合成
    final plain = await renderComposerWav(project(const <String, dynamic>{'start': 0.5, 'dur': 1.0, 'pitch': 60, 'vel': 0.85}));
    final expr = await renderComposerWav(project(const <String, dynamic>{'start': 0.5, 'dur': 1.0, 'pitch': 60, 'vel': 0.85, 'vib': 60.0, 'vibRate': 6.0, 'glide': 200.0}));
    expect(expr.length, plain.length);
    var diff = 0;
    for (var i = 44; i + 1 < expr.length; i += 2) {
      if (expr[i] != plain[i] || expr[i + 1] != plain[i + 1]) diff++;
    }
    expect(diff, greaterThan(1000));
    expect(peakOf(expr), greaterThan(1000));
    expect(peakOf(soft), greaterThan(0));
    expect(peakOf(loud), greaterThan(1000));
  });

  test('default composer project has playable notes and instruments', () {
    final p = defaultComposerProject();
    expect(p['steps'], 32);
    final tracks = p['tracks'] as List;
    expect(tracks, isNotEmpty);
    expect(((tracks.first as Map)['notes'] as List), isNotEmpty);
    expect(composerInstrumentOf('epiano').id, 'epiano');
    expect(composerInstrumentOf('unknown').id, 'piano');
  });

  test('instrument library covers 70+ instruments with unique ids, legacy ids and searchable categories', () {
    expect(kComposerInstruments.length, greaterThanOrEqualTo(70));
    final ids = kComposerInstruments.map((i) => i.id).toList();
    expect(ids.toSet().length, ids.length, reason: 'instrument ids must be unique');
    for (final legacy in ['piano', 'epiano', 'bass', 'synthLead', 'pad', 'pluck', 'strings', 'drums']) {
      expect(ids, contains(legacy));
    }
    for (final i in kComposerInstruments) {
      expect(kComposerInstrumentCategories, contains(i.category), reason: i.id);
      if (i.drum) {
        expect(i.engine, 'drum', reason: i.id);
      } else {
        expect(i.engine, isNot('drum'), reason: i.id);
      }
    }
    // 搜索：中文名、描述英文关键词、类别筛选
    final guitar = searchComposerInstruments('吉他');
    expect(guitar.any((i) => i.id == 'guitar_nylon'), isTrue);
    expect(guitar.any((i) => i.id == 'guitar_dist'), isTrue);
    final sax = searchComposerInstruments('sax');
    expect(sax.map((i) => i.id), containsAll(['sax_alt', 'sax_tenor']));
    final drumsSearch = searchComposerInstruments('鼓');
    expect(drumsSearch.map((i) => i.id), containsAll(['drums', 'edrums', 'steel_drum']));
    final keys = searchComposerInstruments('', category: '键盘');
    expect(keys, isNotEmpty);
    expect(keys.every((i) => i.category == '键盘'), isTrue);
    expect(searchComposerInstruments('', category: '全部').length, kComposerInstruments.length);
    expect(searchComposerInstruments('zzzz不存在'), isEmpty);
  });

  test('every built-in instrument renders an audible track (including new engines and drum kits)', () async {
    for (final info in kComposerInstruments) {
      final project = <String, dynamic>{
        'bpm': 300.0,
        'steps': 8,
        'masterGain': 0.9,
        'tracks': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 't',
            'instrument': info.id,
            'gain': 0.85,
            'pan': 0.0,
            'mute': false,
            'solo': false,
            'notes': <Map<String, dynamic>>[
              <String, dynamic>{'start': 0.0, 'dur': 0.5, 'pitch': info.drum ? 36 : 60, 'vel': 0.85},
              if (info.drum) <String, dynamic>{'start': 0.5, 'dur': 0.25, 'pitch': 38, 'vel': 0.8},
            ],
          },
        ],
      };
      final bytes = await renderComposerWav(project, tail: false);
      expect(bytes.length, greaterThan(44), reason: info.id);
      final data = ByteData.sublistView(bytes);
      var peak = 0;
      for (var i = 44; i + 1 < bytes.length; i += 2) {
        final v = data.getInt16(i, Endian.little).abs();
        if (v > peak) peak = v;
      }
      expect(peak, greaterThan(200), reason: '${info.id} should produce audible signal');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}