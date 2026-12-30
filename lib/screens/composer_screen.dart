import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../bridge.dart';
import '../composer_engine.dart';
import '../composer_projects.dart';
import '../live_models.dart';
import '../midi_file.dart';
import '../native_files.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/project_library_kit.dart';
import '../widgets/studio_kit.dart';
import '../workbench_cache.dart';

/// 编曲入口：与「音频处理」一致，先选择/新建工程文件，再进入编曲工作台。
class ComposerScreen extends StatefulWidget {
  const ComposerScreen({super.key});

  @override
  State<ComposerScreen> createState() => _ComposerScreenState();
}

class _ComposerScreenState extends State<ComposerScreen> {
  List<ComposerProjectInfo> _projects = const [];
  bool _loading = true;
  bool _importing = false;
  String? _openId;

  int get _totalTracks => _projects.fold<int>(0, (sum, p) => sum + p.trackCount);
  int get _totalNotes => _projects.fold<int>(0, (sum, p) => sum + p.noteCount);

  @override
  void initState() {
    super.initState();
    // 先用首页/上次的缓存直接渲染工程卡片，避免进页面先闪一下加载态再换卡片。
    final cached = WorkbenchCache.composerProjects;
    if (cached != null) {
      _projects = cached;
      _loading = false;
    }
    _load();
  }

  Future<void> _load() async {
    final list = await listComposerProjects();
    if (!mounted) return;
    WorkbenchCache.setComposerProjects(list);
    if (_loading || !WorkbenchCache.sameComposer(_projects, list)) {
      setState(() {
        _projects = list;
        _loading = false;
      });
    }
  }

  String _fmtTime(DateTime d) {
    final now = DateTime.now();
    final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return '今天 $hm';
    return '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} $hm';
  }

  Future<String?> _askName({required String title, required String initial, required String action}) async {
    final ctrl = TextEditingController(text: initial);
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: '工程名称', counterText: ''),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(action)),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _openEditor(String dir, String name) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _ComposerEditorPage(dirPath: dir, fallbackName: name),
    ));
    if (mounted) await _load();
  }

  Future<void> _newProject() async {
    final name = await _askName(title: '新建编曲工程', initial: '未命名编曲', action: '创建');
    if (name == null || name.trim().isEmpty) return;
    final dir = await createComposerProject(name);
    if (!mounted) return;
    await _openEditor(dir, name.trim());
  }

  Future<void> _importProjectZip() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final res = await StudioBridge().importProjectZip();
      if (!mounted) return;
      if (res['cancelled'] == true) return;
      if (res['ok'] != true) {
        final msg = res['error']?.toString() ?? '导入失败';
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('无法导入工程文件'),
            content: Text(msg, style: const TextStyle(fontSize: 12.5, height: 1.5)),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
          ),
        );
        return;
      }
      final kind = res['kind']?.toString() ?? 'composer';
      final name = res['name']?.toString() ?? '未命名编曲';
      if (kind != 'composer') {
        final where = kind == 'multi' ? '多轨混音' : '单轨精修';
        final libName = kind == 'multi' ? '多轨音频处理' : '音频处理';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入工程「$name」到「$where」，请到左侧抽屉的「$libName」查看')));
        return;
      }
      final dir = res['dir']?.toString() ?? '';
      await _load();
      if (!mounted) return;
      if (dir.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入编曲工程「$name」')));
        await _openEditor(dir, name);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入编曲工程「$name」')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '导入工程失败'))));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _rename(ComposerProjectInfo p) async {
    final name = await _askName(title: '重命名工程', initial: p.name, action: '保存');
    if (name == null || name.trim().isEmpty) return;
    await renameComposerProject(p.dirPath, name);
    if (mounted) await _load();
  }

  Future<void> _exportProject(ComposerProjectInfo p) async {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('正在打包导出「${p.name}」的工程文件…')));
    final res = await StudioBridge().exportProjectDir(p.dirPath, name: p.name);
    if (!mounted) return;
    if (res['ok'] == true) {
      final path = res['path']?.toString() ?? 'Download/声镜/工程导出';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已导出工程文件'),
          content: Text('编曲工程已打包为 ZIP：\n$path', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：${res['error'] ?? '未知错误'}')));
    }
  }

  Future<void> _delete(ComposerProjectInfo p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除编曲工程'),
        content: Text('确定删除「${p.name}」？该工程内的音轨与音符将一并删除，无法恢复。', style: TextStyle(fontSize: 13, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.orangeDeep),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await deleteComposerProject(p.dirPath);
    if (mounted) await _load();
  }

@override
  Widget build(BuildContext context) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: AppColors.blue700));
    }
    final sheet = RefreshIndicator(
      color: AppColors.blue600,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProjectLibraryHeader(
              title: '编曲工程',
              subtitle: '钢琴卷帘 · 内置乐器 · 自动保存 · 可导出 / 导入工程 ZIP',
              onRefresh: _load,
            ),
            const SizedBox(height: 14),
            ProjectSummaryBanner(
              icon: Icons.piano_rounded,
              title: '共 ${_projects.length} 个编曲工程 · $_totalTracks 轨 · $_totalNotes 音符',
              subtitle: '工程自动保存在本机 · 支持 ZIP 导入 / 导出与多轨导入分轨',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: GradientButton(
                    key: const ValueKey('composer_new'),
                    label: '新建编曲工程',
                    icon: Icons.add_rounded,
                    height: 46,
                    fontSize: 13,
                    onTap: _newProject,
                  ),
                ),
                const SizedBox(width: 8),
                _importButton(),
              ],
            ),
            const SizedBox(height: 10),
            if (_projects.isEmpty)
              ProjectEmptyCard(
                icon: Icons.library_music_outlined,
                title: '还没有编曲工程',
                description: '新建一个编曲工程开始写谱，或导入之前导出的编曲工程 ZIP。\n每个工程都会自动保存，重新进入可继续编辑。',
                actions: [
                  SoftButton(
                    label: '导入工程文件',
                    icon: Icons.folder_open_rounded,
                    bg: AppColors.sky100,
                    fg: AppColors.blue700,
                    onTap: _importing ? null : _importProjectZip,
                  ),
                ],
              )
            else ...[
              ProjectSectionBar(title: '全部编曲', countText: '${_projects.length} 个'),
              for (final p in _projects) _projectCard(p),
              const SizedBox(height: 2),
              Text(
                '左滑编曲工程可快速重命名或删除，长按或点 ⋮ 可导出工程文件（ZIP）；\n导出的工程 ZIP 可通过「导入工程文件」恢复到编曲工程库。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
    if (MediaQuery.orientationOf(context) == Orientation.landscape) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: sheet),
      );
    }
    return sheet;
  }

  Future<void> _showActions(ComposerProjectInfo p) {
    return showProjectActionSheet(
      context,
      title: p.name,
      subtitle: '编曲工程 · ${p.trackCount} 轨 · ${p.noteCount} 音符 · ${p.bpm.round()} BPM',
      onExport: () => _exportProject(p),
      onRename: () => _rename(p),
      onDelete: () => _delete(p),
    );
  }

  Widget _importButton() {
    final enabled = !_importing;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Material(
        key: const ValueKey('composer_import_project'),
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: enabled ? _importProjectZip : null,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_importing)
                  SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue700))
                else
                  Icon(Icons.folder_open_rounded, size: 18, color: AppColors.blue700),
                const SizedBox(width: 6),
                Text('导入工程文件', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.blue700)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _projectCard(ComposerProjectInfo p) {
    final fmtTime = _fmtTime(p.modified);
    final id = p.dirPath;
    return SwipeRevealCard(
      key: ValueKey('composer_swipe_$id'),
      opened: _openId == id,
      onOpenChanged: (open) => setState(() => _openId = open ? id : null),
      onRename: () => _rename(p),
      onDelete: () => _delete(p),
      onTap: () => _openEditor(p.dirPath, p.name),
      child: AppCard(
        key: ValueKey('composer_project_$id'),
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.fromLTRB(14, 14, 6, 12),
        radius: 22,
        onTap: () => _openEditor(p.dirPath, p.name),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.piano_rounded, size: 22, color: AppColors.blue700),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                      const SizedBox(height: 3),
                      Text(fmtTime, style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.3)),
                      const SizedBox(height: 2),
                      Text('${p.trackCount} 轨 · ${p.noteCount} 音符 · ${p.bpm.round()} BPM · ${p.steps} 步',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                IconButton(
                  key: ValueKey('composer_menu_$id'),
                  tooltip: '工程操作',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                  padding: EdgeInsets.zero,
                  onPressed: () => _showActions(p),
                  icon: Icon(Icons.more_vert_rounded, size: 19, color: AppColors.muted),
                ),
                Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: BoxDecoration(color: AppColors.sky50, shape: BoxShape.circle),
                  child: Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.blue700),
                ),
                const SizedBox(width: 4),
              ],
            ),
            const SizedBox(height: 10),
            Container(height: 1, color: AppColors.line),
            const SizedBox(height: 9),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Pill(
                  text: '编曲',
                  icon: Icons.piano_rounded,
                  fontSize: 10.2,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                ),
                Pill(
                  text: '${p.trackCount} 条音轨',
                  icon: Icons.layers_rounded,
                  fg: AppColors.muted,
                  bg: AppColors.sky50,
                  fontSize: 10.2,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                ),
                Pill(
                  text: '${p.noteCount} 个音符',
                  icon: Icons.music_note_rounded,
                  fg: AppColors.muted,
                  bg: AppColors.sky50,
                  fontSize: 10.2,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                ),
                Pill(
                  text: '${p.bpm.round()} BPM',
                  icon: Icons.speed_rounded,
                  fg: AppColors.muted,
                  bg: AppColors.sky50,
                  fontSize: 10.2,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ComposerEditorPage extends StatelessWidget {
  final String dirPath;
  final String fallbackName;
  const _ComposerEditorPage({required this.dirPath, required this.fallbackName});

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return Scaffold(
      backgroundColor: AppColors.white,
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.canvasGradient),
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(4, landscape ? 0 : 4, 12, 0),
              child: Row(children: [
                IconButton(
                  key: const ValueKey('composer_editor_back'),
                  tooltip: '返回工程列表',
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 40, height: 34),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.arrow_back_rounded, size: 21, color: AppColors.ink),
                ),
                Icon(Icons.piano_rounded, size: 16, color: AppColors.blue700),
                const SizedBox(width: 5),
                Expanded(child: Text('编曲工作台 · $fallbackName', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: landscape ? 13.5 : 15, fontWeight: FontWeight.w800, color: AppColors.ink))),
                if (!landscape) Text('自动保存', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.muted)),
              ]),
            ),
            Expanded(child: ComposerWorkbenchScreen(projectDir: dirPath)),
          ]),
        ),
      ),
    );
  }
}

