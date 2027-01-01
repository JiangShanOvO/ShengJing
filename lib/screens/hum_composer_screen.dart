import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../error_text.dart';
import '../composer_engine.dart';
import '../composer_projects.dart';
import '../hum_composer_engine.dart';
import '../hum_job.dart';
import '../hum_model.dart';
import '../live_models.dart';
import '../melody_draft.dart';
import '../midi_file.dart';
import '../native_files.dart';
import '../notation_painter.dart';
import '../score_pdf.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_screen.dart';
import 'melody_draft_screen.dart';

/// 哼作：选录音/音频 → 本地转成音谱 → 选曲风与情绪 → 哼作 V0.2 编配 →
/// 试听、保存为编曲工程、导出 MIDI / 乐谱 PDF。
///
/// 模型引擎为本地离线的 V0.2 哼作模型（约 58.7M 参数 ONNX），生成任务在原生
/// 后台线程运行（[HumJobController]），离开页面或切到后台仍会继续；规则基线引擎
/// （[HumComposerEngine]）可随时对比。
class HumComposerScreen extends StatefulWidget {
  final bool active;
  final ValueChanged<int>? onNavigate;
  const HumComposerScreen({super.key, this.active = true, this.onNavigate});

  @override
  State<HumComposerScreen> createState() => _HumComposerScreenState();
}

class _HumComposerScreenState extends State<HumComposerScreen> {
  final StudioBridge _bridge = StudioBridge();
  final ComposerBridge _cb = ComposerBridge();

  bool _busy = false;
  String _busyText = '';
  String? _msg;

  String? _pid;
  String? _tid;
  String _name = '';
  bool _sourceLoaded = false;
  double _duration = 0;
  double _bpm = 100;
  bool _bpmAuto = false;

  final List<ScoreNote> _notes = <ScoreNote>[];
  final List<Map<String, dynamic>> _rawNotes = <Map<String, dynamic>>[];
  bool _draftEdited = false;
  bool _arrangementStale = false;

  String _styleId = 'pop';
  String _moodId = 'bright';
  String _engineMode = 'model';
  int _maxBars = 8;
  int _trackCount = 4;
  HumArrangement? _result;

  bool _previewing = false;
  Timer? _previewTimer;
  int _seenJobTick = 0;

  HumJobController get _jobs => HumJobController.instance;
  bool get _jobRunning => _jobs.running;

  @override
  void initState() {
    super.initState();
    _seenJobTick = _jobs.finishedTick;
    _jobs.addListener(_onJobChanged);
    // 若进入本页时后台任务已完成（例如从其他页面回来），直接显示最近结果。
    if (_jobs.result != null && _result == null) {
      _result = _jobs.result;
    }
  }

  void _onJobChanged() {
    if (!mounted) return;
    final ctrl = _jobs;
    final job = ctrl.job;
    if (job != null && job.state == HumJobState.running) {
      setState(() {});
      return;
    }
    if (ctrl.finishedTick != _seenJobTick && ctrl.result != null) {
      _seenJobTick = ctrl.finishedTick;
      setState(() {
        _result = ctrl.result;
        _arrangementStale = false;
        _msg = null;
      });
      return;
    }
    if (job != null && job.state == HumJobState.cancelled) {
      setState(() => _msg = '已取消本次模型生成');
      ctrl.clearProblem();
      return;
    }
    if (job != null && job.state == HumJobState.error) {
      final err = ctrl.lastError ?? job.error ?? '未知错误';
      setState(() => _msg = friendlyError(err, fallback: '模型推理失败，已回退规则基线'));
      ctrl.clearProblem();
      _fallbackToRule();
    }
  }

  void _fallbackToRule() {
    try {
      final fallback = HumComposerEngine.arrange(
        notes: _notes,
        bpm: _bpm,
        styleId: _styleId,
        moodId: _moodId,
        title: _name,
      );
      if (mounted) setState(() { _result = fallback; _arrangementStale = false; });
    } catch (e2) {
      if (mounted) setState(() => _msg = friendlyError(e2, fallback: '模型与规则编配都失败'));
    }
  }

  @override
  void dispose() {
    _jobs.removeListener(_onJobChanged);
    _previewTimer?.cancel();
    _cb.stopFile();
    _bridge.previewStop();
    super.dispose();
  }

  void _setBusy(bool v, [String t = '']) => setState(() {
        _busy = v;
        _busyText = t;
        if (v) _msg = null;
      });

  double _snap(double beat) {
    const g = 0.25;
    return (beat / g).round() * g;
  }

