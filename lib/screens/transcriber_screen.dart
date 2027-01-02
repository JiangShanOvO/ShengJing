import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../i18n_text.dart';

import '../bridge.dart';
import '../error_text.dart';
import '../composer_engine.dart';
import '../composer_projects.dart';
import '../live_models.dart';
import '../live_transcribe_bridge.dart';
import '../melody_draft.dart';
import '../midi_file.dart';
import '../native_files.dart';
import '../notation_painter.dart';
import '../score_pdf.dart';
import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'melody_draft_screen.dart';

/// 扒谱器（离线听音记谱）：
/// 选一个单轨/多轨工程或导入音频 → 原生音高识别给出音符与音高轨迹 → 在钢琴卷帘里增删改 →
/// 试听 → 保存为编曲工程或导出标准 MIDI。全程本地 DSP，不联网、不用 AI。
class TranscriberScreen extends StatefulWidget {
  final bool active;
  const TranscriberScreen({super.key, this.active = true});

  @override
  State<TranscriberScreen> createState() => _TranscriberScreenState();
}

class _TranscriberScreenState extends State<TranscriberScreen> {
  final StudioBridge _bridge = StudioBridge();
  final RecorderBridge _rec = RecorderBridge();
  final ComposerBridge _cb = ComposerBridge();

  bool _busy = false;
  String _busyText = '';
  String? _msg;

  String? _pid;
  String? _tid;
  String _name = '';
  bool _scoreActive = false;
  double _duration = 0;
  double _bpm = 100;
  bool _bpmAuto = false;
  double _beatW = 40;
  double _noteLen = 0.5;
  NotationView _view = NotationView.roll;
  int _keyPc = 0;

  final List<ScoreNote> _notes = <ScoreNote>[];
  /// 原生引擎给出的原始秒制音符（未量化）；改速度/自动测速时按它重新量化，避免反复取整误差。
  final List<Map<String, dynamic>> _rawNotes = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _contourSec = <Map<String, dynamic>>[];
  int? _sel;
  bool _previewNotesOn = false;
  bool _previewSourceOn = false;
  bool get _previewing => _previewNotesOn || _previewSourceOn;
  Timer? _previewTimer;

  // 实时扒谱状态
  final LiveTranscribeBridge _lt = LiveTranscribeBridge.instance;
  final ScrollController _liveScroll = ScrollController();
  bool _liveOn = false;
  bool _liveReading = false;
  String _liveSource = 'mic';
  Timer? _liveTimer;
  double _liveElapsed = 0;
  double _liveHz = 0;
  double _liveMidi = 0;
  double _liveConf = 0;
  double _liveLevel = -90;
  List<ScoreNote> _liveNotes = <ScoreNote>[];
  List<Map<String, dynamic>> _liveContour = <Map<String, dynamic>>[];
  int _liveContourCount = 0;

  @override
  void dispose() {
    _previewTimer?.cancel();
    _liveTimer?.cancel();
    _cb.stopFile();
    _bridge.previewStop();
    if (_liveOn) {
      _lt.stop();
      if (_liveSource == 'screen') {
        _rec.releaseScreenCapture();
      }
    }
    _liveScroll.dispose();
    super.dispose();
  }