class ComposerWorkbenchScreen extends StatefulWidget {
  final String projectDir;
  const ComposerWorkbenchScreen({super.key, required this.projectDir});

  @override
  State<ComposerWorkbenchScreen> createState() => _ComposerWorkbenchScreenState();
}

class _ComposerWorkbenchScreenState extends State<ComposerWorkbenchScreen> {
  final ComposerBridge _cb = ComposerBridge();
  final RecorderBridge _rec = RecorderBridge();
  String _root = '';
  Map<String, dynamic> _project = defaultComposerProject();
  int _selectedTrack = 0;
  double _noteLen = 1.0;
  int _octaveBase = 48;
  /// 当前在钢琴卷帘里选中的主音符（指向工程里的同一个 Map）。
  Map? _selNote;
  /// 多选/框选中的全部音符（始终包含 _selNote）。
  final List<Map> _selNotes = <Map>[];
  /// 钢琴卷帘水平缩放：每拍像素宽度（滑块 20–200，默认 52）。
  double _beatWidth = 52.0;
  /// 卷帘工具：tap=点选/添加，marquee=框选，move=拖动移动。
  String _rollTool = 'tap';
  /// 框选矩形（卷帘内容坐标）。
  Rect? _marqueeRect;
  Offset? _panStart;
  List<_MoveSnap>? _moveSnapshot;
  /// 卷帘内部剪贴板（复制/粘贴音符）。
  List<Map<String, dynamic>> _clipNotes = <Map<String, dynamic>>[];
  double _clipSpan = 0;
  double _resizeBaseDur = 0.5;
  double _resizeAccum = 0;
  bool _loaded = false;
  String _saveState = '已自动保存';
  Timer? _saveTimer;
  bool _busy = false;
  String _busyText = '';
  bool _previewing = false;
  Timer? _previewTimer;
  String? _error;
  /// 编曲撤销/重做历史栈（工程快照，上限 50 步）。
  final List<Map<String, dynamic>> _undoStack = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _redoStack = <Map<String, dynamic>>[];
  final TextEditingController _nameCtrl = TextEditingController();

  List<Map<String, dynamic>> get _tracks {
    final raw = _project['tracks'];
    if (raw is List) return raw.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  Map<String, dynamic>? get _selTrack {
    final t = _tracks;
    if (t.isEmpty) return null;
    return t[_selectedTrack.clamp(0, t.length - 1)];
  }

  File get _projectFile => File('$_root/project.json');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _previewTimer?.cancel();
    _cb.stopFile();
    _nameCtrl.dispose();
    if (_loaded && _root.isNotEmpty) _writeProjectNow();
    super.dispose();
  }

