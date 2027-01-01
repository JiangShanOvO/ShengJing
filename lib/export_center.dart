import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'bridge.dart';
import 'lab_models.dart';
import 'models.dart';
import 'studio_models.dart';

/// 下载 / 导出历史中的一个文件（0.2.3）。
class ExportItem {
  final String id;
  String displayName;
  final String relativePath;
  final String relativeDir;
  final String workspace;
  final String mime;
  final String uri;
  final String localPath;
  final int size;
  final int modifiedAt;
  final String ext;

  ExportItem({
    required this.id,
    required this.displayName,
    required this.relativePath,
    required this.relativeDir,
    required this.workspace,
    required this.mime,
    required this.uri,
    required this.localPath,
    required this.size,
    required this.modifiedAt,
    required this.ext,
  });

  factory ExportItem.fromMap(Map<dynamic, dynamic> m) => ExportItem(
        id: m['id']?.toString() ?? '',
        displayName: m['displayName']?.toString() ?? '未命名',
        relativePath: m['relativePath']?.toString() ?? '',
        relativeDir: m['relativeDir']?.toString() ?? '',
        workspace: m['workspace']?.toString() ?? 'other',
        mime: m['mime']?.toString() ?? '',
        uri: m['uri']?.toString() ?? '',
        localPath: m['localPath']?.toString() ?? '',
        size: (m['size'] as num?)?.toInt() ?? 0,
        modifiedAt: (m['modifiedAt'] as num?)?.toInt() ?? 0,
        ext: m['ext']?.toString() ?? '',
      );

  bool get isAudio => const {
        'wav', 'flac', 'mp3', 'm4a', 'aac', 'ogg', 'opus', 'pcm', 'raw',
      }.contains(ext);
  bool get isVideo => const {'mp4', 'mov', 'mkv', 'webm'}.contains(ext);
  bool get isPdf => ext == 'pdf';
  bool get isZip => ext == 'zip';
  bool get isMidi => ext == 'mid' || ext == 'midi';
  bool get isPreset => ext == 'sjpreset';
  bool get isMusicXml => ext == 'musicxml' || ext == 'mxl';

  String get openPath => localPath.isNotEmpty ? localPath : uri;

  /// 能交给现有音视频 / 工程引擎的输入描述。
  Map<String, dynamic> get audioInput => labFileToInput(LabFile(
        name: displayName,
        path: openPath,
        container: ext,
        kind: isVideo ? 'video' : 'audio',
        size: size,
      ));
}

class InboxItem {
  final String id;
  final String displayName;
  final String mime;
  final String localPath;
  final String uri;
  final int size;
  final String ext;

  const InboxItem({
    required this.id,
    required this.displayName,
    required this.mime,
    required this.localPath,
    required this.uri,
    required this.size,
    required this.ext,
  });

  factory InboxItem.fromMap(Map<dynamic, dynamic> m) => InboxItem(
        id: m['id']?.toString() ?? '',
        displayName: m['displayName']?.toString() ?? '导入文件',
        mime: m['mime']?.toString() ?? '',
        localPath: m['localPath']?.toString() ?? '',
        uri: m['uri']?.toString() ?? '',
        size: (m['size'] as num?)?.toInt() ?? 0,
        ext: m['ext']?.toString() ?? '',
      );

  bool get isAudio => const {
        'wav', 'flac', 'mp3', 'm4a', 'aac', 'ogg', 'opus', 'pcm', 'raw',
      }.contains(ext);
  bool get isVideo => const {'mp4', 'mov', 'mkv', 'webm'}.contains(ext);
  bool get isPdf => ext == 'pdf';
  bool get isZip => ext == 'zip';
  bool get isPreset => ext == 'sjpreset';
  bool get isMidi => ext == 'mid' || ext == 'midi';

  Map<String, dynamic> get audioInput => <String, dynamic>{
        'name': displayName,
        'path': uri.isNotEmpty ? uri : localPath,
        'container': ext,
        'sampleRate': 0,
        'channels': 0,
        'bitDepth': 0,
      };
}

class ExportCenter {
  ExportCenter._();
  static const MethodChannel _ch = MethodChannel('chenglu/export');

  static Future<Map<String, dynamic>> _call(String method, [Map<String, dynamic>? args]) async {
    try {
      final res = await _ch.invokeMethod<dynamic>(method, args);
      return asStringMap(res);
    } on PlatformException catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
    } on MissingPluginException {
      return <String, dynamic>{'ok': false, 'error': '文件服务暂不可用'};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    }
  }

  static Future<List<ExportItem>> list() async {
    final r = await _call('exportsList');
    if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '无法读取下载记录');
    final raw = r['files'];
    final out = <ExportItem>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(ExportItem.fromMap(e));
      }
    }
    return out;
  }

  static Future<Map<String, dynamic>> rename(String id, String name) =>
      _call('exportsRename', {'id': id, 'name': name});

  static Future<Map<String, dynamic>> delete(String id) => _call('exportsDelete', {'id': id});

  static Future<Map<String, dynamic>> openExternal(String id, {bool share = false}) =>
      _call('exportsOpenExternal', {'id': id, 'share': share});

  static Future<Map<String, dynamic>> pdfInfo(String id) => _call('exportsPdfInfo', {'id': id});

  static Future<Uint8List?> renderPdfPage(String id, int page, {int width = 1000}) async {
    final r = await _call('exportsPdfPage', {'id': id, 'page': page, 'width': width});
    final bytes = r['png'];
    if (r['ok'] == true && bytes is Uint8List) return bytes;
    return null;
  }

  static Future<Uint8List?> readBytes(String id) async {
    try {
      final r = await _ch.invokeMethod<Map>('exportsReadBytes', {'id': id});
      final b = r?['bytes'];
      if (r?['ok'] == true && b is Uint8List) return b;
    } catch (_) {}
    return null;
  }

  static Future<List<InboxItem>> inboxList() async {
    final r = await _call('inboxList');
    final raw = r['files'];
    final out = <InboxItem>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(InboxItem.fromMap(e));
      }
    }
    return out;
  }

  static Future<void> inboxAck(List<String> ids) => _call('inboxAck', {'ids': ids});
  static Future<void> inboxClear() => _call('inboxClear');
  static Future<Map<String, dynamic>> inboxOpenExternal(String id, {bool share = false}) =>
      _call('inboxOpenExternal', {'id': id, 'share': share});

  static Future<String> tasksLoad() async {
    final r = await _call('tasksLoad');
    return r['json']?.toString() ?? '[]';
  }

  static Future<void> tasksSave(String json) => _call('tasksSave', {'json': json});
}

String exportWorkspaceLabel(String key) => switch (key) {
      'recording' => '录音',
      'analysis' => '分析报告',
      'convert' => '格式转换',
      'stem' => '音源分离',
      'single' => '单轨处理',
      'multi' => '多轨处理',
      'composer' => '编曲',
      'transcribe' => '扒谱',
      'hum' => '哼作',
      'preset' => '预设',
      _ => '其他',
    };

const List<String> kExportWorkspaces = <String>[
  'all', 'recording', 'analysis', 'convert', 'stem', 'single', 'multi',
  'composer', 'transcribe', 'hum', 'preset', 'other',
];

String fmtBytes(int n) {
  if (n >= 1024 * 1024 * 1024) return '${(n / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  if (n >= 1024 * 1024) return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (n >= 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '$n B';
}

String fmtExportDate(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String p2(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${p2(d.month)}-${p2(d.day)} ${p2(d.hour)}:${p2(d.minute)}';
}