  void _setBusy(bool v, [String t = '']) => setState(() {
        _busy = v;
        _busyText = t;
        if (v) _msg = null;
      });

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
              Text('选择扒谱来源', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              TextButton.icon(
                key: const ValueKey('transcriber_import_audio'),
                onPressed: () => Navigator.pop(ctx, <String, dynamic>{'__import': true}),
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: const Text('导入音频'),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Row(children: [
              Expanded(
                child: _liveSourceTile(
                  ctx,
                  key: const ValueKey('transcriber_live_mic'),
                  icon: Icons.mic_rounded,
                  title: '麦克风实时输入',
                  subtitle: '对着麦唱/奏，边听边出谱',
                  source: 'mic',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _liveSourceTile(
                  ctx,
                  key: const ValueKey('transcriber_live_screen'),
                  icon: Icons.cast_connected_rounded,
                  title: '录屏实时内录',
                  subtitle: '扒系统正在播放的声音',
                  source: 'screen',
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: Text('实时扒谱不保存录音文件，只把识别到的音符写入谱面；也可以从下面的工程或「导入音频」识别。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: projects.isEmpty
                ? Center(child: Text('还没有音频工程，点击右上角「导入音频」开始', style: TextStyle(fontSize: 12, color: AppColors.muted)))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemCount: projects.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final p = projects[i];
                      final kind = p['kind']?.toString() ?? 'single';
                      final dur = ((p['durationSec'] as num?)?.toDouble() ?? 0);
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
                                  Text('${kind == 'multi' ? '多轨' : '单轨'} · ${studioFmtTime(dur, ms: false)} · ${p['trackCount'] ?? 1} 轨', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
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
    if (picked['__live'] != null) {
      await _startLive(picked['__live'].toString());
    } else if (picked['__import'] == true) {
      await _importAudio();
    } else {
      await _loadProject(picked['folder']?.toString() ?? picked['id']?.toString() ?? '', picked['name']?.toString() ?? '');
    }
  }

  Widget _liveSourceTile(
    BuildContext ctx, {
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required String source,
  }) {
    return Material(
      key: key,
      color: AppColors.sky50,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.pop(ctx, <String, dynamic>{'__live': source}),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 17, color: AppColors.blue700),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.ink)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: AppColors.muted)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _startLive(String source) async {
    if (_busy || _liveOn) return;
    if (_previewing) {
      await _cb.stopFile();
      await _bridge.previewStop();
      _previewTimer?.cancel();
      if (mounted) setState(() {
        _previewNotesOn = false;
        _previewSourceOn = false;
      });
    }
    final perm = await _rec.getPermissions();
    if (perm['microphone'] != true) {
      final req = await _rec.requestPermissions();
      if (req['microphone'] != true) {
        if (mounted) setState(() => _msg = '需要录音（麦克风）权限才能实时扒谱');
        return;
      }
    }
    if (source != 'mic') {
      final status = await _rec.screenCaptureStatus();
      if (status['supported'] == false) {
        if (mounted) setState(() => _msg = '录屏实时内录需要 Android 10 及以上系统');
        return;
      }
      final consent = await _rec.requestScreenCapture();
      if (!mounted) return;
      if (consent['ok'] != true) {
        setState(() => _msg = consent['error']?.toString() ?? '未获得录屏内录授权');
        return;
      }
    }
    if (!mounted) return;
    _setBusy(true, source == 'mic' ? '正在打开麦克风…' : '正在开启屏幕内录…');
    final res = await _lt.start(source: source);
    if (!mounted) return;
    if (res['ok'] != true) {
      if (source == 'screen') {
        try {
          await _rec.releaseScreenCapture();
        } catch (_) {}
      }
      _setBusy(false);
      setState(() => _msg = res['error']?.toString() ?? '无法启动实时扒谱');
      return;
    }
    _setBusy(false);
    setState(() {
      _liveOn = true;
      _liveSource = source;
      _liveElapsed = 0;
      _liveHz = 0;
      _liveMidi = 0;
      _liveConf = 0;
      _liveLevel = -90;
      _liveNotes = <ScoreNote>[];
      _liveContour = <Map<String, dynamic>>[];
      _liveContourCount = 0;
      _rawNotes.clear();
      _bpmAuto = false;
      _msg = null;
    });
    _liveTimer?.cancel();
    _liveTimer = Timer.periodic(const Duration(milliseconds: 120), (_) => _pollLive());
  }

  Future<void> _pollLive() async {
    if (_liveReading || !_liveOn) return;
    _liveReading = true;
    try {
      final r = await _lt.read(contourFrom: _liveContourCount);
      if (!mounted || !_liveOn) return;
      final raw = (r['notes'] as List? ?? const []).whereType<Map>().toList();
      final spb = 60.0 / _bpm;
      final notes = _rawToScoreNotes(raw, spb);
      final act = r['active'];
      double? actStart;
      int? actMidi;
      if (act is Map) {
        actStart = (act['startSec'] as num?)?.toDouble() ?? 0;
        actMidi = (act['midi'] as num?)?.toInt() ?? 60;
        final curSec = (r['elapsedSec'] as num?)?.toDouble() ?? _liveElapsed;
        var s = actStart / spb;
        if (notes.isNotEmpty) {
          final prevEnd = notes.last.start + notes.last.dur;
          if (s < prevEnd) s = prevEnd;
        }
        final cur = curSec / spb;
        notes.add(ScoreNote(s, math.max(0.25, cur - s), actMidi, 0.9));
      }
      final nc = (r['contour'] as List? ?? const []).whereType<Map>();
      final newContour = <Map<String, dynamic>>[];
      for (final c in nc) {
        newContour.add(<String, dynamic>{
          't': (c['t'] as num?)?.toDouble() ?? 0.0,
          'midi': (c['midi'] as num?)?.toDouble() ?? 0.0,
        });
      }
      setState(() {
        _liveElapsed = (r['elapsedSec'] as num?)?.toDouble() ?? _liveElapsed;
        _liveHz = (r['pitchHz'] as num?)?.toDouble() ?? 0;
        _liveMidi = (r['midi'] as num?)?.toDouble() ?? 0;
        _liveConf = (r['confidence'] as num?)?.toDouble() ?? 0;
        _liveLevel = (r['levelDb'] as num?)?.toDouble() ?? -90;
        _liveNotes = notes;
        _liveContour.addAll(newContour);
        _liveContourCount = (r['contourTotal'] as num?)?.toInt() ?? (_liveContourCount + newContour.length);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_liveScroll.hasClients) return;
        final mx = _liveScroll.position.maxScrollExtent;
        if (mx > _liveScroll.offset + 1) _liveScroll.jumpTo(mx);
      });
    } catch (_) {
    } finally {
      _liveReading = false;
    }
  }

  Future<void> _stopLive({required bool keep}) async {
    _liveTimer?.cancel();
    _liveTimer = null;
    final res = await _lt.stop();
    final src = _liveSource;
    if (src == 'screen') {
      try {
        await _rec.releaseScreenCapture();
      } catch (_) {}
    }
    if (!mounted) return;
    final raw = (res['notes'] as List? ?? const []).whereType<Map>().toList();
    final spb = 60.0 / _bpm;
    final notes = _rawToScoreNotes(raw, spb);
    final elapsed = _liveElapsed;
    final hadScore = _scoreActive;
    setState(() {
      _liveOn = false;
      _previewNotesOn = false;
      _previewSourceOn = false;
      _liveNotes = <ScoreNote>[];
      _liveContour = <Map<String, dynamic>>[];
      _liveContourCount = 0;
      if (keep && notes.isNotEmpty) {
        _notes
          ..clear()
          ..addAll(notes);
        _rawNotes
          ..clear()
          ..addAll(raw.map((m) => Map<String, dynamic>.from(m)));
        _bpmAuto = false;
        _pid = null;
        _tid = null;
        _name = src == 'mic' ? '麦克风实时扒谱' : '屏幕内录实时扒谱';
        _duration = elapsed;
        _scoreActive = true;
        _sel = null;
        _msg = '已生成 ${notes.length} 个音符，可继续校对、切换五线谱/简谱，或保存编曲工程 / MIDI';
      } else {
        _rawNotes.clear();
        _scoreActive = hadScore;
        _msg = keep ? '没有识别到清晰音符（可靠近声源、让声音连续稳定后再试）' : '已取消实时扒谱';
      }
    });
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
      await _loadProject(res['folder']?.toString() ?? res['id']?.toString() ?? '', res['name']?.toString() ?? files.first['name']?.toString() ?? '导入音频');
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '导入失败'));
      }
    }
  }

  Future<void> _loadProject(String folder, String name) async {
    if (folder.isEmpty) return;
    _setBusy(true, '正在打开工程…');
    try {
      // studioOpenProject 按工程目录(folder)打开；列表里的 id 是工程 id，不能直接传
      final r = await _bridge.openProject(folder);
      if (!mounted) return;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '打开失败');
      final tracks = (r['tracks'] as List? ?? const []).whereType<Map>().toList();
      if (tracks.isEmpty) throw Exception('工程里没有音轨');
      // 选第一条非空音轨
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
        _scoreActive = true;
        _liveOn = false;
        _notes.clear();
        _rawNotes.clear();
        _bpmAuto = false;
        _contourSec.clear();
        _sel = null;
      });
      _setBusy(false);
      await _analyze();
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '打开工程失败'));
      }
    }
  }

  double _snap(double beat) {
    const g = 0.25;
    return (beat / g).round() * g;
  }

  /// 把原生引擎的秒制音符转成量化后的谱面音符：按起点排序、吸附到 1/4 拍网格，
  /// 且后一个音整体顺延避免与前一个音重叠（连续同音「mi mi」不会被合并或挤到同一格）。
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

  Future<void> _analyze() async {
    final pid = _pid;
    final tid = _tid;
    if (pid == null || tid == null) return;
    _setBusy(true, '正在识别音高（本地 YIN 算法）…');
    try {
      final res = await _bridge.pitchNotes(pid, tid);
      if (!mounted) return;
      if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '识别失败');
      final rawNotes = (res['notes'] as List? ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      final rawContour = (res['contour'] as List? ?? const []).whereType<Map>().toList();
      final dur = ((res['durationSec'] as num?)?.toDouble() ?? 0);
      final secPerBeat = 60.0 / _bpm;
      final notes = _rawToScoreNotes(rawNotes, secPerBeat);
      setState(() {
        _duration = dur;
        _rawNotes
          ..clear()
          ..addAll(rawNotes);
        _bpmAuto = false;
        _notes
          ..clear()
          ..addAll(notes);
        _contourSec
          ..clear()
          ..addAll(rawContour.map((c) => <String, dynamic>{'t': (c['t'] as num?)?.toDouble() ?? 0.0, 'midi': (c['midi'] as num?)?.toDouble() ?? 0.0}));
        _sel = null;
      });
      _setBusy(false);
      setState(() => _msg = notes.isEmpty ? '没有识别到清晰的单音旋律。纯伴奏/和弦可先导入单轨处理拆分后再试。' : null);
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '识别失败'));
      }
    }
  }

  void _requantize(double newBpm, {bool auto = false}) {
    final b = newBpm.clamp(50.0, 200.0).toDouble();
    final old = _bpm;
    final ratio = old / b;
    setState(() {
      _bpm = b;
      _bpmAuto = auto;
      if (_rawNotes.isNotEmpty) {
        // 从原始秒制音符重新量化：不会因为反复拖动滑块产生取整漂移
        _notes
          ..clear()
          ..addAll(_rawToScoreNotes(_rawNotes, 60.0 / b));
      } else {
        // 已经手动改过谱面：只按比例平移，保留编辑结果
        for (final n in _notes) {
          n.start = _snap(n.start * ratio);
          n.dur = math.max(0.25, math.min(64.0, _snap(n.dur * ratio)));
        }
      }
      _sel = null;
    });
  }

  /// 根据起音时刻与时值在 16 分音符网格上的贴合程度估算速度（60–180 BPM）。
  /// 速度存在天然的倍/半倍歧义，所以只作为「自动测速」按钮的建议值，不自动改用户设置。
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
      final g = 60.0 / bpm / 4.0; // 16 分音符网格（秒）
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

  void _autoEstimateBpm() {
    if (_busy) return;
    final est = _estimateBpmFromRaw();
    if (est == null) {
      setState(() => _msg = '音符太少（至少 3 个），无法自动测速');
      return;
    }
    _requantize(est, auto: true);
    setState(() => _msg = '已按音符起音估算速度 ${est.round()} BPM；如听感快/慢一倍，可拖动滑块微调');
  }

  double _totalBeatsOf(List<ScoreNote> notes, List<Map<String, dynamic>> contourSec, {double extraBeats = 0}) {
    var mx = 0.0;
    for (final n in notes) {
      final e = n.start + n.dur;
      if (e > mx) mx = e;
    }
    if (extraBeats > mx) mx = extraBeats;
    if (_duration > 0 && identical(notes, _notes)) {
      final d = _duration * _bpm / 60.0;
      if (d > mx) mx = d;
    }
    final bars = ((mx + 4) / 4).ceil();
    return (bars * 4).clamp(16, 2048).toDouble();
  }

  int _topPitchOf(List<ScoreNote> notes, List<Map<String, dynamic>> contourSec) {
    var mx = 72;
    for (final n in notes) {
      if (n.pitch > mx) mx = n.pitch;
    }
    for (final c in contourSec) {
      final m = (c['midi'] as num).round();
      if (m > mx && m <= 108) mx = m;
    }
    return (mx + 2).clamp(60, 108);
  }

  int _bottomPitchOf(List<ScoreNote> notes, List<Map<String, dynamic>> contourSec) {
    var mn = 48;
    for (final n in notes) {
      if (n.pitch < mn) mn = n.pitch;
    }
    for (final c in contourSec) {
      final m = (c['midi'] as num).round();
      if (m < mn && m >= 24) mn = m;
    }
    return (mn - 2).clamp(21, 72);
  }

  void _onRollTap(TapUpDetails d, double rowH, int topPitch, int rows) {
    final total = _totalBeatsOf(_notes, _contourSec);
    final beat = (d.localPosition.dx / _beatW).clamp(0.0, total - 0.25);
    final row = d.localPosition.dy ~/ rowH;
    if (row < 0 || row >= rows) return;
    final pitch = topPitch - row;
    // 命中已有音符？
    for (var i = _notes.length - 1; i >= 0; i--) {
      final n = _notes[i];
      if (n.pitch == pitch && beat >= n.start && beat < n.start + n.dur) {
        setState(() => _sel = i);
        return;
      }
    }
    final s = _snap(beat);
    final note = ScoreNote(s, _noteLen.clamp(0.25, 8.0), pitch, 0.85);
    setState(() {
      _notes.add(note);
      _rawNotes.clear();
      _bpmAuto = false;
      _sel = _notes.length - 1;
    });
  }

  void _onNotationTap(TapUpDetails d, double pad) {
    final beat = (d.localPosition.dx - pad) / _beatW;
    final y = d.localPosition.dy;
    final onStaff = _view == NotationView.staff || (_view == NotationView.both && y < ScoreNotationPainter.staffHeight);
    int? best;
    var bestCost = 1e9;
    for (var i = 0; i < _notes.length; i++) {
      final n = _notes[i];
      var hCost = 0.0;
      if (beat < n.start) {
        hCost = n.start - beat;
      } else if (beat > n.start + n.dur) {
        hCost = beat - (n.start + n.dur);
      }
      var vCost = 0.0;
      if (onStaff) {
        final y0 = 42.0;
        final yBottom = y0 + 4 * 11.0;
        final tapSteps = ((yBottom - y) / 5.5).round();
        vCost = (tapSteps - staffStepsOf(n.pitch, _keyPc, bass: bassClefFor(_notes))).abs() * 0.22;
      } else {
        vCost = ((n.start + n.dur / 2) - beat).abs() * 0.02;
      }
      final cost = hCost + vCost;
      if (cost < bestCost) {
        bestCost = cost;
        best = i;
      }
    }
    if (best != null && bestCost <= 1.25) {
      setState(() => _sel = best);
    }
  }

  void _toolbarOp(void Function(ScoreNote n) fn) {
    final i = _sel;
    if (i == null || i < 0 || i >= _notes.length) return;
    setState(() {
      fn(_notes[i]);
      _rawNotes.clear();
      _bpmAuto = false;
    });
  }

  void _deleteSel() {
    final i = _sel;
    if (i == null || i < 0 || i >= _notes.length) return;
    setState(() {
      _notes.removeAt(i);
      _rawNotes.clear();
      _bpmAuto = false;
      _sel = null;
    });
  }

  Map<String, dynamic> _toComposerProject() {
    final p = defaultComposerProject();
    p['name'] = _name.isEmpty ? '扒谱' : '$_name 扒谱';
    p['bpm'] = _bpm.roundToDouble();
    var maxEnd = 0.0;
    final ns = <Map<String, dynamic>>[];
    for (final n in _notes) {
      final e = n.start + n.dur;
      if (e > maxEnd) maxEnd = e;
      ns.add(<String, dynamic>{'start': n.start, 'dur': n.dur, 'pitch': n.pitch, 'vel': n.vel});
    }
    final t = newComposerTrack('piano', 0)..['name'] = '扒谱旋律';
    t['notes'] = ns;
    p['tracks'] = [t];
    p['steps'] = ((maxEnd * 2).ceil() + 4).clamp(8, 128);
    return p;
  }

  Future<void> _previewNotes() async {
    if (_notes.isEmpty || _busy || _liveOn) return;
    if (_previewSourceOn) {
      await _bridge.previewStop();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewSourceOn = false);
    }
    if (_previewNotesOn) {
      await _cb.stopFile();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewNotesOn = false);
      return;
    }
    _setBusy(true, '正在合成试听…');
    try {
      final proj = _toComposerProject();
      final bytes = await renderComposerWav(proj);
      final root = await composerRoot();
      final path = '$root/tmp/transcribe_preview.wav';
      await writeWavFile(path, bytes);
      final r = await _cb.playFile(path);
      if (!mounted) return;
      _setBusy(false);
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '播放失败');
      final durSec = composerDurationSec(proj);
      setState(() => _previewNotesOn = true);
      _previewTimer?.cancel();
      _previewTimer = Timer(Duration(milliseconds: (durSec * 1000).round() + 250), () {
        if (mounted) setState(() => _previewNotesOn = false);
      });
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '试听失败'));
      }
    }
  }

  Future<void> _previewSource() async {
    final pid = _pid;
    if (pid == null || _busy) return;
    if (_previewNotesOn) {
      await _cb.stopFile();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewNotesOn = false);
    }
    if (_previewSourceOn) {
      await _bridge.previewStop();
      _previewTimer?.cancel();
      if (mounted) setState(() => _previewSourceOn = false);
      return;
    }
    try {
      final r = await _bridge.preview({'id': pid});
      if (!mounted) return;
      if (r['ok'] != true) {
        setState(() => _msg = r['error']?.toString() ?? '无法试听原音');
        return;
      }
      setState(() => _previewSourceOn = true);
      _previewTimer?.cancel();
      _previewTimer = Timer(Duration(milliseconds: (_duration * 1000).round() + 300), () {
        if (mounted) setState(() => _previewSourceOn = false);
      });
    } catch (e) {
      if (mounted) setState(() => _msg = friendlyError(e, fallback: '无法试听原音'));
    }
  }

  Future<void> _toMelodyDraft() async {
    if (_notes.isEmpty || _busy) return;
    final draft = MelodyDraft.fromScoreNotes(
      _notes,
      rawNotes: _rawNotes,
      title: _name.isEmpty ? '扒谱旋律草稿' : _name,
      bpm: _bpm,
      keyPc: _keyPc,
      sourceType: 'transcribe',
      sourceInfo: _name,
    );
    final edited = await openMelodyDraft(context, draft);
    if (edited == null || !mounted) return;
    setState(() {
      _notes
        ..clear()
        ..addAll(edited.toScoreNotes());
      _bpm = edited.bpm.clamp(50.0, 200.0);
      _keyPc = edited.keyPc;
      _rawNotes.clear();
      _sel = null;
      _scoreActive = true;
      _bpmAuto = false;
      _msg = '旋律草稿已更新：下方乐谱、MIDI、PDF 与编曲工程都会使用修正后的音符。';
    });
  }

  Future<void> _saveAsComposerProject() async {
    if (_notes.isEmpty || _busy) return;
    _setBusy(true, '正在保存为编曲工程…');
    try {
      final proj = _toComposerProject();
      final dir = await createComposerProject(proj['name']?.toString() ?? '扒谱');
      await File('$dir/project.json').writeAsString(const JsonEncoder.withIndent('  ').convert(proj), flush: true);
      if (!mounted) return;
      _setBusy(false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已保存为编曲工程'),
          content: Text('「${proj['name']}」已存入编曲工程库，可到「编曲」里继续配器、量化、导出音频。', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '保存失败'));
      }
    }
  }

  Future<void> _exportMidi() async {
    if (_notes.isEmpty || _busy) return;
    _setBusy(true, '正在导出 MIDI…');
    try {
      final proj = _toComposerProject();
      final bytes = composerToMidiBytes(proj);
      final root = await composerRoot();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tmp = File('$root/tmp/transcribe_$stamp.mid');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      final safe = (proj['name']?.toString() ?? '扒谱').replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final saved = await NativeFiles.saveToDownloads(tmp.path, name: '$safe.mid', mime: 'audio/midi', dir: '声镜/扒谱');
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
          title: const Text('MIDI 已导出'),
          content: Text('已保存到：\n$saved', style: const TextStyle(fontSize: 12.5, height: 1.5)),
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
    if (_notes.isEmpty || _busy) return;
    _setBusy(true, '正在生成乐谱 PDF…');
    try {
      final baseTitle = _name.trim().isEmpty ? '声镜扒谱' : _name.trim();
      final bytes = await ScorePdfExporter.build(
        notes: List<ScoreNote>.from(_notes),
        keyPc: _keyPc,
        view: _view,
        bpm: _bpm,
        durationSec: _duration,
        title: baseTitle,
      );
      final root = await composerRoot();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tmp = File('$root/tmp/score_$stamp.pdf');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      final safe = baseTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
      final saved = await NativeFiles.saveToDownloads(tmp.path, name: '$safe.pdf', mime: 'application/pdf', dir: '声镜/扒谱');
      try {
        await tmp.delete();
      } catch (_) {}
      if (!mounted) return;
      _setBusy(false);
      if (saved == null) {
        setState(() => _msg = 'PDF 保存失败');
        return;
      }
      final sizeKb = (bytes.length / 1024).toStringAsFixed(0);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('乐谱 PDF 已导出'),
          content: Text('已保存到：\n$saved\n\n文件大小约 $sizeKb KB，可用手机任意 PDF 阅读器打开或打印。', style: const TextStyle(fontSize: 12.5, height: 1.5)),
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

  Widget _viewToolbar() {
      final hasNotation = _view == NotationView.staff || _view == NotationView.jianpu || _view == NotationView.both;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            Text('谱式', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
            const SizedBox(width: 6),
            _chip('卷帘', _view == NotationView.roll, () => setState(() => _view = NotationView.roll), key: const ValueKey('notation_view_roll')),
            const SizedBox(width: 5),
            _chip('五线谱', _view == NotationView.staff, () => setState(() => _view = NotationView.staff), key: const ValueKey('notation_view_staff')),
            const SizedBox(width: 5),
            _chip('简谱', _view == NotationView.jianpu, () => setState(() => _view = NotationView.jianpu), key: const ValueKey('notation_view_jianpu')),
            const SizedBox(width: 5),
            _chip('五线谱+简谱', _view == NotationView.both, () => setState(() => _view = NotationView.both), key: const ValueKey('notation_view_both')),
          ]),
        ),
        if (hasNotation) ...[
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Text('调号', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
              const SizedBox(width: 6),
              for (final k in kNotationKeys) ...[
                _chip('1=${k.key}', _keyPc == k.value, () => setState(() => _keyPc = k.value), key: ValueKey('notation_key_${k.key}')),
                const SizedBox(width: 5),
              ],
            ]),
          ),
        ],
      ]);
    }

    Widget _canvasFor({
      required List<ScoreNote> notes,
      required List<Map<String, dynamic>> contourSec,
      int? sel,
      double extraBeats = 0,
      ScrollController? controller,
      bool editable = true,
    }) {
      final totalBeats = _totalBeatsOf(notes, contourSec, extraBeats: extraBeats);
      final dark = AppThemeController.instance.isDark;
      if (_view == NotationView.roll) {
        final top = _topPitchOf(notes, contourSec);
        final bottom = _bottomPitchOf(notes, contourSec);
        final rows = (top - bottom + 1).clamp(18, 60);
        final topUse = bottom + rows - 1;
        const rowH = 18.0;
        final rollW = math.max(totalBeats * _beatW, 320.0);
        final rollH = math.max(rows * rowH, 280.0);
        return Container(
          height: 280,
          decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: editable ? (d) => _onRollTap(d, rowH, topUse, rows) : null,
              child: CustomPaint(
                size: Size(rollW, rollH),
                painter: _TranscribeRollPainter(
                  notes: notes,
                  contour: contourSec,
                  sel: sel,
                  topPitch: topUse,
                  rows: rows,
                  rowH: rowH,
                  beatW: _beatW,
                  bpm: _bpm,
                  totalBeats: totalBeats,
                  dark: dark,
                ),
              ),
            ),
          ),
        );
      }
      final h = ScoreNotationPainter.heightFor(_view);
      final pad = ScoreNotationPainter.leftPadFor(_keyPc);
      final contentW = math.max(pad + totalBeats * _beatW + 18.0, 320.0);
      return Container(
        height: h,
        decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          controller: controller,
          scrollDirection: Axis.horizontal,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: editable ? (d) => _onNotationTap(d, pad) : null,
            child: CustomPaint(
              size: Size(contentW, h),
              painter: ScoreNotationPainter(
                notes: notes,
                sel: sel,
                beatW: _beatW,
                totalBeats: totalBeats,
                keyPc: _keyPc,
                mode: _view,
                dark: dark,
              ),
            ),
          ),
        ),
      );
    }

    Widget _liveCard() {
      final isScreen = _liveSource == 'screen';
      final hasPitch = _liveHz > 0 && _liveConf >= 0.45;
      final midiI = hasPitch ? _liveMidi.round() : 0;
      final pitchText = hasPitch ? ScoreNote(0, 0, midiI, 0).name : '聆听中…';
      final lvlFrac = ((_liveLevel + 60.0) / 60.0).clamp(0.0, 1.0).toDouble();
      final extraBeats = _liveElapsed * _bpm / 60.0 + 2;
      return AppCard(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 9, height: 9, decoration: BoxDecoration(color: AppColors.orangeDeep, shape: BoxShape.circle)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                isScreen ? '实时扒谱中 · 录屏内录' : '实时扒谱中 · 麦克风输入',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
            ),
            Text(studioFmtTime(_liveElapsed, ms: true), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.muted)),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(
                '当前音高 $pitchText${hasPitch ? ' · ${_liveHz.toStringAsFixed(1)} Hz' : ''} · ${_liveNotes.length} 音',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.blue800),
              ),
            ),
            Text('${_liveLevel.round()} dB', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
          ]),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 6,
              color: AppColors.sky100,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: lvlFrac <= 0 ? 0.01 : lvlFrac,
                  child: Container(color: AppColors.blue600),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _viewToolbar(),
          const SizedBox(height: 8),
          _canvasFor(notes: _liveNotes, contourSec: _liveContour, sel: null, extraBeats: extraBeats, controller: _liveScroll, editable: false),
          const SizedBox(height: 10),
          Row(children: [
            _btn(key: const ValueKey('transcriber_live_stop'), label: '停止并生成谱面', icon: Icons.stop_circle_outlined, color: AppColors.orangeDeep, onTap: () => _stopLive(keep: true)),
            const SizedBox(width: 7),
            _btn(label: '取消', icon: Icons.close_rounded, color: AppColors.inkSoft, onTap: () => _stopLive(keep: false)),
          ]),
          const SizedBox(height: 6),
          Text('边听边记：连续稳定的音会切成音符块，停止时自动补全最后一个音；录音/录屏画面不会被保存。', style: TextStyle(fontSize: 10, color: AppColors.muted)),
        ]),
      );
    }

    @override
    Widget build(BuildContext context) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          AppCard(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
                  child: Icon(Icons.assignment_outlined, size: 20, color: AppColors.blue700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('扒谱器', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
                    const SizedBox(height: 1),
                    Text('听音记谱：工程 / 导入音频 / 麦克风或录屏实时扒谱，支持卷帘·五线谱·简谱·双谱', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                  ]),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('transcriber_pick'),
                    onPressed: (_busy || _liveOn) ? null : _pickSource,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: Text((_scoreActive || _liveOn) ? '更换来源' : '选择来源 · 工程 / 导入 / 实时输入', maxLines: 1, overflow: TextOverflow.ellipsis),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.blue800,
                      side: BorderSide(color: AppColors.lineStrong),
                      minimumSize: const Size.fromHeight(42),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                  ),
                ),
              ]),
              if (_scoreActive && !_liveOn) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink))),
                  Text('${_notes.length} 个音符 · ${_pid != null ? '原音' : '时长'} ${studioFmtTime(_duration, ms: false)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Text('速度 ${_bpm.round()} BPM${_bpmAuto ? ' · 自动' : ''}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
                  const SizedBox(width: 6),
                  _chip('自动测速', false, _autoEstimateBpm, key: const ValueKey('transcriber_auto_bpm')),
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
              ],
              if (_msg != null && !_liveOn && !_scoreActive) ...[
                const SizedBox(height: 8),
                Text(_msg!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.orangeDeep)),
              ],
            ]),
          ),
          if (_liveOn) ...[
            const SizedBox(height: 12),
            _liveCard(),
          ] else if (_scoreActive) ...[
            const SizedBox(height: 12),
            AppCard(
              radius: 22,
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Text('谱面', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _view == NotationView.roll ? '点空白格加音符，点音符选中' : '点音符选中，下方可调音高/时值；切到卷帘可点空白加音符',
                      style: TextStyle(fontSize: 10, color: AppColors.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                _viewToolbar(),
                const SizedBox(height: 8),
                if (_view == NotationView.roll) ...[
                  Row(children: [
                    Text('时值', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
                    const SizedBox(width: 6),
                    for (final e in const <MapEntry<String, double>>[
                      MapEntry('1/16', 0.25),
                      MapEntry('1/8', 0.5),
                      MapEntry('1/4', 1.0),
                      MapEntry('1/2', 2.0),
                      MapEntry('1 拍', 4.0 / 3.0),
                    ]) ...[
                      _chip(e.key, (_noteLen - e.value).abs() < 1e-6, () => setState(() => _noteLen = e.value)),
                      const SizedBox(width: 5),
                    ],
                  ]),
                  const SizedBox(height: 8),
                ],
                _canvasFor(notes: _notes, contourSec: _contourSec, sel: _sel),
                if (_sel != null && _sel! < _notes.length) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line)),
                    child: Row(children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 6),
                        child: Text('${_notes[_sel!].name} · ${_notes[_sel!].start.toStringAsFixed(2)} 拍', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.ink)),
                      ),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('音高 -1'),
                        onPressed: () => _toolbarOp((n) => n.pitch = (n.pitch - 1).clamp(21, 108)),
                        icon: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppColors.blue800),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('音高 +1'),
                        onPressed: () => _toolbarOp((n) => n.pitch = (n.pitch + 1).clamp(21, 108)),
                        icon: Icon(Icons.keyboard_arrow_up_rounded, size: 20, color: AppColors.blue800),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('缩短'),
                        onPressed: () => _toolbarOp((n) => n.dur = math.max(0.25, n.dur - 0.25)),
                        icon: Icon(Icons.remove_rounded, size: 18, color: AppColors.blue800),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('拉长'),
                        onPressed: () => _toolbarOp((n) => n.dur = math.min(64.0, n.dur + 0.25)),
                        icon: Icon(Icons.add_rounded, size: 18, color: AppColors.blue800),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('删除'),
                        onPressed: _deleteSel,
                        icon: Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.orangeDeep),
                      ),
                    ]),
                  ),
                ],
                const SizedBox(height: 10),
                Row(children: [
                  _btn(label: '重新识别', icon: Icons.refresh_rounded, color: AppColors.inkSoft, onTap: (_busy || _pid == null) ? null : _analyze),
                  const SizedBox(width: 7),
                  _btn(label: _previewSourceOn ? '停止' : '听原音', icon: _previewSourceOn ? Icons.stop_rounded : Icons.hearing_rounded, color: AppColors.inkSoft, onTap: (_busy || _pid == null || _previewNotesOn) ? null : _previewSource),
                  const SizedBox(width: 7),
                  _btn(label: _previewNotesOn ? '停止' : '试听编谱', icon: _previewNotesOn ? Icons.stop_rounded : Icons.music_note_rounded, color: AppColors.blue700, onTap: (_busy || _previewSourceOn) ? null : _previewNotes),
                ]),
                const SizedBox(height: 7),
                Row(children: [
                  _btn(key: const ValueKey('transcriber_save'), label: '保存为编曲工程', icon: Icons.library_music_outlined, color: AppColors.blue700, onTap: (_busy || _notes.isEmpty) ? null : _saveAsComposerProject),
                  const SizedBox(width: 7),
                  _btn(key: const ValueKey('transcriber_midi'), label: '导出 MIDI', icon: Icons.file_download_outlined, color: AppColors.inkSoft, onTap: (_busy || _notes.isEmpty) ? null : _exportMidi),
                ]),
                const SizedBox(height: 7),
                Row(children: [
                  _btn(key: const ValueKey('transcriber_pdf'), label: '导出乐谱 PDF', icon: Icons.picture_as_pdf_rounded, color: AppColors.blue800, onTap: (_busy || _notes.isEmpty) ? null : _exportPdf),
                ]),
                const SizedBox(height: 7),
                Row(children: [
                  _btn(key: const ValueKey('transcriber_draft'), label: '转为旋律草稿', icon: Icons.edit_note_rounded, color: AppColors.blue700, onTap: (_busy || _notes.isEmpty) ? null : _toMelodyDraft),
                ]),
                if (_busy || _msg != null) ...[
                  const SizedBox(height: 9),
                  Row(children: [
                    if (_busy) ...[SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.blue700)), const SizedBox(width: 7)],
                    Expanded(child: Text(_busy ? _busyText : _msg!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _busy ? AppColors.blue700 : AppColors.orangeDeep))),
                  ]),
                ],
              ]),
            ),
          ] else ...[
            const SizedBox(height: 10),
            NoticeBox(
              icon: Icons.info_outline_rounded,
              text: '用法：点「选择来源」可从工程库、导入音频，或直接用「麦克风实时输入」「录屏实时内录」边听边扒谱。识别基于本地 YIN 系列基频算法（约 60–1100 Hz，B1–C#6），只支持单音旋律（和弦/伴奏请先拆轨或改用拼接台）；同音重复（如连续两个 mi）同时用总电平谷底、高频带谷底和谱通量起音点（能量上升校验）三条线索切开，钢琴/拨弦的连续同音也能分开；颤音/滑音可能略有偏差，可在卷帘/五线谱/简谱里选中音符用上下键微调，速度可用「自动测速」或滑块校正。可导出标准 MIDI 或 A4 乐谱 PDF。',
            ),
          ],
        ],
      );
    }
  }

