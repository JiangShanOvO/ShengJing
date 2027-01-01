import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../batch_task_center.dart';
import '../bridge.dart';
import '../composer_projects.dart';
import '../controller.dart';
import '../export_center.dart';
import '../lab_controller.dart';
import '../lab_models.dart';
import '../midi_file.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/studio_kit.dart';
import 'audio_process_screen.dart';
import 'composer_screen.dart';
import 'convert_screen.dart';
import 'multitrack_screen.dart';

/// 「下载」工作台（0.2.3）：统一查看所有导出结果与批量任务。
class DownloadScreen extends StatefulWidget {
  final LabController? lab;
  final RecorderController? recorder;
  const DownloadScreen({super.key, this.lab, this.recorder});

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  final StudioBridge _bridge = StudioBridge();
  final TextEditingController _searchCtrl = TextEditingController();
  List<ExportItem> _items = <ExportItem>[];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _tab = 'files';
  String _ws = 'all';
  String _query = '';

  @override
  void initState() {
    super.initState();
    BatchTaskCenter.instance.ensureLoaded();
    _refresh();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final list = await ExportCenter.list();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      duration: const Duration(seconds: 2),
    ));
  }

  List<ExportItem> get _filtered {
    final q = _query.trim().toLowerCase();
    return _items.where((it) {
      if (_ws != 'all' && it.workspace != _ws) return false;
      if (q.isNotEmpty && !it.displayName.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> _openInApp(ExportItem it) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (it.isPdf) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PdfPreviewScreen(item: it)));
        return;
      }
      if (it.isZip) {
        final res = await _bridge.importProject(<String, dynamic>{
          if (it.uri.isNotEmpty) 'uri': it.uri,
          if (it.localPath.isNotEmpty) 'path': it.localPath,
        });
        if (!mounted) return;
        if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '导入工程失败');
        final kind = res['kind']?.toString() ?? '';
        final name = res['name']?.toString() ?? '工程';
        if (kind == 'composer') {
          final dir = res['dir']?.toString() ?? '';
          if (dir.isEmpty) throw Exception('工程目录缺失');
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ComposerOpenPage(dirPath: dir, fallbackName: name),
          ));
        } else {
          final folder = res['folder']?.toString() ?? '';
          final pr = await _bridge.openProject(folder);
          if (!mounted) return;
          if (pr['ok'] != true) throw Exception(pr['error']?.toString() ?? '打开工程失败');
          if (kind == 'multi') {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => MultiTrackEditorScreen(bridge: _bridge, initialProject: pr, controller: widget.recorder),
            ));
          } else {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => StudioEditorScreen(bridge: _bridge, initialProject: pr, fromEntry: true),
            ));
          }
        }
        await _refresh();
        return;
      }
      if (it.isMidi) {
        final bytes = await ExportCenter.readBytes(it.id);
        if (bytes == null) throw Exception('无法读取 MIDI 文件');
        final parsed = midiBytesToComposer(bytes, name: it.displayName);
        if (parsed == null) throw Exception('MIDI 文件无法解析');
        final dir = await createComposerProject(parsed['name']?.toString() ?? '导入 MIDI');
        await File('$dir/project.json').writeAsString(const JsonEncoder.withIndent('  ').convert(parsed), flush: true);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ComposerOpenPage(dirPath: dir, fallbackName: parsed['name']?.toString() ?? '导入 MIDI'),
        ));
        return;
      }
      if (it.isAudio) {
        final res = await _bridge.createSingle(<Map<String, dynamic>>[it.audioInput]);
        if (!mounted) return;
        if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '无法打开音频');
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => StudioEditorScreen(bridge: _bridge, initialProject: res, fromEntry: true),
        ));
        return;
      }
      if (it.isVideo) {
        final lab = widget.lab;
        final rec = widget.recorder;
        if (lab == null || rec == null) throw Exception('当前页面缺少转换工作台状态');
        lab.setConvertMode('video');
        lab.addConvertFiles(<LabFile>[
          LabFile(
            name: it.displayName,
            path: it.openPath,
            container: it.ext,
            kind: 'video',
            size: it.size,
          ),
        ]);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ConvertScreen(lab: lab, recorder: rec),
        ));
        return;
      }
      final ext = ExportCenter.openExternal(it.id);
      final r = await ext;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '没有可打开这个文件的应用');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(ExportItem it) async {
    final name = await showRenameDialog(context, it.displayName, title: '重命名文件');
    if (name == null || name.trim().isEmpty || name.trim() == it.displayName) return;
    final r = await ExportCenter.rename(it.id, name.trim());
    if (r['ok'] == true) {
      _toast('已重命名');
      await _refresh();
    } else {
      _toast(r['error']?.toString() ?? '重命名失败');
    }
  }

  Future<void> _delete(ExportItem it) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除文件',
      message: '将永久删除「${it.displayName}」，不会进入回收站。',
      confirmText: '删除',
      danger: true,
    );
    if (ok != true) return;
    final r = await ExportCenter.delete(it.id);
    if (r['ok'] == true) {
      _toast('已删除');
      await _refresh();
    } else {
      _toast(r['error']?.toString() ?? '删除失败');
    }
  }

  Future<void> _openExternal(ExportItem it, {bool share = false}) async {
    final r = await ExportCenter.openExternal(it.id, share: share);
    if (r['ok'] != true) _toast(r['error']?.toString() ?? (share ? '分享失败' : '无法打开'));
  }

  Future<void> _batchSeparate(ExportItem it) async {
    BatchTaskCenter.instance.addSeparate(
      name: it.displayName,
      path: it.openPath,
      container: it.ext,
    );
    setState(() => _tab = 'tasks');
    _toast('已加入音源分离队列（按顺序逐个执行，较耗时间）');
  }

  Future<void> _batchConvert(ExportItem it) async {
    final option = await _pickConvertOption();
    if (option == null) return;
    BatchTaskCenter.instance.addConvert(
      name: it.displayName,
      path: it.openPath,
      container: it.ext,
      options: option,
    );
    setState(() => _tab = 'tasks');
    _toast('已加入批量转换队列');
  }

  Future<Map<String, dynamic>?> _pickConvertOption() async {
    final options = <Map<String, dynamic>>[
      {'label': 'WAV 24-bit / 48 kHz', 'container': 'wav', 'sampleRate': 48000, 'bitDepth': 24, 'bitrateKbps': 0, 'channels': 2},
      {'label': 'WAV 16-bit / 48 kHz', 'container': 'wav', 'sampleRate': 48000, 'bitDepth': 16, 'bitrateKbps': 0, 'channels': 2},
      {'label': 'FLAC 16-bit / 48 kHz', 'container': 'flac', 'sampleRate': 48000, 'bitDepth': 16, 'bitrateKbps': 0, 'channels': 2},
      {'label': 'MP3 320 kbps', 'container': 'mp3', 'sampleRate': 48000, 'bitDepth': 16, 'bitrateKbps': 320, 'channels': 2},
      {'label': 'M4A 256 kbps', 'container': 'm4a', 'sampleRate': 48000, 'bitDepth': 16, 'bitrateKbps': 256, 'channels': 2},
      {'label': 'OGG Opus 192 kbps', 'container': 'ogg', 'sampleRate': 48000, 'bitDepth': 16, 'bitrateKbps': 192, 'channels': 2},
    ];
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量转换格式'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in options)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.audio_file_outlined, color: AppColors.blue700),
                    title: Text(o['label'].toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    onTap: () => Navigator.pop(ctx, o),
                  ),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消'))],
      ),
    );
  }

  void _batchAnalyze(ExportItem it) {
    BatchTaskCenter.instance.addAnalyze(name: it.displayName, path: it.openPath, container: it.ext);
    setState(() => _tab = 'tasks');
    _toast('已加入批量分析队列');
  }

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, landscape ? 10 : 14, 16, 8),
                child: _header(landscape),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _tabs(),
              ),
              Expanded(
                child: _tab == 'files' ? _buildFiles() : _TaskPanel(onChanged: _refresh),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(bool landscape) {
    final totalSize = _items.fold<int>(0, (s, e) => s + e.size);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('下载 · 导出历史', style: TextStyle(fontSize: landscape ? 18 : 21, fontWeight: FontWeight.w900, color: AppColors.ink)),
              const SizedBox(height: 3),
              Text('${_items.length} 个文件 · ${fmtBytes(totalSize)} · 可重命名、打开或分享', style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ],
          ),
        ),
        SoftButton(label: '刷新', icon: Icons.refresh_rounded, dense: true, onTap: _loading ? null : _refresh),
      ],
    );
  }

  Widget _tabs() {
    Widget tab(String id, String label, IconData icon) {
      final on = _tab == id;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: GestureDetector(
            onTap: () => setState(() => _tab = id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: on ? AppColors.blue700 : AppColors.white,
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: on ? AppColors.blue700 : AppColors.line),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 15, color: on ? Colors.white : AppColors.inkSoft),
                  const SizedBox(width: 5),
                  Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? Colors.white : AppColors.inkSoft)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(children: [tab('files', '导出文件', Icons.folder_open_rounded), tab('tasks', '批量任务', Icons.checklist_rounded)]);
  }

  Widget _buildFiles() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_off_outlined, size: 44, color: AppColors.muted),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
              const SizedBox(height: 12),
              SoftButton(label: '重试', icon: Icons.refresh_rounded, onTap: _refresh),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索文件名…',
              hintStyle: TextStyle(fontSize: 12.5, color: AppColors.muted),
              prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppColors.muted),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 17),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                    ),
              filled: true,
              fillColor: AppColors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(100), borderSide: BorderSide(color: AppColors.line)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(100), borderSide: BorderSide(color: AppColors.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(100), borderSide: BorderSide(color: AppColors.blue700, width: 1.3)),
            ),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final w in kExportWorkspaces)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: GestureDetector(
                    onTap: () => setState(() => _ws = w),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _ws == w ? AppColors.blue700 : AppColors.white,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: _ws == w ? AppColors.blue700 : AppColors.line),
                      ),
                      child: Text(
                        w == 'all' ? '全部' : exportWorkspaceLabel(w),
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: _ws == w ? Colors.white : AppColors.inkSoft),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(child: _buildList()),
      ],
    );
  }

  Widget _buildList() {
    final list = _filtered;
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_open_outlined, size: 46, color: AppColors.mutedLight),
              const SizedBox(height: 10),
              Text(_items.isEmpty ? '还没有导出文件' : '这个筛选下没有文件', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
              const SizedBox(height: 5),
              Text(
                _items.isEmpty ? '在分析、转换、单轨/多轨、编曲、扒谱、哼作里导出的文件会出现在这里；历史文件也会自动扫描。' : '换一个工作台或清空搜索词试试。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, height: 1.5, color: AppColors.muted),
              ),
            ],
          ),
        ),
      );
    }
    final children = <Widget>[];
    String? lastWs;
    for (final it in list) {
      if (_ws == 'all' && it.workspace != lastWs) {
        lastWs = it.workspace;
        final count = list.where((e) => e.workspace == lastWs).length;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 5),
          child: Row(
            children: [
              Container(width: 3, height: 14, decoration: BoxDecoration(color: AppColors.blue700, borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 6),
              Text(exportWorkspaceLabel(lastWs!), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(width: 6),
              Text('$count', style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ],
          ),
        ));
      }
      children.add(_fileCard(it));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
      children: children,
    );
  }

  IconData _iconFor(ExportItem it) {
    if (it.isAudio) return Icons.graphic_eq_rounded;
    if (it.isVideo) return Icons.movie_outlined;
    if (it.isPdf) return Icons.picture_as_pdf_rounded;
    if (it.isZip) return Icons.folder_zip_outlined;
    if (it.isMidi) return Icons.piano_rounded;
    if (it.isPreset) return Icons.tune_rounded;
    if (it.isMusicXml) return Icons.music_note_rounded;
    return Icons.insert_drive_file_outlined;
  }

  Widget _fileCard(ExportItem it) {
    final canBatch = it.isAudio || it.isVideo;
    return AppCard(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.fromLTRB(12, 11, 8, 9),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                child: Icon(_iconFor(it), size: 20, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(it.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Pill(text: exportWorkspaceLabel(it.workspace), fontSize: 9.5, padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3)),
                        Text('${fmtBytes(it.size)} · ${fmtExportDate(it.modifiedAt)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(it.relativePath, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.8, color: AppColors.mutedLight)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              SoftButton(label: '本应用打开', icon: Icons.open_in_new_rounded, dense: true, onTap: _busy ? null : () => _openInApp(it)),
              SoftButton(label: '其他应用', icon: Icons.launch_rounded, dense: true, bg: AppColors.white, fg: AppColors.inkSoft, onTap: () => _openExternal(it)),
              SoftButton(label: '分享', icon: Icons.ios_share_rounded, dense: true, bg: AppColors.white, fg: AppColors.inkSoft, onTap: () => _openExternal(it, share: true)),
              SoftButton(label: '重命名', icon: Icons.drive_file_rename_outline_rounded, dense: true, bg: AppColors.white, fg: AppColors.inkSoft, onTap: () => _rename(it)),
              if (canBatch) PopupMenuButton<String>(
                tooltip: '加入批量任务',
                padding: EdgeInsets.zero,
                onSelected: (v) {
                  if (v == 'analyze') _batchAnalyze(it);
                  if (v == 'convert') _batchConvert(it);
                  if (v == 'separate') _batchSeparate(it);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'analyze', child: Text('批量分析（声学体检）', style: TextStyle(fontSize: 13))),
                  PopupMenuItem(value: 'convert', child: Text('批量转换格式…', style: TextStyle(fontSize: 13))),
                  PopupMenuItem(value: 'separate', child: Text('音源分离（4 轨，较慢）', style: TextStyle(fontSize: 13))),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(100), border: Border.all(color: AppColors.line)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.playlist_add_rounded, size: 14, color: AppColors.inkSoft),
                    const SizedBox(width: 3),
                    Text('加入任务', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                  ]),
                ),
              ),
              SoftButton(label: '删除', icon: Icons.delete_outline_rounded, dense: true, bg: AppColors.white, fg: AppColors.orangeDeep, onTap: () => _delete(it)),
            ],
          ),
        ],
      ),
    );
  }
}

