import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'models.dart';

/// 调音器 / 和声检测的实时音频桥接（chenglu/live）。
class LiveBridge {
  static const MethodChannel _ch = MethodChannel('chenglu/live');

  Future<Map<String, dynamic>> start({int deviceId = 0}) async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('liveStart', {'deviceId': deviceId});
      return asStringMap(r);
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return {'ok': false, 'error': '实时音频模块不可用'};
    }
  }

  Future<Map<String, dynamic>> read() async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('liveRead');
      return asStringMap(r);
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return {'ok': false, 'error': '实时音频模块不可用'};
    }
  }

  Future<Map<String, dynamic>> stop() async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('liveStop');
      return asStringMap(r);
    } catch (_) {
      return {'ok': false};
    }
  }
}

/// 编曲工程目录（应用私有持久目录，自动保存）。
class ComposerBridge {
  static const MethodChannel _ch = MethodChannel('chenglu/composer');
  static String? _cachedDir;

  Future<String> rootDir() async {
    if (_cachedDir != null) return _cachedDir!;
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('composerRoot');
      final m = asStringMap(r);
      final d = m['dir']?.toString() ?? '';
      if (m['ok'] == true && d.isNotEmpty) {
        _cachedDir = d;
        return d;
      }
    } catch (_) {}
    // 桌面/测试环境兜底
    final fallback = '${Directory.systemTemp.path}/voicemirror_composer';
    try {
      Directory(fallback).createSync(recursive: true);
    } catch (_) {}
    return fallback;
  }

  Future<Map<String, dynamic>> playFile(String path) async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('playFile', {'path': path});
      return asStringMap(r);
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  Future<Map<String, dynamic>> stopFile() async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('stopFile');
      return asStringMap(r);
    } catch (_) {
      return {'ok': false};
    }
  }

  Future<Map<String, dynamic>> status() async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>('playerStatus');
      return asStringMap(r);
    } catch (_) {
      return {'ok': false, 'playing': false};
    }
  }
}

/// 十二平均律音名与频率换算。
const List<String> kNoteNames = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

double midiToHz(double midi, {double a4 = 440.0}) => a4 * math.pow(2.0, (midi - 69.0) / 12.0).toDouble();

double hzToMidi(double hz, {double a4 = 440.0}) => 69.0 + 12.0 * math.log(hz / a4) / math.ln2;

String noteNameOfMidi(int midi) => '${kNoteNames[((midi % 12) + 12) % 12]}${(midi ~/ 12) - 1}';