  Future<void> _load() async {
    _root = widget.projectDir;
    try {
      await Directory(_root).create(recursive: true);
      final f = _projectFile;
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is Map) {
          final p = Map<String, dynamic>.from(raw);
          if (p['tracks'] is List && (p['tracks'] as List).isNotEmpty) {
            _project = p;
          }
        }
      }
    } catch (_) {}
    if (!mounted) return;
    final sel = _selTrack;
    if (sel != null) _syncOctave(sel);
    _nameCtrl.text = _project['name']?.toString() ?? '未命名编曲';
    _beatWidth = (((_project['beatWidth'] as num?)?.toDouble() ?? 52.0)).clamp(20.0, 200.0);
    _clearSelection();
    setState(() => _loaded = true);
  }

  void _clearSelection() {
    _selNote = null;
    _selNotes.clear();
  }

  void _selectOnly(Map? note) {
    _selNotes.clear();
    if (note != null) _selNotes.add(note);
    _selNote = note;
  }

  /// 当前吸附步长：大音符保持半拍栅格，1/4、1/8、1/16 拍音符自动细化到对应精度。
  double _snapBeat() => math.min(0.5, math.max(0.0625, _noteLen));

  /// 选中音符 ± 按钮的步长：小音符用自身时值，大音符用半拍。
  double _durStep() => math.min(0.5, math.max(0.0625, _noteLen));

  /// 找到与该音高区间冲突的音符（用于选中提示/定位）。
  Map? _overlapNote(List list, int pitch, double start, double dur, {Map? except}) {
    const eps = 1e-6;
    for (final e in list) {
      if (e is! Map || identical(e, except)) continue;
      if (((e['pitch'] as num?)?.toInt() ?? -1) != pitch) continue;
      final s = (e['start'] as num?)?.toDouble() ?? 0;
      final d = (e['dur'] as num?)?.toDouble() ?? 0.5;
      if (start < s + d - eps && start + dur > s + eps) return e;
    }
    return null;
  }

  /// 选中音符可用的最大时长：不能压到同一音高的下一个音符，也不能超过工程末尾。
  double _maxDurFor(List list, Map note, int steps) {
    final pitch = (note['pitch'] as num?)?.toInt() ?? 60;
    final start = (note['start'] as num?)?.toDouble() ?? 0;
    var limit = steps * 0.5 - start;
    for (final e in list) {
      if (e is! Map || identical(e, note)) continue;
      if (((e['pitch'] as num?)?.toInt() ?? -1) != pitch) continue;
      final s = (e['start'] as num?)?.toDouble() ?? 0;
      if (s > start + 1e-6) limit = math.min(limit, s - start);
    }
    return math.max(0.0625, limit);
  }

  double _clampDurFor(List list, Map note, double want, int steps) {
    final maxDur = _maxDurFor(list, note, steps);
    const q = 0.0625;
    final maxUnits = math.max(1, (maxDur / q + 1e-6).floor());
    final units = (want / q).round().clamp(1, maxUnits);
    return units * q;
  }

  void _changeSelectedDur(double delta) {
    final sel = _selTrack;
    if (sel == null) return;
    final steps = ((_project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
    final list = sel['notes'] as List;
    final targets = _selNotes.where((n) => list.any((e) => identical(e, n))).toList();
    if (targets.isEmpty) return;
    var changed = false;
    String? blocked;
    final updates = <Map, double>{};
    for (final note in targets) {
      final cur = (note['dur'] as num?)?.toDouble() ?? 0.5;
      final next = _clampDurFor(list, note, cur + delta, steps);
      updates[note] = next;
      if ((next - cur).abs() > 1e-6) {
        changed = true;
      } else {
        blocked ??= delta > 0 ? '已到最大时长（不能压到同一音高的下一个音符）' : '已到最短时值（1/16 拍）';
      }
    }
    if (!changed) {
      setState(() => _error = blocked);
      return;
    }
    _mutate(() {
      for (final e in updates.entries) {
        e.key['dur'] = e.value;
      }
      _error = null;
    });
  }

  void _setSelectedExpr(String key, double value) {
    final sel = _selTrack;
    if (sel == null) return;
    final list = sel['notes'] as List;
    final targets = _selNotes.where((n) => list.any((e) => identical(e, n))).toList();
    if (targets.isEmpty) return;
    _mutate(() {
      for (final n in targets) {
        n[key] = value;
      }
      _error = null;
    });
  }

  void _deleteSelectedNote() {
    final sel = _selTrack;
    if (sel == null) return;
    final note = _selNote;
    if (note == null) return;
    final list = sel['notes'] as List;
    _mutate(() {
      list.removeWhere((e) => _selNotes.any((n) => identical(e, n)));
      _clearSelection();
      _error = null;
    });
  }

  void _copySelected() {
    final sel = _selTrack;
    if (sel == null) return;
    final list = sel['notes'] as List;
    final targets = _selNotes.where((n) => list.any((e) => identical(e, n))).toList();
    if (targets.isEmpty) return;
    var minStart = double.infinity;
    var maxEnd = 0.0;
    for (final e in targets) {
      final s = (e['start'] as num?)?.toDouble() ?? 0;
      final d = (e['dur'] as num?)?.toDouble() ?? 0.5;
      if (s < minStart) minStart = s;
      if (s + d > maxEnd) maxEnd = s + d;
    }
    _clipNotes = [
      for (final e in targets)
        <String, dynamic>{
          'start': ((e['start'] as num?)?.toDouble() ?? 0) - minStart,
          'dur': (e['dur'] as num?)?.toDouble() ?? 0.5,
          'pitch': (e['pitch'] as num?)?.toInt() ?? 60,
          'vel': (e['vel'] as num?)?.toDouble() ?? 0.85,
          'vib': (e['vib'] as num?)?.toDouble() ?? 0.0,
          'vibRate': (e['vibRate'] as num?)?.toDouble() ?? 5.5,
          'glide': (e['glide'] as num?)?.toDouble() ?? 0.0,
        },
    ];
    _clipSpan = math.max(0.0625, maxEnd - minStart);
    setState(() => _error = null);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('已复制 ${_clipNotes.length} 个音符，点「粘贴」插入')));
  }

  void _pasteClipboard() {
    final sel = _selTrack;
    if (sel == null || _clipNotes.isEmpty) return;
    final steps = ((_project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
    final totalBeats = steps * 0.5;
    final list = sel['notes'] as List;
    final snap = _snapBeat();
    double baseStart = 0.0;
    if (_selNotes.isNotEmpty) {
      baseStart = _selNotes
          .map((e) => (e['start'] as num?)?.toDouble() ?? 0)
          .reduce(math.min) + _clipSpan;
    }
    for (var k = 0; k < 512; k++) {
      final shift = baseStart + k * snap;
      var ok = true;
      for (final c in _clipNotes) {
        final cs = shift + (c['start'] as num).toDouble();
        final cd = (c['dur'] as num).toDouble();
        final cp = (c['pitch'] as num).toInt();
        if (cs < -1e-6 || cs + cd > totalBeats + 1e-6 || _overlapNote(list, cp, cs, cd) != null) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      final created = <Map>[];
      _mutate(() {
        for (final c in _clipNotes) {
          final n = <String, dynamic>{
            'start': shift + (c['start'] as num).toDouble(),
            'dur': (c['dur'] as num).toDouble(),
            'pitch': (c['pitch'] as num).toInt(),
            'vel': (c['vel'] as num?)?.toDouble() ?? 0.85,
            'vib': (c['vib'] as num?)?.toDouble() ?? 0.0,
            'vibRate': (c['vibRate'] as num?)?.toDouble() ?? 5.5,
            'glide': (c['glide'] as num?)?.toDouble() ?? 0.0,
          };
          list.add(n);
          created.add(n);
        }
        _selNotes
          ..clear()
          ..addAll(created);
        _selNote = created.isEmpty ? null : created.first;
        _error = null;
      });
      return;
    }
    setState(() => _error = '粘贴位置不足：请缩短音符或扩大工程长度');
  }

  void _syncOctave(Map<String, dynamic> track) {
    final info = composerInstrumentOf(track['instrument']?.toString() ?? 'piano');
    _octaveBase = info.drum ? 36 : info.baseMidi;
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    setState(() => _saveState = '正在保存…');
    _saveTimer = Timer(const Duration(milliseconds: 450), () async {
      await _writeProjectNow();
      if (!mounted) return;
      setState(() => _saveState = '已自动保存 ${TimeOfDay.now().format(context)}');
    });
  }

  Future<void> _writeProjectNow() async {
    if (_root.isEmpty || !_loaded) return;
    try {
      final tmp = File('$_root/project.json.tmp');
      await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(_project), flush: true);
      await tmp.rename(_projectFile.path);
    } catch (_) {}
  }

  void _mutate(VoidCallback fn) {
    _undoStack.add(_deepCopyProject());
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
    setState(fn);
    _scheduleSave();
  }

  Map<String, dynamic> _deepCopyProject() => jsonDecode(jsonEncode(_project)) as Map<String, dynamic>;

  bool get _canUndo => _undoStack.isNotEmpty && !_busy;

  bool get _canRedo => _redoStack.isNotEmpty && !_busy;

  void _undo() {
    if (!_canUndo) return;
    _redoStack.add(_deepCopyProject());
    setState(() => _project = _undoStack.removeLast());
    _scheduleSave();
  }

  void _redo() {
    if (!_canRedo) return;
    _undoStack.add(_deepCopyProject());
    setState(() => _project = _redoStack.removeLast());
    _scheduleSave();
  }

  Future<void> _addTrack() async {
    final inst = await showModalBottomSheet<ComposerInstrumentInfo>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const _ComposerInstrumentPicker(),
    );
    if (inst == null || !mounted) return;
    final tracks = _tracks;
    final t = newComposerTrack(inst.id, tracks.length);
    // 鼓组默认步长 0.5 拍
    _mutate(() {
      (_project['tracks'] as List).add(t);
      _selectedTrack = tracks.length;
      _clearSelection();
      _syncOctave(t);
    });
  }

  void _deleteTrack() {
    final tracks = _tracks;
    if (tracks.length <= 1) {
      setState(() => _error = '至少保留一条音轨；可清空该轨音符代替删除。');
      return;
    }
    _mutate(() {
      (_project['tracks'] as List).removeAt(_selectedTrack);
      _selectedTrack = _selectedTrack.clamp(0, tracks.length - 2);
      _clearSelection();
      final s = _selTrack;
      if (s != null) _syncOctave(s);
    });
  }

  Future<void> _preview() async {
    if (_busy) return;
    if (_previewing) {
      await _cb.stopFile();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewing = false);
      return;
    }
    setState(() {
      _busy = true;
      _busyText = '正在合成预览…';
      _error = null;
    });
    try {
      final bytes = await renderComposerWav(_project, tail: false);
      final path = '$_root/tmp/preview.wav';
      await writeWavFile(path, bytes);
      final res = await _cb.playFile(path);
      if (!mounted) return;
      if (res['ok'] != true) {
        setState(() {
          _busy = false;
          _error = res['error']?.toString() ?? '预览播放失败';
        });
        return;
      }
      setState(() {
        _busy = false;
        _previewing = true;
      });
      _previewTimer?.cancel();
      _previewTimer = Timer.periodic(const Duration(milliseconds: 300), (_) async {
        final st = await _cb.status();
        if (!mounted) return;
        if (st['playing'] != true) {
          _previewTimer?.cancel();
          if (_previewing) setState(() => _previewing = false);
        } else if (_previewing) {
          setState(() {});
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e, fallback: '预览合成失败');
        });
      }
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    String container = 'mp3';
    int sampleRate = 48000;
    int bitDepth = 16;
    int bitrate = 192;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        Widget chip(String label, bool active, VoidCallback onTap) => GestureDetector(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: active ? AppColors.sky100 : AppColors.sky50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: active ? AppColors.blue700 : AppColors.line),
                ),
                child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: active ? AppColors.blue800 : AppColors.inkSoft)),
              ),
            );
        return Container(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + MediaQuery.paddingOf(ctx).bottom),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 12),
            Text('导出编曲成品', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 3),
            Text('自定义格式与规格，写入「下载/声镜/转换」。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
            const SizedBox(height: 12),
            _sheetLabel('格式'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final f in const ['wav', 'mp3', 'm4a', 'flac', 'ogg']) chip(f.toUpperCase(), container == f, () => setSheet(() {
                    container = f;
                    if (f == 'flac' || f == 'ogg') bitDepth = 16;
                  })),
            ]),
            _sheetLabel('采样率'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final sr in const [44100, 48000, 96000]) chip('${sr ~/ 1000} kHz', sampleRate == sr, () => setSheet(() => sampleRate = sr)),
            ]),
            if (container == 'wav') ...[
              _sheetLabel('位深'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final bd in const [16, 24]) chip('$bd-bit', bitDepth == bd, () => setSheet(() => bitDepth = bd)),
              ]),
            ],
            if (const ['mp3', 'm4a', 'ogg'].contains(container)) ...[
              _sheetLabel('码率'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final br in const [128, 192, 256, 320]) chip('$br kbps', bitrate == br, () => setSheet(() => bitrate = br)),
              ]),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('开始渲染并导出'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.blue700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ])),
        );
      }),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _busyText = '正在渲染并导出…';
      _error = null;
    });
    try {
      final bytes = await renderComposerWav(_project);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final wavPath = '$_root/tmp/export_$stamp.wav';
      await writeWavFile(wavPath, bytes);
      final name = (_project['name']?.toString() ?? '编曲').trim();
      final safeName = name.isEmpty ? '编曲' : name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final res = await _rec.convertAudio({
        'items': [
          {'name': '$safeName.wav', 'path': wavPath, 'container': 'wav', 'sampleRate': kComposerRate, 'channels': 2, 'bitDepth': 16},
        ],
        'container': container,
        'sampleRate': container == 'ogg' ? 48000 : sampleRate,
        'bitDepth': container == 'wav' ? bitDepth : 16,
        'bitrateKbps': bitrate,
        'channels': 2,
      });
      try { await File(wavPath).delete(); } catch (_) {}
      if (!mounted) return;
      setState(() => _busy = false);
      if (res['ok'] != true) {
        setState(() => _error = res['error']?.toString() ?? '导出失败');
        return;
      }
      final outputs = res['files'];
      final path = outputs is List && outputs.isNotEmpty && outputs.first is Map ? (outputs.first as Map)['path']?.toString() ?? res['folder']?.toString() : res['folder']?.toString();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('导出完成'),
          content: Text('已保存到：\n${path ?? '下载/声镜/转换'}', style: TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e, fallback: '导出失败');
        });
      }
    }
  }

  String get _safeName {
    final name = (_project['name']?.toString() ?? '编曲').trim();
    return (name.isEmpty ? '编曲' : name).replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
  }

  Future<void> _showInfo(String title, String body) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body, style: const TextStyle(fontSize: 12.5, height: 1.5)),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
      ),
    );
  }

  /// 导出为标准 MIDI 文件（SMF Format 1）并写入「下载/声镜/编曲」。
  Future<void> _exportMidi() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyText = '正在导出 MIDI…';
      _error = null;
    });
    try {
      final bytes = composerToMidiBytes(_project);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final path = '$_root/tmp/midi_$stamp.mid';
      final f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes, flush: true);
      final saved = await NativeFiles.saveToDownloads(
        path,
        name: '$_safeName.mid',
        mime: 'audio/midi',
        dir: '声镜/编曲',
      );
      try {
        await f.delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _busy = false);
      if (saved == null) {
        setState(() => _error = 'MIDI 导出失败：无法写入下载目录');
        return;
      }
      await _showInfo('MIDI 已导出', '标准 MIDI（SMF Format 1）已保存到：\n$saved\n\n可直接导入电脑 DAW 或其他编曲软件继续编辑。');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e, fallback: 'MIDI 导出失败');
        });
      }
    }
  }

  /// 从系统文件选择器导入 .mid / .midi：可追加为当前工程的新音轨，或新建编曲工程并打开。
  Future<void> _importMidi() async {
    if (_busy) return;
    try {
      final res = await _rec.openDocumentPicker(kind: 'midi', multiple: false);
      if (res['cancelled'] == true) return;
      if (res['ok'] != true) {
        if (mounted) setState(() => _error = res['error']?.toString() ?? '无法打开文件选择器');
        return;
      }
      final raw = res['files'];
      if (raw is! List || raw.isEmpty) return;
      final entry = Map<String, dynamic>.from(raw.first as Map);
      final uri = entry['uri']?.toString() ?? entry['path']?.toString() ?? '';
      final fname = entry['name']?.toString() ?? '导入.mid';
      final baseName = fname.replaceAll(RegExp(r'\.(mid|midi)$', caseSensitive: false), '').trim();
      if (!mounted) return;
      setState(() {
        _busy = true;
        _busyText = '正在解析 MIDI…';
        _error = null;
      });
      final bytes = await NativeFiles.readBytes(uri);
      if (bytes == null) throw Exception('无法读取所选文件');
      final parsed = midiBytesToComposer(bytes, name: baseName.isEmpty ? '导入的 MIDI' : baseName);
      if (parsed == null) throw Exception('不是有效的 MIDI 文件');
      final imported = <Map<String, dynamic>>[];
      var noteCount = 0;
      final rawTracks = parsed['tracks'];
      if (rawTracks is List) {
        for (final t in rawTracks) {
          if (t is! Map) continue;
          final m = Map<String, dynamic>.from(t);
          final notes = m['notes'];
          if (notes is List) noteCount += notes.length;
          imported.add(m);
        }
      }
      if (imported.isEmpty || noteCount == 0) throw Exception('MIDI 中没有可用的音符');
      final bpm = ((parsed['bpm'] as num?)?.toDouble() ?? 100.0).clamp(20.0, 300.0);
      if (!mounted) return;
      setState(() => _busy = false);

      final title = baseName.isEmpty ? '导入的 MIDI' : baseName;
      final choice = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (ctx) => Container(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.paddingOf(ctx).bottom),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 12),
            Text('导入 MIDI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 3),
            Text('$fname · ${imported.length} 轨 · $noteCount 个音符 · ${bpm.round()} BPM', style: TextStyle(fontSize: 11, color: AppColors.muted)),
            const SizedBox(height: 14),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'append'),
                icon: const Icon(Icons.playlist_add_rounded, size: 18),
                label: const Text('追加为当前工程的新音轨'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.blue700, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)), textStyle: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'new'),
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('新建编曲工程并打开'),
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.blue800, side: BorderSide(color: AppColors.lineStrong), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)), textStyle: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      );
      if (!mounted || choice == null) return;
      final stamp = DateTime.now().microsecondsSinceEpoch;
      if (choice == 'append') {
        _mutate(() {
          final tracks = _tracks;
          for (var i = 0; i < imported.length; i++) {
            final t = Map<String, dynamic>.from(imported[i]);
            t['id'] = 'midi_${stamp}_$i';
            tracks.add(t);
          }
          var maxEnd = 0.0;
          for (final t in tracks) {
            final notes = t['notes'];
            if (notes is List) {
              for (final n in notes) {
                if (n is Map) {
                  final e = ((n['start'] as num?)?.toDouble() ?? 0) + ((n['dur'] as num?)?.toDouble() ?? 0);
                  if (e > maxEnd) maxEnd = e;
                }
              }
            }
          }
          final need = (maxEnd * 2).ceil() + 4;
          final cur = (_project['steps'] as num?)?.toInt() ?? 32;
          if (need > cur) _project['steps'] = need.clamp(8, 512);
          _project['bpm'] = bpm.roundToDouble();
          _selectedTrack = tracks.length - 1;
          _clearSelection();
          final s = _selTrack;
          if (s != null) _syncOctave(s);
        });
      } else {
        final dir = await createComposerProject(title);
        final p = await readComposerProject(dir);
        if (p != null) {
          p['name'] = title;
          p['bpm'] = bpm.roundToDouble();
          p['steps'] = ((parsed['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
          p['tracks'] = [
            for (var i = 0; i < imported.length; i++)
              <String, dynamic>{
                ...imported[i],
                'id': 'midi_${stamp}_$i',
              }
          ];
          await File('$dir/project.json').writeAsString(const JsonEncoder.withIndent('  ').convert(p), flush: true);
        }
        if (!mounted) return;
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => _ComposerEditorPage(dirPath: dir, fallbackName: title),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e, fallback: 'MIDI 导入失败');
        });
      }
    }
  }

  /// 对当前音轨做节拍网格量化（起点与终点吸附到所选网格，同音高冲突自动裁剪）。
  Future<void> _quantizeSelected() async {
    final t = _selTrack;
    if (t == null) return;
    const grids = <double>[0.25, 0.5, 1.0, 2.0, 1.0 / 3.0];
    const labels = <String>['1/16 音符', '1/8 音符', '1/4 音符', '1/2 音符', '三连音 1/12'];
    final defaultGrid = _noteLen <= 0.25 ? 0.25 : (_noteLen <= 0.5 ? 0.5 : (_noteLen <= 1.0 ? 1.0 : 0.5));
    final grid = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        var picked = defaultGrid;
        return Container(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.paddingOf(ctx).bottom),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 12),
            Text('量化「${t['name'] ?? '音轨'}」', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 3),
            Text('所有音符的起点与终点吸附到所选节拍网格，重叠的同音高音符自动裁剪。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < grids.length; i++)
                GestureDetector(
                  onTap: () => setSheet(() => picked = grids[i]),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: picked == grids[i] ? AppColors.sky100 : AppColors.sky50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: picked == grids[i] ? AppColors.blue700 : AppColors.line),
                    ),
                    child: Text(labels[i], style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: picked == grids[i] ? AppColors.blue800 : AppColors.inkSoft)),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, picked),
                icon: const Icon(Icons.grid_on_rounded, size: 18),
                label: const Text('开始量化'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.blue700, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)), textStyle: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        );
      }),
    );
    if (!mounted || grid == null) return;
    var changed = 0;
    _mutate(() {
      changed = quantizeComposerTrack(t, grid: grid);
      _clearSelection();
    });
    setState(() => _error = changed == 0 ? '这条音轨已经对齐网格，无需量化' : null);
  }

  /// 对当前音轨做人性化：时间微扰（±20ms 量级）+ 力度微扰，让机械演奏更自然。
  Future<void> _humanizeSelected() async {
    final t = _selTrack;
    if (t == null) return;
    var timing = 0.02;
    var vel = 0.06;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        return Container(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.paddingOf(ctx).bottom),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 12),
            Text('人性化「${t['name'] ?? '音轨'}」', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 3),
            Text('给音符加入自然的时机与力度起伏（不改变音高）。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
            const SizedBox(height: 10),
            Row(children: [
              Text('时机偏移 ±${(timing * 100).round()}% 拍', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
              Expanded(child: Slider(value: timing, min: 0.0, max: 0.06, divisions: 6, activeColor: AppColors.blue700, inactiveColor: AppColors.line, onChanged: (v) => setSheet(() => timing = v))),
            ]),
            Row(children: [
              Text('力度起伏 ±${(vel * 100).round()}%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
              Expanded(child: Slider(value: vel, min: 0.0, max: 0.2, divisions: 10, activeColor: AppColors.blue700, inactiveColor: AppColors.line, onChanged: (v) => setSheet(() => vel = v))),
            ]),
            const SizedBox(height: 6),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: const Text('应用人性化'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.blue700, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)), textStyle: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        );
      }),
    );
    if (!mounted || ok != true) return;
    var changed = 0;
    final seed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
    _mutate(() {
      changed = humanizeComposerTrack(t, timingBeats: timing, velRange: vel, seed: seed);
    });
    setState(() => _error = changed == 0 ? '这条音轨没有可人性化的音符' : null);
  }

  void _seedDemo() {
    _clearSelection();
    final t = _selTrack;
    if (t == null) return;
    final inst = composerInstrumentOf(t['instrument']?.toString() ?? 'piano');
    final notes = (t['notes'] as List).cast<Map>();
    notes.clear();
    if (inst.drum) {
      // 8 步基础鼓点：每小节 8 列（4 拍），循环 4 小节
      final steps = ((_project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
      for (var bar = 0; bar < steps ~/ 8; bar++) {
        final b = bar * 8;
        for (final e in [[0, 36], [2, 38], [4, 36], [5, 36], [6, 38]]) {
          notes.add({'start': (b + e[0]) * 0.5, 'dur': 0.5, 'pitch': e[1], 'vel': 0.9});
        }
        for (var s = 0; s < 8; s += 2) {
          notes.add({'start': (b + s) * 0.5, 'dur': 0.5, 'pitch': 42, 'vel': 0.6});
        }
      }
    } else {
      final base = _octaveBase;
      final chord = [0, 4, 7, 12, 7, 4];
      final steps = ((_project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
      for (var s = 0; s < steps; s++) {
        final deg = chord[s % chord.length];
        notes.add({'start': s * 0.5, 'dur': 0.5, 'pitch': base + 12 + deg, 'vel': 0.75});
        if (s % 8 == 0) {
          notes.add({'start': s * 0.5, 'dur': 2.0, 'pitch': base + deg, 'vel': 0.8});
        }
      }
    }
    _mutate(() {});
  }

  void _clearTrack() {
    final t = _selTrack;
    if (t == null) return;
    _clearSelection();
    (t['notes'] as List).clear();
    _mutate(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Center(child: CircularProgressIndicator(color: AppColors.blue700));
    }
    return LayoutBuilder(builder: (context, constraints) {
      // 以真实可用宽高判定「宽屏横版」：避免窄窗口/测试视图误用两栏而挤压左栏；
      // 横屏时左侧控制区固定占据约 38%（上限 360），右侧钢琴卷帘自适应铺满剩余高度。
      final landscape = constraints.maxWidth >= 640 && constraints.maxWidth > constraints.maxHeight;
      final left = Column(children: [
        _transportCard(),
        const SizedBox(height: 10),
        _tracksCard(),
      ]);
      final roll = _pianoRollCard(fill: landscape);
      if (landscape) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: math.min(360.0, constraints.maxWidth * 0.38),
              child: SingleChildScrollView(primary: false, child: left),
            ),
            const SizedBox(width: 10),
            Expanded(child: roll),
          ]),
        );
      }
      return ListView(
        // 框选/移动工具激活时锁住页面纵向滚动，避免外层 ListView 抢走卷帘上的拖动手势
        physics: _rollTool != 'tap' ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
        children: [
          left,
          const SizedBox(height: 10),
          roll,
        ],
      );
    });
  }

  Widget _sheetLabel(String s) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 5),
        child: Text(s, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.muted)),
      );

  Widget _card({required Widget child}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.line),
          boxShadow: AppShadows.soft,
        ),
        child: child,
      );

  Widget _transportCard() {
    final bpm = ((_project['bpm'] as num?)?.toDouble() ?? 100.0);
    final steps = ((_project['steps'] as num?)?.toInt() ?? 32);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.piano_rounded, size: 19, color: AppColors.blue700),
          const SizedBox(width: 7),
          Text('编曲工作台', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_saveState, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.muted)),
          ),
        ]),
        const SizedBox(height: 9),
        TextField(
          controller: _nameCtrl,
          onChanged: (v) => _mutate(() => _project['name'] = v.trim().isEmpty ? '未命名编曲' : v.trim()),
          decoration: InputDecoration(
            isDense: true,
            labelText: '工程名称',
            labelStyle: TextStyle(fontSize: 11.5, color: AppColors.muted),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.lineStrong)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.blue700)),
          ),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Text('速度 ${bpm.round()} BPM', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft, fontFeatures: const [FontFeature.tabularFigures()])),
          Expanded(
            child: Slider(
              value: bpm.clamp(50.0, 200.0),
              min: 50,
              max: 200,
              divisions: 150,
              activeColor: AppColors.blue700,
              inactiveColor: AppColors.line,
              onChanged: (v) => _mutate(() => _project['bpm'] = v.roundToDouble()),
            ),
          ),
          SizedBox(
            width: 92,
            height: 32,
            child: JellySelect<int>(
              value: const [16, 32, 64, 128, 256, 512].contains(steps) ? steps : 32,
              items: const [16, 32, 64, 128, 256, 512],
              labelOf: (v) => '${v ~/ 8} 小节',
              onChanged: (v) => _mutate(() => _project['steps'] = v ?? 32),
              height: 32,
              fontSize: 11.5,
            ),
          ),
        ]),
        const SizedBox(height: 2),
        Row(children: [
          Expanded(
            child: _actionBtn(
              key: const ValueKey('composer_preview'),
              label: _previewing ? '停止' : '试听',
              icon: _previewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              color: _previewing ? AppColors.orange : AppColors.blue700,
              onTap: _busy ? null : _preview,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(child: _actionBtn(label: '导出音频', icon: Icons.file_download_outlined, color: AppColors.inkSoft, onTap: _busy ? null : _export)),
          const SizedBox(width: 7),
          Expanded(child: _actionBtn(label: 'MIDI', icon: Icons.music_note_rounded, color: AppColors.blue700, onTap: _busy ? null : _exportMidi)),
        ]),
        const SizedBox(height: 7),
        Row(children: [
          Expanded(child: _actionBtn(label: '导入 MIDI', icon: Icons.file_open_outlined, color: AppColors.inkSoft, onTap: _busy ? null : _importMidi)),
          const SizedBox(width: 7),
          Expanded(child: _actionBtn(label: '量化', icon: Icons.grid_on_rounded, color: AppColors.inkSoft, onTap: _busy ? null : _quantizeSelected)),
          const SizedBox(width: 7),
          Expanded(child: _actionBtn(label: '人性化', icon: Icons.auto_fix_high_rounded, color: AppColors.inkSoft, onTap: _busy ? null : _humanizeSelected)),
        ]),
        const SizedBox(height: 7),
        Row(children: [
          Expanded(child: _actionBtn(label: '撤销', icon: Icons.undo_rounded, color: AppColors.inkSoft, onTap: _canUndo ? _undo : null)),
          const SizedBox(width: 7),
          Expanded(child: _actionBtn(label: '重做', icon: Icons.redo_rounded, color: AppColors.inkSoft, onTap: _canRedo ? _redo : null)),
        ]),
        if (_busy || _error != null) ...[
          const SizedBox(height: 9),
          Row(children: [
            if (_busy) ...[SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.blue700)), const SizedBox(width: 7)],
            Expanded(child: Text(_busy ? _busyText : _error!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _busy ? AppColors.blue700 : AppColors.orangeDeep))),
          ]),
        ],
        const SizedBox(height: 4),
        Text('工程长度 ${steps ~/ 8} 小节（${steps * 0.5} 拍）；卷帘「拍宽」滑块可缩放横向节拍宽度，1/16–4 拍时值可选。工程自动保存到应用私有目录，重新进入自动恢复。',
            style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.4)),
      ]),
    );
  }

  Widget _actionBtn({Key? key, required String label, required IconData icon, required Color color, VoidCallback? onTap}) => SizedBox(
        height: 40,
        child: FilledButton.icon(
          key: key,
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
          ),
        ),
      );

  Widget _tracksCard() {
    final tracks = _tracks;
    final sel = _selTrack;
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.queue_music_rounded, size: 17, color: AppColors.blue700),
          const SizedBox(width: 6),
          Expanded(child: Text('音轨与乐器', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.ink))),
          const SizedBox(width: 6),
          GestureDetector(
            key: const ValueKey('composer_add_track'),
            onTap: _addTrack,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(color: AppColors.blue700, borderRadius: BorderRadius.circular(9)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.add_rounded, size: 14, color: Colors.white),
                Text('添加音轨', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        for (var i = 0; i < tracks.length; i++) _trackTile(i, tracks[i]),
        if (sel != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
            decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line)),
            child: Column(children: [
              Row(children: [
                Icon(Icons.tune_rounded, size: 14, color: AppColors.blue700),
                const SizedBox(width: 6),
                Expanded(child: Text('选中音轨：${sel['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft))),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: _seedDemo,
                  child: Text('示例', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _clearTrack,
                  child: Text('清空', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
                ),
                const SizedBox(width: 8),
                GestureDetector(onTap: _deleteTrack, child: Icon(Icons.delete_outline_rounded, size: 17, color: AppColors.orangeDeep)),
              ]),
              Row(children: [
                Text('音量', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
                Expanded(
                  child: Slider(
                    value: ((sel['gain'] as num?)?.toDouble() ?? 0.85).clamp(0.0, 1.5),
                    min: 0,
                    max: 1.5,
                    activeColor: AppColors.blue700,
                    inactiveColor: AppColors.line,
                    onChanged: (v) => _mutate(() => sel['gain'] = double.parse(v.toStringAsFixed(2))),
                  ),
                ),
                Text('${((sel['gain'] as num?)?.toDouble() ?? 0.85).toStringAsFixed(2)}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft, fontFeatures: const [FontFeature.tabularFigures()])),
              ]),
              Row(children: [
                Text('声像', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
                Expanded(
                  child: Slider(
                    value: ((sel['pan'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
                    min: -1,
                    max: 1,
                    activeColor: AppColors.blue700,
                    inactiveColor: AppColors.line,
                    onChanged: (v) => _mutate(() => sel['pan'] = double.parse(v.toStringAsFixed(2))),
                  ),
                ),
                Text(((sel['pan'] as num?)?.toDouble() ?? 0) == 0 ? '居中' : (((sel['pan'] as num?)?.toDouble() ?? 0) < 0 ? '左' : '右'), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
              ]),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _trackTile(int i, Map<String, dynamic> t) {
    final selected = i == _selectedTrack;
    final info = composerInstrumentOf(t['instrument']?.toString() ?? 'piano');
    final noteCount = (t['notes'] is List) ? (t['notes'] as List).length : 0;
    final color = [
      AppColors.blue700,
      AppColors.orange,
      Color(0xFF2A9D8F),
      Color(0xFF7B61FF),
      Color(0xFFD06488),
    ][i % 5];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() {
          _selectedTrack = i;
          _clearSelection();
          _syncOctave(t);
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.sky100 : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? AppColors.blue700 : AppColors.line),
          ),
          child: Row(children: [
            Container(width: 4, height: 30, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(100))),
            const SizedBox(width: 9),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t['name']?.toString() ?? '音轨', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
                Text('${info.name} · $noteCount 个音符', style: TextStyle(fontSize: 10, color: AppColors.muted)),
              ]),
            ),
            _trackToggle('M', t['mute'] == true, () => _mutate(() => t['mute'] = !(t['mute'] == true)), AppColors.orange),
            const SizedBox(width: 5),
            _trackToggle('S', t['solo'] == true, () => _mutate(() => t['solo'] = !(t['solo'] == true)), AppColors.blue700),
          ]),
        ),
      ),
    );
  }

  Widget _trackToggle(String label, bool active, VoidCallback onTap, Color color) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 27,
          height: 27,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? color : AppColors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? color : AppColors.lineStrong),
          ),
          child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: active ? Colors.white : AppColors.muted)),
        ),
      );

  String _fmtBeat(double v) {
    const eps = 1e-6;
    if ((v - v.roundToDouble()).abs() < eps) return v.toStringAsFixed(0);
    if (v > 0 && v < 1) {
      final s = (v * 16).round();
      if ((v * 16 - s).abs() < 1e-4 && s > 0) {
        var a = s, b = 16;
        while (b != 0) {
          final t = a % b;
          a = b;
          b = t;
        }
        final g = a == 0 ? 1 : a;
        if (16 ~/ g > 1) return '${s ~/ g}/${16 ~/ g}';
      }
    }
    var t = v.toStringAsFixed(4);
    t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return t;
  }

  Widget _noteBtn(String label, Key key, VoidCallback onTap) => Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 28, minHeight: 26),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.lineStrong)),
            child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.blue700)),
          ),
        ),
      );

  Widget _pianoRollCard({bool fill = false}) {
    final sel = _selTrack;
    if (sel == null) return const SizedBox.shrink();
    final info = composerInstrumentOf(sel['instrument']?.toString() ?? 'piano');
    final drumList = composerDrumsFor(info.id);
    final steps = ((_project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
    final totalBeats = steps * 0.5;
    final rows = info.drum ? drumList.length : 24;
    final base = info.drum ? 36 : _octaveBase;
    const rowH = 21.0;
    final beatW = _beatWidth;
    final snapBeat = _snapBeat();
    final stepDur = _durStep();
    final notes = (sel['notes'] as List).whereType<Map>().toList();
    final selectedList = <Map>[
      for (final n in _selNotes)
        if (notes.any((e) => identical(e, n))) n,
    ];
    final selected = selectedList.isEmpty ? null : selectedList.first;

    int? rowOfPitch(int pitch) {
      if (info.drum) {
        final i = drumList.indexWhere((d) => d.pitch == pitch);
        return i < 0 ? null : i;
      }
      final r = rows - 1 - (pitch - base);
      return (r < 0 || r >= rows) ? null : r;
    }

    int pitchOfRow(int row) => info.drum ? drumList[row].pitch : base + (rows - 1 - row);

    String pitchLabel(int pitch) => info.drum
        ? drumList.firstWhere((d) => d.pitch == pitch, orElse: () => drumList.first).name
        : noteNameOfMidi(pitch);

    Rect? noteRect(Map e) {
      final row = rowOfPitch((e['pitch'] as num?)?.toInt() ?? 60);
      if (row == null) return null;
      final start = (e['start'] as num?)?.toDouble() ?? 0;
      final dur = (e['dur'] as num?)?.toDouble() ?? 0.5;
      final x = start * beatW + 1.2;
      final y = row * rowH + 1.5;
      final maxW = totalBeats * beatW + 1 - x - 1.2;
      final w = math.min(math.max(dur * beatW - 2.4, 3.0), maxW);
      if (w <= 0.5) return null;
      return Rect.fromLTWH(x, y, w, rowH - 3);
    }

    Map? hitNote(Offset pos) {
      for (final e in notes.reversed) {
        final row = rowOfPitch((e['pitch'] as num?)?.toInt() ?? 60);
        if (row == null) continue;
        final start = (e['start'] as num?)?.toDouble() ?? 0;
        final dur = (e['dur'] as num?)?.toDouble() ?? 0.5;
        final x = start * beatW + 1.2;
        final w = math.max(dur * beatW - 2.4, 3.0);
        if (pos.dy >= row * rowH && pos.dy < (row + 1) * rowH && pos.dx >= x - 3 && pos.dx <= x + w + 3) return e;
      }
      return null;
    }

    void onTapGrid(Offset pos) {
      if (_rollTool == 'marquee') {
        if (_selNotes.isNotEmpty) {
          setState(() {
            _clearSelection();
            _error = null;
          });
        }
        return;
      }
      if (_rollTool == 'move') {
        final hit = hitNote(pos);
        setState(() {
          _selectOnly(hit);
          _error = null;
        });
        return;
      }
      final list = sel['notes'] as List;
      // 1) 先判断是否点中了已有音符 → 选中（不删除）
      final hit = hitNote(pos);
      if (hit != null) {
        setState(() {
          _selectOnly(hit);
          _error = null;
        });
        return;
      }
      // 2) 空白格子：按当前时值对应的吸附步长写入新音符；同一音高不允许重复/重叠
      final rawBeat = (pos.dx / beatW / snapBeat).floor() * snapBeat;
      final startBeat = ((rawBeat * 16).round() / 16.0);
      if (startBeat < -1e-6 || startBeat >= totalBeats - 1e-9) return;
      final row = (pos.dy / rowH).floor();
      if (row < 0 || row >= rows) return;
      final pitch = pitchOfRow(row);
      var dur = info.drum ? math.min(0.5, totalBeats - startBeat) : math.min(_noteLen, totalBeats - startBeat);
      dur = math.max(0.0625, (dur * 16).round() / 16.0);
      final conflict = _overlapNote(list, pitch, startBeat, dur);
      if (conflict != null) {
        setState(() {
          _selectOnly(conflict);
          _error = '同一音高在该位置已有音符，不能重复/重叠放置（已选中该音符）';
        });
        return;
      }
      final n = <String, dynamic>{'start': startBeat, 'dur': dur, 'pitch': pitch, 'vel': info.drum ? 0.9 : 0.85, 'vib': 0.0, 'vibRate': 5.5, 'glide': 0.0};
      _mutate(() {
        list.add(n);
        _selectOnly(n);
        _error = null;
      });
    }

    void onPanStart(Offset pos) {
      if (_rollTool == 'marquee') {
        _panStart = pos;
        setState(() => _marqueeRect = Rect.fromPoints(pos, pos));
        return;
      }
      if (_rollTool != 'move') return;
      final list = sel['notes'] as List;
      final hit = hitNote(pos);
      if (hit == null) return;
      if (!_selNotes.any((e) => identical(e, hit))) {
        setState(() {
          _selectOnly(hit);
          _error = null;
        });
      }
      final targets = _selNotes.where((n) => list.any((e) => identical(e, n))).toList();
      if (targets.isEmpty) return;
      _panStart = pos;
      _moveSnapshot = [
        for (final e in targets)
          _MoveSnap(e, (e['start'] as num?)?.toDouble() ?? 0, (e['pitch'] as num?)?.toInt() ?? 60),
      ];
    }

    void onPanUpdate(Offset pos) {
      if (_rollTool == 'marquee' && _panStart != null) {
        setState(() => _marqueeRect = Rect.fromPoints(_panStart!, pos));
        return;
      }
      if (_rollTool != 'move' || _panStart == null || _moveSnapshot == null) return;
      final list = sel['notes'] as List;
      final dx = pos.dx - _panStart!.dx;
      final dy = pos.dy - _panStart!.dy;
      final beatDelta = (dx / beatW / snapBeat).round() * snapBeat;
      final rowShift = (dy / rowH).round();
      if (beatDelta.abs() < 1e-6 && rowShift == 0) return;
      final moving = _moveSnapshot!.map((s) => s.note).toList();
      final newStarts = <Map, double>{};
      final newPitches = <Map, int>{};
      var ok = true;
      String? why;
      for (final s in _moveSnapshot!) {
        final curDur = (s.note['dur'] as num?)?.toDouble() ?? 0.5;
        final ns = ((s.start + beatDelta) * 16).round() / 16.0;
        if (ns < -1e-6 || ns + curDur > totalBeats + 1e-6) {
          ok = false;
          why = '移动越界：已超出工程范围';
          break;
        }
        int np;
        if (info.drum) {
          final oldRow = rowOfPitch(s.pitch);
          if (oldRow == null) {
            ok = false;
            break;
          }
          final nr = oldRow + rowShift;
          if (nr < 0 || nr >= rows) {
            ok = false;
            why = '移动越界：已超出鼓件范围';
            break;
          }
          np = drumList[nr].pitch;
        } else {
          np = s.pitch - rowShift;
          if (rowOfPitch(np) == null) {
            ok = false;
            why = '移动越界：已超出当前八度显示范围';
            break;
          }
        }
        newStarts[s.note] = ns;
        newPitches[s.note] = np;
      }
      if (ok) {
        for (final s in _moveSnapshot!) {
          final ns = newStarts[s.note]!;
          final np = newPitches[s.note]!;
          final curDur = (s.note['dur'] as num?)?.toDouble() ?? 0.5;
          for (final e in list) {
            if (e is! Map || moving.any((m) => identical(m, e))) continue;
            if (((e['pitch'] as num?)?.toInt() ?? -1) != np) continue;
            final es = (e['start'] as num?)?.toDouble() ?? 0;
            final ed = (e['dur'] as num?)?.toDouble() ?? 0.5;
            if (ns < es + ed - 1e-6 && ns + curDur > es + 1e-6) {
              ok = false;
              why = '移动冲突：同一音高不能重叠';
              break;
            }
          }
          if (!ok) break;
        }
      }
      if (ok) {
        _mutate(() {
          for (final s in _moveSnapshot!) {
            s.note['start'] = newStarts[s.note];
            s.note['pitch'] = newPitches[s.note];
          }
          _error = null;
        });
      } else if (why != null && _error != why) {
        setState(() => _error = why);
      }
    }

    void onPanEnd() {
      if (_rollTool == 'marquee') {
        final r = _marqueeRect;
        final hits = <Map>[];
        if (r != null && (r.width > 3 || r.height > 3)) {
          for (final e in notes) {
            final er = noteRect(e);
            if (er != null && er.overlaps(r)) hits.add(e);
          }
        }
        setState(() {
          _selNotes
            ..clear()
            ..addAll(hits);
          _selNote = hits.isEmpty ? null : hits.first;
          _marqueeRect = null;
        });
      }
      _panStart = null;
      _moveSnapshot = null;
      if (_marqueeRect != null) setState(() => _marqueeRect = null);
    }

    final selRect = selected == null ? null : noteRect(selected);
    final gridW = totalBeats * beatW + 1;
    final gridH = rows * rowH + 1;
    final mr = _marqueeRect;
    final marqRect = mr == null
        ? null
        : Rect.fromLTRB(
            mr.left.clamp(0.0, gridW).toDouble(),
            mr.top.clamp(0.0, gridH).toDouble(),
            mr.right.clamp(0.0, gridW).toDouble(),
            mr.bottom.clamp(0.0, gridH).toDouble(),
          );
    final scrollLocked = _rollTool != 'tap';

    final gridAxis = SizedBox(
      width: gridW,
      height: gridH,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _RollPainter(
              totalBeats: totalBeats,
              rows: rows,
              beatWidth: beatW,
              snapBeat: snapBeat,
              rowH: rowH,
              notes: notes,
              isDrum: info.drum,
              baseMidi: base,
              color: AppColors.blue700,
              selectedNotes: selectedList,
            ),
          ),
        ),
        if (marqRect != null)
          Positioned(
            left: marqRect.left,
            top: marqRect.top,
            width: math.max(1.0, marqRect.width),
            height: math.max(1.0, marqRect.height),
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.blue700.withValues(alpha: 0.28),
                  border: Border.all(color: const Color(0xFF8FD3FF), width: 1.2),
                ),
              ),
            ),
          ),
        if (selected != null && selectedList.length == 1 && selRect != null)
          Positioned(
            left: math.max(selRect.left, selRect.right - math.min(22.0, math.max(12.0, selRect.width))),
            top: selRect.top,
            width: math.min(22.0, math.max(12.0, selRect.width)),
            height: selRect.height,
            child: GestureDetector(
              key: const ValueKey('composer_resize_handle'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                _resizeBaseDur = (selected['dur'] as num?)?.toDouble() ?? 0.5;
                _resizeAccum = 0;
              },
              onHorizontalDragUpdate: (d) {
                final list = sel['notes'] as List;
                if (!list.any((e) => identical(e, selected))) return;
                _resizeAccum += d.delta.dx;
                final cur = (selected['dur'] as num?)?.toDouble() ?? 0.5;
                final want = _resizeBaseDur + _resizeAccum / beatW;
                final next = _clampDurFor(list, selected, want, steps);
                if ((next - cur).abs() > 1e-6) {
                  _mutate(() {
                    selected['dur'] = next;
                    _error = null;
                  });
                }
              },
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(
                  width: 7,
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(3)),
                ),
              ),
            ),
          ),
      ]),
    );

    final rollGrid = Container(
      decoration: BoxDecoration(color: const Color(0xFF0F1B2C), borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.vertical,
        physics: scrollLocked ? const NeverScrollableScrollPhysics() : null,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // 左侧固定音名标尺：C3 / C#3 / D3 …… 与横向网格行严格对齐，不随水平滚动消失
          SizedBox(
            width: 42,
            height: rows * rowH + 1,
            child: CustomPaint(
              painter: _RollLabelPainter(rows: rows, rowH: rowH, isDrum: info.drum, baseMidi: base, drumLabels: [for (final d in drumList) d.name]),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: scrollLocked ? const NeverScrollableScrollPhysics() : null,
              child: GestureDetector(
                key: const ValueKey('composer_roll_grid'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => onTapGrid(d.localPosition),
                onPanStart: scrollLocked ? (d) => onPanStart(d.localPosition) : null,
                onPanUpdate: scrollLocked ? (d) => onPanUpdate(d.localPosition) : null,
                onPanEnd: scrollLocked ? (_) => onPanEnd() : null,
                onPanCancel: scrollLocked ? onPanEnd : null,
                child: gridAxis,
              ),
            ),
          ),
        ]),
      ),
    );

    Widget modeChip(String id, String label, IconData icon) {
      final active = _rollTool == id;
      return GestureDetector(
        key: ValueKey('composer_tool_$id'),
        onTap: () => setState(() {
          _rollTool = id;
          _marqueeRect = null;
          _panStart = null;
          _moveSnapshot = null;
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: active ? AppColors.blue700 : AppColors.sky50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? AppColors.blue700 : AppColors.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: active ? Colors.white : AppColors.inkSoft),
            const SizedBox(width: 3),
            Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: active ? Colors.white : AppColors.inkSoft)),
          ]),
        ),
      );
    }

    Widget clipChip(Key key, String label, IconData icon, bool enabled, VoidCallback onTap) => GestureDetector(
          key: key,
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: enabled ? AppColors.sky100 : AppColors.sky50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 12, color: enabled ? AppColors.blue700 : AppColors.mutedLight),
              const SizedBox(width: 3),
              Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: enabled ? AppColors.blue800 : AppColors.mutedLight)),
            ]),
          ),
        );

    final selInfo = selected == null
        ? ''
        : '${selectedList.length > 1 ? '已选 ${selectedList.length} 个音符 · 主选 ' : '已选 '}'
            '${pitchLabel((selected['pitch'] as num?)?.toInt() ?? 60)} · 起点 ${_fmtBeat((selected['start'] as num?)?.toDouble() ?? 0)} 拍 · 时长 ${_fmtBeat((selected['dur'] as num?)?.toDouble() ?? 0.5)} 拍';

    return _card(
      child: Column(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.grid_on_rounded, size: 17, color: AppColors.blue700),
            const SizedBox(width: 6),
            Expanded(child: Text('钢琴卷帘 · ${sel['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.ink))),
            if (!info.drum) ...[
              _mini(Icons.remove_rounded, () => setState(() => _octaveBase = (_octaveBase - 12).clamp(12, 84))),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('${noteNameOfMidi(_octaveBase)}+2', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
              ),
              _mini(Icons.add_rounded, () => setState(() => _octaveBase = (_octaveBase + 12).clamp(12, 84))),
            ],
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Icon(Icons.linear_scale_rounded, size: 15, color: AppColors.blue700),
            const SizedBox(width: 4),
            Text('拍宽', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
            Expanded(
              child: SizedBox(
                height: 30,
                child: Slider(
                  key: const ValueKey('composer_beat_width_slider'),
                  value: _beatWidth.clamp(20.0, 200.0),
                  min: 20,
                  max: 200,
                  divisions: 36,
                  activeColor: AppColors.blue700,
                  inactiveColor: AppColors.line,
                  onChanged: (v) => _mutate(() {
                    _beatWidth = v.roundToDouble();
                    _project['beatWidth'] = v.round();
                  }),
                ),
              ),
            ),
            SizedBox(
              width: 42,
              child: Text('${_beatWidth.round()}px', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: AppColors.inkSoft, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ]),
          const SizedBox(height: 2),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('音符时值', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Wrap(spacing: 5, runSpacing: 4, children: [
                for (final e in const [
                  ['1_16', '1/16拍', 0.0625],
                  ['1_8', '1/8拍', 0.125],
                  ['1_4', '1/4拍', 0.25],
                  ['1_2', '1/2拍', 0.5],
                  ['1', '1拍', 1.0],
                  ['2', '2拍', 2.0],
                  ['4', '4拍', 4.0],
                ])
                  GestureDetector(
                    key: ValueKey('composer_len_${e[0]}'),
                    onTap: () => setState(() => _noteLen = e[2] as double),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        color: (_noteLen - (e[2] as double)).abs() < 1e-6 ? AppColors.blue700 : AppColors.sky50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Text(e[1] as String, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: (_noteLen - (e[2] as double)).abs() < 1e-6 ? Colors.white : AppColors.inkSoft)),
                    ),
                  ),
              ]),
            ),
          ]),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('工具', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Wrap(spacing: 5, runSpacing: 4, children: [
                modeChip('tap', '点选/添加', Icons.touch_app_outlined),
                modeChip('marquee', '框选', Icons.crop_free_rounded),
                modeChip('move', '移动', Icons.open_with_rounded),
                clipChip(const ValueKey('composer_copy'), '复制', Icons.copy_rounded, selectedList.isNotEmpty, _copySelected),
                clipChip(const ValueKey('composer_paste'), '粘贴', Icons.content_paste_rounded, _clipNotes.isNotEmpty, _pasteClipboard),
              ]),
            ),
          ]),
          if (selected != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line)),
              child: Row(children: [
                Expanded(
                  child: Text(
                    selInfo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: AppColors.inkSoft),
                  ),
                ),
                _noteBtn('−${_fmtBeat(stepDur)}', const ValueKey('composer_dur_minus'), () => _changeSelectedDur(-stepDur)),
                const SizedBox(width: 4),
                _noteBtn('+${_fmtBeat(stepDur)}', const ValueKey('composer_dur_plus'), () => _changeSelectedDur(stepDur)),
                const SizedBox(width: 4),
                _noteBtn('删除', const ValueKey('composer_note_delete'), _deleteSelectedNote),
              ]),
            ),
            const SizedBox(height: 5),
            _exprPanel(selectedList, isDrum: info.drum),
          ],
          if (_clipNotes.isNotEmpty && selected == null) ...[
            const SizedBox(height: 5),
            Text('剪贴板：${_clipNotes.length} 个音符（${_fmtBeat(_clipSpan)} 拍） · 框选后点「复制」「粘贴」', style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.blue700)),
          ],
          const SizedBox(height: 8),
          if (fill) Expanded(child: rollGrid) else SizedBox(height: 300, child: rollGrid),
          const SizedBox(height: 7),
          Text(info.drum
              ? '工具：点选/添加；切「框选」后拖出矩形多选，复制/粘贴；切「移动」后拖动选中鼓点可同时改位置与鼓件。拖右侧手柄或按 −/+ 改变时值，1/16–4 拍可选；同一音高（同一鼓件）不能重叠。选中后可调「强弱」（MIDI 力度 1–127），参与预览与导出。'
              : '左侧标尺 C3 / D3……对齐每行音高；点音符选中，切「框选」拖矩形多选并复制/粘贴，切「移动」拖动选中音符可同时改起点与音高；拖右侧手柄或按 −/+ 拉长缩短；1/16–4 拍可选，同一音高不能重叠。选中音符后可调：强弱（MIDI 力度 1–127）、颤音（深度音分 + 速率 Hz）、滑音（从相邻上一音符音高滑入，ms），全部写入工程并参与合成与导出。',
              style: TextStyle(fontSize: 9.8, color: AppColors.muted, height: 1.4)),
        ],
      ),
    );
  }

  Widget _exprPanel(List<Map> selectedList, {required bool isDrum}) {
    final master = selectedList.isEmpty ? null : selectedList.first;
    double val(String key, double fallback) => ((master?[key] as num?)?.toDouble() ?? fallback);

    Widget exRow(Key key, String label, IconData icon, double value, double min, double max, int divisions, String display, ValueChanged<double> onChanged) {
      return SizedBox(
        height: 27,
        child: Row(children: [
          SizedBox(
            width: 48,
            child: Row(children: [
              Icon(icon, size: 11, color: AppColors.orangeDeep),
              const SizedBox(width: 2),
              Expanded(child: Text(label, maxLines: 1, style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w800, color: AppColors.inkSoft))),
            ]),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.6,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                thumbColor: AppColors.orangeDeep,
                activeTrackColor: AppColors.orangeDeep,
                inactiveTrackColor: AppColors.line,
                overlayColor: AppColors.orange.withValues(alpha: 0.16),
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: Slider(
                key: key,
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                divisions: divisions,
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(display, textAlign: TextAlign.right, style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w800, color: AppColors.orangeDeep, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ]),
      );
    }

    final vel = val('vel', 0.85);
    final vib = val('vib', 0.0);
    final vibRate = val('vibRate', 5.5);
    final glide = val('glide', 0.0);

    final velRow = exRow(
      const ValueKey('composer_vel_slider'),
      '强弱',
      Icons.volume_up_rounded,
      vel,
      0.05,
      1.0,
      95,
      '${(vel.clamp(0.05, 1.0) * 127).round()}',
      (v) => _setSelectedExpr('vel', v),
    );
    final vibRow = exRow(
      const ValueKey('composer_vib_slider'),
      '颤音',
      Icons.waves_rounded,
      vib,
      0.0,
      80.0,
      80,
      '${vib.round()}c',
      (v) => _setSelectedExpr('vib', v),
    );
    final rateRow = exRow(
      const ValueKey('composer_vib_rate_slider'),
      '速率',
      Icons.speed_rounded,
      vibRate,
      3.5,
      8.5,
      50,
      '${vibRate.toStringAsFixed(1)}Hz',
      (v) => _setSelectedExpr('vibRate', v),
    );
    final glideRow = exRow(
      const ValueKey('composer_glide_slider'),
      '滑音',
      Icons.trending_up_rounded,
      glide,
      0.0,
      400.0,
      40,
      '${glide.round()}ms',
      (v) => _setSelectedExpr('glide', v),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
      decoration: BoxDecoration(
        color: AppColors.orangeSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.28)),
      ),
      child: LayoutBuilder(builder: (context, box) {
        if (isDrum) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            velRow,
          ]);
        }
        // 横屏/宽屏双列排布（2 行）；竖屏窄宽单列（4 行），避免占满卷帘高度
        if (box.maxWidth >= 420) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [velRow, vibRow])),
            const SizedBox(width: 8),
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [rateRow, glideRow])),
          ]);
        }
        return Column(mainAxisSize: MainAxisSize.min, children: [velRow, vibRow, rateRow, glideRow]);
      }),
    );
  }

  Widget _mini(IconData icon, VoidCallback onTap) => Material(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(width: 27, height: 27, decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.line)), child: Icon(icon, size: 15, color: AppColors.blue700)),
        ),
      );
}

