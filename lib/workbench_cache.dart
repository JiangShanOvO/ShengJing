import 'dart:convert';

import 'composer_projects.dart';

/// 工作台工程库的内存缓存：首页统计、单轨/多轨工程库与编曲工程库共用。
///
/// 首页启动时已经读过三类工程列表；进入工作台时先直接用缓存渲染工程卡片，
/// 避免「先转圈 / 空白 → 再换成卡片」的闪一下，随后后台静默刷新，数据真变了才重建。
class WorkbenchCache {
  WorkbenchCache._();

  static final Map<String, List<Map<String, dynamic>>> _studio = <String, List<Map<String, dynamic>>>{};
  static List<ComposerProjectInfo>? _composer;

  static List<Map<String, dynamic>>? studioProjects(String kind) => _studio[kind];
  static List<ComposerProjectInfo>? get composerProjects => _composer;

  static void setStudioProjects(String kind, List<Map<String, dynamic>> list) {
    _studio[kind] = List<Map<String, dynamic>>.unmodifiable(list);
  }

  static void setComposerProjects(List<ComposerProjectInfo> list) {
    _composer = List<ComposerProjectInfo>.unmodifiable(list);
  }

  static bool sameStudio(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    try {
      return jsonEncode(a) == jsonEncode(b);
    } catch (_) {
      return false;
    }
  }

  static String _composerSig(List<ComposerProjectInfo> list) => list
      .map((p) => '${p.dirPath}|${p.name}|${p.trackCount}|${p.noteCount}|${p.bpm}|${p.steps}|${p.modified.millisecondsSinceEpoch}')
      .join('\n');

  static bool sameComposer(List<ComposerProjectInfo> a, List<ComposerProjectInfo> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    return _composerSig(a) == _composerSig(b);
  }
}
