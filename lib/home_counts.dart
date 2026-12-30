import 'dart:convert';
import 'dart:io';

import 'composer_projects.dart';

/// 首页工程数量缓存：冷启动首帧直接读上次结果，避免先显示占位「—」再跳成真实数字。
class HomeCounts {
  static int single = 0;
  static int multi = 0;
  static int composer = 0;
  static bool loaded = false;

  static Future<File> _file() async {
    final root = await composerRoot();
    return File('$root/home_counts.json');
  }

  /// 启动时调用一次（runApp 之前），失败静默忽略。
  static Future<void> preload() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return;
      single = (raw['single'] as num?)?.toInt() ?? 0;
      multi = (raw['multi'] as num?)?.toInt() ?? 0;
      composer = (raw['composer'] as num?)?.toInt() ?? 0;
      loaded = true;
    } catch (_) {}
  }

  static Future<void> save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(<String, int>{
        'single': single,
        'multi': multi,
        'composer': composer,
      }));
      loaded = true;
    } catch (_) {}
  }
}