class _RollPainter extends CustomPainter {
  final double totalBeats;
  final int rows;
  final double beatWidth;
  final double snapBeat;
  final double rowH;
  final List<Map> notes;
  final bool isDrum;
  final int baseMidi;
  final Color color;
  final List<Map> selectedNotes;
  const _RollPainter({
    required this.totalBeats,
    required this.rows,
    required this.beatWidth,
    required this.snapBeat,
    required this.rowH,
    required this.notes,
    required this.isDrum,
    required this.baseMidi,
    required this.color,
    required this.selectedNotes,
  });

  int _pitchOfRow(int row) => isDrum ? kComposerDrums[row].pitch : baseMidi + (rows - 1 - row);

  int? _rowOfPitch(int pitch) {
    if (isDrum) {
      final idx = kComposerDrums.indexWhere((d) => d.pitch == pitch);
      return idx < 0 ? null : idx;
    }
    final r = rows - 1 - (pitch - baseMidi);
    return (r < 0 || r >= rows) ? null : r;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 行背景（黑键行压暗、C 行加强）
    for (var r = 0; r < rows; r++) {
      final y = r * rowH;
      if (!isDrum) {
        final p = _pitchOfRow(r);
        final pc = ((p % 12) + 12) % 12;
        final isBlack = const [1, 3, 6, 8, 10].contains(pc);
        if (isBlack) canvas.drawRect(Rect.fromLTWH(0, y, w, rowH), Paint()..color = const Color(0xFF0A1422));
        if (pc == 0) canvas.drawLine(Offset(0, y), Offset(w, y), Paint()..color = Colors.white.withValues(alpha: 0.14)..strokeWidth = 1);
      } else if (r % 2 == 1) {
        canvas.drawRect(Rect.fromLTWH(0, y, w, rowH), Paint()..color = const Color(0xFF0A1422));
      }
    }
    // 细分网格（跟随当前吸附步长；过密时自动隐藏更细的线）
    final subPx = snapBeat * beatWidth;
    if (subPx >= 4.0 && snapBeat < 1.0) {
      final count = (totalBeats / snapBeat).round();
      final paint = Paint()..color = Colors.white.withValues(alpha: 0.05)..strokeWidth = 0.7;
      for (var i = 0; i <= count; i++) {
        final beat = i * snapBeat;
        if ((beat - beat.roundToDouble()).abs() < 1e-6) continue;
        final x = beat * beatWidth;
        if (x > w) break;
        canvas.drawLine(Offset(x, 0), Offset(x, h), paint);
      }
    }
    // 拍线
    final beatPaint = Paint()..color = Colors.white.withValues(alpha: 0.12)..strokeWidth = 0.9;
    for (var beat = 0.0; beat <= totalBeats + 1e-6; beat += 1.0) {
      if ((beat % 4.0).abs() < 1e-6) continue;
      final x = beat * beatWidth;
      if (x > w) break;
      canvas.drawLine(Offset(x, 0), Offset(x, h), beatPaint);
    }
    // 小节线与小节号
    final barPaint = Paint()..color = Colors.white.withValues(alpha: 0.24)..strokeWidth = 1.3;
    for (var bar = 0; bar * 4.0 <= totalBeats + 1e-6; bar++) {
      final x = bar * 4.0 * beatWidth;
      if (x <= w) canvas.drawLine(Offset(x, 0), Offset(x, h), barPaint);
      if (bar * 4.0 < totalBeats - 1e-6) {
        final tp = TextPainter(
          text: TextSpan(text: '${bar + 1}', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.34))),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + 3, 2));
      }
    }
    // 音符
    for (final n in notes) {
      final start = (n['start'] as num?)?.toDouble() ?? 0;
      final dur = (n['dur'] as num?)?.toDouble() ?? 1;
      final pitch = (n['pitch'] as num?)?.toInt() ?? 60;
      final row = _rowOfPitch(pitch);
      if (row == null) continue;
      final x = start * beatWidth + 1.2;
      final y = row * rowH + 1.5;
      final noteW = math.min(math.max(dur * beatWidth - 2.4, 3.0), w - x - 1.2);
      if (noteW <= 0.5) continue;
      final rr = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, noteW, rowH - 3), const Radius.circular(4));
      final isSel = selectedNotes.any((e) => identical(e, n));
      canvas.drawRRect(rr, Paint()..color = isSel ? const Color(0xFFFFC857) : color.withValues(alpha: 0.92));
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSel ? 1.8 : 1.0
          ..color = Colors.white.withValues(alpha: isSel ? 0.95 : 0.38),
      );
      if (isSel && selectedNotes.length == 1) {
        // 右侧拉伸手柄的视觉标识
        final hx = x + math.max(0.0, noteW - 8);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(hx, y + 4, 4.5, rowH - 11), const Radius.circular(2)),
          Paint()..color = Colors.white.withValues(alpha: 0.95),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RollPainter old) => true;
}