class _TaskPanel extends StatefulWidget {
  final VoidCallback onChanged;
  const _TaskPanel({required this.onChanged});
  @override
  State<_TaskPanel> createState() => _TaskPanelState();
}

class _TaskPanelState extends State<_TaskPanel> {
  @override
  Widget build(BuildContext context) {
    final c = BatchTaskCenter.instance;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final tasks = c.tasks;
        final active = tasks.where((t) => t.status == 'running' || t.status == 'pending').length;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tasks.isEmpty ? '批量任务队列为空' : '共 ${tasks.length} 个任务 · 进行中/等待 $active 个 · 串行执行，离开页面不中断',
                      style: TextStyle(fontSize: 11, color: AppColors.muted),
                    ),
                  ),
                  if (tasks.any((t) => t.status == 'done' || t.status == 'failed' || t.status == 'canceled'))
                    SoftButton(label: '清理已结束', dense: true, bg: AppColors.white, fg: AppColors.inkSoft, onTap: c.clearFinished),
                ],
              ),
            ),
            Expanded(
              child: tasks.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text('在「导出文件」里点某个音视频的「加入任务」，可批量转换格式或批量分析。\n队列在应用内串行执行，失败可重试，取消在原生步骤结束后生效。', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, height: 1.6, color: AppColors.muted)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
                      itemCount: tasks.length,
                      itemBuilder: (_, i) => _taskCard(tasks[i], c),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _taskCard(BatchTask t, BatchTaskCenter c) {
    final color = switch (t.status) {
      'done' => AppColors.blue700,
      'failed' => AppColors.orangeDeep,
      'running' => AppColors.blue700,
      'canceled' => AppColors.muted,
      _ => AppColors.inkSoft,
    };
    final label = switch (t.status) {
      'done' => '已完成',
      'failed' => '失败',
      'running' => '进行中',
      'canceled' => '已取消',
      _ => '等待中',
    };
    return AppCard(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.fromLTRB(13, 11, 10, 10),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(t.type == 'convert' ? Icons.swap_horiz_rounded : Icons.troubleshoot_rounded, size: 18, color: color),
              const SizedBox(width: 7),
              Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink))),
              Pill(text: label, fontSize: 9.5, fg: color, bg: AppColors.sky100, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3)),
            ],
          ),
          const SizedBox(height: 4),
          Text(t.inputName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
          if (t.status == 'running') ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: LinearProgressIndicator(value: t.progress <= 0 ? null : t.progress, minHeight: 4, backgroundColor: AppColors.sky100, color: AppColors.blue700),
            ),
          ],
          if (t.message.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(t.message, style: TextStyle(fontSize: 10.5, height: 1.4, color: t.status == 'failed' ? AppColors.orangeDeep : AppColors.muted)),
          ],
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            children: [
              if (t.status == 'failed' || t.status == 'canceled')
                SoftButton(label: '重试', icon: Icons.refresh_rounded, dense: true, onTap: () => c.retry(t.id)),
              if (t.status == 'pending' || t.status == 'running')
                SoftButton(label: '取消', dense: true, bg: AppColors.white, fg: AppColors.orangeDeep, onTap: () => c.cancel(t.id)),
              if (t.status != 'running')
                SoftButton(label: '移除', dense: true, bg: AppColors.white, fg: AppColors.muted, onTap: () => c.remove(t.id)),
            ],
          ),
        ],
      ),
    );
  }
}

