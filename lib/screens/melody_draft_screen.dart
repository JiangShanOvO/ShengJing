import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../melody_draft.dart';
import '../musicxml_exporter.dart';
import '../native_files.dart';
import '../notation_painter.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 打开共享旋律草稿编辑器；返回修正后的草稿，取消则返回 null。
Future<MelodyDraft?> openMelodyDraft(BuildContext context, MelodyDraft draft) {
  return Navigator.of(context).push<MelodyDraft>(MaterialPageRoute<MelodyDraft>(
    builder: (_) => MelodyDraftScreen(draft: draft),
  ));
}

/// 0.2.3 共享「旋律草稿」编辑器：哼作与扒谱都进入这里修正音符，再生成或导出。
class MelodyDraftScreen extends StatefulWidget {
  final MelodyDraft draft;
  const MelodyDraftScreen({super.key, required this.draft});

  @override
  State<MelodyDraftScreen> createState() => _MelodyDraftScreenState();
}

class _MelodyDraftScreenState extends State<MelodyDraftScreen> {
  late MelodyDraft _draft;
  final List<List<DraftNote>> _undo = <List<DraftNote>>[];
  final List<List<DraftNote>> _redo = <List<DraftNote>>[];
  String? _selId;
  bool _viewOriginal = false;
  bool _onlyLow = false;
  NotationView _notation = NotationView.staff;
  double _grid = 0.25;
  bool _busy = false;

  static const double _beatW = 46;
  static const double _rowH = 11;
  static const double _padTop = 14;

