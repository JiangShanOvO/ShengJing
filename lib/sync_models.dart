import 'package:flutter/services.dart';

/// 0.2.3 多手机主从同步录音：Dart 侧桥接与数据模型。
/// 所有网络通信都由原生 SyncEngine 在本地局域网/热点内完成，不访问外网。
class SyncBridge {
  static const MethodChannel _channel = MethodChannel('chenglu/recorder');

  static Future<Map<String, dynamic>> _call(String method, [Map<String, dynamic>? args]) async {
    try {
      final dynamic res = await _channel.invokeMethod<dynamic>(method, args ?? const <String, dynamic>{});
      if (res is Map) {
        return res.map((k, v) => MapEntry(k.toString(), v));
      }
      return <String, dynamic>{'ok': false, 'error': '原生同步模块返回格式异常'};
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return <String, dynamic>{'ok': false, 'error': '原生同步模块不可用'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> host({String? name}) => _call('syncHost', <String, dynamic>{'name': ?name});
  static Future<Map<String, dynamic>> join({required String ip, required int port, required String code, bool autoUpload = true}) =>
      _call('syncJoin', <String, dynamic>{'ip': ip, 'port': port, 'code': code, 'autoUpload': autoUpload});
  static Future<Map<String, dynamic>> leave() => _call('syncLeave');
  static Future<Map<String, dynamic>> poll() => _call('syncPoll');
  static Future<Map<String, dynamic>> command(String action) => _call('syncCommand', <String, dynamic>{'action': action});
  static Future<Map<String, dynamic>> status({double levelDb = -120, String state = 'idle', int elapsedMs = 0}) =>
      _call('syncStatus', <String, dynamic>{'levelDb': levelDb, 'state': state, 'elapsedMs': elapsedMs});
  static Future<Map<String, dynamic>> registerLocalTrack({String? path, String? sessionId, String? fileName, String? name, int? durationMs}) =>
      _call('syncRegisterLocalTrack', <String, dynamic>{
        if (path != null && path.isNotEmpty) 'path': path,
        if (sessionId != null) 'sessionId': sessionId,
        if (fileName != null) 'fileName': fileName,
        if (name != null) 'name': name,
        'durationMs': ?durationMs,
      });
  static Future<Map<String, dynamic>> uploadLocal() => _call('syncUploadLocal');
  static Future<Map<String, dynamic>> respondUpload(bool accept) => _call('syncRespondUpload', <String, dynamic>{'accept': accept});
  static Future<Map<String, dynamic>> requestUpload(String deviceId) =>
      _call('syncRequestUpload', <String, dynamic>{'deviceId': deviceId});
  static Future<Map<String, dynamic>> setAutoUpload(String deviceId, bool value) =>
      _call('syncSetAutoUpload', <String, dynamic>{'deviceId': deviceId, 'value': value});
  static Future<Map<String, dynamic>> playCalibrationTone() => _call('syncPlayTone');
  static Future<Map<String, dynamic>> listSessions() => _call('syncListSessions');
  static Future<Map<String, dynamic>> openSession(String sessionId) => _call('syncOpenSession', <String, dynamic>{'sessionId': sessionId});
  static Future<Map<String, dynamic>> buildMulti() => _call('syncBuildMulti');
  static Future<Map<String, dynamic>> setOffset(String deviceId, double? offsetMs) =>
      _call('syncSetOffset', <String, dynamic>{'deviceId': deviceId, if (offsetMs != null) 'offsetMs': offsetMs});
}

class SyncDevice {
  final String deviceId;
  final String name;
  final String model;
  final bool isMaster;
  final bool online;
  final bool autoUpload;
  final String status;
  final double levelDb;
  final int elapsedMs;
  final String state;
  final String uploadedName;
  final String path;
  final String localTrackName;
  final bool hasLocalTrack;
  final int size;
  final int uploadProgress;
  final double? offsetMs;
  final double confidence;
  final double? manualOffsetMs;
  final bool aligned;

  const SyncDevice({
    required this.deviceId,
    required this.name,
    this.model = '',
    this.isMaster = false,
    this.online = false,
    this.autoUpload = true,
    this.status = 'idle',
    this.levelDb = -120,
    this.elapsedMs = 0,
    this.state = 'idle',
    this.uploadedName = '',
    this.path = '',
    this.localTrackName = '',
    this.hasLocalTrack = false,
    this.size = 0,
    this.uploadProgress = 100,
    this.offsetMs,
    this.confidence = 0,
    this.manualOffsetMs,
    this.aligned = false,
  });

  factory SyncDevice.fromMap(Map<String, dynamic> m) => SyncDevice(
        deviceId: m['deviceId']?.toString() ?? '',
        name: m['name']?.toString() ?? '设备',
        model: m['model']?.toString() ?? '',
        isMaster: m['isMaster'] == true,
        online: m['online'] == true,
        autoUpload: m['autoUpload'] != false,
        status: m['status']?.toString() ?? 'idle',
        levelDb: (m['levelDb'] as num?)?.toDouble() ?? -120,
        elapsedMs: (m['elapsedMs'] as num?)?.toInt() ?? 0,
        state: m['state']?.toString() ?? 'idle',
        uploadedName: m['uploadedName']?.toString() ?? '',
        path: m['path']?.toString() ?? '',
        localTrackName: m['localTrackName']?.toString() ?? '',
        hasLocalTrack: m['hasLocalTrack'] == true,
        size: (m['size'] as num?)?.toInt() ?? 0,
        uploadProgress: (m['uploadProgress'] as num?)?.toInt() ?? 100,
        offsetMs: (m['offsetMs'] as num?)?.toDouble(),
        confidence: (m['confidence'] as num?)?.toDouble() ?? 0,
        manualOffsetMs: (m['manualOffsetMs'] as num?)?.toDouble(),
        aligned: m['aligned'] == true,
      );

  String get effectiveMs {
    final v = manualOffsetMs ?? offsetMs;
    return v == null ? '未检出校准音' : '${v.toStringAsFixed(1)} ms';
  }

  String get statusLabel {
    switch (status) {
      case 'recording':
        return '录音中';
      case 'uploaded':
        return '已回传';
      case 'uploading':
        return '回传中';
      case 'pending':
        return hasLocalTrack ? '待回传' : '已结束·未回传';
      case 'requested':
        return '已申请回传';
      case 'rejected':
        return '回传被拒';
      default:
        return online ? '在线待命' : '离线';
    }
  }
}

class SyncSessionRow {
  final String sessionId;
  final String name;
  final String code;
  final int port;
  final int createdAt;
  final String state;
  final int trackCount;
  final int missingCount;
  final bool isOpen;
  final List<SyncDevice> devices;

  const SyncSessionRow({
    required this.sessionId,
    required this.name,
    required this.code,
    required this.port,
    required this.createdAt,
    required this.state,
    required this.trackCount,
    required this.missingCount,
    required this.isOpen,
    required this.devices,
  });

  factory SyncSessionRow.fromMap(Map<String, dynamic> m) => SyncSessionRow(
        sessionId: m['sessionId']?.toString() ?? '',
        name: m['name']?.toString() ?? '多机会话',
        code: m['code']?.toString() ?? '',
        port: (m['port'] as num?)?.toInt() ?? 47831,
        createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
        state: m['state']?.toString() ?? 'idle',
        trackCount: (m['trackCount'] as num?)?.toInt() ?? 0,
        missingCount: (m['missingCount'] as num?)?.toInt() ?? 0,
        isOpen: m['isOpen'] == true,
        devices: ((m['devices'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map((e) => SyncDevice.fromMap(e.map((k, v) => MapEntry(k.toString(), v))))
            .toList(),
      );

  String get timeLabel {
    final d = DateTime.fromMillisecondsSinceEpoch(createdAt);
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${p2(d.month)}-${p2(d.day)} ${p2(d.hour)}:${p2(d.minute)}';
  }
}

String syncStatusText(String status) {
  switch (status) {
    case 'recording':
      return '录音中';
    case 'uploaded':
      return '已回传';
    case 'uploading':
      return '回传中';
    case 'pending':
      return '待回传';
    case 'requested':
      return '申请回传中';
    case 'rejected':
      return '回传未完成';
    default:
      return '待命';
  }
}