/// 应用内打开导入的编曲工程（与 ComposerScreen 内页保持一致的视觉结构）。
class ComposerOpenPage extends StatelessWidget {
  final String dirPath;
  final String fallbackName;
  const ComposerOpenPage({super.key, required this.dirPath, required this.fallbackName});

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
                  tooltip: '返回下载',
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 40, height: 34),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.arrow_back_rounded, size: 21, color: AppColors.ink),
                ),
                Icon(Icons.piano_rounded, size: 16, color: AppColors.blue700),
                const SizedBox(width: 5),
                Expanded(child: Text('编曲工作台 · $fallbackName', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: landscape ? 13.5 : 15, fontWeight: FontWeight.w800, color: AppColors.ink))),
              ]),
            ),
            Expanded(child: ComposerWorkbenchScreen(projectDir: dirPath)),
          ]),
        ),
      ),
    );
  }
}

/// 应用内 PDF 预览（0.2.3）：用系统 PdfRenderer 逐页渲染，不引入额外依赖。
class PdfPreviewScreen extends StatefulWidget {
  final ExportItem item;
  const PdfPreviewScreen({super.key, required this.item});

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  int _pages = 0;
  int _page = 0;
  bool _loading = true;
  String? _error;
  Uint8List? _png;
  int _renderToken = 0;
  double _width = 1000;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final info = await ExportCenter.pdfInfo(widget.item.id);
    if (!mounted) return;
    if (info['ok'] != true) {
      setState(() {
        _loading = false;
        _error = info['error']?.toString() ?? '无法打开 PDF';
      });
      return;
    }
    setState(() {
      _pages = (info['pages'] as num?)?.toInt() ?? 1;
      _loading = false;
    });
    await _render(0);
  }

  Future<void> _render(int page) async {
    final token = ++_renderToken;
    setState(() {
      _page = page;
      _png = null;
    });
    final bytes = await ExportCenter.renderPdfPage(widget.item.id, page, width: _width.round());
    if (!mounted || token != _renderToken) return;
    if (bytes == null) {
      setState(() => _error = '这一页渲染失败');
    } else {
      setState(() {
        _png = bytes;
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.canvasGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 8, 2),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回下载',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Text('PDF 预览 · ${widget.item.displayName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink)),
                    ),
                    IconButton(
                      tooltip: '用其他应用打开',
                      onPressed: () => ExportCenter.openExternal(widget.item.id),
                      icon: Icon(Icons.open_in_new_rounded, color: AppColors.blue700),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
                    : _error != null && _png == null
                        ? Center(child: Text(_error!, style: TextStyle(color: AppColors.muted)))
                        : LayoutBuilder(builder: (ctx, c) {
                            _width = (c.maxWidth * MediaQuery.devicePixelRatioOf(context)).clamp(600, 2200).toDouble();
                            return _png == null
                                ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
                                : InteractiveViewer(
                                    maxScale: 4,
                                    child: Center(
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(12),
                                          child: Image.memory(_png!, fit: BoxFit.contain),
                                        ),
                                      ),
                                    ),
                                  );
                          }),
              ),
              if (_pages > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SoftButton(label: '上一页', icon: Icons.chevron_left_rounded, dense: true, onTap: _page > 0 ? () => _render(_page - 1) : null),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('${_page + 1} / $_pages', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                      ),
                      SoftButton(label: '下一页', icon: Icons.chevron_right_rounded, dense: true, onTap: _page < _pages - 1 ? () => _render(_page + 1) : null),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
