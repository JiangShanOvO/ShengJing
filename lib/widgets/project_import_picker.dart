import 'package:material_ui/material_ui.dart';

import '../composer_engine.dart';
import '../composer_projects.dart';
import '../models.dart';
import '../studio_models.dart';
import 'common.dart';
import 'studio_kit.dart';

/// 可被导入的工程条目（单轨 / 多轨 / 编曲）。
class StudioImportProject {
  final String kind; // single | multi | composer
  final String name;
  final String folder; // 单轨/多轨：原生工程目录；编曲为空
  final String dirPath; // 编曲工程目录
  final double durationSec;
  final int trackCount;
  final double bpm;
  final int noteCount;
  final String updatedAt;
  final String sortKey;
  const StudioImportProject({
    required this.kind,
    required this.name,
    required this.folder,
    required this.dirPath,
    required this.durationSec,
    required this.trackCount,
    required this.bpm,
    required this.noteCount,
    required this.updatedAt,
    required this.sortKey,
  });

  bool get isComposer => kind == 'composer';

  String get kindLabel => kind == 'single' ? '单轨工程' : (kind == 'multi' ? '多轨工程' : '编曲工程');

  IconData get kindIcon {
    if (kind == 'single') return Icons.graphic_eq_rounded;
    if (kind == 'multi') return Icons.view_timeline_rounded;
    return Icons.piano_rounded;
  }

  Color get kindColor {
    if (kind == 'single') return StudioColors.cyan;
    if (kind == 'multi') return StudioColors.violet;
    return StudioColors.amber;
  }

  String get metaLine {
    final parts = <String>[kindLabel];
    if (kind == 'composer') {
      parts.add('$trackCount 轨');
      parts.add('$noteCount 音符');
      parts.add('${bpm.round()} BPM');
    } else {
      parts.add('$trackCount 轨');
      if (durationSec > 0) parts.add(studioFmtShort(durationSec));
    }
    if (updatedAt.isNotEmpty) parts.add(updatedAt);
    return parts.join(' · ');
  }
}

/// 用户选定的导入内容。
class StudioImportChoice {
  final StudioImportProject project;
  final String? trackId;
  final String? trackName;
  final bool mixdown; // 单轨目标：多轨/编曲混合为一条单轨
  final bool allTracks; // 多轨目标：导入全部音轨
  final int importCount;
  const StudioImportChoice({
    required this.project,
    this.trackId,
    this.trackName,
    this.mixdown = false,
    this.allTracks = false,
    this.importCount = 1,
  });
}

String _two(int v) => v.toString().padLeft(2, '0');

String _fmtDateTime(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';

String _fmtUpdatedLabel(String raw) {
  if (raw.isEmpty) return '';
  final s = raw.replaceAll('T', ' ');
  if (s.length >= 16) return s.substring(5, 16);
  return s;
}

String _safeFile(String raw) => raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '-').replaceAll(RegExp(r'\s+'), '_');

/// 弹出统一样式的「从工程导入」选择器：可直接从单轨 / 多轨 / 编曲工程中选择。
Future<StudioImportProject?> pickProjectForImport(
  BuildContext context, {
  required StudioBridge bridge,
  String? excludeFolder,
  String title = '从工程导入',
  String? subtitle,
}) {
  return showStudioSheet<StudioImportProject>(
    context,
    title: title,
    subtitle: subtitle ?? '直接选择单轨 / 多轨 / 编曲工程；不会修改原工程',
    child: _ProjectImportPickerSheet(bridge: bridge, excludeFolder: excludeFolder),
  );
}

class _ProjectImportPickerSheet extends StatefulWidget {
  final StudioBridge bridge;
  final String? excludeFolder;
  const _ProjectImportPickerSheet({required this.bridge, this.excludeFolder});

  @override
  State<_ProjectImportPickerSheet> createState() => _ProjectImportPickerSheetState();
}

