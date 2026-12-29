import 'package:flutter/services.dart';

/// 实时扒谱桥：麦克风 / 屏幕内录 → 原生 YIN 基频 + 音符切分（离线纯 DSP）。
class LiveTranscribeBridge {
  LiveTranscribeBridge._();
  static final LiveTranscribeBridge instance = LiveTranscribeBridge._();

  static const MethodChannel _channel = MethodChannel('chenglu/transcribe');

  Future<Map<String, dynamic>> start({String source = 'mic', int deviceId = 0}) async {
    try {
      final dynamic res = await _channel.invokeMethod<dynamic>('transcribeStart', <String, dynamic>{
        'source': source,
        'deviceId': deviceId,
      });
      if (res is Map) return Map<String, dynamic>.from(res);
      return <String, dynamic>{'ok': false, 'error': '原生层无返回'};
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? '无法启动实时扒谱'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> read({int contourFrom = 0}) async {
    try {
      final dynamic res = await _channel.invokeMethod<dynamic>('transcribeRead', <String, dynamic>{
        'contourFrom': contourFrom,
      });
      if (res is Map) return Map<String, dynamic>.from(res);
      return <String, dynamic>{'ok': false, 'error': '原生层无返回'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> stop() async {
    try {
      final dynamic res = await _channel.invokeMethod<dynamic>('transcribeStop');
      if (res is Map) return Map<String, dynamic>.from(res);
      return <String, dynamic>{'ok': true};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }
}