class _MoveSnap {
  final Map note;
  final double start;
  final int pitch;
  const _MoveSnap(this.note, this.start, this.pitch);
}

/// 钢琴卷帘左侧固定音名标尺：每个横线行标注 C3 / C#3 / D3 …（鼓组显示鼓件名）。
class _RollLabelPainter extends CustomPainter {
  final int rows;
  final double rowH;
  final bool isDrum;
  final int baseMidi;
  final List<String> drumLabels;
  const _RollLabelPainter({required this.rows, required this.rowH, required this.isDrum, required this.baseMidi, this.drumLabels = const []});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final bgWhite = Paint()..color = const Color(0xFF1B2B42);
    final bgBlack = Paint()..color = const Color(0xFF0A1422);
    for (var r = 0; r < rows; r++) {
      final y = r * rowH;
      String label;
      bool emphasis = false;
      if (isDrum) {
        canvas.drawRect(Rect.fromLTWH(0, y, w, rowH), r % 2 == 0 ? bgWhite : bgBlack);
        label = r < drumLabels.length ? drumLabels[r] : (r < kComposerDrums.length ? kComposerDrums[r].name : '');
      } else {
        final pitch = baseMidi + (rows - 1 - r);
        final pc = ((pitch % 12) + 12) % 12;
        final isBlack = const [1, 3, 6, 8, 10].contains(pc);
        canvas.drawRect(Rect.fromLTWH(0, y, w, rowH), isBlack ? bgBlack : bgWhite);
        label = noteNameOfMidi(pitch);
        emphasis = pc == 0;
      }
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: isDrum ? 8.2 : (emphasis ? 9.0 : 8.4),
            fontWeight: emphasis ? FontWeight.w800 : FontWeight.w600,
            color: emphasis ? const Color(0xFF8FD3FF) : Colors.white.withValues(alpha: 0.72),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w - 4);
      tp.paint(canvas, Offset(w - tp.width - 4, y + (rowH - tp.height) / 2));
    }
    // 标尺与网格的分隔线
    canvas.drawLine(Offset(w - 0.5, 0), Offset(w - 0.5, rows * rowH), Paint()..color = Colors.white.withValues(alpha: 0.18)..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(covariant _RollLabelPainter old) => old.rows != rows || old.rowH != rowH || old.isDrum != isDrum || old.baseMidi != baseMidi || old.drumLabels.join('|') != drumLabels.join('|');
}