class _ProjectImportPickerSheetState extends State<_ProjectImportPickerSheet> {
  final TextEditingController _search = TextEditingController();
  List<StudioImportProject> _all = const <StudioImportProject>[];
  bool _loading = true;
  String? _error;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final out = <StudioImportProject>[];
      final res = await widget.bridge.listProjects('all');
      if (res['ok'] == true) {
        final rawList = (res['projects'] as List? ?? const <dynamic>[]).whereType<Map>();
        for (final raw in rawList) {
          final p = asStringMap(raw);
          final kind = p['kind']?.toString() ?? 'single';
          if (kind != 'single' && kind != 'multi') continue;
          final folder = p['folder']?.toString() ?? '';
          if (folder.isEmpty) continue;
          if (widget.excludeFolder != null && folder == widget.excludeFolder) continue;
          final updated = p['updatedAt']?.toString() ?? '';
          out.add(StudioImportProject(
            kind: kind,
            name: p['name']?.toString() ?? '未命名工程',
            folder: folder,
            dirPath: '',
            durationSec: dblOf(p['durationSec']),
            trackCount: intOf(p['trackCount'], 1),
            bpm: 0,
            noteCount: 0,
            updatedAt: _fmtUpdatedLabel(updated),
            sortKey: updated,
          ));
        }
      }
      final composers = await listComposerProjects();
      for (final c in composers) {
        final key = _fmtDateTime(c.modified);
        out.add(StudioImportProject(
          kind: 'composer',
          name: c.name,
          folder: '',
          dirPath: c.dirPath,
          durationSec: 0,
          trackCount: c.trackCount,
          bpm: c.bpm,
          noteCount: c.noteCount,
          updatedAt: _fmtUpdatedLabel(key),
          sortKey: key,
        ));
      }
      out.sort((a, b) => b.sortKey.compareTo(a.sortKey));
      if (!mounted) return;
      setState(() {
        _all = out;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<StudioImportProject> get _filtered {
    final q = _search.text.trim().toLowerCase();
    return _all.where((p) {
      if (_filter != 'all' && p.kind != _filter) return false;
      if (q.isNotEmpty && !p.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  int _countOf(String kind) => _all.where((p) => p.kind == kind).length;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final list = _filtered;
    return SizedBox(
      height: (h * 0.62).clamp(320.0, 620.0),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: TextStyle(fontSize: 13, color: StudioColors.ink),
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索工程名称…',
              hintStyle: TextStyle(fontSize: 12.5, color: StudioColors.muted),
              prefixIcon: Icon(Icons.search_rounded, size: 19, color: StudioColors.muted),
              prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
              filled: true,
              fillColor: StudioColors.panel,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: StudioColors.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: StudioColors.cyan.withValues(alpha: 0.65)),
              ),
            ),
          ),
        ),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              _filterPill('all', '全部', _all.length),
              const SizedBox(width: 7),
              _filterPill('single', '单轨', _countOf('single')),
              const SizedBox(width: 7),
              _filterPill('multi', '多轨', _countOf('multi')),
              const SizedBox(width: 7),
              _filterPill('composer', '编曲', _countOf('composer')),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _loading
              ? Center(child: CircularProgressIndicator(color: StudioColors.cyan))
              : _error != null
                  ? _messageState(
                      icon: Icons.error_outline_rounded,
                      title: '读取工程失败',
                      sub: _error!,
                      action: SoftButton(label: '重试', icon: Icons.refresh_rounded, onTap: _load),
                    )
                  : list.isEmpty
                      ? _messageState(
                          icon: Icons.inbox_rounded,
                          title: _all.isEmpty ? '还没有可导入的工程' : '没有匹配的工程',
                          sub: _all.isEmpty ? '先在单轨精修 / 多轨混音 / 编曲里创建工程，或先用「导入工程文件」恢复工程 ZIP。' : '换个分类或搜索关键词试试',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(14, 2, 14, 24),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) => _projectTile(list[i]),
                        ),
        ),
      ]),
    );
  }

  Widget _filterPill(String value, String label, int count) {
    final selected = _filter == value;
    return GestureDetector(
      key: ValueKey('import_filter_$value'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _filter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? StudioColors.cyan.withValues(alpha: 0.16) : StudioColors.panel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? StudioColors.cyan.withValues(alpha: 0.55) : StudioColors.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? StudioColors.cyan : StudioColors.soft)),
          const SizedBox(width: 5),
          Text('$count', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: selected ? StudioColors.cyan : StudioColors.muted)),
        ]),
      ),
    );
  }

  Widget _projectTile(StudioImportProject p) {
    final c = p.kindColor;
    final id = p.isComposer ? p.dirPath : p.folder;
    return Material(
      key: ValueKey('import_project_${p.kind}_$id'),
      color: StudioColors.panel,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.pop(context, p),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: StudioColors.line),
          ),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: Icon(p.kindIcon, size: 20, color: c),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                const SizedBox(height: 3),
                Text(p.metaLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
              ]),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: c.withValues(alpha: 0.35)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.download_rounded, size: 13, color: c),
                const SizedBox(width: 3),
                Text('导入', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _messageState({required IconData icon, required String title, required String sub, Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 38, color: StudioColors.muted),
          const SizedBox(height: 10),
          Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: StudioColors.ink)),
          const SizedBox(height: 6),
          Text(sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: StudioColors.muted, height: 1.5)),
          if (action != null) ...[const SizedBox(height: 12), action],
        ]),
      ),
    );
  }
}