  /// 秒制音符 → 拍制谱面音符：吸附 1/4 拍网格，后一个音顺延避免重叠。
  /// 连续同音（如两个 mi）保持为两个独立音符，不做合并。
  List<ScoreNote> _rawToScoreNotes(List<Map> raw, double spb) {
    final items = <List<double>>[];
    for (final m in raw) {
      final s = ((m['startSec'] as num?)?.toDouble() ?? 0) / spb;
      final e = ((m['endSec'] as num?)?.toDouble() ?? 0) / spb;
      final lvl = (m['levelDb'] as num?)?.toDouble() ?? -30;
      final pitch = ((m['midi'] as num?)?.toInt() ?? 60).toDouble();
      items.add(<double>[s, math.max(s, e), pitch, lvl]);
    }
    items.sort((a, b) => a[0].compareTo(b[0]));
    final out = <ScoreNote>[];
    var prevEnd = 0.0;
    for (final it in items) {
      final pitch = it[2].round();
      final vel = ((it[3] + 50) / 40).clamp(0.35, 1.0).toDouble();
      var ss = _snap(it[0]);
      if (ss < prevEnd - 1e-9) ss = prevEnd;
      var ee = _snap(it[1]);
      if (ee < ss + 0.25) ee = ss + 0.25;
      out.add(ScoreNote(ss, ee - ss, pitch, vel));
      prevEnd = ee;
    }
    return out;
  }

  double? _estimateBpmFromRaw() {
    final raw = _rawNotes;
    if (raw.length < 3) return null;
    final onsets = <double>[];
    final durs = <double>[];
    for (final m in raw) {
      final s = (m['startSec'] as num?)?.toDouble() ?? 0;
      final e = (m['endSec'] as num?)?.toDouble() ?? s;
      onsets.add(s);
      durs.add(math.max(0.05, e - s));
    }
    var best = 100.0;
    var bestScore = -1e9;
    for (var bpm = 60; bpm <= 180; bpm++) {
      final g = 60.0 / bpm / 4.0;
      var eo = 0.0;
      for (final t in onsets) {
        final x = t / g;
        eo += (x - x.roundToDouble()).abs();
      }
      eo /= onsets.length;
      var ed = 0.0;
      for (final d in durs) {
        final x = math.max(1.0, d / g);
        ed += (x - x.roundToDouble()).abs();
      }
      ed /= durs.length;
      final alO = math.max(0.0, 1.0 - 2.0 * eo);
      final alD = math.max(0.0, 1.0 - 2.0 * ed);
      final prior = math.exp(-math.pow(bpm - 110, 2) / (2 * 38.0 * 38.0));
      final score = 0.6 * alO + 0.4 * alD + 0.12 * prior;
      if (score > bestScore) {
        bestScore = score;
        best = bpm.toDouble();
      }
    }
    return best;
  }