class _TranscribeRollPainter extends CustomPainter {
  final List<ScoreNote> notes;
  final List<Map<String, dynamic>> contour;
  final int? sel;
  final int topPitch;
  final int rows;
  final double rowH;
  final double beatW;
  final double bpm;
  final double totalBeats;
  final bool dark;

  _TranscribeRollPainter({
    required this.notes,
    required this.contour,
    required this.sel,
    required this.topPitch,
    required this.rows,
    required this.rowH,
    required this.beatW,
    required this.bpm,
    required this.totalBeats,
    required this.dark,
  });

  static const _blackKeys = <int>[1, 3, 6, 8, 10];

  @override
  void paint(Canvas canvas, Size size) {
    final bg = dark ? const Color(0xFF111823) : AppColors.sky50;
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final rowLine = Paint()
      ..color = dark ? const Color(0xFF243044) : AppColors.line
      ..strokeWidth = 0.6;
    final barLine = Paint()
      ..color = dark ? const Color(0xFF3A4A63) : AppColors.lineStrong
      ..strokeWidth = 1.2;
    final beatLine = Paint()
      ..color = dark ? const Color(0xFF2B394F) : AppColors.sky150
      ..strokeWidth = 0.8;
    // 行（黑键行稍微加深）
    for (var r = 0; r < rows; r++) {
      final pitch = topPitch - r;
      if (_blackKeys.contains(pitch % 12)) {
        canvas.drawRect(Rect.fromLTWH(0, r * rowH, size.width, rowH), Paint()..color = dark ? const Color(0xFF0D131C) : AppColors.sky100.withValues(alpha: 0.55));
      }
      canvas.drawLine(Offset(0, (r + 1) * rowH), Offset(size.width, (r + 1) * rowH), rowLine);
    }
    // 垂直节拍网格
    final beats = totalBeats.ceil();
    for (var b = 0; b <= beats; b++) {
      final x = b * beatW;
      final paint = b % 4 == 0 ? barLine : (b % 1 == 0 ? beatLine : beatLine);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // C 音参考线和音名
    for (var r = 0; r < rows; r++) {
      final pitch = topPitch - r;
      if (pitch % 12 == 0) {
        final y = r * rowH;
        canvas.drawLine(Offset(0, y + rowH * 0.5), Offset(size.width, y + rowH * 0.5), Paint()..color = (dark ? AppColors.blue700 : AppColors.blue700).withValues(alpha: 0.12));
        final tp = TextPainter(
          text: TextSpan(text: 'C${pitch ~/ 12 - 1}', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: dark ? const Color(0xFF7B8CA6) : AppColors.muted)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(2, y + 1));
      }
    }
    // 音高轨迹（来自 native pitchNotes contour）
    final pts = <Offset>[];
    for (final c in contour) {
      final t = (c['t'] as num).toDouble();
      final m = (c['midi'] as num).toDouble();
      final x = (t * bpm / 60.0) * beatW;
      final row = topPitch - m;
      if (row < -1 || row > rows) continue;
      pts.add(Offset(x, row * rowH + rowH * 0.5));
    }
    if (pts.length >= 2) {
      final p = Paint()
        ..color = AppColors.blue600.withValues(alpha: 0.38)
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        final a = pts[i - 1];
        final b = pts[i];
        if ((b.dx - a.dx).abs() > beatW * 0.6) {
          path.moveTo(b.dx, b.dy);
        } else {
          path.lineTo(b.dx, b.dy);
        }
      }
      canvas.drawPath(path, p);
    }
    // 音符块
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final row = topPitch - n.pitch;
      if (row < 0 || row >= rows) continue;
      final rect = Rect.fromLTWH(n.start * beatW + 0.5, row * rowH + 1, (n.dur * beatW - 1).clamp(4.0, 9999.0), rowH - 2);
      final isSel = sel == i;
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(3));
      canvas.drawRRect(rr, Paint()..color = isSel ? AppColors.orange : AppColors.blue600);
      if (isSel) {
        canvas.drawRRect(rr, Paint()
          ..color = AppColors.orangeDeep
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
      }
      if (rect.width > 26) {
        final tp = TextPainter(
          text: TextSpan(text: n.name, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Colors.white)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: rect.width - 4);
        tp.paint(canvas, Offset(rect.left + 3, rect.top + 2.2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TranscribeRollPainter old) => true;
}