/// 选定工程后，进一步选择导入内容（音轨 / 混音全部）。
/// [targetMode]：single（新建单轨）、multi（新建多轨）、multi_append（追加到当前多轨）。
Future<StudioImportChoice?> pickImportChoice(
  BuildContext context,
  StudioBridge bridge,
  StudioImportProject project, {
  required String targetMode,
}) async {
  if (project.kind == 'single') {
    return StudioImportChoice(project: project, allTracks: true, importCount: 1);
  }
  final singleTarget = targetMode == 'single';
  if (project.kind == 'multi') {
    final res = await bridge.projectTracks(project.folder);
    if (!context.mounted) return null;
    if (res['ok'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('读取工程音轨失败：${res['error'] ?? '未知错误'}')));
      return null;
    }
    final tracks = (res['tracks'] as List? ?? const <dynamic>[])
        .whereType<Map>()
        .map((e) => asStringMap(e))
        .where((t) => t['empty'] != true && dblOf(t['durationSec']) > 0)
        .toList();
    if (tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('该工程里没有可导入的音频音轨')));
      return null;
    }
    final options = <Widget>[];
    if (singleTarget) {
      options.add(_ImportOptionTile(
        key: const ValueKey('import_choice_mixdown'),
        icon: Icons.merge_type_rounded,
        color: StudioColors.cyan,
        label: '混音全部音轨 → 单轨',
        sub: '保留音量、声像、效果链与剪辑的混音结果',
        onTap: () => Navigator.pop(context, StudioImportChoice(project: project, mixdown: true, importCount: 1)),
      ));
    } else {
      options.add(_ImportOptionTile(
        key: const ValueKey('import_choice_all'),
        icon: Icons.layers_rounded,
        color: StudioColors.violet,
        label: '导入全部音轨（${tracks.length} 轨）',
        sub: '每条音轨作为独立音轨加入',
        onTap: () => Navigator.pop(context, StudioImportChoice(project: project, allTracks: true, importCount: tracks.length)),
      ));
    }
    for (final t in tracks) {
      final id = t['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final name = t['name']?.toString() ?? '音轨';
      final dur = studioFmtShort(dblOf(t['durationSec']));
      options.add(_ImportOptionTile(
        key: ValueKey('import_choice_track_$id'),
        icon: Icons.graphic_eq_rounded,
        color: StudioColors.cyan,
        label: '仅导入音轨：$name',
        sub: '$dur · 独立提取为一条音轨',
        onTap: () => Navigator.pop(context, StudioImportChoice(
          project: project,
          trackId: id,
          trackName: name,
          allTracks: false,
          importCount: 1,
        )),
      ));
    }
    return showStudioSheet<StudioImportChoice>(
      context,
      title: '选择导入内容',
      subtitle: '${project.name} · ${project.kindLabel}',
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        shrinkWrap: true,
        itemCount: options.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) => options[i],
      ),
    );
  }

  // 编曲工程
  final raw = await readComposerProject(project.dirPath);
  if (!context.mounted) return null;
  if (raw == null) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('无法读取该编曲工程')));
    return null;
  }
  final rawTracks = raw['tracks'];
  final tracks = rawTracks is List
      ? rawTracks
          .whereType<Map>()
          .where((t) => t['notes'] is List && (t['notes'] as List).isNotEmpty)
          .toList()
      : const <Map>[];
  if (tracks.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('该编曲工程还没有任何音符，无法导入')));
    return null;
  }
  final options = <Widget>[];
  options.add(_ImportOptionTile(
    key: const ValueKey('import_choice_composer_mix'),
    icon: singleTarget ? Icons.merge_type_rounded : Icons.layers_rounded,
    color: StudioColors.amber,
    label: singleTarget ? '混音全部音轨 → 单轨' : '导入全部音轨（${tracks.length} 轨）',
    sub: singleTarget ? '把编曲工程完整渲染成一条单轨音频' : '每个有音符的音轨渲染为一条独立音轨',
    onTap: () => Navigator.pop(context, StudioImportChoice(
      project: project,
      mixdown: true,
      allTracks: true,
      importCount: tracks.length,
    )),
  ));
  for (final t in tracks) {
    final id = t['id']?.toString() ?? '';
    if (id.isEmpty) continue;
    final name = t['name']?.toString() ?? '音轨';
    options.add(_ImportOptionTile(
      key: ValueKey('import_choice_composer_track_$id'),
      icon: Icons.piano_rounded,
      color: StudioColors.violet,
      label: '仅导入音轨：$name',
      sub: '渲染该音轨的乐器音色为一条独立音频',
      onTap: () => Navigator.pop(context, StudioImportChoice(
        project: project,
        trackId: id,
        trackName: name,
        allTracks: false,
        importCount: 1,
      )),
    ));
  }
  return showStudioSheet<StudioImportChoice>(
    context,
    title: '选择导入内容',
    subtitle: '${project.name} · ${project.kindLabel}',
    child: ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      shrinkWrap: true,
      itemCount: options.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => options[i],
    ),
  );
}

