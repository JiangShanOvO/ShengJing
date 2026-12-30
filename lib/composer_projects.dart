import 'dart:convert';
import 'dart:io';

import 'composer_engine.dart';
import 'live_models.dart';
import 'log.dart';

/// 一个保存在应用私有目录里的编曲工程（`composer/projects/<id>/project.json`）。
class ComposerProjectInfo {
  final String dirPath;
  final String name;
  final int trackCount;
  final int noteCount;
  final double bpm;
  final int steps;
  final DateTime modified;
  const ComposerProjectInfo({
    required this.dirPath,
    required this.name,
    required this.trackCount,
    required this.noteCount,
    required this.bpm,
    required this.steps,
    required this.modified,
  });

  Map<String, dynamic> meta() => <String, dynamic>{
        'tracks': trackCount,
        'notes': noteCount,
        'bpm': bpm,
        'steps': steps,
      };
}

/// 编曲工程总目录（`<app files>/composer`）。
Future<String> composerRoot() => ComposerBridge().rootDir();

/// 迁移 v0.0.10 早期的单工程 `composer/project.json` 到多工程目录，只执行一次。
Future<Directory> _ensureProjectsDir() async {
  final root = await composerRoot();
  final projects = Directory('$root/projects');
  await projects.create(recursive: true);
  final legacy = File('$root/project.json');
  if (await legacy.exists()) {
    try {
      final id = 'legacy_${DateTime.now().millisecondsSinceEpoch}';
      final dest = Directory('${projects.path}/$id');
      await dest.create(recursive: true);
      try {
        await legacy.rename('${dest.path}/project.json');
      } catch (_) {
        await legacy.copy('${dest.path}/project.json');
        try {
          await legacy.delete();
        } catch (_) {}
      }
    } catch (_) {
      // 迁移失败不阻塞进入编曲页，下次再试。
    }
  }
  return projects;
}

/// 读取全部编曲工程（按最近修改倒序）；损坏/空的工程自动跳过。
Future<List<ComposerProjectInfo>> listComposerProjects() async {
  final projects = await _ensureProjectsDir();
  final out = <ComposerProjectInfo>[];
  try {
    await for (final ent in projects.list(followLinks: false)) {
      if (ent is! Directory) continue;
      final f = File('${ent.path}/project.json');
      if (!await f.exists()) continue;
      try {
        final raw = jsonDecode(await f.readAsString());
        if (raw is! Map) continue;
        final p = Map<String, dynamic>.from(raw);
        final tracks = (p['tracks'] is List) ? (p['tracks'] as List).whereType<Map>().toList() : const <Map>[];
        var notes = 0;
        for (final t in tracks) {
          if (t['notes'] is List) notes += (t['notes'] as List).length;
        }
        out.add(ComposerProjectInfo(
          dirPath: ent.path,
          name: (p['name']?.toString().trim().isNotEmpty ?? false) ? p['name'].toString().trim() : '未命名编曲',
          trackCount: tracks.length,
          noteCount: notes,
          bpm: ((p['bpm'] as num?)?.toDouble() ?? 100.0),
          steps: (p['steps'] as num?)?.toInt() ?? 32,
          modified: await f.lastModified(),
        ));
      } catch (e) {
        // 忽略无法解析的工程目录
        AppLog.w('解析工程失败 $f', e);
      }
    }
  } catch (e) {
    AppLog.w('列出编曲工程', e);
  }
  out.sort((a, b) => b.modified.compareTo(a.modified));
  return out;
}

/// 新建一个编曲工程并写入默认工程骨架，返回工程目录路径。
Future<String> createComposerProject(String name) async {
  final projects = await _ensureProjectsDir();
  final id = 'p_${DateTime.now().millisecondsSinceEpoch}';
  final dir = Directory('${projects.path}/$id');
  await dir.create(recursive: true);
  final p = defaultComposerProject();
  p['name'] = name.trim().isEmpty ? '未命名编曲' : name.trim();
  final f = File('${dir.path}/project.json');
  await f.writeAsString(const JsonEncoder.withIndent('  ').convert(p), flush: true);
  return dir.path;
}

/// 读取工程 JSON；不存在或解析失败返回 null。
Future<Map<String, dynamic>?> readComposerProject(String dirPath) async {
  try {
    final f = File('$dirPath/project.json');
    if (!await f.exists()) return null;
    final raw = jsonDecode(await f.readAsString());
    if (raw is Map) return Map<String, dynamic>.from(raw);
  } catch (_) {}
  return null;
}

/// 直接修改工程名称并写回磁盘（工程列表的重命名）。
Future<bool> renameComposerProject(String dirPath, String name) async {
  try {
    final f = File('$dirPath/project.json');
    if (!await f.exists()) return false;
    final raw = jsonDecode(await f.readAsString());
    if (raw is! Map) return false;
    final p = Map<String, dynamic>.from(raw);
    p['name'] = name.trim().isEmpty ? '未命名编曲' : name.trim();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(p), flush: true);
    await tmp.rename(f.path);
    return true;
  } catch (_) {
    return false;
  }
}

/// 删除整个编曲工程目录。
Future<bool> deleteComposerProject(String dirPath) async {
  try {
    final d = Directory(dirPath);
    if (await d.exists()) await d.delete(recursive: true);
    return true;
  } catch (_) {
    return false;
  }
}