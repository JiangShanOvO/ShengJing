import 'package:flutter/services.dart';

import 'models.dart';

class ApiResult {
  final bool ok;
  final String? error;
  final String? path;
  final String? uri;
  final String? fileName;
  final int? bytes;
  final int? entries;

  const ApiResult({
    required this.ok,
    this.error,
    this.path,
    this.uri,
    this.fileName,
    this.bytes,
    this.entries,
  });

  factory ApiResult.fromMap(Map<String, dynamic> m) {
    return ApiResult(
      ok: m['ok'] == true,
      error: m['error']?.toString(),
      path: m['path']?.toString(),
      uri: m['uri']?.toString(),
      fileName: m['fileName']?.toString(),
      bytes: (m['bytes'] as num?)?.toInt(),
      entries: (m['entries'] as num?)?.toInt(),
    );
  }

  String get message {
    if (!ok) return error ?? '操作失败';
    if (path != null && path!.isNotEmpty) return path!;
    return fileName ?? '已完成';
  }
}

class RecorderBridge {
  static const MethodChannel _channel = MethodChannel('chenglu/recorder');
  static const EventChannel _eventChannel = EventChannel('chenglu/events');

  Future<Map<String, dynamic>> _invoke(String method, [Map<String, dynamic>? args]) async {
    try {
      final dynamic res = await _channel.invokeMethod<dynamic>(method, args);
      return asStringMap(res);
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return <String, dynamic>{'ok': false, 'error': '原生录音模块不可用'};
    }
  }

  Future<Map<String, dynamic>> getPermissions() => _invoke('getPermissions');
  Future<Map<String, dynamic>> requestPermissions() => _invoke('requestPermissions');
  Future<Map<String, dynamic>> openAppSettings() => _invoke('openAppSettings');
  Future<Map<String, dynamic>> bootstrap() => _invoke('bootstrap');
  Future<Map<String, dynamic>> getDevices() => _invoke('getDevices');
  Future<Map<String, dynamic>> getSessions() => _invoke('getSessions');
  Future<Map<String, dynamic>> getSession(String id) => _invoke('getSession', <String, dynamic>{'id': id});
  Future<Map<String, dynamic>> startRecording(Map<String, dynamic> args) => _invoke('startRecording', args);

  /// 多设备独立采集预检（逐台打开-绑定-短暂采集-关闭，不真正开始录音）。
  Future<Map<String, dynamic>> probeInputs(Map<String, dynamic> args) => _invoke('probeInputs', args);
  Future<Map<String, dynamic>> pauseRecording() => _invoke('pauseRecording');
  Future<Map<String, dynamic>> resumeRecording({int? overwriteMs}) => _invoke('resumeRecording', <String, dynamic>{
        'overwriteMs': ?overwriteMs,
      });
  Future<Map<String, dynamic>> stopRecording() => _invoke('stopRecording');
  Future<Map<String, dynamic>> setMonitor(bool enabled) =>
      _invoke('setMonitor', <String, dynamic>{'enabled': enabled});
  Future<Map<String, dynamic>> exportSession(String id, ExportOptions options) =>
      _invoke('exportSession', <String, dynamic>{'id': id, 'options': options.toArgs()});
  Future<Map<String, dynamic>> requestScreenCapture() => _invoke('requestScreenCapture');
  Future<Map<String, dynamic>> releaseScreenCapture() => _invoke('releaseScreenCapture');
  Future<Map<String, dynamic>> screenCaptureStatus() => _invoke('screenCaptureStatus');

  Future<ApiResult> deleteSession(String id) async => ApiResult.fromMap(await _invoke('deleteSession', <String, dynamic>{'id': id}));
  Future<Map<String, dynamic>> renameSession(String id, String title) =>
      _invoke('renameSession', <String, dynamic>{'id': id, 'title': title});
  Future<Map<String, dynamic>> playSession(String id, {List<String>? trackIds}) => _invoke('playSession', <String, dynamic>{
        'id': id,
        'trackIds': trackIds ?? const <String>[],
      });
  Future<Map<String, dynamic>> pausePlayback() => _invoke('pausePlayback');
  Future<Map<String, dynamic>> resumePlayback() => _invoke('resumePlayback');
  Future<Map<String, dynamic>> seekPlayback(int positionMs) =>
      _invoke('seekPlayback', <String, dynamic>{'positionMs': positionMs});
  Future<Map<String, dynamic>> stopPlayback() => _invoke('stopPlayback');
  Future<Map<String, dynamic>> getPlaybackState() => _invoke('getPlaybackState');

  Future<Map<String, dynamic>> openDocumentPicker({String kind = 'audio', bool multiple = true}) =>
      _invoke('openDocumentPicker', <String, dynamic>{'kind': kind, 'multiple': multiple});
  Future<Map<String, dynamic>> analyzeAudio(List<Map<String, dynamic>> files) =>
      _invoke('analyzeAudio', <String, dynamic>{'files': files});
  Future<Map<String, dynamic>> convertAudio(Map<String, dynamic> args) => _invoke('convertAudio', args);
  Future<Map<String, dynamic>> exportHealthPdf(String json) =>
      _invoke('exportHealthPdf', <String, dynamic>{'json': json});
  Future<Map<String, dynamic>> startEnvProbe(Map<String, dynamic> args) => _invoke('startEnvProbe', args);
  Future<Map<String, dynamic>> stopEnvProbe() => _invoke('stopEnvProbe');
  Future<Map<String, dynamic>> exportAnalysisPdf(String json, {bool share = false}) =>
      _invoke('exportAnalysisPdf', <String, dynamic>{'json': json, 'share': share});

  Stream<Map<String, dynamic>> events() {
    return _eventChannel.receiveBroadcastStream().map((event) => asStringMap(event));
  }
}