import 'package:flutter/services.dart';

/// 节拍器原生通道（`chenglu/metronome`）。
///
/// 声音由 Android 端 `MetronomeEngine` 的 AudioTrack 线程按采样数计时产生，
/// 退到后台 / 锁屏后由 `MetronomeService` 前台服务维持继续走拍。
class MetronomeStatus {
  final bool running;
  final int beat;
  final int sub;
  final double bpm;
  final int beatsPerBar;
  final int ticks;
  const MetronomeStatus({
    required this.running,
    required this.beat,
    required this.sub,
    required this.bpm,
    required this.beatsPerBar,
    required this.ticks,
  });

  factory MetronomeStatus.fromMap(Map<Object?, Object?> m) => MetronomeStatus(
        running: m['running'] == true,
        beat: (m['beat'] as num?)?.toInt() ?? 0,
        sub: (m['sub'] as num?)?.toInt() ?? 0,
        bpm: (m['bpm'] as num?)?.toDouble() ?? 100.0,
        beatsPerBar: (m['beatsPerBar'] as num?)?.toInt() ?? 4,
        ticks: (m['ticks'] as num?)?.toInt() ?? 0,
      );
}

class MetronomeBridge {
  MetronomeBridge._();
  static final MetronomeBridge instance = MetronomeBridge._();
  static const MethodChannel _ch = MethodChannel('chenglu/metronome');

  Future<MetronomeStatus> status() async {
    try {
      final r = await _ch.invokeMethod<Map>('metronomeStatus');
      return MetronomeStatus.fromMap(r ?? const {});
    } catch (_) {
      return const MetronomeStatus(running: false, beat: 0, sub: 0, bpm: 100, beatsPerBar: 4, ticks: 0);
    }
  }

  Future<bool> start({
    required double bpm,
    required int beatsPerBar,
    required int subdivision,
    required bool accent,
    required double volume,
    required String sound,
  }) async {
    try {
      final r = await _ch.invokeMethod<Map>('metronomeStart', {
        'bpm': bpm,
        'beatsPerBar': beatsPerBar,
        'subdivision': subdivision,
        'accent': accent,
        'volume': volume,
        'sound': sound,
      });
      return r?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> update({
    required double bpm,
    required int beatsPerBar,
    required int subdivision,
    required bool accent,
    required double volume,
    required String sound,
  }) async {
    try {
      final r = await _ch.invokeMethod<Map>('metronomeUpdate', {
        'bpm': bpm,
        'beatsPerBar': beatsPerBar,
        'subdivision': subdivision,
        'accent': accent,
        'volume': volume,
        'sound': sound,
      });
      return r?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _ch.invokeMethod('metronomeStop');
    } catch (_) {}
  }
}