import 'package:flutter/services.dart';

import 'models.dart';

/// 录音台背景音（仅监听）桥接：chenglu/guide。
/// 背景音独立于录音管线播放，不写入任何分轨；原生层禁止被屏幕内录采集。
class GuideBridge {
  static const MethodChannel _ch = MethodChannel('chenglu/guide');

  Future<Map<String, dynamic>> _call(String method, [Map<String, dynamic>? args]) async {
    try {
      final dynamic r = await _ch.invokeMethod<dynamic>(method, args);
      return asStringMap(r);
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return <String, dynamic>{'ok': false, 'error': '背景音播放模块不可用'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> info() => _call('guideInfo');
  Future<Map<String, dynamic>> importUri(String uri, String name) => _call('guideImport', {'uri': uri, 'name': name});
  Future<Map<String, dynamic>> load(String path) => _call('guideLoad', {'path': path});
  Future<Map<String, dynamic>> start({bool fromStart = true, double? volume, bool? loop}) => _call('guideStart', {
        'fromStart': fromStart,
        if (volume != null) 'volume': volume,
        if (loop != null) 'loop': loop,
      });
  Future<Map<String, dynamic>> pause() => _call('guidePause');
  Future<Map<String, dynamic>> resume() => _call('guideResume');
  Future<Map<String, dynamic>> stop() => _call('guideStop');
  Future<Map<String, dynamic>> setVolume(double v) => _call('guideSetVolume', {'volume': v});
  Future<Map<String, dynamic>> setLoop(bool loop) => _call('guideSetLoop', {'loop': loop});
  Future<Map<String, dynamic>> clear() => _call('guideClear');
}