/// 乐器选择弹层：77 种内置音色，支持中文/英文搜索与类别筛选。
class _ComposerInstrumentPicker extends StatefulWidget {
  const _ComposerInstrumentPicker();

  @override
  State<_ComposerInstrumentPicker> createState() => _ComposerInstrumentPickerState();
}

class _ComposerInstrumentPickerState extends State<_ComposerInstrumentPicker> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _category = '全部';

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      if (_searchCtrl.text == _query) return;
      setState(() => _query = _searchCtrl.text);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _clearAll() {
    _searchCtrl.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _query = '';
      _category = '全部';
    });
  }

  IconData _iconFor(ComposerInstrumentInfo i) {
    if (i.drum) return Icons.album_rounded;
    switch (i.category) {
      case '键盘':
        return Icons.piano_rounded;
      case '弦乐':
        return Icons.music_note_rounded;
      case '管乐':
        return Icons.air_rounded;
      case '民族':
        return Icons.public_rounded;
      case '合成器':
        return Icons.auto_awesome_rounded;
      case '人声':
        return Icons.record_voice_over_rounded;
      default:
        return Icons.piano_rounded;
    }
  }

  Widget _tile(ComposerInstrumentInfo i) {
    final dark = AppThemeController.instance.isDark;
    final accentSoft = Color.alphaBlend(AppColors.blue600.withValues(alpha: dark ? 0.24 : 0.10), AppColors.white);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('composer_inst_${i.id}'),
          onTap: () => Navigator.pop(context, i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: accentSoft, borderRadius: BorderRadius.circular(11)),
                child: Icon(_iconFor(i), size: 17, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink)),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(color: AppColors.blue600.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(5)),
                      child: Text(i.category, style: TextStyle(fontSize: 8.6, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                    ),
                  ]),
                  const SizedBox(height: 2),
                  Text(i.desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
                ]),
              ),
              const SizedBox(width: 6),
              Icon(Icons.add_circle_outline_rounded, size: 19, color: AppColors.blue700),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _categoryChip(String c) {
    final selected = _category == c;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        key: ValueKey('composer_inst_cat_$c'),
        onTap: () => setState(() => _category = c),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.blue600 : AppColors.sky50,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: selected ? AppColors.blue600 : AppColors.line),
          ),
          child: Text(
            c,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.inkSoft, height: 1.1),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSections() {
    final dark = AppThemeController.instance.isDark;
    final out = <Widget>[];
    for (final cat in kComposerInstrumentCategories) {
      final group = kComposerInstruments.where((i) => i.category == cat).toList(growable: false);
      if (group.isEmpty) continue;
      out.add(Padding(
        padding: EdgeInsets.only(top: cat == kComposerInstrumentCategories.first ? 0 : 6, bottom: 5),
        child: Row(children: [
          Container(width: 3, height: 12, decoration: BoxDecoration(color: dark ? Colors.white : AppColors.blue600, borderRadius: BorderRadius.circular(4))),
          const SizedBox(width: 6),
          Text(cat, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(width: 5),
          Text('${group.length} 种', style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.muted)),
        ]),
      ));
      for (final i in group) {
        out.add(_tile(i));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final items = searchComposerInstruments(_query, category: _category);
    final browsingAll = _query.trim().isEmpty && _category == '全部';
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.84),
        child: Container(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 14 + MediaQuery.paddingOf(context).bottom),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('添加音轨 · 选择内置乐器', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                    browsingAll
                        ? '共 ${kComposerInstruments.length} 种内置音色 · 可按名称/类别/英文搜索（含鼓组）'
                        : '共 ${kComposerInstruments.length} 种内置音色 · 已匹配 ${items.length} 种',
                    style: TextStyle(fontSize: 10.5, color: AppColors.muted),
                  ),
                ]),
              ),
              IconButton(
                key: const ValueKey('composer_inst_close'),
                onPressed: () => Navigator.pop(context),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 19, color: AppColors.muted),
              ),
            ]),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('composer_inst_search'),
              controller: _searchCtrl,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.ink),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索乐器：钢琴 / 吉他 / 萨克斯 / 鼓 / 合成器…',
                hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                prefixIcon: Icon(Icons.search_rounded, size: 19, color: AppColors.muted),
                prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                        icon: Icon(Icons.cancel_rounded, size: 17, color: AppColors.mutedLight),
                      ),
                filled: true,
                fillColor: AppColors.sky50,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppColors.line)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppColors.line)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppColors.blue600, width: 1.4)),
              ),
            ),
            const SizedBox(height: 9),
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.zero,
                children: [
                  _categoryChip('全部'),
                  for (final c in kComposerInstrumentCategories) _categoryChip(c),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: items.isEmpty
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16)),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.search_off_rounded, size: 30, color: AppColors.mutedLight),
                        const SizedBox(height: 8),
                        Text('没有找到匹配的乐器', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
                        const SizedBox(height: 3),
                        Text(
                          '换个关键词或分类试试（如 钢琴、吉他、萨克斯、合成器）',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.35),
                        ),
                        const SizedBox(height: 10),
                        GestureDetector(
                          key: const ValueKey('composer_inst_clear'),
                          onTap: _clearAll,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(color: AppColors.blue600, borderRadius: BorderRadius.circular(100)),
                            child: const Text('清除搜索与筛选', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                      ]),
                    )
                  : browsingAll
                      ? ListView(
                          key: const ValueKey('composer_inst_list'),
                          padding: EdgeInsets.zero,
                          children: _buildSections(),
                        )
                      : ListView.builder(
                          key: const ValueKey('composer_inst_list'),
                          padding: EdgeInsets.zero,
                          itemCount: items.length,
                          itemBuilder: (_, idx) => _tile(items[idx]),
                        ),
            ),
          ]),
        ),
      ),
    );
  }
}