  List<DraftNote> get _visibleNotes => _viewOriginal ? _draft.originalNotes : _draft.notes;
  DraftNote? get _selected {
    final id = _selId;
    if (id == null) return null;
    for (final n in _draft.notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _draft = widget.draft;
    _grid = _draft.grid;
  }

  void _pushUndo() {
    _undo.add(_draft.snapshot());
    if (_undo.length > 80) _undo.removeAt(0);
    _redo.clear();
  }

  void _undoOp() {
    if (_undo.isEmpty) return;
    setState(() {
      _redo.add(_draft.snapshot());
      _draft.restoreSnapshot(_undo.removeLast());
      if (_selected == null) _selId = null;
    });
  }

  void _redoOp() {
    if (_redo.isEmpty) return;
    setState(() {
      _undo.add(_draft.snapshot());
      _draft.restoreSnapshot(_redo.removeLast());
      if (_selected == null) _selId = null;
    });
  }

  double _snap(double v) => (v / _grid).round() * _grid;

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(s)));
  }

  void _editSelected(void Function(DraftNote n) fn, {bool pushUndo = true}) {
    final n = _selected;
    if (n == null || _viewOriginal) return;
    if (pushUndo) _pushUndo();
    setState(() {
      fn(n);
      n.start = math.max(0, _snap(n.start));
      n.dur = math.max(_grid, _snap(n.dur));
      n.pitch = n.pitch.clamp(21, 108);
      n.humanEdited = true;
      n.source = 'user';
      _draft.updatedAt = DateTime.now();
    });
  }

  void _deleteSelected() {
    if (_viewOriginal) return;
    final id = _selId;
    if (id == null) return;
    _pushUndo();
    setState(() {
      _draft.notes.removeWhere((n) => n.id == id);
      _selId = null;
      _draft.updatedAt = DateTime.now();
    });
  }

  void _addNote() {
    if (_viewOriginal) return;
    _pushUndo();
    final sel = _selected;
    final start = sel != null ? _snap(sel.start + sel.dur) : _snap(_draft.totalBeats);
    final note = DraftNote(start: start, dur: math.max(_grid, 1.0), pitch: sel?.pitch ?? 60, vel: 0.85, humanEdited: true, source: 'user');
    setState(() {
      _draft.notes.add(note);
      _draft.notes.sort((a, b) => a.start.compareTo(b.start));
      _selId = note.id;
      _draft.updatedAt = DateTime.now();
    });
  }

  void _splitSelected() {
    final n = _selected;
    if (n == null || _viewOriginal) return;
    if (n.dur < _grid * 2 - 1e-6) {
      _snack('当前音符太短，无法再切分（至少需要 2 个网格）');
      return;
    }
    _pushUndo();
    setState(() {
      final half = math.max(_grid, _snap(n.dur / 2));
      final second = DraftNote(start: n.start + half, dur: math.max(_grid, n.dur - half), pitch: n.pitch, vel: n.vel, confidence: n.confidence, humanEdited: true, source: 'user');
      n.dur = half;
      _draft.notes.add(second);
      _draft.notes.sort((a, b) => a.start.compareTo(b.start));
      _selId = second.id;
      _draft.updatedAt = DateTime.now();
    });
  }

  void _mergeNext() {
    final n = _selected;
    if (n == null || _viewOriginal) return;
    final list = _draft.notes..sort((a, b) => a.start.compareTo(b.start));
    final idx = list.indexWhere((e) => e.id == n.id);
    if (idx < 0 || idx + 1 >= list.length) {
      _snack('没有后续音符可合并');
      return;
    }
    final nxt = list[idx + 1];
    if (nxt.pitch != n.pitch) {
      _snack('只能合并相同音高的相邻音符');
      return;
    }
    if ((nxt.start - (n.start + n.dur)).abs() > _grid * 1.05) {
      _snack('两个同音之间有空隙，不能直接合并');
      return;
    }
    _pushUndo();
    setState(() {
      n.dur = math.max(_grid, _snap(nxt.start + nxt.dur - n.start));
      n.humanEdited = true;
      _draft.notes.removeWhere((e) => e.id == nxt.id);
      _draft.updatedAt = DateTime.now();
    });
  }

  void _quantizeAll() {
    if (_viewOriginal) return;
    _pushUndo();
    setState(() {
      for (final n in _draft.notes) {
        n.start = _snap(n.start);
        n.dur = math.max(_grid, _snap(n.dur));
      }
      _draft.notes.sort((a, b) => a.start.compareTo(b.start));
      _draft.grid = _grid;
      _draft.updatedAt = DateTime.now();
    });
    _snack('已按 ${_grid == 4 ? '1' : _grid == 2 ? '1/2' : _grid == 1 ? '1/4' : _grid == 0.5 ? '1/8' : '1/16'} 拍网格量化全部音符');
  }

  void _transpose(int semis) {
    if (_viewOriginal) return;
    _pushUndo();
    setState(() {
      for (final n in _draft.notes) {
        n.pitch = (n.pitch + semis).clamp(21, 108);
        n.humanEdited = true;
      }
      _draft.updatedAt = DateTime.now();
    });
  }

  String _gridLabel(double g) => g == 4 ? '1 拍' : g == 2 ? '1/2' : g == 1 ? '1/4' : g == 0.5 ? '1/8' : '1/16';

  Future<void> _exportMusicXml() async {
    if (_draft.notes.isEmpty) {
      _snack('草稿为空，没有可导出的音符');
      return;
    }
    setState(() => _busy = true);
    try {
      final xml = buildMusicXml(
        notes: _draft.toScoreNotes(),
        bpm: _draft.bpm,
        timeNum: _draft.timeNum,
        timeDen: _draft.timeDen,
        keyPc: _draft.keyPc,
        title: _draft.title,
      );
      final safe = _draft.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
      final dir = Directory.systemTemp.createTempSync('meldraft_');
      final f = File('${dir.path}/${safe.isEmpty ? '旋律草稿' : safe}.musicxml');
      await f.writeAsString(xml, encoding: utf8, flush: true);
      final saved = await NativeFiles.saveToDownloads(f.path, name: '${safe.isEmpty ? '旋律草稿' : safe}.musicxml', mime: 'application/vnd.recordare.musicxml+xml', dir: '声镜/旋律草稿', workspace: 'composer');
      try { dir.deleteSync(recursive: true); } catch (_) {}
      if (!mounted) return;
      _snack(saved != null ? 'MusicXML 已导出：$saved（单旋律声部，可用 MuseScore 打开）' : '导出失败：无法写入下载目录');
    } catch (e) {
      if (mounted) _snack('MusicXML 导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _finish() {
    Navigator.of(context).pop(_draft);
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppThemeController.instance.isDark;
    final notes = _visibleNotes;
    final pMin = notes.isEmpty ? 48 : notes.map((e) => e.pitch).reduce(math.min);
    final pMax = notes.isEmpty ? 72 : notes.map((e) => e.pitch).reduce(math.max);
    final low = pMin - 3;
    final high = pMax + 3;
    final rows = high - low + 1;
    final height = math.max(240.0, _padTop * 2 + rows * _rowH);
    final totalBeats = math.max(8.0, ((_draft.totalBeats + 8) / 4).ceil() * 4.0);
    final width = totalBeats * _beatW;
    final sel = _selected;
    return Scaffold(
      backgroundColor: AppColors.canvasMid,
      appBar: AppBar(
        backgroundColor: AppColors.canvasMid,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppColors.ink,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('旋律草稿', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            Text('${_draft.notes.length} 个音符 · ${_draft.bpm.round()} BPM · 调 ${keyDisplayName(_draft.keyPc)} · ${_draft.timeNum}/${_draft.timeDen}',
                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w500, color: AppColors.muted)),
          ],
        ),
        actions: [
          IconButton(tooltip: '撤销', onPressed: _undo.isEmpty || _viewOriginal ? null : _undoOp, icon: const Icon(Icons.undo_rounded)),
          IconButton(tooltip: '重做', onPressed: _redo.isEmpty || _viewOriginal ? null : _redoOp, icon: const Icon(Icons.redo_rounded)),
          TextButton(
            onPressed: _busy ? null : _finish,
            child: const Text('完成', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                children: [
                  _viewSwitch(),
                  const SizedBox(height: 8),
                  if (_viewOriginal)
                    NoticeBox(text: '正在查看「原始提取」对比视图（只读）。切回「我的修正」后可继续编辑。', tone: 'info', dense: true),
                  if (_viewOriginal) const SizedBox(height: 8),
                  Container(
                    height: height,
                    decoration: BoxDecoration(color: dark ? const Color(0xFF111823) : AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) {
                          final beat = d.localPosition.dx / _beatW;
                          final pitch = high - ((d.localPosition.dy - _padTop) / _rowH).floor();
                          DraftNote? hit;
                          for (final n in notes) {
                            if (n.start <= beat + 0.12 && beat <= n.start + n.dur + 0.12 && n.pitch == pitch) {
                              hit = n;
                              break;
                            }
                          }
                          setState(() => _selId = hit?.id);
                        },
                        onLongPressStart: (d) {
                          if (_viewOriginal) return;
                          final beat = d.localPosition.dx / _beatW;
                          final pitch = high - ((d.localPosition.dy - _padTop) / _rowH).floor();
                          DraftNote? hit;
                          for (final n in _draft.notes) {
                            if (n.start <= beat + 0.12 && beat <= n.start + n.dur + 0.12 && n.pitch == pitch) {
                              hit = n;
                              break;
                            }
                          }
                          if (hit != null) {
                            setState(() => _selId = hit!.id);
                            _dragId = hit.id;
                            _dragStartBeat = hit.start;
                            _dragStartPitch = hit.pitch;
                            _pushUndo();
                            HapticFeedback.mediumImpact();
                          }
                        },
                        onLongPressMoveUpdate: (d) {
                          if (_viewOriginal || _dragId == null) return;
                          final n = _draft.notes.where((e) => e.id == _dragId).firstOrNull;
                          if (n == null) return;
                          setState(() {
                            n.start = math.max(0, _snap(_dragStartBeat + d.offsetFromOrigin.dx / _beatW));
                            n.pitch = (_dragStartPitch - (d.offsetFromOrigin.dy / _rowH).round()).clamp(21, 108);
                            n.humanEdited = true;
                            n.source = 'user';
                            _draft.updatedAt = DateTime.now();
                          });
                        },
                        onLongPressEnd: (_) => _dragId = null,
                        child: CustomPaint(
                          size: Size(width, height),
                          painter: _DraftRollPainter(
                            notes: notes,
                            selId: _selId,
                            pMin: low,
                            pMax: high,
                            beatW: _beatW,
                            rowH: _rowH,
                            padTop: _padTop,
                            totalBeats: totalBeats,
                            dark: dark,
                            original: _viewOriginal,
                            onlyLow: _onlyLow,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('手势：点按选中 · 长按音符拖动改音高/起点（吸附网格）；横滑查看长旋律。', style: TextStyle(fontSize: 10.6, color: AppColors.muted)),
                  if (sel != null && !_viewOriginal) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Text(ScoreNote(sel.start, sel.dur, sel.pitch, sel.vel).name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink)),
                            const SizedBox(width: 8),
                            Text('起点 ${sel.start.toStringAsFixed(2)} 拍 · 时值 ${sel.dur.toStringAsFixed(2)} 拍', style: TextStyle(fontSize: 11, color: AppColors.muted)),
                            const Spacer(),
                            if (sel.needsConfirm) Pill(text: '待确认', fg: AppColors.orangeDeep, bg: AppColors.orangeSoft),
                            if (sel.humanEdited) Pill(text: '已人工修改'),
                          ]),
                          const SizedBox(height: 7),
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            _op('− 半音', () => _editSelected((n) => n.pitch--)),
                            _op('+ 半音', () => _editSelected((n) => n.pitch++)),
                            _op('− 八度', () => _editSelected((n) => n.pitch -= 12)),
                            _op('+ 八度', () => _editSelected((n) => n.pitch += 12)),
                            _op('起点 ←', () => _editSelected((n) => n.start -= _grid)),
                            _op('起点 →', () => _editSelected((n) => n.start += _grid)),
                            _op('时值 −', () => _editSelected((n) => n.dur = math.max(_grid, n.dur - _grid))),
                            _op('时值 +', () => _editSelected((n) => n.dur += _grid)),
                            _op('切分', _splitSelected),
                            _op('合并同音', _mergeNext),
                            _op('删除', _deleteSelected, danger: true),
                          ]),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _toolCard(dark),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: dark ? const Color(0xFF111823) : AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Text('乐谱预览', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          const SizedBox(width: 8),
                          for (final v in const [NotationView.staff, NotationView.jianpu, NotationView.both])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: _op(v == NotationView.staff ? '五线谱' : v == NotationView.jianpu ? '简谱' : '双谱', () => setState(() => _notation = v), active: _notation == v, dense: true),
                            ),
                        ]),
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: CustomPaint(
                            size: Size(math.max(width, 520), ScoreNotationPainter.heightFor(_notation)),
                            painter: ScoreNotationPainter(
                              notes: _draft.toScoreNotes(),
                              sel: null,
                              beatW: 38,
                              totalBeats: math.max(4.0, ((_draft.totalBeats + 3.999) / 4).floor() * 4.0),
                              keyPc: _draft.keyPc,
                              mode: _notation,
                              dark: dark,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('五线谱/简谱/双谱与 PDF、MIDI、MusicXML 都读取当前草稿（修正后的音符）。', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 10 + MediaQuery.of(context).padding.bottom * 0.3),
              child: Row(children: [
                Expanded(child: SoftButton(label: _busy ? '正在导出…' : '导出 MusicXML', icon: Icons.file_download_outlined, dense: true, onTap: _busy ? null : _exportMusicXml)),
                const SizedBox(width: 8),
                Expanded(child: SoftButton(label: '完成并返回', icon: Icons.check_rounded, dense: true, onTap: _busy ? null : _finish)),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  String? _dragId;
  double _dragStartBeat = 0;
  int _dragStartPitch = 60;

  Widget _viewSwitch() {
    Widget seg(String label, bool sel, VoidCallback onTap) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(color: sel ? AppColors.blue600 : AppColors.sky50, borderRadius: BorderRadius.circular(10), border: Border.all(color: sel ? AppColors.blue600 : AppColors.sky150)),
              alignment: Alignment.center,
              child: Text(label, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: sel ? Colors.white : AppColors.blue800)),
            ),
          ),
        );
    return Row(children: [
      seg('我的修正', !_viewOriginal, () => setState(() { _viewOriginal = false; _selId = null; })),
      const SizedBox(width: 6),
      seg('原始提取', _viewOriginal, () => setState(() { _viewOriginal = true; _selId = null; })),
    ]);
  }

  Widget _toolCard(bool dark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            _op('添加音符', _addNote, disabled: _viewOriginal),
            _op('全量量化', _quantizeAll, disabled: _viewOriginal),
            _op('移调 −1', () => _transpose(-1), disabled: _viewOriginal),
            _op('移调 +1', () => _transpose(1), disabled: _viewOriginal),
            _op('移调 −12', () => _transpose(-12), disabled: _viewOriginal),
            _op('移调 +12', () => _transpose(12), disabled: _viewOriginal),
            _op('待确认：${_draft.notes.where((n) => n.needsConfirm).length}', () {
              setState(() => _onlyLow = !_onlyLow);
              if (_onlyLow) {
                final low = _draft.notes.where((n) => n.needsConfirm).toList();
                if (low.isNotEmpty) _selId = low.first.id;
              }
            }, active: _onlyLow),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Text('量化网格', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(width: 8),
            for (final g in const [0.25, 0.5, 1.0, 2.0, 4.0])
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: _op(_gridLabel(g), () => setState(() => _grid = g), dense: true)),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Text('BPM ${_draft.bpm.round()}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
            Expanded(
              child: Slider(
                value: _draft.bpm.clamp(50.0, 200.0),
                min: 50,
                max: 200,
                divisions: 150,
                activeColor: AppColors.blue600,
                inactiveColor: AppColors.sky150,
                onChanged: _viewOriginal ? null : (v) => setState(() { _draft.bpm = v.roundToDouble(); _draft.updatedAt = DateTime.now(); }),
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _op('拍号 ${_draft.timeNum}/${_draft.timeDen}', _cycleTimeSig, dense: true),
            _op('调号 ${keyDisplayName(_draft.keyPc)}', _cycleKey, dense: true),
            Text('临时升降号与延音线在导出 MusicXML 时自动生成', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
          ]),
        ],
      ),
    );
  }

  void _cycleTimeSig() {
    if (_viewOriginal) return;
    const opts = [[4, 4], [3, 4], [2, 4], [6, 8]];
    final idx = opts.indexWhere((e) => e[0] == _draft.timeNum && e[1] == _draft.timeDen);
    final next = opts[(idx + 1) % opts.length];
    setState(() {
      _draft.timeNum = next[0];
      _draft.timeDen = next[1];
      _draft.updatedAt = DateTime.now();
    });
  }

  void _cycleKey() {
    if (_viewOriginal) return;
    const keys = [0, 7, 2, 9, 4, 11, 5, 10, 3, 8, 1, 6];
    final idx = keys.indexOf(((_draft.keyPc % 12) + 12) % 12);
    setState(() {
      _draft.keyPc = keys[(idx + 1) % keys.length];
      _draft.updatedAt = DateTime.now();
    });
  }

  Widget _op(String label, VoidCallback onTap, {bool danger = false, bool active = false, bool dense = false, bool disabled = false}) {
    return InkWell(
      borderRadius: BorderRadius.circular(100),
      onTap: disabled ? null : onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 5 : 6),
        decoration: BoxDecoration(
          color: active ? AppColors.blue600 : (danger ? AppColors.danger.withValues(alpha: 0.08) : AppColors.sky100),
          borderRadius: BorderRadius.circular(100),
        ),
        child: Opacity(
          opacity: disabled ? 0.4 : 1,
          child: Text(label, style: TextStyle(fontSize: dense ? 10.8 : 11.5, fontWeight: FontWeight.w700, color: active ? Colors.white : (danger ? AppColors.danger : AppColors.blue800))),
        ),
      ),
    );
  }
}