class _ImportOptionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String sub;
  final VoidCallback onTap;
  const _ImportOptionTile({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.sub,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: StudioColors.panel,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, size: 19, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                const SizedBox(height: 2),
                Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.35)),
              ]),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 20, color: color),
          ]),
        ),
      ),
    );
  }
}

/// 把编曲工程渲染成 WAV 文件列表（供单轨/多轨工程导入）。
/// [fullMix] 为 true 时渲染整首混音；否则按 [trackId] 渲染单轨（为空则全部有音符音轨）。
Future<List<Map<String, dynamic>>> renderComposerImportFiles(
  StudioImportProject project, {
  String? trackId,
  bool fullMix = false,
}) async {
  final raw = await readComposerProject(project.dirPath);
  if (raw == null) throw Exception('无法读取该编曲工程');
  final root = await composerRoot();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final safeProject = _safeFile(project.name);
  final files = <Map<String, dynamic>>[];
  if (fullMix) {
    final bytes = await renderComposerWav(raw, tail: false);
    final path = '$root/stems/import_${stamp}_mix_$safeProject.wav';
    await writeWavFile(path, bytes);
    files.add(<String, dynamic>{
      'name': '$safeProject（混音）.wav',
      'path': path,
      'container': 'wav',
      'sampleRate': kComposerRate,
      'channels': 2,
      'bitDepth': 16,
    });
    return files;
  }
  final rawTracks = raw['tracks'];
  final tracks = rawTracks is List ? rawTracks.whereType<Map>().toList() : const <Map>[];
  for (final t in tracks) {
    final id = t['id']?.toString();
    if (id == null || id.isEmpty) continue;
    if (trackId != null && trackId.isNotEmpty && id != trackId) continue;
    final notes = t['notes'];
    if (notes is! List || notes.isEmpty) continue;
    final bytes = await renderComposerWav(raw, onlyTrackId: id, tail: false);
    final safe = _safeFile(t['name']?.toString() ?? '音轨');
    final path = '$root/stems/import_${stamp}_${files.length}_${safe}_$safeProject.wav';
    await writeWavFile(path, bytes);
    files.add(<String, dynamic>{
      'name': '$safe.wav',
      'path': path,
      'container': 'wav',
      'sampleRate': kComposerRate,
      'channels': 2,
      'bitDepth': 16,
    });
  }
  return files;
}

/// 根据选择创建新的单轨工程，返回原生工程信息（含 ok/id/folder/tracks…）。
Future<Map<String, dynamic>> createSingleFromImport(StudioBridge bridge, StudioImportChoice choice) async {
  final p = choice.project;
  final Map<String, dynamic> res;
  if (p.isComposer) {
    final files = await renderComposerImportFiles(
      p,
      trackId: choice.mixdown ? null : choice.trackId,
      fullMix: choice.mixdown,
    );
    if (files.isEmpty) throw Exception('该编曲工程没有可渲染的音轨');
    res = await bridge.createSingle([files.first]);
  } else {
    res = await bridge.createSingleFromProject(
      p.folder,
      trackId: choice.mixdown ? null : choice.trackId,
      mixdown: choice.mixdown,
      name: '${p.name} · 导入',
    );
  }
  if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '创建单轨工程失败');
  return res;
}

/// 根据选择创建新的多轨工程（编曲工程会渲染全部分轨）。
Future<Map<String, dynamic>> createMultiFromImport(StudioBridge bridge, StudioImportChoice choice) async {
  final p = choice.project;
  final Map<String, dynamic> res;
  if (p.isComposer) {
    final files = await renderComposerImportFiles(
      p,
      trackId: choice.allTracks ? null : choice.trackId,
      fullMix: false,
    );
    if (files.isEmpty) throw Exception('该编曲工程没有可渲染的音轨');
    res = await bridge.createMulti(files, name: '${p.name} · 导入');
  } else {
    res = await bridge.createMultiFromProject(
      p.folder,
      trackId: choice.allTracks ? null : choice.trackId,
      name: '${p.name} · 导入',
    );
  }
  if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '创建多轨工程失败');
  return res;
}