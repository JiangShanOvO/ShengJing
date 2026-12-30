import 'package:flutter_test/flutter_test.dart';

import 'package:chenglu_recorder/models.dart';

void main() {
  test('recording presets cover common and lossless formats', () {
    expect(RecorderSpec.presets.length, greaterThanOrEqualTo(5));
    final containers = RecorderSpec.presets.map((p) => p.container).toSet();
    expect(containers, containsAll(<String>['wav', 'flac', 'pcm', 'm4a', 'aac', 'mp3', 'ogg']));
    expect(RecorderSpec.presets.length, greaterThanOrEqualTo(16));
    expect(RecorderSpec.presets.where((p) => p.container == 'mp3').length, greaterThanOrEqualTo(3));
    expect(RecorderSpec.presets.where((p) => p.container == 'aac').isNotEmpty, isTrue);
    for (final p in RecorderSpec.presets) {
      expect(p.sampleRate, greaterThanOrEqualTo(8000));
      expect(<int>[16, 24, 32], contains(p.bitDepth));
      expect(<int>[1, 2], contains(p.channels));
      if (p.container == 'flac') expect(p.bitDepth, 16);
      if (p.container == 'wav') expect(p.bitDepth == 16 || p.bitDepth == 24, isTrue);
      if (isLossyContainer(p.container)) {
        expect(p.bitDepth, 16);
        expect(p.bitrateKbps, greaterThan(0));
      }
    }
  });

  test('format helpers are stable', () {
    expect(formatKhz(44100), '44.1 kHz');
    expect(formatKhz(48000), '48 kHz');
    expect(bitDepthLabel(24), '24-bit');
    expect(bitDepthLabel(32), '32-bit float');
    expect(containerExtension('wav'), 'wav');
    expect(containerExtension('pcm'), 'pcm');
    expect(containerExtension('flac'), 'flac');
    expect(isLossyContainer('m4a'), isTrue);
    expect(isLossyContainer('aac'), isTrue);
    expect(isLossyContainer('mp3'), isTrue);
    expect(isLossyContainer('ogg'), isTrue);
    expect(isLossyContainer('wav'), isFalse);
    expect(containerLabel('m4a'), 'AAC');
    expect(containerLabel('mp3'), 'MP3');
    expect(containerLabel('aac'), 'AAC (ADTS)');
    expect(RecorderSpec.ratesForContainer('mp3'), contains(48000));
    expect(RecorderSpec.ratesForContainer('mp3'), isNot(contains(96000)));
    expect(RecorderSpec.ratesForContainer('aac'), contains(96000));
    expect(RecorderSpec.bitratesForContainer('mp3'), contains(320));
    expect(const RecorderSpec(id: 'm', name: 'm', desc: '', tag: '', sampleRate: 44100, bitDepth: 24, channels: 2, container: 'mp3', bitrateKbps: 128, isCustom: true).normalized().bitDepth, 16);
    expect(normalizeDb(-120), 0);
    expect(normalizeDb(0), 1);
    expect(normalizeDb(-6), closeTo(0.9, 0.001));
  });

  test('custom spec round-trips through args', () {
    const s = RecorderSpec(
      id: 'custom',
      name: '自定义规格',
      desc: '',
      tag: '自定义',
      sampleRate: 96000,
      bitDepth: 24,
      channels: 2,
      container: 'pcm',
      isCustom: true,
    );
    final args = s.toArgs();
    expect(args['sampleRate'], 96000);
    expect(args['bitDepth'], 24);
    expect(args['channels'], 2);
    expect(args['container'], 'pcm');
  });

  test('spectrum list and live track model parse safely', () {
    expect(asDoubleList(<dynamic>[0.1, 1, 0.5, null]), <double>[0.1, 1.0, 0.5]);
    expect(asDoubleList('bad'), isEmpty);
    expect(nullableText('null'), isNull);
    expect(nullableText(null), isNull);
    expect(nullableText('设备被占用'), '设备被占用');
    final t = TrackState.fromMap(<String, dynamic>{
      'id': 't1',
      'index': 1,
      'name': 'USB 声卡 · 输入 1',
      'deviceLabel': 'USB 声卡',
      'category': 'usb',
      'streamChannel': 'L',
      'sampleRate': 48000,
      'channels': 1,
      'bitDepth': 24,
      'container': 'wav',
      'levelDb': -10.0,
      'peakHoldDb': -3.0,
      'spectrum': <dynamic>[0.2, 0.4, 0.6],
      'pausedWaveform': <dynamic>[0.0, 0.25, 0.5],
    });
    expect(t.spectrum, <double>[0.2, 0.4, 0.6]);
    expect(t.pausedWaveform, <double>[0.0, 0.25, 0.5]);
    expect(t.name, 'USB 声卡 · 输入 1');
    expect(t.channels, 1);
  });
}