  Future<void> _pickSource() async {
    final bridge = StudioBridge();
    var projects = <Map<String, dynamic>>[];
    try {
      final r = await bridge.listProjects('single');
      if (r['ok'] == true && r['projects'] is List) {
        for (final e in r['projects'] as List) {
          if (e is Map) projects.add(Map<String, dynamic>.from(e));
        }
      }
      final r2 = await bridge.listProjects('multi');
      if (r2['ok'] == true && r2['projects'] is List) {
        for (final e in r2['projects'] as List) {
          if (e is Map) projects.add(Map<String, dynamic>.from(e));
        }
      }
    } catch (_) {}
    if (!mounted) return;
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.78,
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(ctx).bottom),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              Expanded(child: Text('选择录音或音频', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink))),
              TextButton.icon(
                key: const ValueKey('hum_import_audio'),
                onPressed: () => Navigator.pop(ctx, <String, dynamic>{'__import': true}),
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: const Text('导入音频'),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('录音库 / 单轨工程 / 多轨工程（多轨会取第一条非空音轨）', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
            ),
          ),
          Expanded(
            child: projects.isEmpty
                ? Center(child: Text('还没有音频，点击右上角「导入音频」开始', style: TextStyle(fontSize: 12, color: AppColors.muted)))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemCount: projects.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final p = projects[i];
                      final kind = p['kind']?.toString() ?? 'single';
                      final dur = (p['durationSec'] as num?)?.toDouble() ?? 0;
                      return Material(
                        color: AppColors.sky50,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.pop(ctx, p),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(children: [
                              Icon(kind == 'multi' ? Icons.layers_rounded : Icons.graphic_eq_rounded, size: 18, color: AppColors.blue700),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(p['name']?.toString() ?? '未命名', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                  Text('${kind == 'multi' ? '多轨' : '单轨 / 录音'} · ${studioFmtTime(dur, ms: false)} · ${p['trackCount'] ?? 1} 轨', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                                ]),
                              ),
                              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.mutedLight),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked['__import'] == true) {
      await _importAudio();
    } else {
      await _loadProject(picked['folder']?.toString() ?? picked['id']?.toString() ?? '', picked['name']?.toString() ?? '');
    }
  }

  Future<void> _importAudio() async {
    try {
      final files = await pickStudioAudioFiles(multiple: false);
      if (files == null || files.isEmpty) return;
      _setBusy(true, '正在导入音频…');
      final res = await _bridge.createSingle(files);
      if (!mounted) return;
      if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '导入失败');
      _setBusy(false);
      await _loadProject(
        res['folder']?.toString() ?? res['id']?.toString() ?? '',
        res['name']?.toString() ?? files.first['name']?.toString() ?? '导入音频',
      );
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '导入失败'));
      }
    }
  }

  Future<void> _loadProject(String folder, String name) async {
    if (folder.isEmpty) return;
    _setBusy(true, '正在打开音频…');
    try {
      final r = await _bridge.openProject(folder);
      if (!mounted) return;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '打开失败');
      final tracks = (r['tracks'] as List? ?? const []).whereType<Map>().toList();
      if (tracks.isEmpty) throw Exception('工程里没有音轨');
      Map? tr;
      for (final t in tracks) {
        if (t['empty'] != true) {
          tr = t;
          break;
        }
      }
      tr ??= tracks.first;
      final pid = r['id']?.toString() ?? '';
      if (pid.isEmpty) throw Exception('工程缺少 id');
      setState(() {
        _pid = pid;
        _tid = tr!['id']?.toString();
        _name = r['name']?.toString() ?? name;
        _sourceLoaded = true;
        _notes.clear();
        _rawNotes.clear();
        _bpmAuto = false;
        _draftEdited = false;
        _arrangementStale = false;
        _result = null;
        _previewing = false;
      });
      _setBusy(false);
      await _analyze();
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '打开音频失败'));
      }
    }
  }

  Future<void> _analyze() async {
    final pid = _pid;
    final tid = _tid;
    if (pid == null || tid == null) return;
    _setBusy(true, '正在把声音转成音谱（本地 YIN 音高识别）…');
    try {
      final res = await _bridge.pitchNotes(pid, tid);
      if (!mounted) return;
      if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '识别失败');
      final rawNotes = (res['notes'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      final dur = (res['durationSec'] as num?)?.toDouble() ?? 0;
      _rawNotes
        ..clear()
        ..addAll(rawNotes);
      final est = _estimateBpmFromRaw();
      final bpm = est ?? _bpm;
      final notes = _rawToScoreNotes(rawNotes, 60.0 / bpm);
      setState(() {
        _duration = dur;
        _bpm = bpm;
        _bpmAuto = est != null;
        _notes
          ..clear()
          ..addAll(notes);
        _result = null;
      });
      _setBusy(false);
      setState(() {
        _msg = notes.isEmpty
            ? '没有识别到清晰的单音旋律。请选择清唱/哼唱更清楚的一段，或先到「扒谱器」手动修音。'
            : (notes.length > 160 ? '识别到 ${notes.length} 个音符；如段落较长可先在音频处理里裁短再试。' : null);
      });
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '转谱失败'));
      }
    }
  }

  void _requantize(double newBpm, {bool auto = false}) {
    final b = newBpm.clamp(50.0, 200.0).toDouble();
    setState(() {
      _bpm = b;
      _bpmAuto = auto;
      if (_rawNotes.isNotEmpty && !_draftEdited) {
        _notes
          ..clear()
          ..addAll(_rawToScoreNotes(_rawNotes, 60.0 / b));
      }
      _result = null;
      _arrangementStale = false;
    });
  }

  Future<void> _editDraft() async {
    if (_notes.isEmpty || _busy) return;
    final draft = MelodyDraft.fromScoreNotes(
      _notes,
      rawNotes: _rawNotes,
      title: _name.isEmpty ? '哼作旋律草稿' : _name,
      bpm: _bpm,
      sourceType: 'hum',
      sourceInfo: _name,
    );
    final edited = await openMelodyDraft(context, draft);
    if (edited == null || !mounted) return;
    setState(() {
      _notes
        ..clear()
        ..addAll(edited.toScoreNotes());
      _bpm = edited.bpm.clamp(50.0, 200.0);
      _draftEdited = true;
      if (_result != null) _arrangementStale = true;
      _msg = _arrangementStale ? '旋律已修改：当前编配基于旧稿，请点「按当前设置重新编配」生成新编配，或到编曲手动改。' : '旋律草稿已更新。';
    });
  }

  void _autoBpm() {
    if (_busy) return;
    final est = _estimateBpmFromRaw();
    if (est == null) {
      setState(() => _msg = '音符太少（至少 3 个），无法自动测速');
      return;
    }
    _requantize(est, auto: true);
    setState(() => _msg = '已按起音估算速度 ${est.round()} BPM；可在滑块上微调');
  }

  Future<void> _generate() async {
    if (_notes.isEmpty || _busy || _jobRunning) return;
    if (_previewing) {
      _previewTimer?.cancel();
      _cb.stopFile();
      _previewing = false;
    }
    if (_engineMode == 'model') {
      setState(() {
        _result = null;
        _msg = null;
      });
      final ok = await _jobs.startModelJob(
        notes: List<ScoreNote>.from(_notes),
        bpm: _bpm,
        styleId: _styleId,
        moodId: _moodId,
        title: _name,
        maxBars: _maxBars,
        trackCount: _trackCount,
      );
      if (!mounted) return;
      if (ok) return;
      final err = _jobs.lastError ?? '无法启动模型任务';
      try {
        final fallback = HumComposerEngine.arrange(
          notes: _notes,
          bpm: _bpm,
          styleId: _styleId,
          moodId: _moodId,
          title: _name,
        );
        setState(() {
          _result = fallback;
          _arrangementStale = false;
          _msg = friendlyError(err, fallback: '模型推理失败，已回退规则基线');
        });
      } catch (e2) {
        setState(() => _msg = friendlyError(e2, fallback: '模型与规则编配都失败'));
      }
      return;
    }
    try {
      final result = HumComposerEngine.arrange(
        notes: _notes,
        bpm: _bpm,
        styleId: _styleId,
        moodId: _moodId,
        title: _name,
      );
      setState(() {
        _result = result;
        _arrangementStale = false;
        _msg = null;
      });
    } catch (e) {
      setState(() => _msg = friendlyError(e, fallback: '编配失败'));
    }
  }

  Future<void> _editCustomBars() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => _CustomBarsDialog(initial: _maxBars, limit: HumModelEngine.maxBarsLimit),
    );
    if (picked != null && mounted) {
      setState(() {
        _maxBars = picked;
        _result = null;
      });
    }
  }

  Future<void> _previewArrangement() async {
    final r = _result;
    if (r == null || _busy) return;
    if (_previewing) {
      await _cb.stopFile();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewing = false);
      return;
    }
    _setBusy(true, '正在合成试听…');
    try {
      final bytes = await renderComposerWav(r.project);
      final root = await composerRoot();
      final path = '$root/tmp/hum_preview.wav';
      await writeWavFile(path, bytes);
      final pr = await _cb.playFile(path);
      if (!mounted) return;
      _setBusy(false);
      if (pr['ok'] != true) throw Exception(pr['error']?.toString() ?? '播放失败');
      final durSec = composerDurationSec(r.project);
      setState(() => _previewing = true);
      _previewTimer?.cancel();
      _previewTimer = Timer(Duration(milliseconds: (durSec * 1000).round() + 250), () {
        if (mounted) setState(() => _previewing = false);
      });
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '试听失败'));
      }
    }
  }

  Future<void> _saveAsComposer() async {
    final r = _result;
    if (r == null || _busy) return;
    _setBusy(true, '正在保存为编曲工程…');
    try {
      final proj = Map<String, dynamic>.from(r.project);
      final dir = await createComposerProject(proj['name']?.toString() ?? '哼作编配');
      await File('$dir/project.json').writeAsString(const JsonEncoder.withIndent('  ').convert(proj), flush: true);
      if (!mounted) return;
      _setBusy(false);
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已保存为编曲工程'),
          content: Text('「${proj['name']}」已存入编曲工程库，可继续改音色、力度、音符或导出分轨音频。', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('留在这里')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('去编曲继续编辑')),
          ],
        ),
      );
      if (go == true && mounted) widget.onNavigate?.call(AppDest.composer);
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '保存失败'));
      }
    }
  }

  Future<void> _exportMidi() async {
    final r = _result;
    if (r == null || _busy) return;
    _setBusy(true, '正在导出 MIDI…');
    try {
      final bytes = composerToMidiBytes(r.project);
      final root = await composerRoot();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tmp = File('$root/tmp/hum_$stamp.mid');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      final safe = (r.project['name']?.toString() ?? '哼作编配').replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final saved = await NativeFiles.saveToDownloads(tmp.path, name: '$safe.mid', mime: 'audio/midi', dir: '声镜/哼作');
      try {
        await tmp.delete();
      } catch (_) {}
      if (!mounted) return;
      _setBusy(false);
      if (saved == null) {
        setState(() => _msg = 'MIDI 保存失败');
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('多轨 MIDI 已导出'),
          content: Text('已保存到：\n$saved\n\n包含 ${r.tracks.length} 轨、${r.noteCount} 个音符，可直接导入常见 DAW。', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: 'MIDI 导出失败'));
      }
    }
  }

  Future<void> _exportPdf() async {
    final r = _result;
    if (r == null || _busy) return;
    final view = await showModalBottomSheet<NotationView>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(ctx).bottom + 8),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 10),
          Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100))),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text('导出旋律乐谱 PDF', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink))),
          ),
          for (final item in const <MapEntry<String, NotationView>>[
            MapEntry('简谱', NotationView.jianpu),
            MapEntry('五线谱', NotationView.staff),
            MapEntry('五线谱 + 简谱', NotationView.both),
          ])
            ListTile(
              leading: Icon(Icons.menu_book_rounded, size: 20, color: AppColors.blue700),
              title: Text(item.key, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              subtitle: Text('只导出主旋律轨（伴奏仍保留在多轨 MIDI / 编曲工程中）', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
              onTap: () => Navigator.pop(ctx, item.value),
            ),
        ]),
      ),
    );
    if (view == null || !mounted) return;
    _setBusy(true, '正在生成乐谱 PDF…');
    try {
      final melody = r.melodyNotes;
      if (melody.isEmpty) throw StateError('没有可导出的旋律音符');
      final baseTitle = _name.trim().isEmpty ? '声镜哼作' : '${_name.trim()} 哼作旋律';
      final bytes = await ScorePdfExporter.build(
        notes: melody,
        keyPc: r.keyPc,
        view: view,
        bpm: r.bpm,
        durationSec: r.totalBeats * 60.0 / r.bpm,
        title: baseTitle,
      );
      final root = await composerRoot();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tmp = File('$root/tmp/hum_score_$stamp.pdf');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      final safe = baseTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final saved = await NativeFiles.saveToDownloads(tmp.path, name: '$safe.pdf', mime: 'application/pdf', dir: '声镜/哼作');
      try {
        await tmp.delete();
      } catch (_) {}
      if (!mounted) return;
      _setBusy(false);
      if (saved == null) {
        setState(() => _msg = 'PDF 保存失败');
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('旋律乐谱 PDF 已导出'),
          content: Text('已保存到：\n$saved', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: 'PDF 导出失败'));
      }
    }
  }

  Widget _chip(String label, bool active, VoidCallback onTap, {Key? key}) => GestureDetector(
        key: key,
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

  Widget _btn({Key? key, required String label, required IconData icon, required Color color, VoidCallback? onTap}) => Expanded(
        child: SizedBox(
          height: 40,
          child: FilledButton.icon(
            key: key,
            onPressed: onTap,
            icon: Icon(icon, size: 17),
            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      );

  Widget _stepTitle(String index, String title, String subtitle) {
    return Row(children: [
      Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(8)),
        child: Text(index, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.blue800)),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
          Text(subtitle, style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
        ]),
      ),
    ]);
  }

  Widget _sourceCard() {
    final style = humStyleOf(_styleId);
    final mood = humMoodOf(_moodId);
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.record_voice_over_rounded, size: 20, color: AppColors.blue700),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('哼作', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(height: 1),
              Text('哼唱 / 音频 → 音谱 → 曲风情绪 → 多轨编配 → MIDI', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
            ]),
          ),
          Pill(text: 'V0.2', fg: AppColors.blue700, bg: AppColors.sky100, border: AppColors.sky200, fontSize: 9.5),
        ]),
        const SizedBox(height: 14),
        _stepTitle('1', '选择录音或音频', '会先在本机识别成单音旋律谱，重复音保留为独立音符'),
        const SizedBox(height: 9),
        OutlinedButton.icon(
          key: const ValueKey('hum_pick_source'),
          onPressed: (_busy || _previewing) ? null : _pickSource,
          icon: const Icon(Icons.folder_open_rounded, size: 17),
          label: Text(_sourceLoaded ? '更换录音 / 音频' : '选择录音 / 导入音频', maxLines: 1, overflow: TextOverflow.ellipsis),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.blue800,
            side: BorderSide(color: AppColors.lineStrong),
            minimumSize: const Size.fromHeight(42),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
          ),
        ),
        if (_sourceLoaded) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink))),
            Text('${_notes.length} 个音符 · ${studioFmtTime(_duration, ms: false)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Text('速度 ${_bpm.round()} BPM${_bpmAuto ? ' · 自动' : ''}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
            const SizedBox(width: 6),
            _chip('自动测速', false, _autoBpm, key: const ValueKey('hum_auto_bpm')),
            Expanded(
              child: Slider(
                value: _bpm.clamp(50.0, 200.0),
                min: 50,
                max: 200,
                divisions: 150,
                activeColor: AppColors.blue700,
                inactiveColor: AppColors.line,
                onChanged: (v) => _requantize(v.roundToDouble()),
              ),
            ),
          ]),
          if (_notes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Container(
              height: 112,
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                size: Size.infinite,
                painter: _HumRollPainter(
                  notes: _notes,
                  totalBeats: math.max(4.0, ((_notes.fold<double>(0, (m, n) => math.max(m, n.start + n.dur)) + 3.999) / 4.0).ceil() * 4.0),
                  dark: AppThemeController.instance.isDark,
                ),
              ),
            ),
            const SizedBox(height: 7),
            Align(
              alignment: Alignment.centerLeft,
              child: _btn(
                key: const ValueKey('hum_draft'),
                label: '编辑旋律草稿（可修正音符）',
                icon: Icons.edit_note_rounded,
                color: AppColors.blue700,
                onTap: (_busy || _jobRunning) ? null : _editDraft,
              ),
            ),
            const SizedBox(height: 5),
            Text('旋律卷帘预览；点上方进入可编辑旋律草稿：拖动改音高/起点、切分合并、增删、量化、移调、改 BPM/拍号/调号、原稿对比与 MusicXML 导出。', style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.35)),
          ],
        ],
        if (_msg != null) ...[
          const SizedBox(height: 9),
          Text(_msg!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.orangeDeep)),
        ],
        const SizedBox(height: 14),
        _stepTitle('2', '选择曲风与情绪', '决定自动配器的乐器、和弦走向、节奏密度与力度'),
        const SizedBox(height: 9),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in kHumStyles)
            _chip(s.name, _styleId == s.id, () => setState(() {
                  _styleId = s.id;
                  _result = null;
                }), key: ValueKey('hum_style_${s.id}')),
        ]),
        const SizedBox(height: 6),
        Text(style.desc, style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.4)),
        const SizedBox(height: 9),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in kHumMoods)
            _chip(m.name, _moodId == m.id, () => setState(() {
                  _moodId = m.id;
                  _result = null;
                }), key: ValueKey('hum_mood_${m.id}')),
        ]),
        const SizedBox(height: 6),
        Text(mood.desc, style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.4)),
        const SizedBox(height: 10),
        Row(children: [
          Text('伴奏乐器数', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
          const SizedBox(width: 8),
          Expanded(child: Text('可选 1 条或 4 条伴奏轨', style: TextStyle(fontSize: 10, color: AppColors.muted))),
        ]),
        const SizedBox(height: 7),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final n in const <int>[1, 4])
            _chip('$n 件伴奏', _trackCount == n, () => setState(() {
                  _trackCount = n;
                  _result = null;
                }), key: ValueKey('hum_trackcount_$n')),
        ]),
        const SizedBox(height: 5),
        Text(
          '1 件适合留白较多的编配；4 件更饱满，适合完整伴奏。',
          style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.4),
        ),
        const SizedBox(height: 12),
        _stepTitle('3', '选择编配引擎', '模型 V0.2 为本地 58.7M ONNX 推理（int8 量化 59MB）；规则基线可随时对比'),
        const SizedBox(height: 9),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _chip('模型 V0.2', _engineMode == 'model', () => setState(() {
                _engineMode = 'model';
                _result = null;
              }), key: const ValueKey('hum_engine_model')),
          _chip('规则基线', _engineMode == 'rule', () => setState(() {
                _engineMode = 'rule';
                _result = null;
              }), key: const ValueKey('hum_engine_rule')),
        ]),
        if (_engineMode == 'model') ...[
          const SizedBox(height: 10),
          Row(children: [
            Text('生成小节数', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
            const SizedBox(width: 8),
            Expanded(child: Text('每段 16 小节，长曲自动续写拼接', style: TextStyle(fontSize: 10, color: AppColors.muted))),
          ]),
          const SizedBox(height: 7),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final b in const <int>[4, 8, 16, 32, 64])
              _chip('$b 小节', _maxBars == b, () => setState(() {
                    _maxBars = b;
                    _result = null;
                  }), key: ValueKey('hum_maxbar_$b')),
            _chip(
              _maxBars == 20 || _maxBars == 24 || _maxBars == 48 || !const <int>[4, 8, 16, 32, 64].contains(_maxBars)
                  ? '自定义 · $_maxBars 小节'
                  : '自定义…',
              !const <int>[4, 8, 16, 32, 64].contains(_maxBars),
              _editCustomBars,
              key: const ValueKey('hum_maxbar_custom'),
            ),
          ]),
        ],
        const SizedBox(height: 6),
        Text(
          _engineMode == 'model'
              ? '本地模型离线推理，选 $_trackCount 轨风格化伴奏；4/8/16 小节约几十秒，32/64 小节按 16 小节分段续写（约 2–4 段）。生成在后台线程运行，可离开本页或切到后台，完成后会通知你。'
              : '规则基线：按调性 + 曲风 + 情绪模板自动配器和弦、低音、琶音与鼓组。',
          style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.45),
        ),
        const SizedBox(height: 13),
        SizedBox(
          height: 44,
          child: FilledButton.icon(
            key: const ValueKey('hum_generate'),
            onPressed: (_busy || _previewing || _notes.isEmpty || _jobRunning) ? null : _generate,
            icon: Icon(_jobRunning ? Icons.hourglass_top_rounded : Icons.auto_awesome_rounded, size: 18),
            label: Text(_jobRunning
                ? '后台生成中…'
                : (_engineMode == 'model' ? '用模型生成编配' : (_result == null ? '生成编配（哼作 V0.2）' : '按当前设置重新编配'))),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.blue700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        if (_jobRunning) ...[
          const SizedBox(height: 10),
          _jobProgressCard(),
        ],
        if (_busy) ...[
          const SizedBox(height: 9),
          Row(children: [
            SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.blue700)),
            const SizedBox(width: 7),
            Expanded(child: Text(_busyText, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.blue700))),
          ]),
        ],
      ]),
    );
  }

  Widget _jobProgressCard() {
    final job = _jobs.job;
    if (job == null) return const SizedBox.shrink();
    final secs = job.elapsedMs / 1000.0;
    final speed = job.tokensPerSec;
    final eta = job.etaMs;
    String fmt(int ms) {
      final s = (ms / 1000).round();
      if (s < 60) return '$s 秒';
      final m = s ~/ 60;
      final r = s % 60;
      return r == 0 ? '$m 分钟' : '$m 分 $r 秒';
    }

    final etaText = eta == null ? '估算中…' : '约 ${fmt(eta)}';
    return Container(
      key: const ValueKey('hum_job_progress'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.sky200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.blue700)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '正在生成 ${job.barsDone}/${job.targetBars} 小节'
              '${job.chunks > 0 ? ' · 第 ${math.max(1, job.chunk)}/${job.chunks} 段' : ''}',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.blue800),
            ),
          ),
          TextButton(
            key: const ValueKey('hum_job_cancel'),
            onPressed: _jobs.cancel,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('取消', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: job.progress <= 0 ? null : job.progress,
            minHeight: 5,
            backgroundColor: AppColors.sky100,
            color: AppColors.blue700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '已 ${job.tokens} token · ${secs.toStringAsFixed(0)} 秒 · ${speed > 0 ? '${speed.toStringAsFixed(1)} token/s' : '预热中'} · 预计剩余 $etaText',
          style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.35),
        ),
        const SizedBox(height: 2),
        Text(
          '已在后台运行：可切到其他页面、回首页或锁屏，完成后通知并保留结果。',
          style: TextStyle(fontSize: 10, color: AppColors.blue700, height: 1.35),
        ),
      ]),
    );
  }

  Widget _resultCard(HumArrangement r) {
    final longSong = r.bars > 16;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppCard(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.blue700),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('哼作 V0.2 编配结果', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink)),
                Text('${r.modelVersion.contains('model') ? '模型 V0.2' : '规则基线'} · ${r.keyName} · ${r.bpm.round()} BPM · ${r.bars} 小节 · ${r.tracks.length} 轨 / ${r.noteCount} 音', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
              ]),
            ),
            Pill(text: humStyleOf(r.styleId).name, fg: AppColors.blue700, bg: AppColors.sky100, border: AppColors.sky200, fontSize: 9.5),
          ]),
          if (_arrangementStale) ...[
            const SizedBox(height: 8),
            NoticeBox(
              text: '旋律草稿已修改，下面仍是基于旧稿的编配。请点「按当前设置重新编配」使用修正后的旋律，或保存为编曲工程后手动改。',
              tone: 'warn',
              dense: true,
              icon: Icons.sync_problem_rounded,
            ),
          ],
          const SizedBox(height: 10),
          Text('和弦走向', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.muted)),
          const SizedBox(height: 5),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (var i = 0; i < r.chords.length; i++) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(9), border: Border.all(color: AppColors.line)),
                  child: Text('${i + 1}·${r.chords[i]}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
                ),
                const SizedBox(width: 5),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          for (final t in r.tracks) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line)),
              child: Row(children: [
                Expanded(child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.ink))),
                Text('${t.noteCount} 音 · 力度 ${(t.gain * 100).round()}%', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
              ]),
            ),
          ],
          if (longSong) ...[
            const SizedBox(height: 3),
            Text('长曲由 ${(r.bars + 15) ~/ 16} 段 16 小节连续续写拼接（风格、调性、速度一致，段落之间配器会有自然变化）；试听合成整段约需数秒，保存为编曲工程后可分段继续精修。', style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.4)),
          ],
          const SizedBox(height: 9),
          Row(children: [
            _btn(key: const ValueKey('hum_preview'), label: _previewing ? '停止试听' : '试听编配', icon: _previewing ? Icons.stop_rounded : Icons.play_arrow_rounded, color: AppColors.blue700, onTap: _busy ? null : _previewArrangement),
            const SizedBox(width: 7),
            _btn(key: const ValueKey('hum_save'), label: '存为编曲工程', icon: Icons.library_music_outlined, color: AppColors.inkSoft, onTap: _busy ? null : _saveAsComposer),
          ]),
          const SizedBox(height: 7),
          Row(children: [
            _btn(key: const ValueKey('hum_midi'), label: '导出 MIDI', icon: Icons.file_download_outlined, color: AppColors.blue800, onTap: _busy ? null : _exportMidi),
            const SizedBox(width: 7),
            _btn(key: const ValueKey('hum_pdf'), label: '旋律 PDF', icon: Icons.picture_as_pdf_rounded, color: AppColors.inkSoft, onTap: _busy ? null : _exportPdf),
          ]),
        ]),
      ),
    ]);
  }

  Widget _moreCard() {
    return AppCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('继续加工 · 复用声镜现有工具', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(height: 3),
        Text('哼作负责从旋律到多轨编配；精细修谱、混音和导出可继续用已有模块。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
        const SizedBox(height: 9),
        Row(children: [
          _btn(key: const ValueKey('hum_go_transcriber'), label: '精细扒谱', icon: Icons.assignment_outlined, color: AppColors.inkSoft, onTap: () => widget.onNavigate?.call(AppDest.transcriber)),
          const SizedBox(width: 7),
          _btn(key: const ValueKey('hum_go_composer'), label: '编曲', icon: Icons.piano_rounded, color: AppColors.inkSoft, onTap: () => widget.onNavigate?.call(AppDest.composer)),
          const SizedBox(width: 7),
          _btn(key: const ValueKey('hum_go_process'), label: '单轨处理', icon: Icons.tune_rounded, color: AppColors.inkSoft, onTap: () => widget.onNavigate?.call(AppDest.process)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        _sourceCard(),
        if (r != null) ...[
          const SizedBox(height: 12),
          _resultCard(r),
        ],
        const SizedBox(height: 12),
        _moreCard(),
        const SizedBox(height: 10),
        NoticeBox(
          icon: Icons.info_outline_rounded,
          text: '哼作 V0.2 支持两种本地离线引擎：默认的模型引擎内置 58.7M Transformer ONNX 权重（int8 量化 59MB），由哼唱旋律 + 曲风 + 情绪自回归生成 1 或 4 轨多轨配器，支持 4/8/16/32/64 小节及 1–64 小节自定义，长曲按每 16 小节分段续写并在后台运行（离开页面/锁屏不中断）；规则基线则按调性模板生成和弦、低音、琶音与鼓组。人声先由 YIN 基频算法转成单音旋律谱（同音重复按起音切开，不合并），原始哼唱旋律会完整保留在主旋律轨，编配结果可试听、存为编曲工程、导出多轨 MIDI 与旋律 PDF。',
        ),
      ],
    );
  }
}

/// 哼作页的只读旋律卷帘预览。
class _HumRollPainter extends CustomPainter {
  final List<ScoreNote> notes;
  final double totalBeats;
  final bool dark;

  _HumRollPainter({required this.notes, required this.totalBeats, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    final bg = dark ? const Color(0xFF121D2C) : const Color(0xFFF2FAFF);
    final grid = dark ? const Color(0xFF25364A) : const Color(0xFFDDECF7);
    final barLine = dark ? const Color(0xFF3A506A) : const Color(0xFFBFD8EA);
    final noteColor = dark ? const Color(0xFF5FB8FF) : const Color(0xFF168DFF);
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    var lo = 60, hi = 72;
    if (notes.isNotEmpty) {
      lo = notes.map((n) => n.pitch).reduce(math.min);
      hi = notes.map((n) => n.pitch).reduce(math.max);
      if (hi - lo < 11) {
        final mid = (hi + lo) / 2;
        lo = (mid - 6).floor();
        hi = (mid + 6).ceil();
      }
      lo -= 2;
      hi += 2;
    }
    final rows = math.max(1, hi - lo + 1);
    final rowH = size.height / rows;
    final beatW = size.width / math.max(4.0, totalBeats);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var r = 0; r <= rows; r++) {
      final y = r * rowH;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    for (var b = 0; b <= totalBeats; b++) {
      final x = b * beatW;
      final isBar = b % 4 == 0;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()
        ..color = isBar ? barLine : grid
        ..strokeWidth = isBar ? 1.4 : 0.8);
    }

    final paint = Paint()..color = noteColor;
    for (final n in notes) {
      final x0 = n.start * beatW;
      final x1 = math.max(x0 + 2.0, (n.start + n.dur) * beatW - 1.0);
      final y = (hi - n.pitch) * rowH;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x0.clamp(0.0, size.width), y + rowH * 0.16, (x1 - x0).clamp(2.0, size.width), math.max(2.0, rowH * 0.68)),
        const Radius.circular(2.5),
      );
      paint.color = noteColor.withValues(alpha: (0.45 + 0.55 * n.vel.clamp(0.0, 1.0)).clamp(0.3, 1.0));
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _HumRollPainter old) =>
      !identical(old.notes, notes) || old.totalBeats != totalBeats || old.dark != dark;
}

/// 自定义小节数对话框：自己持有并释放 TextEditingController，
/// 避免页面在弹窗退场动画尚未结束时提前 dispose 控制器触发框架断言。
class _CustomBarsDialog extends StatefulWidget {
  const _CustomBarsDialog({required this.initial, required this.limit});

  final int initial;
  final int limit;

  @override
  State<_CustomBarsDialog> createState() => _CustomBarsDialogState();
}

class _CustomBarsDialogState extends State<_CustomBarsDialog> {
  late final TextEditingController _ctrl;
  String? _err;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial.toString());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = int.tryParse(_ctrl.text.trim());
    if (v == null || v < 1 || v > widget.limit) {
      setState(() => _err = '请输入 1–${widget.limit} 的整数');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('hum_custom_bars_dialog'),
      title: const Text('自定义生成小节数'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('V0.2 模型训练长度为 16 小节；32 / 64 或自定义小节会按每 16 小节一段连续续写拼接，小节数越多耗时越久。',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.45)),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('hum_custom_bars_field'),
          controller: _ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: '小节数（1–${widget.limit}）',
            hintText: '例如 24',
            errorText: _err,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final b in const <int>[20, 24, 48])
            ActionChip(
              label: Text('$b 小节'),
              onPressed: () => setState(() {
                _ctrl.text = '$b';
                _err = null;
              }),
            ),
        ]),
      ]),
      actions: [
        TextButton(
          key: const ValueKey('hum_custom_bars_cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('hum_custom_bars_confirm'),
          onPressed: _submit,
          child: const Text('确定'),
        ),
      ],
    );
  }
}