class _DraftRollPainter extends CustomPainter {
  final List<DraftNote> notes;
  final String? selId;
  final int pMin;
  final int pMax;
  final double beatW;
  final double rowH;
  final double padTop;
  final double totalBeats;
  final bool dark;
  final bool original;
  final bool onlyLow;

  _DraftRollPainter({
    required this.notes,
    required this.selId,
    required this.pMin,
    required this.pMax,
    required this.beatW,
    required this.rowH,
    required this.padTop,
    required this.totalBeats,
    required this.dark,
    required this.original,
    required this.onlyLow,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bg = dark ? const Color(0xFF111823) : AppColors.sky50;
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final line = Paint()..color = (dark ? const Color(0xFF243044) : AppColors.line)..strokeWidth = 1;
    // 横向音高线（每半音）
    for (var r = 0; r <= pMax - pMin; r++) {
      final y = padTop + r * rowH;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    // 纵向拍网格
    for (var b = 0; b <= totalBeats.ceil(); b++) {
      final x = b * beatW;
      final strong = b % 4 == 0;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = (dark ? const Color(0xFF2F3D55) : AppColors.sky150)..strokeWidth = strong ? 1.2 : 0.7);
    }
    // 小节线
    for (final n in notes) {
      if (onlyLow && !n.needsConfirm) continue;
      final x = n.start * beatW;
      final w = math.max(6.0, n.dur * beatW - 2);
      final row = pMax - n.pitch;
      final y = padTop + row * rowH;
      final selected = n.id == selId;
      Color c;
      if (selected) {
        c = AppColors.orange;
      } else if (original) {
        c = const Color(0xFF8FA3BF);
      } else if (n.needsConfirm) {
        c = const Color(0xFFE8A23A);
      } else if (n.humanEdited) {
        c = const Color(0xFF2FA87A);
      } else {
        c = AppColors.blue600;
      }
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, y + 1, w, rowH - 2), const Radius.circular(4));
      canvas.drawRRect(r, Paint()..color = c.withValues(alpha: selected ? 0.95 : 0.82));
      if (selected) {
        canvas.drawRRect(r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6..color = AppColors.ink);
      }
      if (n.needsConfirm && !selected) {
        canvas.drawCircle(Offset(x + 4, y + rowH / 2), 2, Paint()..color = Colors.white);
      }
    }
    if (notes.isEmpty) {
      final tp = TextPainter(
        text: TextSpan(text: '还没有音符：可点“添加音符”开始', style: TextStyle(fontSize: 12, color: dark ? Colors.white60 : AppColors.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(16, 16));
    }
  }

  @override
  bool shouldRepaint(covariant _DraftRollPainter old) => true;
}
