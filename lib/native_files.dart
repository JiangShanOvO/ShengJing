import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 借 `chenglu/composer` 通道做通用文件操作：保存到「下载」与读取系统选择器返回的文档字节。
class NativeFiles {
  NativeFiles._();
  static const MethodChannel _ch = MethodChannel('chenglu/composer');

  /// 把本地 [path] 复制到「下载/声镜/<dir>`」目录，返回保存后的展示路径；失败返回 null。
  static Future<String?> saveToDownloads(
    String path, {
    required String name,
    String mime = 'application/octet-stream',
    String dir = '声镜/导出',
    String workspace = '',
  }) async {
    try {
      final r = await _ch.invokeMethod<Map>('saveFile', {
        'path': path,
        'name': name,
        'mime': mime,
        'dir': dir,
        if (workspace.isNotEmpty) 'workspace': workspace,
      });
      if (r?['ok'] == true) return r?['path']?.toString();
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 读取 `content://` 或本地路径的整个文件字节；失败返回 null。
  static Future<Uint8List?> readBytes(String uri) async {
    try {
      final r = await _ch.invokeMethod<Uint8List>('readDocumentBytes', {'uri': uri});
      return r;
    } catch (_) {
      return null;
    }
  }
}