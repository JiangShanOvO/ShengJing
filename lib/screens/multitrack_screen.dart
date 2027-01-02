import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/services.dart';
import '../i18n_text.dart';
import '../error_text.dart';
import '../widgets/common.dart';

import '../controller.dart';
import '../models.dart';
import '../studio_models.dart';
import '../widgets/studio_kit.dart';
import '../widgets/project_import_picker.dart';
import '../widgets/studio_overview.dart';
import '../widgets/studio_sheets.dart';
import '../widgets/wave_detail_paint.dart';
import 'audio_process_screen.dart' show StudioEditorScreen;

part 'multitrack_controller.dart';

// ===========================================================================
// 入口：多轨音频处理 · 工程库
// ===========================================================================
class MultiTrackProcessScreen extends StatefulWidget {
  final RecorderController controller;
  const MultiTrackProcessScreen({super.key, required this.controller});

  @override
  State<MultiTrackProcessScreen> createState() => _MultiTrackProcessScreenState();
}

class _MultiTrackProcessScreenState extends State<MultiTrackProcessScreen> {
  final StudioBridge _bridge = StudioBridge();
  int _refreshToken = 0;

  Future<void> _createMulti(List<Map<String, dynamic>> files) async {
    final res = await _bridge.createMulti(files);
    if (!mounted) return;
    if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '创建工程失败');
    await _openEditor(res);
  }

  Future<void> _openEditor(Map<String, dynamic> project) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MultiTrackEditorScreen(bridge: _bridge, initialProject: project, controller: widget.controller),
    ));
    if (mounted) setState(() => _refreshToken++);
  }

  @override
  Widget build(BuildContext context) {
    return StudioProjectLibrary(
      bridge: _bridge,
      kind: 'multi',
      title: '多轨混音',
      subtitle: '导入多条音轨新建工程 · 时间线剪辑 / 混音 / 效果器 / 分轨导出',
      icon: Icons.layers_rounded,
      accent: StudioColors.violet,
      refreshToken: _refreshToken,
      onCreateFiles: _createMulti,
      onOpenProject: (p, fromEntry) => _openEditor(p),
    );
  }
}

// ===========================================================================
// 多轨专业编辑器
// ===========================================================================
class MultiTrackEditorScreen extends StatefulWidget {
  final StudioBridge bridge;
  final Map<String, dynamic> initialProject;
  final RecorderController? controller;
  const MultiTrackEditorScreen({super.key, required this.bridge, required this.initialProject, this.controller});

  @override
  State<MultiTrackEditorScreen> createState() => _MultiTrackEditorScreenState();
}

class _MultiTrackEditorScreenState extends State<MultiTrackEditorScreen> {
  static const double _leftW = 94;
  static const double _rulerH = 26;
  static const List<double> _rowHeights = <double>[64, 84, 112];
  final MultiTrackEditorController _c = MultiTrackEditorController();

  StudioBridge get _bridge => widget.bridge;

  double get _rowH => _c.rowH;
  set _rowH(double v) => _c.rowH = v;
  int get _rowHIdx => _c.rowHIdx;
  set _rowHIdx(int v) => _c.rowHIdx = v;

  Map<String, dynamic> get _project => _c.project;
  set _project(Map<String, dynamic> v) => _c.project = v;
  String get _pid => _c.pid;
  set _pid(String v) => _c.pid = v;
  int get _revision => _c.revision;
  set _revision(int v) => _c.revision = v;
  int get _rate => _c.rate;
  set _rate(int v) => _c.rate = v;
  double get _duration => _c.duration;
  set _duration(double v) => _c.duration = v;

  double get _pxPerSec => _c.pxPerSec;
  set _pxPerSec(double v) => _c.pxPerSec = v;
  double get _scrollSec => _c.scrollSec;
  set _scrollSec(double v) => _c.scrollSec = v;
  double get _scrollY => _c.scrollY;
  set _scrollY(double v) => _c.scrollY = v;
  double get _stageW => _c.stageW;
  set _stageW(double v) => _c.stageW = v;
  double get _stageH => _c.stageH;
  set _stageH(double v) => _c.stageH = v;
  bool get _fitted => _c.fitted;
  set _fitted(bool v) => _c.fitted = v;

  double get _playhead => _c.playhead;
  set _playhead(double v) => _c.playhead = v;
  bool get _playing => _c.playing;
  set _playing(bool v) => _c.playing = v;
  bool get _paused => _c.paused;
  set _paused(bool v) => _c.paused = v;
  bool get _busy => _c.busy;
  set _busy(bool v) => _c.busy = v;
  bool get _previewBusy => _c.previewBusy;
  set _previewBusy(bool v) => _c.previewBusy = v;
  Timer? get _poll => _c.poll;
  set _poll(Timer? v) => _c.poll = v;
  int get _previewToken => _c.previewToken;
  set _previewToken(int v) => _c.previewToken = v;

  bool get _snap => _c.snap;
  set _snap(bool v) => _c.snap = v;
  bool get _edgeSnap => _c.edgeSnap;
  set _edgeSnap(bool v) => _c.edgeSnap = v;
  bool get _bladeTool => _c.bladeTool;
  set _bladeTool(bool v) => _c.bladeTool = v;
  bool get _handTool => _c.handTool;
  set _handTool(bool v) => _c.handTool = v;
  bool get _loop => _c.loop;
  set _loop(bool v) => _c.loop = v;
  bool get _autoFollow => _c.autoFollow;
  set _autoFollow(bool v) => _c.autoFollow = v;
  String? get _selectedTrackId => _c.selectedTrackId;
  set _selectedTrackId(String? v) => _c.selectedTrackId = v;
  String? get _selectedClipId => _c.selectedClipId;
  set _selectedClipId(String? v) => _c.selectedClipId = v;
  double get _clipWaveScale => _c.clipWaveScale;
  set _clipWaveScale(double v) => _c.clipWaveScale = v;

  // 每个片段的按视口真实波形缓存
  Map<String, StudioWaveDetail> get _clipWaves => _c.clipWaves;
  Set<String> get _clipWaveInFlight => _c.clipWaveInFlight;
  Timer? get _waveTimer => _c.waveTimer;
  set _waveTimer(Timer? v) => _c.waveTimer = v;
  int get _waveGen => _c.waveGen;
  set _waveGen(int v) => _c.waveGen = v;

  // 手势
  String get _gMode => _c.gMode;
  set _gMode(String v) => _c.gMode = v;
  double get _gStartPx => _c.gStartPx;
  set _gStartPx(double v) => _c.gStartPx = v;
  double get _gStartScroll => _c.gStartScroll;
  set _gStartScroll(double v) => _c.gStartScroll = v;
  double get _gStartScrollY => _c.gStartScrollY;
  set _gStartScrollY(double v) => _c.gStartScrollY = v;
  double get _gStartFocalX => _c.gStartFocalX;
  set _gStartFocalX(double v) => _c.gStartFocalX = v;
  double get _gStartFocalY => _c.gStartFocalY;
  set _gStartFocalY(double v) => _c.gStartFocalY = v;
  double get _gScaleAtSwitch => _c.gScaleAtSwitch;
  set _gScaleAtSwitch(double v) => _c.gScaleAtSwitch = v;
  double get _gPinchStartWave => _c.gPinchStartWave;
  set _gPinchStartWave(double v) => _c.gPinchStartWave = v;
  double get _gPinchVAtSwitch => _c.gPinchVAtSwitch;
  set _gPinchVAtSwitch(double v) => _c.gPinchVAtSwitch = v;
  double get _gPinchHAtSwitch => _c.gPinchHAtSwitch;
  set _gPinchHAtSwitch(double v) => _c.gPinchHAtSwitch = v;
  String get _gPinchAxis => _c.gPinchAxis;
  set _gPinchAxis(String v) => _c.gPinchAxis = v;
  // 片段拖拽
  String? get _dragClipId => _c.dragClipId;
  set _dragClipId(String? v) => _c.dragClipId = v;
  String? get _dragTrackId => _c.dragTrackId;
  set _dragTrackId(String? v) => _c.dragTrackId = v;
  double get _dragOrigStart => _c.dragOrigStart;
  set _dragOrigStart(double v) => _c.dragOrigStart = v;
  double get _dragOrigEnd => _c.dragOrigEnd;
  set _dragOrigEnd(double v) => _c.dragOrigEnd = v;
  double get _dragOrigSrcStart => _c.dragOrigSrcStart;
  set _dragOrigSrcStart(double v) => _c.dragOrigSrcStart = v;
  double get _dragSrcDuration => _c.dragSrcDuration;
  set _dragSrcDuration(double v) => _c.dragSrcDuration = v;
  double get _dragPreviewStart => _c.dragPreviewStart;
  set _dragPreviewStart(double v) => _c.dragPreviewStart = v;
  double get _dragPreviewEnd => _c.dragPreviewEnd;
  set _dragPreviewEnd(double v) => _c.dragPreviewEnd = v;
  String? get _dragPreviewTrackId => _c.dragPreviewTrackId;
  set _dragPreviewTrackId(String? v) => _c.dragPreviewTrackId = v;
  bool get _dragChanged => _c.dragChanged;
  set _dragChanged(bool v) => _c.dragChanged = v;

  List<Map<String, dynamic>> get _tracks => trackListOf(_project);

  @override
  void initState() {
    super.initState();
    _adopt(widget.initialProject);
  }

  @override
  void dispose() {
    _waveGen++;
    _bridge.previewStop();
    _c.dispose();
    super.dispose();
  }

  void _invalidateClipWaves() {
    _waveTimer?.cancel();
    _waveGen++;
    _clipWaves.clear();
    _clipWaveInFlight.clear();
  }

  void _adopt(Map<String, dynamic> p) {
    final newId = asStringMap(p)['id']?.toString() ?? '';
    final newRev = intOf(asStringMap(p)['revision']);
    final changed = newId != _pid || newRev != _revision;
    _project = asStringMap(p);
    _pid = _project['id']?.toString() ?? '';
    _revision = intOf(_project['revision']);
    _rate = intOf(_project['sampleRate'], 48000).clamp(8000, 192000);
    _recomputeDuration();
    if (changed) {
      _invalidateClipWaves();
      _scheduleClipWaves();
    }
    if (_tracks.isNotEmpty) {
      if (!_tracks.any((t) => t['id']?.toString() == _selectedTrackId)) {
        _selectedTrackId = _tracks.first['id']?.toString();
        _selectedClipId = null;
      }
    } else {
      _selectedTrackId = null;
      _selectedClipId = null;
    }
    _playhead = _playhead.clamp(0.0, _duration).toDouble();
  }

  void _recomputeDuration() {
    var end = dblOf(_project['durationSec']);
    for (final t in _tracks) {
      for (final c in _clipList(t)) {
        end = math.max(end, dblOf(c['endSec'], dblOf(c['timelineStartSec']) + dblOf(c['durationSec'])));
      }
    }
    _duration = math.max(0.05, end);
  }

  // -------------------------------------------------------------------------
  // AU 式片段真实波形：按当前视口为每个可见片段向原生取每像素列 min/max
  // -------------------------------------------------------------------------
  bool _clipDetailEnough(StudioWaveDetail? d, double s, double e, double neededCols) {
    if (d == null) return false;
    final tol = math.max(0.0003, (e - s) * 0.002);
    if (d.startSec > s + tol || d.endSec < e - tol) return false;
    if (d.isSamples) return true;
    final colsVis = d.columns * (e - s) / math.max(1e-6, d.spanSec);
    return colsVis >= neededCols;
  }

  void _scheduleClipWaves({bool immediate = false}) {
    _waveTimer?.cancel();
    if (!mounted || _pid.isEmpty) return;
    _waveTimer = Timer(Duration(milliseconds: immediate ? 0 : 70), _ensureClipWaves);
  }

  void _ensureClipWaves() {
    if (!mounted || _pid.isEmpty || _busy || _tracks.isEmpty) return;
    final availW = _stageW - _leftW;
    if (availW < 40) return;
    final visDur = availW / _pxPerSec;
    if (!visDur.isFinite || visDur <= 0) return;
    final visStart = _scrollSec;
    final visEnd = _scrollSec + visDur;
    final dpr = (MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0).clamp(1.0, 3.0);
    final colsTarget = (availW * dpr * 1.5).clamp(64.0, 2400.0);
    final margin = visDur * 0.35;
    final gen = _waveGen;
    final pid = _pid;
    final rev = _revision;
    for (final t in _tracks) {
      final tid = t['id']?.toString() ?? '';
      if (tid.isEmpty) continue;
      for (final c in _clipList(t)) {
        final cid = c['id']?.toString() ?? '';
        if (cid.isEmpty || cid == _dragClipId) continue;
        final cs = dblOf(c['timelineStartSec']);
        final ce = dblOf(c['endSec'], cs + dblOf(c['durationSec']));
        if (ce <= visStart || cs >= visEnd) continue;
        final cVisS = math.max(cs, visStart);
        final cVisE = math.min(ce, visEnd);
        final cVisDur = cVisE - cVisS;
        if (cVisDur <= 1e-4) continue;
        final neededCols = math.max(12.0, cVisDur * _pxPerSec * 0.9);
        if (_clipDetailEnough(_clipWaves[cid], cVisS, cVisE, neededCols)) continue;
        final key = '$tid/$cid';
        if (_clipWaveInFlight.contains(key)) continue;
        final reqStart = math.max(cs, math.max(0.0, cVisS - margin));
        final reqEnd = math.min(ce, math.min(_duration, cVisE + margin));
        if (reqEnd <= reqStart + 1e-5) continue;
        final cols = (((reqEnd - reqStart) / visDur) * colsTarget).ceil().clamp(32, 2600).toInt();
        _clipWaveInFlight.add(key);
        _fetchClipWave(key, pid, tid, cid, reqStart, reqEnd, cols, gen, rev);
      }
    }
  }

  Future<void> _fetchClipWave(
    String key,
    String pid,
    String tid,
    String cid,
    double reqStart,
    double reqEnd,
    int cols,
    int gen,
    int rev,
  ) async {
    final res = await _bridge.waveform(pid, tid, clipId: cid, startSec: reqStart, endSec: reqEnd, columns: cols, mix: true);
    if (!mounted) {
      if (gen == _waveGen) _clipWaveInFlight.remove(key);
      return;
    }
    if (gen != _waveGen || pid != _pid || rev != _revision) return;
    _clipWaveInFlight.remove(key);
    final d = StudioWaveDetail.fromResult(res, mix: true);
    if (d != null && d.columns > 0 && d.data.isNotEmpty) {
      _c.refresh(() => _clipWaves[cid] = d);
    }
    // 不再递归重排：失败的片段不再每 70 ms 死循环重试；只有用户平移/缩放或工程变化时才重新请求
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // -------------------------------------------------------------------------
  // 播放控制
  // -------------------------------------------------------------------------
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 90), (_) async {
      if (!_playing) return;
      final res = await _bridge.previewStatus(_pid);
      if (!mounted) return;
      if (res['ok'] != true) return;
      final playing = res['playing'] == true;
      final completed = res['completed'] == true;
      final pos = dblOf(res['positionSec'], _playhead);
      var moved = false;
      _c.refresh(() {
        _playhead = pos.clamp(0.0, _duration).toDouble();
        if (completed || !playing) {
          _playing = false;
          _paused = false;
        } else if (!_paused) {
          moved = _followPlayhead(_playhead);
        }
      });
      if (moved) _scheduleClipWaves();
    });
  }

  Future<void> _togglePlay() async {
    if (_busy || _previewBusy) return;
    if (_playing) {
      await _bridge.previewPause();
      if (mounted) _c.refresh(() => _playing = false);
      return;
    }
    if (_paused) {
      await _bridge.previewResume();
      if (mounted) {
        _c.refresh(() => _playing = true);
        _startPolling();
      }
      return;
    }
    final token = ++_previewToken;
    _c.refresh(() => _previewBusy = true);
    try {
      final res = await _bridge.preview({'id': _pid, 'startSec': _playhead, 'endSec': _duration, 'loop': _loop});
      if (!mounted || token != _previewToken) return;
      if (res['ok'] == true) {
        var moved = false;
        _c.refresh(() {
          _playing = true;
          _paused = false;
          _previewBusy = false;
          _playhead = dblOf(res['positionSec'], _playhead).clamp(0.0, _duration).toDouble();
          moved = _followPlayhead(_playhead);
        });
        if (moved) _scheduleClipWaves();
        _startPolling();
      } else {
        _c.refresh(() => _previewBusy = false);
        _snack(res['error']?.toString() ?? '试听渲染失败');
      }
    } finally {
      if (mounted && token == _previewToken && _previewBusy) _c.refresh(() => _previewBusy = false);
    }
  }

  Future<void> _stopPlayback() async {
    _poll?.cancel();
    _previewToken++;
    await _bridge.previewStop();
    if (!mounted) return;
    _c.refresh(() {
      _playing = false;
      _paused = false;
      _previewBusy = false;
    });
  }

  Future<void> _seekTo(double t) async {
    final target = t.clamp(0.0, _duration).toDouble();
    _c.refresh(() => _playhead = target);
    if (_playing) await _bridge.previewSeek(target);
  }

  // -------------------------------------------------------------------------
  // 编辑调用
  // -------------------------------------------------------------------------
  Future<Map<String, dynamic>> _runEdit(Map<String, dynamic> args) async {
    if (_busy) return {'ok': false, 'error': '正在处理，请稍候'};
    await _stopPlayback();
    _c.refresh(() => _busy = true);
    try {
      final res = await _bridge.edit(<String, dynamic>{'id': _pid, ...args});
      if (!mounted) return res;
      if (res['ok'] == true) {
        _c.refresh(() {
          _adopt(res);
          _busy = false;
          _snapAfterEdit();
        });
      } else {
        _c.refresh(() => _busy = false);
        _snack(res['error']?.toString() ?? '编辑失败');
      }
      return res;
    } finally {
      if (mounted && _busy) _c.refresh(() => _busy = false);
    }
  }

  void _snapAfterEdit() {
    if (_selectedClipId != null) {
      bool exists = false;
      for (final t in _tracks) {
        for (final c in _clipList(t)) {
          if (c['id']?.toString() == _selectedClipId) exists = true;
        }
      }
      if (!exists) _selectedClipId = null;
    }
  }

  Future<void> _undo() async {
    if (_busy) return;
    await _stopPlayback();
    _c.refresh(() => _busy = true);
    final res = await _bridge.undo(_pid);
    if (!mounted) return;
    _c.refresh(() => _busy = false);
    if (res['ok'] == true) {
      _c.refresh(() => _adopt(res));
      _snack('已撤销');
    } else {
      _snack(res['error']?.toString() ?? '撤销失败');
    }
  }

  Future<void> _redo() async {
    if (_busy) return;
    await _stopPlayback();
    _c.refresh(() => _busy = true);
    final res = await _bridge.redo(_pid);
    if (!mounted) return;
    _c.refresh(() => _busy = false);
    if (res['ok'] == true) {
      _c.refresh(() => _adopt(res));
      _snack('已重做');
    } else {
      _snack(res['error']?.toString() ?? '重做失败');
    }
  }

  Future<void> _reloadProject() async {
    final res = await _bridge.getProject(_pid);
    if (!mounted) return;
    if (res['ok'] == true) _c.refresh(() => _adopt(res));
  }

  Future<void> _toggleTrackFlag(Map<String, dynamic> track, String key) async {
    final res = await _bridge.updateTrack({
      'id': _pid,
      'trackId': track['id'],
      key: track[key] != true,
    });
    if (!mounted) return;
    if (res['ok'] == true) {
      _c.refresh(() => _adopt(res));
    } else {
      _snack(res['error']?.toString() ?? '更新音轨失败');
    }
  }

  /// 对指定音轨整轨做一键降噪（自适应谱减，可撤销；不改变时长，clip 引用保持有效）。
  Future<void> _oneTapDenoiseTrack(Map<String, dynamic> track) async {
    if (_busy) return;
    final res = await _runEdit({
      'op': 'denoise',
      'trackId': track['id'],
      'strength': 50.0,
      'selectionOnly': false,
    });
    if (res['ok'] == true) {
      _snack('已对「${track['name'] ?? '音轨'}」一键降噪（可撤销）');
    }
  }

  /// 对指定音轨做整轨人声 / 伴奏分离（Mid/Side 中央提取，二选一，可撤销）。
  Future<void> _vocalSepTrack(Map<String, dynamic> track) async {
    if (_busy) return;
    final mode = await showStudioSheet<String>(
      context,
      title: '人声 / 伴奏分离',
      subtitle: 'Mid/Side 中央提取（需立体声）：保留中央人声，或去除中央、保留两侧伴奏',
      maxHeightFactor: 0.5,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 26),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          StudioButton(label: '提取人声', icon: Icons.record_voice_over_rounded, primary: true, onTap: () => Navigator.pop(context, 'vocals')),
          SizedBox(height: 8),
          StudioButton(label: '提取伴奏', icon: Icons.music_note_rounded, onTap: () => Navigator.pop(context, 'accompaniment')),
        ]),
      ),
    );
    if (mode == null || !mounted) return;
    final res = await _runEdit({
      'op': 'vocalsep',
      'mode': mode,
      'trackId': track['id'],
      'selectionOnly': false,
    });
    if (res['ok'] == true) {
      _snack(mode == 'vocals'
          ? '已对「${track['name'] ?? '音轨'}」提取人声（可撤销）'
          : '已对「${track['name'] ?? '音轨'}」提取伴奏（可撤销）');
    }
  }

  void _zoomBy(double factor) {
    final avail = math.max(80.0, _stageW - _leftW);
    final center = _playhead.clamp(_scrollSec, _scrollSec + avail / _pxPerSec).toDouble();
    final newPx = (_pxPerSec * factor).clamp(8.0, 2200.0).toDouble();
    _c.refresh(() {
      _pxPerSec = newPx;
      _scrollSec = (center - (avail / newPx) * 0.5).clamp(0.0, math.max(0.0, _duration - avail / newPx)).toDouble();
    });
    _scheduleClipWaves();
  }

  void _fitView() {
    final avail = math.max(80.0, _stageW - _leftW);
    _c.refresh(() {
      _pxPerSec = (avail / math.max(0.2, _duration)).clamp(8.0, 2200.0).toDouble();
      _scrollSec = 0;
      _scrollY = 0;
      _fitted = true;
    });
    _scheduleClipWaves();
  }

  void _toggleRowHeight() {
    final next = (_rowHIdx + 1) % _rowHeights.length;
    _c.refresh(() {
      _rowHIdx = next;
      _rowH = _rowHeights[next];
      _scrollY = _scrollY.clamp(0.0, _maxScrollY()).toDouble();
    });
  }

  bool _followPlayhead(double pos) {
    if (!_autoFollow || _duration <= 0 || _stageW <= 1) return false;
    final avail = math.max(80.0, _stageW - _leftW);
    final vis = avail / _pxPerSec;
    final maxS = math.max(0.0, _duration - vis);
    if (pos >= _scrollSec && pos <= _scrollSec + vis - vis * 0.015) return false;
    final ns = (pos - vis * 0.12).clamp(0.0, maxS).toDouble();
    if ((ns - _scrollSec).abs() < 0.0008) return false;
    _scrollSec = ns;
    return true;
  }

  void _onOverviewViewStart(double s) {
    final avail = math.max(80.0, _stageW - _leftW);
    final maxS = math.max(0.0, _duration - avail / _pxPerSec);
    final ns = s.clamp(0.0, maxS).toDouble();
    if ((ns - _scrollSec).abs() < 1e-4) return;
    _c.refresh(() => _scrollSec = ns);
    _scheduleClipWaves();
  }

  /// 全览视口窗左右边缘拖动：调整时间线缩放跨度（保持被拖边缘之外的另一侧固定）
  void _onOverviewViewport(double scrollSec, double visibleDur) {
    if (_stageW <= 1 || _duration <= 0) return;
    final avail = math.max(80.0, _stageW - _leftW);
    final vis = visibleDur.clamp(0.02, math.max(0.02, _duration)).toDouble();
    final newPx = (avail / vis).clamp(6.0, 4000.0).toDouble();
    final visNow = avail / newPx;
    final maxS = math.max(0.0, _duration - visNow);
    final ns = scrollSec.clamp(0.0, maxS).toDouble();
    if ((newPx - _pxPerSec).abs() < 0.01 && (ns - _scrollSec).abs() < 1e-4) return;
    _c.refresh(() {
      _pxPerSec = newPx;
      _scrollSec = ns;
    });
    _scheduleClipWaves();
  }

  Future<void> _toggleLoop() async {
    if (_busy || _previewBusy) return;
    final next = !_loop;
    _c.refresh(() => _loop = next);
    if (!_playing && !_paused) return;
    final s = next ? 0.0 : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
    final token = ++_previewToken;
    _c.refresh(() => _previewBusy = true);
    try {
      final res = await _bridge.preview({'id': _pid, 'startSec': s, 'endSec': _duration, 'loop': _loop});
      if (!mounted || token != _previewToken) return;
      if (res['ok'] == true) {
        var moved = false;
        _c.refresh(() {
          _playing = true;
          _paused = false;
          _previewBusy = false;
          _playhead = dblOf(res['positionSec'], s).clamp(0.0, _duration).toDouble();
          moved = _followPlayhead(_playhead);
        });
        if (moved) _scheduleClipWaves();
        _startPolling();
      } else {
        _c.refresh(() => _previewBusy = false);
        _snack(res['error']?.toString() ?? '试听渲染失败');
      }
    } finally {
      if (mounted && token == _previewToken && _previewBusy) _c.refresh(() => _previewBusy = false);
    }
  }

  double _maxScrollY() => math.max(0.0, _tracks.length * _rowH - (_stageH - _rulerH));

  /// 时间吸附：网格（0.1s）与片段边缘吸附相互独立，由工具栏两个按钮分别开关。
  double _snapTime(double t) {
    if (!_snap && !_edgeSnap) return t;
    var best = t;
    var bestDist = double.infinity;
    if (_snap) {
      const grid = 0.1;
      best = (t / grid).round() * grid;
      bestDist = (t - best).abs();
    }
    if (_edgeSnap) {
      final threshold = 10.0 / _pxPerSec;
      for (final tr in _tracks) {
        for (final c in _clipList(tr)) {
          if (c['id']?.toString() == _dragClipId) continue;
          for (final edge in [dblOf(c['timelineStartSec']), dblOf(c['endSec'])]) {
            final d = (t - edge).abs();
            if (d <= threshold && d < bestDist) {
              best = edge;
              bestDist = d;
            }
          }
        }
      }
    }
    return best;
  }

  /// 把期望起点避让到目标轨的空白位置（不覆盖已有片段），返回合法起点。
  double _resolveNoOverlapStart(String trackId, double desired, double dur, String? clipId) {
    final track = _tracks.firstWhere((t) => t['id']?.toString() == trackId, orElse: () => <String, dynamic>{});
    if (track.isEmpty) return desired;
    final others = <List<double>>[];
    for (final c in _clipList(track)) {
      if (c['id']?.toString() == clipId) continue;
      final s = dblOf(c['timelineStartSec']);
      final e = dblOf(c['endSec'], s + dblOf(c['durationSec']));
      others.add([s, e]);
    }
    bool overlaps(double s) {
      final e = s + dur;
      for (final iv in others) {
        if (s < iv[1] - 0.0005 && e > iv[0] + 0.0005) return true;
      }
      return false;
    }
    if (!overlaps(desired)) return desired;
    // 候选位置：所有其它片段的右侧/左侧贴边位置，取离期望起点最近且合法的
    final cands = <double>[0.0];
    for (final iv in others) {
      cands.add(iv[1]);
      if (iv[0] - dur >= -0.0001) cands.add(math.max(0.0, iv[0] - dur));
    }
    double? best;
    double bestDist = double.infinity;
    for (final c in cands) {
      if (c < -0.0001) continue;
      if (overlaps(c)) continue;
      final d = (c - desired).abs();
      if (d < bestDist) {
        bestDist = d;
        best = c;
      }
    }
    return best ?? desired;
  }

  /// 当前片段左右两侧相邻片段的边界（用于裁切时避让防重叠）。
  List<double> _trimBoundsFor(String trackId, String clipId) {
    final track = _tracks.firstWhere((t) => t['id']?.toString() == trackId, orElse: () => <String, dynamic>{});
    final self = _clipById(clipId);
    if (track.isEmpty || self == null) return const [-1.0, -1.0];
    final origS = dblOf(self['timelineStartSec']);
    final origE = dblOf(self['endSec'], origS + dblOf(self['durationSec']));
    var prevEnd = 0.0;
    var nextStart = double.infinity;
    for (final c in _clipList(track)) {
      if (c['id']?.toString() == clipId) continue;
      final s = dblOf(c['timelineStartSec']);
      final e = dblOf(c['endSec'], s + dblOf(c['durationSec']));
      if (e <= origS + 0.002) prevEnd = math.max(prevEnd, e);
      if (s >= origE - 0.002) nextStart = math.min(nextStart, s);
    }
    return [prevEnd, nextStart];
  }

  // -------------------------------------------------------------------------
  // 命中检测
  // -------------------------------------------------------------------------
  int _laneAt(double y) {
    if (y < _rulerH) return -1;
    final idx = ((y - _rulerH + _scrollY) / _rowH).floor();
    if (idx < 0 || idx >= _tracks.length) return -1;
    return idx;
  }

  Map<String, dynamic>? _trackAtPoint(Offset p) {
    final idx = _laneAt(p.dy);
    if (idx < 0) return null;
    return _tracks[idx];
  }

  Map<String, dynamic>? _clipAtPoint(Offset p) {
    if (p.dx < _leftW) return null;
    final idx = _laneAt(p.dy);
    if (idx < 0) return null;
    final t = _tracks[idx];
    final time = _scrollSec + (p.dx - _leftW) / _pxPerSec;
    final ly = p.dy - (_rulerH - _scrollY + idx * _rowH);
    if (ly < 3 || ly > _rowH - 4) return null;
    for (final c in _clipList(t)) {
      final s = dblOf(c['timelineStartSec']);
      final e = dblOf(c['endSec'], s + dblOf(c['durationSec']));
      if (time >= s && time <= e) return c;
    }
    return null;
  }

  Map<String, dynamic>? _clipById(String? id) {
    if (id == null) return null;
    for (final t in _tracks) {
      for (final c in _clipList(t)) {
        if (c['id']?.toString() == id) return c;
      }
    }
    return null;
  }

  Map<String, dynamic>? _trackByClipId(String? id) {
    if (id == null) return null;
    for (final t in _tracks) {
      for (final c in _clipList(t)) {
        if (c['id']?.toString() == id) return t;
      }
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // 手势
  // -------------------------------------------------------------------------
  void _onScaleStart(ScaleStartDetails d) {
    final p = d.localFocalPoint;
    _gStartPx = _pxPerSec;
    _gStartScroll = _scrollSec;
    _gStartScrollY = _scrollY;
    _gStartFocalX = p.dx;
    _gStartFocalY = p.dy;
    _dragChanged = false;
    _dragClipId = null;
    _dragPreviewTrackId = null;
    _gPinchStartWave = _clipWaveScale;
    _gPinchVAtSwitch = 1.0;
    _gPinchHAtSwitch = 1.0;
    _gPinchAxis = '';
    if (d.pointerCount >= 2) {
      _gMode = 'pinch';
      _gScaleAtSwitch = 1.0;
      return;
    }
    if (_handTool || _bladeTool) {
      _gMode = 'pan';
      return;
    }
    if (p.dx >= _leftW && p.dy >= _rulerH) {
      final clip = _clipAtPoint(p);
      if (clip != null) {
        final idx = _laneAt(p.dy);
        final track = _tracks[idx];
        final cid = clip['id']?.toString();
        final s = dblOf(clip['timelineStartSec']);
        final e = dblOf(clip['endSec'], s + dblOf(clip['durationSec']));
        final x1 = _leftW + (s - _scrollSec) * _pxPerSec;
        final x2 = _leftW + (e - _scrollSec) * _pxPerSec;
        final margin = math.min(18.0, math.max(10.0, (x2 - x1) * 0.25));
        _dragClipId = cid;
        _dragTrackId = track['id']?.toString();
        _selectedTrackId = _dragTrackId;
        _selectedClipId = cid;
        _dragOrigStart = s;
        _dragOrigEnd = e;
        _dragOrigSrcStart = dblOf(clip['srcStartSec']);
        _dragSrcDuration = dblOf(track['durationSec']);
        _dragPreviewStart = s;
        _dragPreviewEnd = e;
        _dragPreviewTrackId = _dragTrackId;
        if (p.dx <= x1 + margin) {
          _gMode = 'trimL';
        } else if (p.dx >= x2 - margin) {
          _gMode = 'trimR';
        } else {
          _gMode = 'move';
        }
        _c.refresh(() {});
        return;
      }
    }
    _gMode = 'pan';
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final p = d.localFocalPoint;
    if (d.pointerCount >= 2) {
      if (_gMode != 'pinch') {
        _gMode = 'pinch';
        _gStartPx = _pxPerSec;
        _gStartScroll = _scrollSec;
        _gStartFocalX = p.dx;
        _gScaleAtSwitch = d.scale == 0 ? 1.0 : d.scale;
        _gPinchStartWave = _clipWaveScale;
        _gPinchVAtSwitch = d.verticalScale == 0 ? 1.0 : d.verticalScale;
        _gPinchHAtSwitch = d.horizontalScale == 0 ? 1.0 : d.horizontalScale;
        _gPinchAxis = '';
        _dragClipId = null;
      }
      final relV = d.verticalScale / (_gPinchVAtSwitch == 0 ? 1.0 : _gPinchVAtSwitch);
      final relH = d.horizontalScale / (_gPinchHAtSwitch == 0 ? 1.0 : _gPinchHAtSwitch);
      // 双指上下张合 = 拉伸/压缩片段波形显示高度（仅显示，不改音频数值）；
      // 双指左右张合 = 时间轴缩放。首次出现明显方向后锁定。
      if (_gPinchAxis.isEmpty) {
        final dv = relV > 0 ? math.log(relV).abs() : 0.0;
        final dh = relH > 0 ? math.log(relH).abs() : 0.0;
        if (math.max(dv, dh) > 0.025) {
          if (dv > dh * 1.18) {
            _gPinchAxis = 'amp';
          } else {
            _gPinchAxis = 'time';
          }
        }
      }
      if (_gPinchAxis == 'amp') {
        final ns = (_gPinchStartWave * relV).clamp(0.25, 6.0).toDouble();
        if ((ns - _clipWaveScale).abs() > 0.0005) {
          _c.refresh(() => _clipWaveScale = ns);
        }
        return;
      }
      if (_gPinchAxis.isEmpty) return;
      final avail = math.max(80.0, _stageW - _leftW);
      final rel = d.scale / (_gScaleAtSwitch == 0 ? 1.0 : _gScaleAtSwitch);
      final newPx = (_gStartPx * rel).clamp(8.0, 2200.0).toDouble();
      final anchor = _gStartScroll + math.max(0.0, _gStartFocalX - _leftW) / _gStartPx;
      final newScroll = (anchor - math.max(0.0, p.dx - _leftW) / newPx).clamp(0.0, math.max(0.0, _duration - avail / newPx)).toDouble();
      _c.refresh(() {
        _pxPerSec = newPx;
        _scrollSec = newScroll;
      });
      _scheduleClipWaves();
      return;
    }
    if (_gMode == 'pinch') return;
    final dx = p.dx - _gStartFocalX;
    final dy = p.dy - _gStartFocalY;
    if (_gMode == 'pan') {
      final avail = math.max(80.0, _stageW - _leftW);
      final maxS = math.max(0.0, _duration - avail / _pxPerSec);
      final nextScroll = (_gStartScroll - dx / _pxPerSec).clamp(0.0, maxS).toDouble();
      _c.refresh(() {
        _scrollSec = nextScroll;
        _scrollY = (_gStartScrollY - dy).clamp(0.0, _maxScrollY()).toDouble();
      });
      if ((nextScroll - _gStartScroll).abs() > 1e-4) _scheduleClipWaves();
      return;
    }
    final dxSec = dx / _pxPerSec;
    if (_gMode == 'move' && _dragClipId != null) {
      final dur = _dragOrigEnd - _dragOrigStart;
      final raw = (_dragOrigStart + dxSec).clamp(0.0, 24 * 3600.0).toDouble();
      final snapped = _snapTime(raw).clamp(0.0, 24 * 3600.0).toDouble();
      final targetIdx = _laneAt(p.dy);
      final targetTid = targetIdx >= 0 && targetIdx < _tracks.length ? _tracks[targetIdx]['id']?.toString() : _dragTrackId;
      final tidForCheck = targetTid ?? _dragTrackId ?? '';
      final resolved = _resolveNoOverlapStart(tidForCheck, snapped, dur, _dragClipId);
      // 上下拖动超过半行即切换目标音轨（支持空轨/悬空片段），并实时避让防重叠
      _dragChanged = (resolved - _dragOrigStart).abs() > 0.005 || (targetTid != null && targetTid != _dragTrackId);
      _c.refresh(() {
        _dragPreviewStart = resolved;
        _dragPreviewEnd = resolved + dur;
        _dragPreviewTrackId = targetTid;
      });
      return;
    }
    if (_gMode == 'trimL' && _dragClipId != null) {
      final bounds = _trimBoundsFor(_dragTrackId ?? '', _dragClipId!);
      final prevEnd = bounds[0] >= 0 ? math.max(0.0, bounds[0]) : 0.0;
      final minLeft = math.max(prevEnd, math.max(0.0, _dragOrigStart - _dragOrigSrcStart));
      final maxLeft = _dragOrigEnd - 0.05;
      var raw = (_dragOrigStart + dxSec).clamp(minLeft, maxLeft).toDouble();
      if (raw > minLeft + 0.02 && raw < maxLeft - 0.02) raw = _snapTime(raw);
      raw = raw.clamp(minLeft, maxLeft).toDouble();
      _dragChanged = (raw - _dragOrigStart).abs() > 0.005;
      _c.refresh(() {
        _dragPreviewStart = raw;
        _dragPreviewEnd = _dragOrigEnd;
      });
      return;
    }
    if (_gMode == 'trimR' && _dragClipId != null) {
      final bounds = _trimBoundsFor(_dragTrackId ?? '', _dragClipId!);
      final nextStart = bounds[1].isFinite ? bounds[1] : double.infinity;
      final maxRight = math.min(nextStart, _dragOrigStart + math.max(0.05, _dragSrcDuration - _dragOrigSrcStart));
      final minRight = _dragOrigStart + 0.05;
      var raw = (_dragOrigEnd + dxSec).clamp(minRight, math.max(minRight, maxRight)).toDouble();
      if (raw > minRight + 0.02 && raw < maxRight - 0.02) raw = _snapTime(raw);
      raw = raw.clamp(minRight, math.max(minRight, maxRight)).toDouble();
      _dragChanged = (raw - _dragOrigEnd).abs() > 0.005;
      _c.refresh(() {
        _dragPreviewStart = _dragOrigStart;
        _dragPreviewEnd = raw;
      });
    }
  }

  Future<void> _onScaleEnd(ScaleEndDetails d) async {
    final mode = _gMode;
    final clipId = _dragClipId;
    final trackId = _dragTrackId;
    final targetTrackId = _dragPreviewTrackId;
    final changed = _dragChanged;
    final pStart = _dragPreviewStart;
    final pEnd = _dragPreviewEnd;
    _gMode = '';
    _gPinchAxis = '';
    _dragClipId = null;
    _dragPreviewTrackId = null;
    _dragChanged = false;
    if (mounted) _c.refresh(() {});
    if (mode == 'pinch' || mode == 'pan') _scheduleClipWaves(immediate: true);
    if (!changed || clipId == null || trackId == null) return;
    if (mode == 'move') {
      final cross = targetTrackId != null && targetTrackId != trackId;
      final res = await _runEdit({
        'op': 'moveClip',
        'trackId': trackId,
        'clipId': clipId,
        'timelineStartSec': pStart,
        if (cross) 'targetTrackId': targetTrackId,
      });
      if (res['ok'] == true) _snack(cross ? '已移动片段到另一轨' : '已移动片段');
    } else if (mode == 'trimL') {
      final res = await _runEdit({'op': 'trimClip', 'trackId': trackId, 'clipId': clipId, 'edge': 'left', 'timeSec': pStart});
      if (res['ok'] == true) _snack('已裁切片段左边缘');
    } else if (mode == 'trimR') {
      final res = await _runEdit({'op': 'trimClip', 'trackId': trackId, 'clipId': clipId, 'edge': 'right', 'timeSec': pEnd});
      if (res['ok'] == true) _snack('已裁切片段右边缘');
    }
  }

  void _onTapUp(TapUpDetails d) {
    if (_busy) return;
    final p = d.localPosition;
    if (_bladeTool && p.dx >= _leftW && p.dy >= _rulerH) {
      final clip = _clipAtPoint(p);
      if (clip != null) {
        final idx = _laneAt(p.dy);
        if (idx >= 0) {
          final tSec = _scrollSec + (p.dx - _leftW) / _pxPerSec;
          _bladeAt(_tracks[idx], clip, tSec);
          return;
        }
      }
    }
    final idx = _laneAt(p.dy);
    if (p.dx < _leftW) {
      if (idx < 0) return;
      final track = _tracks[idx];
      final laneTop = _rulerH - _scrollY + idx * _rowH;
      final ly = p.dy - laneTop;
      if (ly >= 38 && ly <= 66) {
        if (p.dx >= 6 && p.dx <= 34) {
          _toggleTrackFlag(track, 'mute');
          return;
        }
        if (p.dx >= 35 && p.dx <= 62) {
          _toggleTrackFlag(track, 'solo');
          return;
        }
        if (p.dx >= 62 && p.dx <= 92) {
          _c.refresh(() => _selectedTrackId = track['id']?.toString());
          _openTrackSheet(track);
          return;
        }
      }
      _c.refresh(() => _selectedTrackId = track['id']?.toString());
      return;
    }
    final t = _scrollSec + (p.dx - _leftW) / _pxPerSec;
    if (p.dy < _rulerH || idx < 0) {
      _seekTo(t);
      return;
    }
    final clip = _clipAtPoint(p);
    if (clip != null) {
      _c.refresh(() {
        _selectedClipId = clip['id']?.toString();
        _selectedTrackId = _tracks[idx]['id']?.toString();
      });
      _seekTo(t);
    } else {
      _c.refresh(() {
        _selectedClipId = null;
        _selectedTrackId = _tracks[idx]['id']?.toString();
      });
      _seekTo(t);
    }
  }

  Future<void> _bladeAt(Map<String, dynamic> track, Map<String, dynamic> clip, double tSec) async {
    final res = await _runEdit({
      'op': 'splitClip',
      'trackId': track['id'],
      'clipId': clip['id'],
      'atSec': tSec,
    });
    if (res['ok'] == true) {
      _snack('刀片分割：${studioFmtTime(tSec)}（可撤销）');
    } else {
      _snack(res['error']?.toString() ?? '该位置无法分割（距片段边缘需超过 0.02 秒）');
    }
  }

  void _onLongPressStart(LongPressStartDetails d) {
    if (_busy) return;
    final track = _trackAtPoint(d.localPosition);
    if (track != null) {
      _c.refresh(() => _selectedTrackId = track['id']?.toString());
      _openTrackSheet(track);
    }
  }

  // -------------------------------------------------------------------------
  // 音轨面板、片段面板、添加音轨、单轨精修
  // -------------------------------------------------------------------------
  Future<void> _openTrackSheet(Map<String, dynamic> track) async {
    final tid = track['id']?.toString() ?? '';
    // 可编辑状态声明在 StatefulBuilder 之外：builder 每次 setState 都会整体重跑，
    // 若在闭包内用局部变量承接，任何一次调整都会在下一次重建时被重置回 track 初始值，
    // 表现为「增益/声像滑块拉不动」「空间定位开关切不过去」。
    double gain = dblOf(track['gainDb']);
    double pan = dblOf(track['pan']);
    bool spaceOn = track['spaceOn'] == true;
    double azimuth = dblOf(track['azimuth']);
    double distance = dblOf(track['distance']).clamp(0.0, 1.0);
    await showStudioSheet<void>(
      context,
      title: '音轨 · ${track['name'] ?? ''}',
      subtitle: '长按音轨进入此处：逐轨电平/声像/静音独奏，或进入单轨精修（EQ、修复、音高、效果机架）',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          shrinkWrap: true,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${track['name'] ?? ''}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: StudioColors.ink)),
                const SizedBox(height: 4),
                Text('源文件：${track['sourceName'] ?? '-'} · 声道 ${intOf(track['channels'], 2)} · 时长 ${studioFmtTime(dblOf(track['durationSec']), ms: false)} · 峰值 ${dblOf(track['peakDb']).toStringAsFixed(1)} dBFS',
                    style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.45)),
              ]),
            ),
            const SizedBox(height: 8),
            if (track['empty'] == true) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: StudioColors.cyan.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.cyan.withValues(alpha: 0.3))),
                child: Text('这是一条空音轨：可把其他轨道的片段拖进来、复制进来，或从设备导入音频填充。', style: TextStyle(fontSize: 10.5, color: StudioColors.soft, height: 1.45)),
              ),
              const SizedBox(height: 8),
              StudioButton(
                label: '导入音频到此空轨',
                icon: Icons.audio_file_rounded,
                color: StudioColors.green,
                onTap: _busy
                    ? null
                    : () async {
                        final files = await pickStudioAudioFiles(multiple: false);
                        if (files == null || files.isEmpty || !mounted || !ctx.mounted) return;
                        Navigator.pop(ctx);
                        final res = await _runEdit({'op': 'importIntoTrack', 'trackId': tid, 'files': files});
                        if (res['ok'] == true) _snack('已导入音频到此音轨');
                      },
              ),
              const SizedBox(height: 8),
            ],
            Row(children: [
              Expanded(
                child: _bigAction(
                  icon: Icons.auto_awesome_rounded,
                  label: track['empty'] == true ? '空轨暂无音频' : '单独精修此轨',
                  sub: 'EQ · 修复 · 音高 · 效果',
                  color: StudioColors.amber,
                  onTap: () {
                    Navigator.pop(ctx);
                    _openTrackInSingleEditor(track);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _bigAction(
                  icon: Icons.drive_file_rename_outline_rounded,
                  label: '重命名音轨',
                  sub: '修改轨道名称',
                  color: StudioColors.cyan,
                  onTap: () async {
                    final name = await showRenameDialog(ctx, track['name']?.toString() ?? '音轨', title: '重命名音轨');
                    if (name == null || name.trim().isEmpty) return;
                    final res = await _bridge.updateTrack({'id': _pid, 'trackId': tid, 'name': name.trim()});
                    if (!mounted || !ctx.mounted) return;
                    if (res['ok'] == true) {
                      _c.refresh(() => _adopt(res));
                      Navigator.pop(ctx);
                    } else {
                      _snack(res['error']?.toString() ?? '重命名失败');
                    }
                  },
                ),
              ),
            ]),
            const SizedBox(height: 8),
            _bigAction(
              icon: Icons.equalizer_rounded,
              label: track['fxActive'] == true ? '音轨效果器 / EQ（已启用）' : '音轨效果器 / EQ',
              sub: '多段 EQ · 压缩 · 降噪 · 混响 · 增益',
              color: StudioColors.violet,
              onTap: () async {
                final rawChain = track['chain'];
                final initChain = rawChain is Map ? Map<String, dynamic>.from(rawChain) : null;
                final res = await showStudioEffectSheet(
                  ctx,
                  _bridge,
                  hasSelection: false,
                  stereo: true,
                  initialChain: initChain,
                );
                if (res == null || !mounted || !ctx.mounted) return;
                final chain = res['chain'];
                final up = await _bridge.updateTrack({
                  'id': _pid,
                  'trackId': tid,
                  'chain': chain is Map ? chain : <String, dynamic>{},
                });
                if (!mounted || !ctx.mounted) return;
                if (up['ok'] == true) {
                  _c.refresh(() => _adopt(up));
                  Navigator.pop(ctx);
                  _snack('已应用音轨效果链（实时参与混音与导出，可撤销）');
                } else {
                  _snack(up['error']?.toString() ?? '应用音轨效果失败');
                }
              },
            ),
            const SizedBox(height: 8),
            if (track['fxActive'] == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: StudioButton(
                  label: '清除音轨效果链',
                  icon: Icons.layers_clear_rounded,
                  color: StudioColors.coral,
                  onTap: _busy
                      ? null
                      : () async {
                          final up = await _bridge.updateTrack({'id': _pid, 'trackId': tid, 'chain': <String, dynamic>{}});
                          if (!mounted || !ctx.mounted) return;
                          if (up['ok'] == true) {
                            _c.refresh(() => _adopt(up));
                            Navigator.pop(ctx);
                            _snack('已清除音轨效果链');
                          }
                        },
                ),
              ),
            ParamSlider(label: '音轨增益 Gain', value: gain.clamp(-48.0, 24.0).toDouble(), min: -48, max: 24, decimals: 1, unit: ' dB', accent: StudioColors.cyan, onChanged: (v) => setSheet(() => gain = v)),
            ParamSlider(label: '声像 Pan', value: pan.clamp(-1.0, 1.0).toDouble(), min: -1, max: 1, decimals: 2, hint: 'L -1.0 / C 0 / R +1.0', accent: StudioColors.violet, onChanged: (v) => setSheet(() => pan = v)),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: '应用电平/声像',
                  icon: Icons.check_rounded,
                  primary: true,
                  onTap: _busy
                      ? null
                      : () async {
                          final res = await _bridge.updateTrack({'id': _pid, 'trackId': tid, 'gainDb': gain, 'pan': pan});
                          if (!mounted || !ctx.mounted) return;
                          if (res['ok'] == true) {
                            _c.refresh(() => _adopt(res));
                            setSheet(() {});
                            _snack('已更新音轨电平/声像');
                          } else {
                            _snack(res['error']?.toString() ?? '更新失败');
                          }
                        },
                ),
              ),
            ]),
            const SizedBox(height: 4),
            // ---------------- 空间定位（方位角 + 远近） ----------------
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: StudioColors.panel2,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: spaceOn ? StudioColors.cyan.withValues(alpha: 0.55) : StudioColors.line),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.spatial_audio_off_rounded, size: 16, color: spaceOn ? StudioColors.cyan : StudioColors.soft),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('空间定位 Spatial', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: StudioColors.ink)),
                  ),
                  StudioChip(
                    key: const ValueKey('space-toggle'),
                    label: spaceOn ? '已开启' : '关闭',
                    active: spaceOn,
                    icon: Icons.surround_sound_rounded,
                    onTap: () => setSheet(() => spaceOn = !spaceOn),
                  ),
                ]),
                const SizedBox(height: 6),
                Text(
                  '把这一轨当作一个点声源：左右方位做等功率声像，越远越轻、高频越暗（空气吸收）。开启后替代上面的普通声像 Pan。',
                  style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.45),
                ),
                const SizedBox(height: 8),
                IgnorePointer(
                  ignoring: !spaceOn,
                  child: Opacity(
                    opacity: spaceOn ? 1 : 0.45,
                    child: Column(children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _SpacePad(
                          azimuth: azimuth,
                          distance: distance,
                          onChanged: (az, dist) => setSheet(() {
                            azimuth = az;
                            distance = dist;
                          }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('方位 ${_azLabel(azimuth)} ${azimuth.toStringAsFixed(0)}°', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                            Text('距离 ${distance.toStringAsFixed(2)}（${(distance * 100).toStringAsFixed(0)}%）· 衰减 ${(-18 * distance).toStringAsFixed(1)} dB', style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.4)),
                            const SizedBox(height: 6),
                            Wrap(spacing: 5, runSpacing: 5, children: [
                              _spacePreset('正中', 0, 0.25, () => setSheet(() { azimuth = 0; distance = 0.25; })),
                              _spacePreset('左', -90, 0.35, () => setSheet(() { azimuth = -90; distance = 0.35; })),
                              _spacePreset('右', 90, 0.35, () => setSheet(() { azimuth = 90; distance = 0.35; })),
                              _spacePreset('左后', -135, 0.6, () => setSheet(() { azimuth = -135; distance = 0.6; })),
                              _spacePreset('右后', 135, 0.6, () => setSheet(() { azimuth = 135; distance = 0.6; })),
                              _spacePreset('远', 0, 0.9, () => setSheet(() { azimuth = 0; distance = 0.9; })),
                            ]),
                          ]),
                        ),
                      ]),
                      ParamSlider(
                        label: '方位角 Azimuth',
                        value: azimuth.clamp(-180.0, 180.0).toDouble(),
                        min: -180,
                        max: 180,
                        decimals: 0,
                        unit: '°',
                        hint: '-180 正后 · -90 正左 · 0 正前 · +90 正右',
                        accent: StudioColors.violet,
                        onChanged: (v) => setSheet(() => azimuth = v),
                      ),
                      ParamSlider(
                        label: '距离 Distance',
                        value: distance.toDouble(),
                        min: 0,
                        max: 1,
                        decimals: 2,
                        hint: '0 贴近听者 · 1 最远（约 -18 dB 衰减 + 高频空气吸收）',
                        accent: StudioColors.cyan,
                        onChanged: (v) => setSheet(() => distance = v),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: StudioButton(
                  key: const ValueKey('apply-space-button'),
                  label: '应用空间定位',
                  icon: Icons.spatial_audio_off_rounded,
                  primary: true,
                  onTap: _busy
                      ? null
                      : () async {
                          final res = await _bridge.updateTrack({
                            'id': _pid,
                            'trackId': tid,
                            'spaceOn': spaceOn,
                            'azimuth': azimuth,
                            'distance': distance,
                          });
                          if (!mounted || !ctx.mounted) return;
                          if (res['ok'] == true) {
                            _c.refresh(() => _adopt(res));
                            setSheet(() {});
                            _snack(spaceOn ? '已应用空间定位：${_azLabel(azimuth)} ${azimuth.toStringAsFixed(0)}° · 距离 ${distance.toStringAsFixed(2)}' : '已关闭该轨空间定位（恢复普通声像）');
                          } else {
                            _snack(res['error']?.toString() ?? '更新失败');
                          }
                        },
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: StudioChip(label: '静音 Mute', active: track['mute'] == true, accent: StudioColors.coral, onTap: () => _toggleTrackFlag(track, 'mute'))),
              const SizedBox(width: 6),
              Expanded(child: StudioChip(label: '独奏 Solo', active: track['solo'] == true, accent: StudioColors.amber, onTap: () => _toggleTrackFlag(track, 'solo'))),
            ]),
            const SizedBox(height: 6),
            StudioButton(
              label: '一键降噪（整轨）',
              icon: Icons.noise_control_off_rounded,
              color: StudioColors.green,
              onTap: _busy ? null : () => _oneTapDenoiseTrack(track),
            ),
            const SizedBox(height: 6),
            StudioButton(
              label: '人声 / 伴奏分离（整轨）',
              icon: Icons.record_voice_over_rounded,
              color: StudioColors.teal,
              onTap: _busy ? null : () => _vocalSepTrack(track),
            ),
            const SizedBox(height: 8),
            Text('提示：音轨的增益/声像会参与混音与多声道导出；单轨精修会把处理后的 PCM 写回本轨，原多轨工程可撤销。',
                style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.5)),
            const SizedBox(height: 10),
            StudioButton(
              label: '删除此音轨',
              icon: Icons.delete_outline_rounded,
              color: StudioColors.coral,
              onTap: _tracks.length <= 1 || _busy
                  ? null
                  : () async {
                      final ok = await showConfirmDialog(ctx, title: '删除音轨', message: '将删除「${track['name'] ?? ''}」及其全部片段；多轨工程至少保留 1 条音轨。可用撤销恢复。', confirmText: '删除', danger: true);
                      if (!ok || !mounted || !ctx.mounted) return;
                      final res = await _bridge.removeTrack(_pid, tid);
                      if (!mounted || !ctx.mounted) return;
                      if (res['ok'] == true) {
                        _c.refresh(() => _adopt(res));
                        Navigator.pop(ctx);
                        _snack('已删除音轨');
                      } else {
                        _snack(res['error']?.toString() ?? '删除失败');
                      }
                    },
            ),
          ],
        );
      }),
    );
  }

  Widget _bigAction({Key? key, required IconData icon, required String label, required String sub, required Color color, required VoidCallback onTap}) {
    return Material(
      key: key,
      color: StudioColors.panel,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _busy ? null : onTap,
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withValues(alpha: 0.4))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink)),
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(fontSize: 10, color: StudioColors.muted)),
          ]),
        ),
      ),
    );
  }

  Future<void> _openTrackInSingleEditor(Map<String, dynamic> track) async {
    final tid = track['id']?.toString() ?? '';
    final single = await _bridge.createSingleFromTrack(_pid, tid);
    if (!mounted) return;
    if (single['ok'] != true) {
      _snack(single['error']?.toString() ?? '无法创建单轨编辑工程');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StudioEditorScreen(bridge: _bridge, initialProject: single, fromEntry: false),
    ));
    await _reloadProject();
  }

  Future<void> _openClipSheet() async {
    final clip = _clipById(_selectedClipId);
    if (clip == null) {
      _snack('请先点选一个片段');
      return;
    }
    final track = _trackByClipId(_selectedClipId)!;
    final cid = clip['id']?.toString() ?? '';
    double gain = dblOf(clip['gainDb']);
    double fadeIn = dblOf(clip['fadeInSec']);
    double fadeOut = dblOf(clip['fadeOutSec']);
    final dur = dblOf(clip['durationSec']);
    final maxFade = math.max(0.0, dur * 0.5);
    await showStudioSheet<void>(
      context,
      title: '片段 · ${track['name'] ?? ''}',
      subtitle: '${studioFmtTime(dblOf(clip['timelineStartSec']))} → ${studioFmtTime(dblOf(clip['endSec']))} · 源区间 ${studioFmtTime(dblOf(clip['srcStartSec']), ms: false)} → ${studioFmtTime(dblOf(clip['srcEndSec']), ms: false)}',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          shrinkWrap: true,
          children: [
            Wrap(spacing: 7, runSpacing: 7, children: [
              StudioChip(
                label: '在播放头分割',
                icon: Icons.content_cut_rounded,
                accent: StudioColors.cyan,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'splitClip', 'trackId': track['id'], 'atSec': _playhead});
                  if (res['ok'] == true) _snack('已在播放头分割片段');
                },
              ),
              StudioChip(
                label: '移到播放头',
                icon: Icons.align_horizontal_left_rounded,
                accent: StudioColors.cyan,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'moveClip', 'trackId': track['id'], 'clipId': cid, 'timelineStartSec': _snapTime(_playhead)});
                  if (res['ok'] == true) _snack('片段已移到播放头');
                },
              ),
              StudioChip(
                label: '左边缘裁到播放头',
                accent: StudioColors.amber,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'trimClip', 'trackId': track['id'], 'clipId': cid, 'edge': 'left', 'timeSec': _playhead});
                  if (res['ok'] == true) _snack('已裁切左边缘到播放头');
                },
              ),
              StudioChip(
                label: '右边缘裁到播放头',
                accent: StudioColors.amber,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'trimClip', 'trackId': track['id'], 'clipId': cid, 'edge': 'right', 'timeSec': _playhead});
                  if (res['ok'] == true) _snack('已裁切右边缘到播放头');
                },
              ),
              StudioChip(
                label: '复制片段',
                icon: Icons.copy_rounded,
                accent: StudioColors.green,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'duplicateClip', 'trackId': track['id'], 'clipId': cid, 'timelineStartSec': _snapTime(dblOf(clip['endSec']))});
                  if (res['ok'] == true) _snack('已复制片段到原片段末尾');
                },
              ),
              if (_tracks.length > 1)
                StudioChip(
                  label: '复制到下一轨',
                  icon: Icons.arrow_downward_rounded,
                  accent: StudioColors.violet,
                  onTap: () async {
                    final idx = _tracks.indexWhere((e) => e['id'] == track['id']);
                    final target = _tracks[(idx + 1) % _tracks.length];
                    Navigator.pop(ctx);
                    final res = await _runEdit({
                      'op': 'duplicateClip',
                      'trackId': track['id'],
                      'clipId': cid,
                      'targetTrackId': target['id'],
                      'timelineStartSec': dblOf(clip['timelineStartSec']),
                    });
                    if (res['ok'] == true) _snack('已复制片段到「${target['name'] ?? '下一轨'}」');
                  },
                ),
              if (_tracks.length > 1)
                StudioChip(
                  label: '复制到上一轨',
                  icon: Icons.arrow_upward_rounded,
                  accent: StudioColors.violet,
                  onTap: () async {
                    final idx = _tracks.indexWhere((e) => e['id'] == track['id']);
                    final target = _tracks[(idx - 1 + _tracks.length) % _tracks.length];
                    Navigator.pop(ctx);
                    final res = await _runEdit({
                      'op': 'duplicateClip',
                      'trackId': track['id'],
                      'clipId': cid,
                      'targetTrackId': target['id'],
                      'timelineStartSec': dblOf(clip['timelineStartSec']),
                    });
                    if (res['ok'] == true) _snack('已复制片段到「${target['name'] ?? '上一轨'}」');
                  },
                ),
              if (_tracks.length > 1)
                StudioChip(
                  label: '移动到下一轨',
                  icon: Icons.swap_vert_rounded,
                  accent: StudioColors.cyan,
                  onTap: () async {
                    final idx = _tracks.indexWhere((e) => e['id'] == track['id']);
                    final target = _tracks[(idx + 1) % _tracks.length];
                    final start0 = dblOf(clip['timelineStartSec']);
                    final dur0 = dblOf(clip['endSec'], start0 + dblOf(clip['durationSec'])) - start0;
                    final dest = _resolveNoOverlapStart(target['id']?.toString() ?? '', start0, dur0, cid);
                    Navigator.pop(ctx);
                    final res = await _runEdit({
                      'op': 'moveClip',
                      'trackId': track['id'],
                      'clipId': cid,
                      'targetTrackId': target['id'],
                      'timelineStartSec': dest,
                    });
                    if (res['ok'] == true) {
                      _snack('已移动到「${target['name'] ?? '下一轨'}」${(dest - start0).abs() > 0.01 ? '（自动避让到空白处）' : ''}');
                    }
                  },
                ),
              if (_tracks.length > 1)
                StudioChip(
                  label: '移动到上一轨',
                  icon: Icons.swap_vert_rounded,
                  accent: StudioColors.cyan,
                  onTap: () async {
                    final idx = _tracks.indexWhere((e) => e['id'] == track['id']);
                    final target = _tracks[(idx - 1 + _tracks.length) % _tracks.length];
                    final start0 = dblOf(clip['timelineStartSec']);
                    final dur0 = dblOf(clip['endSec'], start0 + dblOf(clip['durationSec'])) - start0;
                    final dest = _resolveNoOverlapStart(target['id']?.toString() ?? '', start0, dur0, cid);
                    Navigator.pop(ctx);
                    final res = await _runEdit({
                      'op': 'moveClip',
                      'trackId': track['id'],
                      'clipId': cid,
                      'targetTrackId': target['id'],
                      'timelineStartSec': dest,
                    });
                    if (res['ok'] == true) {
                      _snack('已移动到「${target['name'] ?? '上一轨'}」${(dest - start0).abs() > 0.01 ? '（自动避让到空白处）' : ''}');
                    }
                  },
                ),
              StudioChip(
                label: '删除片段',
                icon: Icons.delete_outline_rounded,
                accent: StudioColors.coral,
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await _runEdit({'op': 'deleteClip', 'trackId': track['id'], 'clipId': cid});
                  if (res['ok'] == true) _snack('已删除片段（可撤销）');
                },
              ),
            ]),
            const SizedBox(height: 10),
            ParamSlider(label: '片段增益 Clip Gain', value: gain.clamp(-48.0, 24.0).toDouble(), min: -48, max: 24, decimals: 1, unit: ' dB', accent: StudioColors.cyan, onChanged: (v) => setSheet(() => gain = v)),
            ParamSlider(label: '淡入 Fade In', value: fadeIn.clamp(0.0, maxFade).toDouble(), min: 0, max: math.max(0.01, maxFade), decimals: 2, unit: ' s', accent: StudioColors.green, onChanged: (v) => setSheet(() => fadeIn = v)),
            ParamSlider(label: '淡出 Fade Out', value: fadeOut.clamp(0.0, maxFade).toDouble(), min: 0, max: math.max(0.01, maxFade), decimals: 2, unit: ' s', accent: StudioColors.green, onChanged: (v) => setSheet(() => fadeOut = v)),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: '应用增益与淡变',
                  icon: Icons.check_rounded,
                  primary: true,
                  onTap: _busy
                      ? null
                      : () async {
                          Navigator.pop(ctx);
                          final res = await _runEdit({'op': 'updateClip', 'trackId': track['id'], 'clipId': cid, 'gainDb': gain, 'fadeInSec': fadeIn, 'fadeOutSec': fadeOut});
                          if (res['ok'] == true) _snack('已更新片段增益/淡变');
                        },
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Text('操作提示：在时间线上拖动片段可移动；拖动片段左右边缘可无损裁切源素材；双指捏合缩放时间轴；拖动刻度尺平移；选中片段后使用“在播放头分割”。',
                style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.5)),
          ],
        );
      }),
    );
  }

  Future<void> _addTracksMenu() async {
    await showStudioSheet<void>(
      context,
      title: '添加音轨',
      subtitle: '「+ 音轨」不只是导入：可以先建空轨，再把片段拖入/换轨/复制进去',
      child: Builder(builder: (ctx) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
          shrinkWrap: true,
          children: [
            _bigAction(
              icon: Icons.add_road_rounded,
              label: '新建空音轨',
              sub: '创建一条没有音频的空白轨道（可拖动/换轨/复制片段进去）',
              color: StudioColors.cyan,
              onTap: () async {
                Navigator.pop(ctx);
                final res = await _runEdit({'op': 'addEmptyTrack'});
                if (res['ok'] == true) _snack('已新建空音轨');
              },
            ),
            const SizedBox(height: 8),
            _bigAction(
              icon: Icons.audio_file_rounded,
              label: '导入音频为新音轨',
              sub: '从设备/录音库选择音频，每首歌生成一条独立轨道',
              color: StudioColors.green,
              onTap: () {
                Navigator.pop(ctx);
                _addTracks();
              },
            ),
            const SizedBox(height: 8),
            _bigAction(
              icon: Icons.library_books_rounded,
              key: const ValueKey('mt_import_project'),
              label: '从工程导入',
              sub: '可直接选单轨 / 多轨 / 编曲工程，把工程里的音轨作为新音轨加入当前多轨',
              color: StudioColors.violet,
              onTap: () {
                Navigator.pop(ctx);
                _pickProjectForTracks();
              },
            ),
          ],
        );
      }),
    );
  }

  /// 多轨「+ 音轨」→ 从工程导入：统一选择单轨 / 多轨 / 编曲工程。
  Future<void> _pickProjectForTracks() async {
    if (_busy) return;
    final currentFolder = _project['folder']?.toString() ?? '';
    final picked = await pickProjectForImport(
      context,
      bridge: _bridge,
      excludeFolder: currentFolder,
      title: '从工程导入',
      subtitle: '可直接选单轨 / 多轨 / 编曲工程，把音轨加入当前多轨；不会修改原工程',
    );
    if (!mounted || picked == null) return;
    final choice = await pickImportChoice(context, _bridge, picked, targetMode: 'multi_append');
    if (!mounted || choice == null) return;
    _c.refresh(() => _busy = true);
    await _stopPlayback();
    try {
      final Map<String, dynamic> res;
      int count;
      if (picked.isComposer) {
        final files = await renderComposerImportFiles(
          picked,
          trackId: choice.allTracks ? null : choice.trackId,
          fullMix: false,
        );
        if (files.isEmpty) throw Exception('该编曲工程没有可渲染的音轨');
        count = files.length;
        res = await _bridge.addTracks(_pid, files);
      } else {
        count = choice.importCount;
        res = await _bridge.addProjectTracks(
          _pid,
          picked.folder,
          trackId: choice.allTracks ? null : choice.trackId,
        );
      }
      if (!mounted) return;
      _c.refresh(() {
        _busy = false;
        if (res['ok'] == true) _adopt(res);
      });
      if (res['ok'] == true) {
        _snack('已从${picked.kindLabel}「${picked.name}」导入 $count 条音轨');
      } else {
        _snack(res['error']?.toString() ?? '导入工程失败');
      }
    } catch (e) {
      if (mounted) _c.refresh(() => _busy = false);
      _snack(friendlyError(e, fallback: '导入工程失败'));
    }
  }

  Future<void> _openSelectedTrackFx() async {
    if (_tracks.isEmpty) {
      _snack('还没有音轨');
      return;
    }
    final track = _tracks.firstWhere(
      (t) => t['id']?.toString() == _selectedTrackId,
      orElse: () => _tracks.first,
    );
    _c.refresh(() => _selectedTrackId = track['id']?.toString());
    await _openTrackSheet(track);
  }

  Future<void> _addTracks() async {
    try {
      final files = await pickStudioAudioFiles(multiple: true);
      if (files == null || files.isEmpty) return;
      if (!mounted) return;
      _c.refresh(() => _busy = true);
      await _stopPlayback();
      final res = await _bridge.addTracks(_pid, files);
      if (!mounted) return;
      _c.refresh(() => _busy = false);
      if (res['ok'] == true) {
        _c.refresh(() => _adopt(res));
        _snack('已添加 ${files.length} 条音轨');
      } else {
        _snack(res['error']?.toString() ?? '添加音轨失败');
      }
    } catch (e) {
      if (mounted) _c.refresh(() => _busy = false);
      _snack(friendlyError(e, fallback: '添加音轨失败'));
    }
  }

  // -------------------------------------------------------------------------
  // 界面
  // -------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final rateTxt = _rate % 1000 == 0 ? '${_rate ~/ 1000}' : (_rate / 1000).toStringAsFixed(1);
        final title = _project['name']?.toString() ?? '多轨工程';
        final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
        return StudioWorkbenchScaffold(
          topBar: landscape
              ? null
              : StudioTopBar(
                  title: title,
                  subtitle: '多轨 · ${_tracks.length} 轨 · $rateTxt kHz · ${_busy ? '处理中…' : (_previewBusy ? '渲染试听…' : '自动保存 r$_revision')}',
                  actions: [
                    if (_busy || _previewBusy)
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.violet))),
                    StudioIcon(icon: Icons.undo_rounded, tooltip: tr('撤销'), onTap: _busy ? null : _undo),
                    StudioIcon(icon: Icons.redo_rounded, tooltip: tr('重做'), onTap: _busy ? null : _redo),
                    StudioIcon(icon: Icons.ios_share_rounded, tooltip: tr('导出'), onTap: _busy ? null : _openExportSheet),
                  ],
                ),
          body: landscape
              ? Column(children: [
                  _landscapeTopBar(title, rateTxt),
                  Expanded(child: _timelineArea()),
                  _overviewBar(compact: true),
                  _timelineToolbar(compact: true),
                  _bottomTools(compact: true),
                ])
              : Column(children: [
                  _transportBar(),
                  _timelineToolbar(),
                  Expanded(child: _timelineArea()),
                  _overviewBar(),
                  _statusRibbon(),
                  _bottomTools(),
                ]),
        );
      },
    );
  }

  /// 横屏紧凑顶栏：标题/状态 + 时间 + 播放/循环 + 撤销重做导出，一行动作替代旧右侧栏。
  Widget _landscapeTopBar(String title, String rateTxt) {
    final clip = _clipById(_selectedClipId);
    final status = clip != null
        ? '已选片段 ${studioFmtTime(dblOf(clip['timelineStartSec']))} → ${studioFmtTime(dblOf(clip['endSec']))}'
        : '${_tracks.length} 轨 · $rateTxt kHz';
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 2, 8, 2),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        StudioIcon(icon: Icons.arrow_back_ios_new_rounded, compact: true, size: 15, tooltip: tr('返回'), onTap: () => Navigator.of(context).pop()),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: StudioColors.ink)),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.6, color: clip != null ? StudioColors.amber : StudioColors.muted, fontFeatures: const [FontFeature.tabularFigures()])),
        ),
        Text(
          '${studioFmtTime(_playhead)} / ${studioFmtTime(_duration, ms: false)}',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: StudioColors.ink, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        const SizedBox(width: 2),
        StudioIcon(
          icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          compact: true,
          size: 21,
          color: StudioColors.onAccent,
          active: true,
          tooltip: _playing ? '暂停' : (_paused ? '继续' : '播放混音'),
          onTap: _busy ? null : _togglePlay,
        ),
        StudioIcon(icon: Icons.stop_rounded, compact: true, size: 19, tooltip: tr('停止'), onTap: _playing || _paused ? _stopPlayback : null),
        StudioIcon(icon: Icons.repeat_rounded, compact: true, size: 17, active: _loop, tooltip: tr('循环试听整段混音'), onTap: _busy ? null : _toggleLoop),
        StudioIcon(icon: Icons.skip_previous_rounded, compact: true, size: 17, tooltip: tr('回到开头'), onTap: () => _seekTo(0)),
        if (_busy || _previewBusy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.violet)),
          ),
        StudioIcon(icon: Icons.undo_rounded, compact: true, size: 18, tooltip: tr('撤销'), onTap: _busy ? null : _undo),
        StudioIcon(icon: Icons.redo_rounded, compact: true, size: 18, tooltip: tr('重做'), onTap: _busy ? null : _redo),
        StudioIcon(icon: Icons.ios_share_rounded, compact: true, size: 18, tooltip: tr('导出'), onTap: _busy ? null : _openExportSheet),
      ]),
    );
  }

  Widget _overviewBar({bool compact = false}) {
    final lanes = <OverviewTrackLane>[];
    for (var i = 0; i < _tracks.length; i++) {
      final t = _tracks[i];
      final clips = <OverviewClip>[];
      for (final c in _clipList(t)) {
        var p = peakListOf(c);
        if (p.isEmpty) {
          final raw = c['wave'];
          if (raw is List && raw.length >= 4) {
            p = <double>[
              for (var k = 0; k + 1 < raw.length; k += 2) math.max(dblOf(raw[k]).abs(), dblOf(raw[k + 1]).abs()),
            ];
          }
        }
        clips.add(OverviewClip(
          startSec: dblOf(c['timelineStartSec']),
          endSec: dblOf(c['endSec'], dblOf(c['timelineStartSec']) + dblOf(c['durationSec'])),
          peaks: p,
        ));
      }
      lanes.add(OverviewTrackLane(color: _trackColor(i), clips: clips));
    }
    final avail = math.max(80.0, _stageW - _leftW);
    final visDur = (avail / _pxPerSec).clamp(0.01, math.max(0.01, _duration)).toDouble();
    final maxS = math.max(0.0, _duration - visDur);
    return StudioOverviewStrip(
      height: compact ? 34 : 40,
      duration: _duration,
      scrollSec: _scrollSec.clamp(0.0, maxS).toDouble(),
      visibleDur: visDur,
      playhead: _playhead,
      tracks: lanes,
      accent: StudioColors.violet,
      onViewStart: _onOverviewViewStart,
      onViewportChanged: _onOverviewViewport,
      onFit: _fitView,
    );
  }

  Widget _timelineArea() {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return Padding(
      padding: landscape ? const EdgeInsets.fromLTRB(8, 2, 8, 2) : const EdgeInsets.fromLTRB(10, 5, 10, 4),
      child: Container(
        decoration: BoxDecoration(color: StudioColors.bg, borderRadius: BorderRadius.circular(16), border: Border.all(color: StudioColors.line)),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (context, c) {
          final widthChanged = (c.maxWidth - _stageW).abs() > 0.5;
          _stageW = c.maxWidth;
          _stageH = c.maxHeight;
          if (!_fitted && _stageW > 120) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_fitted) _fitView();
            });
          } else if (widthChanged) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _scheduleClipWaves(immediate: true);
            });
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _onTapUp,
            onLongPressStart: _onLongPressStart,
            onDoubleTap: _fitView,
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            child: CustomPaint(
              painter: _MultiPainter(
                tracks: _tracks,
                clipWaves: _clipWaves,
                clipWaveScale: _clipWaveScale,
                duration: _duration,
                pxPerSec: _pxPerSec,
                scrollSec: _scrollSec,
                scrollY: _scrollY,
                playhead: _playhead,
                selectedTrackId: _selectedTrackId,
                selectedClipId: _selectedClipId,
                dragClipId: _dragClipId,
                dragPreviewStart: _dragPreviewStart,
                dragPreviewEnd: _dragPreviewEnd,
                dragPreviewTrackId: _dragPreviewTrackId,
                dragShiftSec: (_gMode == 'move' && _dragClipId != null) ? (_dragPreviewStart - _dragOrigStart) : 0.0,
                leftW: _leftW,
                rulerH: _rulerH,
                rowH: _rowH,
              ),
              child: const SizedBox.expand(),
            ),
          );
        }),
      ),
    );
  }

  Widget _transportBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 2),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(children: [
                Text(studioFmtTime(_playhead), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: StudioColors.ink, fontFeatures: [FontFeature.tabularFigures()])),
                Text(' / ${studioFmtTime(_duration, ms: false)}', style: TextStyle(fontSize: 11, color: StudioColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
              ]),
            ),
            Text(_playing ? '播放中（混音试听）' : (_paused ? '已暂停 · 点播放继续' : '混音试听：静音/独奏/增益/声像/片段编排实时生效'),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: StudioColors.muted)),
          ]),
        ),
        StudioIcon(
          icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 26,
          color: StudioColors.onAccent,
          active: true,
          tooltip: _playing ? '暂停' : (_paused ? '继续' : '播放混音'),
          onTap: _busy ? null : _togglePlay,
        ),
        StudioIcon(icon: Icons.stop_rounded, tooltip: tr('停止'), onTap: _playing || _paused ? _stopPlayback : null),
        StudioIcon(icon: Icons.skip_previous_rounded, tooltip: tr('回到开头'), onTap: () => _seekTo(0)),
        StudioIcon(icon: Icons.repeat_rounded, tooltip: _loop ? '循环试听：开（整段混音）' : '循环试听：关', active: _loop, size: 19, onTap: _busy ? null : _toggleLoop),
      ]),
    );
  }

  Future<void> _openClipWaveScaleSheet() async {
    await showStudioSheet<void>(
      context,
      title: '片段波形高度',
      subtitle: '仅调整显示高度，不改变音频数值；1.0× 按可见区自动填满不截断；也可在时间线上双指上下张合快速拉伸',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ParamSlider(
              label: '波形显示高度（仅显示）',
              value: _clipWaveScale.clamp(0.25, 6.0).toDouble(),
              min: 0.25,
              max: 6.0,
              decimals: 2,
              unit: '×',
              hint: '1.00× = 按当前可见区峰值自动填满片段高度',
              accent: StudioColors.cyan,
              onChanged: (v) => _c.refresh(() => _clipWaveScale = v),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: StudioChip(label: '自动 1.0×', active: (_clipWaveScale - 1.0).abs() < 0.01, accent: StudioColors.green, onTap: () => _c.refresh(() => _clipWaveScale = 1.0))),
              const SizedBox(width: 8),
              Expanded(child: StudioChip(label: '2.0×', active: (_clipWaveScale - 2.0).abs() < 0.01, accent: StudioColors.amber, onTap: () => _c.refresh(() => _clipWaveScale = 2.0))),
            ]),
          ]),
        );
      }),
    );
  }

  Widget _timelineToolbar({bool compact = false}) {
    final chipList = <Widget>[
      StudioChip(label: '吸附', icon: Icons.grid_4x4_rounded, active: _snap, accent: StudioColors.green, onTap: () => _c.refresh(() => _snap = !_snap)),
      StudioChip(label: '边缘吸附', icon: Icons.align_horizontal_center_rounded, active: _edgeSnap, accent: StudioColors.green, onTap: () => _c.refresh(() => _edgeSnap = !_edgeSnap)),
      StudioChip(
        label: '选择',
        icon: Icons.touch_app_rounded,
        active: !_handTool && !_bladeTool,
        accent: StudioColors.cyan,
        onTap: () => _c.refresh(() {
          _handTool = false;
          _bladeTool = false;
        }),
      ),
      StudioChip(
        label: '刀片',
        icon: Icons.content_cut_rounded,
        active: _bladeTool,
        accent: StudioColors.amber,
        onTap: () => _c.refresh(() {
          _bladeTool = !_bladeTool;
          _handTool = false;
        }),
      ),
      StudioChip(
        label: '平移',
        icon: Icons.pan_tool_alt_rounded,
        active: _handTool,
        accent: StudioColors.violet,
        onTap: () => _c.refresh(() {
          _handTool = !_handTool;
          _bladeTool = false;
        }),
      ),
      StudioChip(
        label: '轨高 ${_rowH.round()}',
        icon: Icons.height_rounded,
        accent: StudioColors.violet,
        onTap: _toggleRowHeight,
      ),
    ];
    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (var i = 0; i < chipList.length; i++) ...[if (i > 0) const SizedBox(width: 5), chipList[i]],
      ]),
    );
    final wrapChips = Wrap(spacing: 5, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: chipList);
    final amp = StudioWaveAmpBar(
      value: _clipWaveScale,
      min: 0.25,
      max: 6.0,
      accent: StudioColors.cyan,
      compact: compact,
      onChanged: (v) => _c.refresh(() => _clipWaveScale = v),
      onReset: () => _c.refresh(() => _clipWaveScale = 1.0),
      onOpenSheet: _openClipWaveScaleSheet,
    );
    final icons = <Widget>[
      StudioIcon(
        icon: Icons.sync_rounded,
        active: _autoFollow,
        compact: compact,
        size: 18,
        tooltip: _autoFollow ? '自动跟随播放：开（播放时翻页跟随）' : '自动跟随播放：关',
        onTap: () => _c.refresh(() => _autoFollow = !_autoFollow),
      ),
      StudioIcon(icon: Icons.zoom_out_rounded, compact: compact, size: 18, tooltip: tr('缩小'), onTap: () => _zoomBy(0.72)),
      StudioIcon(icon: Icons.zoom_in_rounded, compact: compact, size: 18, tooltip: tr('放大'), onTap: () => _zoomBy(1.38)),
      StudioIcon(icon: Icons.fit_screen_rounded, compact: compact, size: 18, tooltip: tr('适配全览'), onTap: _fitView),
    ];
    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 3, 6, 2),
        child: Row(children: [
          Expanded(child: chips),
          const SizedBox(width: 6),
          SizedBox(width: 180, child: amp),
          ...icons,
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Column(children: [
        wrapChips,
        const SizedBox(height: 5),
        Row(children: [
          Expanded(child: amp),
          ...icons,
        ]),
      ]),
    );
  }

  Widget _statusRibbon() {
    final clip = _clipById(_selectedClipId);
    final trackName = _trackByClipId(_selectedClipId)?['name']?.toString() ?? '';
    String msg;
    if (clip != null) {
      msg = '已选片段「$trackName」${studioFmtTime(dblOf(clip['timelineStartSec']))} → ${studioFmtTime(dblOf(clip['endSec']))} · 增益 ${dblOf(clip['gainDb']).toStringAsFixed(1)} dB';
    } else if (_gMode == 'move') {
      msg = '移动片段：${studioFmtTime(_dragPreviewStart)} → ${studioFmtTime(_dragPreviewEnd)}${_dragPreviewTrackId != null && _dragPreviewTrackId != _dragTrackId ? ' → ${_tracks.firstWhere((e) => e['id']?.toString() == _dragPreviewTrackId, orElse: () => <String, dynamic>{})['name'] ?? '另一轨'}' : ''}';
    } else if (_gMode == 'trimL' || _gMode == 'trimR') {
      msg = '无损裁切片段：${studioFmtTime(_dragPreviewStart)} → ${studioFmtTime(_dragPreviewEnd)}';
    } else {
      msg = '双指横向缩放时间 / 上下张合拉伸波高（仅显示）· 拖空白平移 · 拖片段移动/换轨 · 拖边缘裁切 · 长按音轨单独处理';
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Icon(Icons.info_outline_rounded, size: 13, color: clip != null ? StudioColors.amber : StudioColors.muted),
        const SizedBox(width: 5),
        Expanded(child: Text(msg, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: clip != null ? StudioColors.amber : StudioColors.soft, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]),
    );
  }

  Widget _bottomTools({bool compact = false}) {
    return Container(
      padding: compact
          ? EdgeInsets.fromLTRB(8, 2, 8, 4 + MediaQuery.of(context).padding.bottom * 0.15)
          : EdgeInsets.fromLTRB(10, 6, 10, 8 + MediaQuery.of(context).padding.bottom * 0.4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          _toolBtn('+ 音轨', Icons.add_rounded, _addTracksMenu, StudioColors.green, compact: compact),
          _toolBtn('片段', Icons.crop_free_rounded, _openClipSheet, StudioColors.amber, compact: compact),
          _toolBtn('刀片', Icons.content_cut_rounded, () => _c.refresh(() {
            _bladeTool = !_bladeTool;
            _handTool = false;
          }), StudioColors.coral, compact: compact),
          _toolBtn('混音台', Icons.tune_rounded, _openMixerSheet, StudioColors.violet, compact: compact),
          _toolBtn('总线·侧链', Icons.hub_outlined, _openRoutingSheet, StudioColors.teal, compact: compact),
          _toolBtn('效果器', Icons.equalizer_rounded, _openSelectedTrackFx, StudioColors.violet, compact: compact),
          _toolBtn('播放头分割', Icons.content_cut_rounded, _splitAtPlayhead, StudioColors.cyan, compact: compact),
          _toolBtn('音轨', Icons.layers_rounded, _openTracksOverview, StudioColors.amber, compact: compact),
          _toolBtn('导出', Icons.file_download_outlined, _openExportSheet, StudioColors.coral, compact: compact),
        ]),
      ),
    );
  }

  Widget _toolBtn(String label, IconData icon, VoidCallback? onTap, Color accent, {bool compact = false}) {
    return Padding(
      padding: EdgeInsets.only(right: compact ? 5 : 7),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _busy ? null : onTap,
          child: Container(
            padding: compact ? const EdgeInsets.symmetric(horizontal: 9, vertical: 6) : const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(color: accent.withValues(alpha: 0.11), borderRadius: BorderRadius.circular(12), border: Border.all(color: accent.withValues(alpha: 0.35))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: compact ? 14 : 16, color: accent),
              SizedBox(width: compact ? 4 : 5),
              Text(label, style: TextStyle(fontSize: compact ? 11 : 12, fontWeight: FontWeight.w700, color: accent)),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _splitAtPlayhead() async {
    for (final t in _tracks) {
      for (final c in _clipList(t)) {
        final s = dblOf(c['timelineStartSec']);
        final e = dblOf(c['endSec']);
        if (_playhead > s + 0.02 && _playhead < e - 0.02) {
          _c.refresh(() => _selectedTrackId = t['id']?.toString());
          final res = await _runEdit({'op': 'splitClip', 'trackId': t['id'], 'atSec': _playhead});
          if (res['ok'] == true) _snack('已在播放头分割「${t['name']}」的片段');
          return;
        }
      }
    }
    _snack('播放头不在任何片段内部（距边缘需超过 0.02 秒）');
  }

  Future<void> _openTracksOverview() async {
    await showStudioSheet<void>(
      context,
      title: '音轨列表',
      subtitle: '点击选择音轨，长按/点按钮进入单独处理',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        shrinkWrap: true,
        children: [
          for (final t in _tracks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: StudioColors.panel,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    _c.refresh(() {
                      _selectedTrackId = t['id']?.toString();
                      _selectedClipId = null;
                    });
                    Navigator.pop(context);
                  },
                  onLongPress: () {
                    Navigator.pop(context);
                    _openTrackSheet(t);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(11),
                    child: Row(children: [
                      Container(width: 4, height: 34, decoration: BoxDecoration(color: _trackColor(_tracks.indexOf(t)), borderRadius: BorderRadius.circular(3))),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(t['name']?.toString() ?? '', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                          const SizedBox(height: 2),
                          Text('${_clipList(t).length} 个片段 · 增益 ${dblOf(t['gainDb']).toStringAsFixed(1)} dB${t['spaceOn'] == true ? ' · 空间 ${_azLabel(dblOf(t['azimuth']))} ${dblOf(t['azimuth']).toStringAsFixed(0)}°/距 ${dblOf(t['distance']).toStringAsFixed(2)}' : ' · 声像 ${dblOf(t['pan']).toStringAsFixed(2)}'}${t['mute'] == true ? ' · 静音' : ''}${t['solo'] == true ? ' · 独奏' : ''}',
                              style: TextStyle(fontSize: 10, color: StudioColors.muted)),
                        ]),
                      ),
                      StudioChip(label: '精修', accent: StudioColors.amber, onTap: () {
                        Navigator.pop(context);
                        _openTrackInSingleEditor(t);
                      }),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, size: 18, color: StudioColors.muted),
                    ]),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: StudioButton(label: '添加音轨 / 导入（音频或工程）', icon: Icons.add_rounded, onTap: () {
              Navigator.pop(context);
              _addTracksMenu();
            })),
          ]),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 导出（多轨：混音 / 分轨 / 多声道）
  // -------------------------------------------------------------------------
  Future<void> _openMixerSheet() async {
    if (_tracks.isEmpty) {
      _snack('还没有音轨');
      return;
    }
    final gains = <String, double>{};
    final pans = <String, double>{};
    final mutes = <String, bool>{};
    final solos = <String, bool>{};
    for (final t in _tracks) {
      final tid = t['id']?.toString() ?? '';
      gains[tid] = dblOf(t['gainDb']);
      pans[tid] = dblOf(t['pan']);
      mutes[tid] = t['mute'] == true;
      solos[tid] = t['solo'] == true;
    }
    await showStudioSheet<void>(
      context,
      title: '混音台',
      subtitle: '逐轨增益/声像/静音/独奏，实时参与混音试听与导出',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
          shrinkWrap: true,
          children: [
            for (var i = 0; i < _tracks.length; i++) ...[
              Builder(builder: (_) {
                final t = _tracks[i];
                final tid = t['id']?.toString() ?? '';
                final empty = t['empty'] == true;
                final peak = dblOf(t['peakDb'], -120);
                final pct = ((peak + 60) / 60).clamp(0.0, 1.0);
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(width: 4, height: 16, decoration: BoxDecoration(color: _trackColor(i), borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 7),
                      Expanded(child: Text('${t['name'] ?? '音轨'}${empty ? ' · 空轨' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink))),
                      Text('${peak.toStringAsFixed(1)} dBFS', style: TextStyle(fontSize: 10, color: StudioColors.muted)),
                    ]),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(100),
                      child: LinearProgressIndicator(value: empty ? 0 : pct, minHeight: 5, backgroundColor: StudioColors.panel3, color: peak > -1 ? StudioColors.coral : StudioColors.green),
                    ),
                    const SizedBox(height: 4),
                    ParamSlider(label: '增益 Gain', value: gains[tid]!.clamp(-48.0, 24.0).toDouble(), min: -48, max: 24, decimals: 1, unit: ' dB', accent: StudioColors.cyan, onChanged: (v) => setSheet(() => gains[tid] = v)),
                    ParamSlider(label: '声像 Pan', value: pans[tid]!.clamp(-1.0, 1.0).toDouble(), min: -1, max: 1, decimals: 2, accent: StudioColors.violet, onChanged: (v) => setSheet(() => pans[tid] = v)),
                    Row(children: [
                      Expanded(child: StudioChip(label: '静音 Mute', active: mutes[tid] == true, accent: StudioColors.coral, onTap: () => setSheet(() => mutes[tid] = !(mutes[tid] == true)))),
                      const SizedBox(width: 6),
                      Expanded(child: StudioChip(label: '独奏 Solo', active: solos[tid] == true, accent: StudioColors.amber, onTap: () => setSheet(() => solos[tid] = !(solos[tid] == true)))),
                    ]),
                  ]),
                );
              }),
            ],
            const SizedBox(height: 4),
            StudioButton(
              label: '自动混音（按角色平衡增益/声像）',
              icon: Icons.auto_awesome_rounded,
              onTap: _busy
                  ? null
                  : () async {
                      final res = await _bridge.autoMix(_pid);
                      if (!mounted) return;
                      if (res['ok'] == true) {
                        final rows = res['tracks'];
                        if (rows is List && rows.isNotEmpty) {
                          setSheet(() {
                            for (final r in rows) {
                              if (r is Map) {
                                final tid = r['id']?.toString() ?? '';
                                if (gains.containsKey(tid)) {
                                  gains[tid] = dblOf(r['gainDb']);
                                  pans[tid] = dblOf(r['pan']);
                                }
                              }
                            }
                          });
                          _snack('已生成自动混音建议（参考角色：${res['refRole'] ?? '—'}），可继续手动调，点「应用」生效');
                        }
                      } else {
                        _snack(res['error']?.toString() ?? '自动混音失败');
                      }
                    },
            ),
            const SizedBox(height: 8),
            StudioButton(
              label: '应用混音台设置',
              icon: Icons.check_rounded,
              primary: true,
              onTap: _busy
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      _c.refresh(() => _busy = true);
                      await _stopPlayback();
                      final rows = <Map<String, dynamic>>[];
                      for (final t in _tracks) {
                        final tid = t['id']?.toString() ?? '';
                        rows.add({
                          'id': tid,
                          'gainDb': gains[tid],
                          'pan': pans[tid],
                          'mute': mutes[tid] == true,
                          'solo': solos[tid] == true,
                        });
                      }
                      final last = await _bridge.updateMix(_pid, rows);
                      if (!mounted) return;
                      _c.refresh(() => _busy = false);
                      if (last['ok'] == true) {
                        _c.refresh(() => _adopt(last));
                        _snack('混音台设置已应用（单次提交，可撤销）');
                      } else {
                        _snack(last['error']?.toString() ?? '应用混音台失败');
                      }
                    },
            ),
          ],
        );
      }),
    );
  }

  /// 分组总线（Bus）、侧链压缩（Sidechain）与音量自动化（Automation）的入口。
  Future<void> _openRoutingSheet() async {
    if (_tracks.isEmpty) {
      _snack('还没有音轨');
      return;
    }
    final buses = <Map<String, dynamic>>[];
    final rawBuses = _project['buses'];
    if (rawBuses is List) {
      for (final b in rawBuses) {
        if (b is Map) {
          buses.add(<String, dynamic>{
            'id': b['id']?.toString() ?? '',
            'name': b['name']?.toString() ?? '总线',
            'gainDb': dblOf(b['gainDb']),
            'mute': b['mute'] == true,
          });
        }
      }
    }
    final deletedBusIds = <String>[];
    final busSel = <String, String>{};
    final scSel = <String, String>{};
    final scAmt = <String, double>{};
    for (final t in _tracks) {
      final tid = t['id']?.toString() ?? '';
      busSel[tid] = t['busId']?.toString() ?? '';
      scSel[tid] = t['scSourceId']?.toString() ?? '';
      scAmt[tid] = dblOf(t['scAmountDb']);
    }
    await showStudioSheet<void>(
      context,
      title: '总线 · 侧链 · 自动化',
      subtitle: '分组总线汇流后再进主输出；侧链按触发音轨自动压低本轨音量（如旁白压背景音乐）',
      maxHeightFactor: 0.88,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        Widget sec(String s) => Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: Text(s, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: StudioColors.ink)),
            );
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          shrinkWrap: true,
          children: [
            sec('分组总线（Bus）'),
            if (buses.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('还没有总线。新建一条总线后，把多条音轨（例如全部鼓 / 全部和声）的输出指到它，就能用一个推子整体调音量或静音。', style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.45)),
              ),
            for (final b in buses)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.hub_outlined, size: 15, color: StudioColors.teal),
                    const SizedBox(width: 6),
                    Expanded(child: Text(b['name']?.toString() ?? '总线', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: StudioColors.ink))),
                    StudioChip(label: '静音', active: b['mute'] == true, accent: StudioColors.coral, onTap: () => setSheet(() => b['mute'] = !(b['mute'] == true))),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () => setSheet(() {
                        deletedBusIds.add(b['id']?.toString() ?? '');
                        buses.remove(b);
                        for (final k in busSel.keys.toList()) {
                          if (busSel[k] == deletedBusIds.last) busSel[k] = '';
                        }
                      }),
                      child: Icon(Icons.delete_outline_rounded, size: 19, color: StudioColors.coral),
                    ),
                  ]),
                  ParamSlider(label: '总线增益', value: dblOf(b['gainDb']).clamp(-36.0, 12.0).toDouble(), min: -36, max: 12, decimals: 1, unit: ' dB', accent: StudioColors.teal, onChanged: (v) => setSheet(() => b['gainDb'] = v)),
                ]),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('routing_add_bus'),
                onPressed: buses.length >= 6
                    ? null
                    : () => setSheet(() {
                          final n = buses.length + 1;
                          buses.add(<String, dynamic>{
                            'id': 'bus_${DateTime.now().microsecondsSinceEpoch}',
                            'name': '总线 $n',
                            'gainDb': 0.0,
                            'mute': false,
                          });
                        }),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('新建分组总线'),
                style: OutlinedButton.styleFrom(foregroundColor: StudioColors.teal, side: BorderSide(color: StudioColors.teal.withValues(alpha: 0.5)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)), textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ),
            const SizedBox(height: 8),
            sec('音轨输出与侧链'),
            for (var i = 0; i < _tracks.length; i++)
              Builder(builder: (_) {
                final t = _tracks[i];
                final tid = t['id']?.toString() ?? '';
                final others = _tracks.where((o) => (o['id']?.toString() ?? '') != tid && o['empty'] != true).toList();
                final curBus = buses.any((b) => b['id'] == busSel[tid]) ? busSel[tid]! : '';
                final curSc = others.any((o) => o['id']?.toString() == scSel[tid]) ? scSel[tid]! : '';
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(width: 4, height: 15, decoration: BoxDecoration(color: _trackColor(i), borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 7),
                      Expanded(child: Text(t['name']?.toString() ?? '音轨', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink))),
                      TextButton(
                        key: ValueKey('routing_auto_$i'),
                        onPressed: () => _openAutomationSheet(t),
                        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        child: Text('音量自动化', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: StudioColors.teal)),
                      ),
                    ]),
                    Row(children: [
                      Text('输出', style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: JellySelect<String>(
                          dropdownKey: ValueKey('routing_bus_$i'),
                          value: curBus,
                          items: ['', for (final b in buses) b['id']?.toString() ?? ''],
                          labelOf: (id) => id.isEmpty ? '主输出（Master）' : '→ ${buses.firstWhere((b) => (b['id']?.toString() ?? '') == id, orElse: () => const <String, dynamic>{})['name'] ?? '总线'}',
                          onChanged: (v) => setSheet(() => busSel[tid] = v ?? ''),
                          height: 36,
                        ),
                      ),
                    ]),
                    Row(children: [
                      Text('侧链', style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: JellySelect<String>(
                          dropdownKey: ValueKey('routing_sc_$i'),
                          value: curSc,
                          items: ['', for (final o in others) o['id']?.toString() ?? ''],
                          labelOf: (id) => id.isEmpty ? '关闭' : '触发源：${others.firstWhere((o) => (o['id']?.toString() ?? '') == id, orElse: () => const <String, dynamic>{})['name'] ?? '音轨'}',
                          onChanged: (v) => setSheet(() => scSel[tid] = v ?? ''),
                          height: 36,
                        ),
                      ),
                    ]),
                    if (curSc.isNotEmpty)
                      ParamSlider(
                        label: '闪避深度（触发时压低）',
                        value: scAmt[tid]!.clamp(0.0, 24.0).toDouble(),
                        min: 0,
                        max: 24,
                        decimals: 1,
                        unit: ' dB',
                        accent: StudioColors.amber,
                        onChanged: (v) => setSheet(() => scAmt[tid] = v),
                      ),
                  ]),
                );
              }),
            const SizedBox(height: 4),
            StudioButton(
              label: '应用总线与侧链设置',
              icon: Icons.check_rounded,
              primary: true,
              onTap: _busy
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      _c.refresh(() => _busy = true);
                      await _stopPlayback();
                      Map<String, dynamic> last = _project;
                      try {
                        for (final bid in deletedBusIds) {
                          last = await _bridge.updateBus(_pid, action: 'delete', busId: bid);
                        }
                        for (final b in buses) {
                          last = await _bridge.updateBus(
                            _pid,
                            action: 'upsert',
                            busId: b['id']?.toString() ?? '',
                            name: b['name']?.toString() ?? '总线',
                            gainDb: dblOf(b['gainDb']),
                            mute: b['mute'] == true,
                          );
                        }
                        for (final t in _tracks) {
                          final tid = t['id']?.toString() ?? '';
                          final busId = busSel[tid] ?? '';
                          final scId = scSel[tid] ?? '';
                          final amt = scAmt[tid] ?? 0.0;
                          final changed = busId != (t['busId']?.toString() ?? '') ||
                              scId != (t['scSourceId']?.toString() ?? '') ||
                              (amt - dblOf(t['scAmountDb'])).abs() > 0.05;
                          if (!changed) continue;
                          last = await _bridge.updateTrack({
                            'id': _pid,
                            'trackId': tid,
                            'busId': busId,
                            'scSourceId': scId,
                            'scAmountDb': amt,
                          });
                        }
                        if (!mounted) return;
                        _c.refresh(() {
                          _busy = false;
                          if (last['ok'] == true) _adopt(last);
                        });
                        if (last['ok'] == true) {
                          _snack('总线 / 侧链设置已应用，混音试听与导出立即生效');
                        } else {
                          _snack(last['error']?.toString() ?? '应用失败');
                        }
                      } catch (e) {
                        if (mounted) {
                          _c.refresh(() => _busy = false);
                          _snack(friendlyError(e, fallback: '应用失败'));
                        }
                      }
                    },
            ),
          ],
        );
      }),
    );
  }

  /// 单条音轨的音量自动化：断点列表（时间秒 → 增益 dB），按 dB 线性插值。
  Future<void> _openAutomationSheet(Map<String, dynamic> track) async {
    final tid = track['id']?.toString() ?? '';
    final pts = <Map<String, double>>[];
    final raw = track['autoVol'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          pts.add(<String, double>{'t': dblOf(e['t']), 'db': dblOf(e['db'])});
        }
      }
    }
    pts.sort((a, b) => (a['t'] ?? 0).compareTo(b['t'] ?? 0));
    await showStudioSheet<void>(
      context,
      title: '音量自动化 · ${track['name'] ?? '音轨'}',
      subtitle: '断点之间按 dB 线性插值；首断点前取首值，末断点后取末值。可做渐强、渐弱、副歌抬高。',
      maxHeightFactor: 0.8,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
          shrinkWrap: true,
          children: [
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: '在播放头 ${_playhead.toStringAsFixed(2)}s 加断点',
                  icon: Icons.add_rounded,
                  onTap: () => setSheet(() {
                    pts.add(<String, double>{'t': _playhead.clamp(0.0, _duration), 'db': 0.0});
                    pts.sort((a, b) => (a['t'] ?? 0).compareTo(b['t'] ?? 0));
                  }),
                ),
              ),
              const SizedBox(width: 6),
              StudioChip(label: '清空', accent: StudioColors.coral, onTap: () => setSheet(() => pts.clear())),
            ]),
            const SizedBox(height: 10),
            if (pts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text('还没有断点：整条音轨按混音台增益恒定播放。把播放头拖到想开始变化的位置，点上方按钮加第一个断点。', style: TextStyle(fontSize: 11, color: StudioColors.muted, height: 1.45)),
              ),
            for (var i = 0; i < pts.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
                child: Row(children: [
                  SizedBox(
                    width: 62,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${(pts[i]['t'] ?? 0).toStringAsFixed(2)} s', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: StudioColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
                      Text('${(pts[i]['db'] ?? 0) >= 0 ? '+' : ''}${(pts[i]['db'] ?? 0).toStringAsFixed(1)} dB', style: TextStyle(fontSize: 10, color: StudioColors.muted)),
                    ]),
                  ),
                  Expanded(
                    child: Slider(
                      value: (pts[i]['db'] ?? 0).clamp(-36.0, 12.0).toDouble(),
                      min: -36,
                      max: 12,
                      activeColor: StudioColors.teal,
                      inactiveColor: StudioColors.panel3,
                      onChanged: (v) => setSheet(() => pts[i]['db'] = double.parse(v.toStringAsFixed(1))),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setSheet(() => pts.removeAt(i)),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.close_rounded, size: 18, color: StudioColors.coral),
                    ),
                  ),
                ]),
              ),
            const SizedBox(height: 6),
            StudioButton(
              label: '应用自动化到「${track['name'] ?? '音轨'}」',
              icon: Icons.check_rounded,
              primary: true,
              onTap: _busy
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      _c.refresh(() => _busy = true);
                      await _stopPlayback();
                      final last = await _bridge.updateTrack({
                        'id': _pid,
                        'trackId': tid,
                        'autoVol': [
                          for (final p in pts) {'t': (p['t'] ?? 0), 'db': (p['db'] ?? 0)}
                        ],
                      });
                      if (!mounted) return;
                      _c.refresh(() {
                        _busy = false;
                        if (last['ok'] == true) _adopt(last);
                      });
                      if (last['ok'] == true) {
                        _snack(pts.isEmpty ? '已清除该轨自动化' : '已应用 ${pts.length} 个自动化断点');
                      } else {
                        _snack(last['error']?.toString() ?? '应用自动化失败');
                      }
                    },
            ),
          ],
        );
      }),
    );
  }

  Widget _masterSummary(Map<String, dynamic> m) {
    final before = m['before'];
    final after = m['after'];
    String lu(Object? v) => v is num ? v.toStringAsFixed(1) : '—';
    String pick(Object? map, String key) => map is Map ? lu(map[key]) : '—';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: StudioColors.panel3, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('原声', style: TextStyle(fontSize: 10, color: StudioColors.muted))),
          Expanded(child: Text('母带', style: TextStyle(fontSize: 10, color: StudioColors.muted))),
        ]),
        const SizedBox(height: 3),
        Row(children: [
          Expanded(child: Text('${pick(before, 'integratedLufs')} LUFS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: StudioColors.ink))),
          Expanded(child: Text('${pick(after, 'integratedLufs')} LUFS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: StudioColors.green))),
        ]),
        Row(children: [
          Expanded(child: Text('峰值 ${pick(before, 'truePeakDb')} dBTP', style: TextStyle(fontSize: 10.5, color: StudioColors.muted))),
          Expanded(child: Text('峰值 ${pick(after, 'truePeakDb')} dBTP', style: TextStyle(fontSize: 10.5, color: StudioColors.muted))),
        ]),
        if (m['gainDb'] is num) ...[
          const SizedBox(height: 3),
          Text('增益 ${(m['gainDb'] as num).toStringAsFixed(1)} dB · ${m['character'] ?? ''}', style: TextStyle(fontSize: 10.5, color: StudioColors.soft)),
        ],
        const SizedBox(height: 3),
        Text('已保存到 下载/声镜/母带/（含原声 A/B 参考）', style: TextStyle(fontSize: 10, color: StudioColors.muted)),
      ]),
    );
  }

  Future<void> _openExportSheet() async {
    String container = 'wav';
    int bits = 24;
    int rate = _rate;
    int bitrate = 192;
    String scope = 'mix';
    String multiMode = 'stereo';
    bool exporting = false;
    Map<String, dynamic>? result;
    String? err;
    Map<String, dynamic>? masterResult;
    String? masterErr;

    await showStudioSheet<void>(
      context,
      title: '多轨导出',
      subtitle: '混音 / 分轨 WAV·MP3 等 / 每轨一通道多声道 WAV；自定义位深、采样率与码率',
      maxHeightFactor: 0.9,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        final lossy = ['mp3', 'm4a', 'aac', 'ogg'].contains(container);
        final effectiveBits = container == 'wav' ? bits : 16;
        final effectiveRate = container == 'ogg' ? 48000 : rate;
        final multichannel = scope == 'mix' && multiMode == 'multichannel';
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          shrinkWrap: true,
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.auto_awesome_rounded, size: 16, color: StudioColors.violet),
                  const SizedBox(width: 6),
                  Expanded(child: Text('自动母带', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink))),
                ]),
                const SizedBox(height: 4),
                Text('测量 → 增益/真峰值限幅/TPDF 抖动 → 收敛到目标响度；输出成品 + 原声 A/B 参考', style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.4)),
                const SizedBox(height: 8),
                StudioButton(
                  label: '一键自动母带（-14 LUFS / -1 dBTP）',
                  icon: Icons.auto_fix_high_rounded,
                  onTap: exporting
                      ? null
                      : () async {
                          setSheet(() {
                            exporting = true;
                            masterErr = null;
                            masterResult = null;
                          });
                          final res = await _bridge.autoMaster(_pid);
                          if (!mounted) return;
                          setSheet(() {
                            exporting = false;
                            if (res['ok'] == true) {
                              masterResult = res;
                            } else {
                              masterErr = res['error']?.toString() ?? '自动母带失败';
                            }
                          });
                        },
                ),
                if (masterResult != null) ...[
                  const SizedBox(height: 8),
                  _masterSummary(masterResult!),
                ],
                if (masterErr != null) ...[
                  const SizedBox(height: 8),
                  Text(masterErr!, style: TextStyle(fontSize: 10.5, color: StudioColors.coral)),
                ],
              ]),
            ),
            Text('容器 / 格式', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in ['wav', 'flac', 'mp3', 'm4a', 'aac', 'ogg'])
                StudioChip(
                  label: c == 'ogg' ? 'OGG/Opus' : c == 'm4a' ? 'M4A (AAC)' : c.toUpperCase(),
                  active: container == c,
                  accent: StudioColors.cyan,
                  onTap: exporting
                      ? null
                      : () => setSheet(() {
                            container = c;
                            if (c == 'wav' && bits == 16) bits = 24;
                            if (c == 'flac') bits = 16;
                            if (c == 'ogg' || c == 'm4a' || c == 'aac') bitrate = bitrate.clamp(64, c == 'ogg' ? 256 : 320);
                            if (c != 'wav' && multiMode == 'multichannel') multiMode = 'stereo';
                          }),
                ),
            ]),
            const SizedBox(height: 10),
            if (container == 'wav')
              Wrap(spacing: 6, children: [
                for (final b in [16, 24]) StudioChip(label: '$b-bit PCM', active: bits == b, onTap: exporting ? null : () => setSheet(() => bits = b)),
              ]),
            if (container == 'flac')
              Padding(padding: EdgeInsets.only(bottom: 4), child: Text('FLAC 无损压缩（当前版本 16-bit）', style: TextStyle(fontSize: 10.5, color: StudioColors.muted))),
            if (lossy)
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('码率：$bitrate kbps', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: StudioColors.soft)),
                const SizedBox(height: 5),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final k in [
                    64, 96, 128, 160, 192, 256,
                    if (container != 'ogg') 320
                  ])
                    StudioChip(label: '$k kbps', active: bitrate == k, accent: StudioColors.amber, onTap: exporting ? null : () => setSheet(() => bitrate = k)),
                ]),
              ]),
            const SizedBox(height: 10),
            Text('采样率', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final r in [44100, 48000, 96000])
                StudioChip(label: '${r / 1000} kHz', active: (container == 'ogg' ? 48000 : rate) == r, accent: StudioColors.cyan, onTap: exporting || container == 'ogg' ? null : () => setSheet(() => rate = r)),
            ]),
            const SizedBox(height: 10),
            Text('导出内容', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              StudioChip(label: '混音', active: scope == 'mix', accent: StudioColors.cyan, onTap: exporting ? null : () => setSheet(() => scope = 'mix')),
              StudioChip(label: '分轨（每轨一个文件）', active: scope == 'tracks', accent: StudioColors.violet, onTap: exporting ? null : () => setSheet(() => scope = 'tracks')),
            ]),
            if (scope == 'mix') ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                StudioChip(label: '立体声混音（按声像）', active: multiMode == 'stereo', accent: StudioColors.cyan, onTap: exporting ? null : () => setSheet(() => multiMode = 'stereo')),
                StudioChip(label: '单声道混音', active: multiMode == 'mono', accent: StudioColors.teal, onTap: exporting ? null : () => setSheet(() => multiMode = multiMode == 'mono' ? 'stereo' : 'mono')),
                StudioChip(label: '多声道 WAV（每轨一通道）', active: multiMode == 'multichannel', accent: StudioColors.amber, onTap: exporting || container != 'wav' ? null : () => setSheet(() => multiMode = 'multichannel')),
              ]),
            ],
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
              child: Text(
                '将导出：${container.toUpperCase()} · $effectiveRate Hz · $effectiveBits-bit${lossy ? ' · $bitrate kbps' : ''} · ${scope == 'mix' ? (multichannel ? '多声道（每轨一通道）' : (multiMode == 'mono' ? '单声道混音' : '立体声混音')) : '分轨'}\n多声道仅支持 WAV 且最多 8 条可听音轨；导出位置：下载/声镜/导出/工程名-处理-时间戳/',
                style: TextStyle(fontSize: 10.5, color: StudioColors.soft, height: 1.5),
              ),
            ),
            if (err != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: TextStyle(fontSize: 11.5, color: StudioColors.danger, height: 1.45))),
            if (result != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: StudioColors.green.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.green.withValues(alpha: 0.4))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.check_circle_rounded, size: 16, color: StudioColors.green),
                    SizedBox(width: 6),
                    Expanded(child: Text('导出成功 · ${result!['count'] ?? 0} 个文件', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.green))),
                  ]),
                  SizedBox(height: 4),
                  Text('${result!['folder'] ?? ''}', style: TextStyle(fontSize: 10, color: StudioColors.soft)),
                  ...((result!['files'] as List?) ?? []).whereType<Map>().take(12).map((f) => Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Text('• ${f['name']}（${(intOf(f['bytes']) / 1024 / 1024).toStringAsFixed(2)} MB）', style: TextStyle(fontSize: 10, color: StudioColors.ink)),
                      )),
                ]),
              ),
            ],
            SizedBox(height: 10),
            StudioButton(
              label: exporting ? '正在导出…' : '开始导出',
              icon: Icons.file_download_done_rounded,
              primary: true,
              onTap: exporting || _busy
                  ? null
                  : () async {
                      setSheet(() {
                        exporting = true;
                        err = null;
                        result = null;
                      });
                      await _stopPlayback();
                      final res = await _bridge.export({
                        'id': _pid,
                        'container': container,
                        'sampleRate': rate,
                        'bitDepth': container == 'wav' ? bits : 16,
                        'bitrateKbps': bitrate,
                        'scope': scope,
                        'multiMode': multiMode,
                        'channels': 2,
                        'startSec': 0.0,
                        'endSec': _duration,
                      });
                      if (!mounted) return;
                      setSheet(() {
                        exporting = false;
                        if (res['ok'] == true) {
                          result = res;
                        } else {
                          err = res['error']?.toString() ?? '导出失败';
                        }
                      });
                    },
            ),
          ],
        );
      }),
    );
  }
}

List<Map<String, dynamic>> _clipList(Map<String, dynamic> track) {
  final raw = track['clips'];
  if (raw is List) {
    return raw.whereType<Map>().map((e) => asStringMap(e)).toList();
  }
  return <Map<String, dynamic>>[];
}

Color _trackColor(int i) {
  final colors = [
    StudioColors.cyan,
    StudioColors.violet,
    StudioColors.green,
    StudioColors.amber,
    StudioColors.teal,
    StudioColors.coral,
    Color(0xFF6E9BFF),
    Color(0xFFFF7AB6),
  ];
  return colors[i % colors.length];
}

// ===========================================================================
// 多轨时间线绘制
// ===========================================================================
class _MultiPainter extends CustomPainter {
  final List<Map<String, dynamic>> tracks;
  final Map<String, StudioWaveDetail> clipWaves;
  final double clipWaveScale;
  final double duration, pxPerSec, scrollSec, scrollY, playhead;
  final String? selectedTrackId, selectedClipId, dragClipId;
  final double dragPreviewStart, dragPreviewEnd;
  final String? dragPreviewTrackId;
  final double dragShiftSec;
  final double leftW, rulerH, rowH;
  const _MultiPainter({
    required this.tracks,
    this.clipWaves = const <String, StudioWaveDetail>{},
    this.clipWaveScale = 1.0,
    required this.duration,
    required this.pxPerSec,
    required this.scrollSec,
    required this.scrollY,
    required this.playhead,
    required this.selectedTrackId,
    required this.selectedClipId,
    required this.dragClipId,
    required this.dragPreviewStart,
    required this.dragPreviewEnd,
    this.dragPreviewTrackId,
    this.dragShiftSec = 0.0,
    required this.leftW,
    required this.rulerH,
    required this.rowH,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = StudioColors.bg);

    if (tracks.isEmpty) {
      _mtText(canvas, '还没有音轨，点下方「+ 音轨」导入音频', Offset(size.width / 2 - 105, size.height / 2 - 8), 12, StudioColors.muted);
      _paintRuler(canvas, size);
      return;
    }

    final lanesBottom = size.height;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, rulerH, size.width, size.height));

    final maxTracks = (lanesBottom / rowH).ceil() + 1;
    for (var i = 0; i < tracks.length && i < maxTracks; i++) {
      final t = tracks[i];
      final laneTop = rulerH - scrollY + i * rowH;
      if (laneTop + rowH < rulerH || laneTop > lanesBottom) continue;
      final laneRect = Rect.fromLTWH(0, laneTop, size.width, rowH);
      final selectedTrack = t['id']?.toString() == selectedTrackId;
      canvas.drawRect(laneRect, Paint()..color = i.isEven ? StudioColors.bg : StudioColors.bg2);
      if (selectedTrack) {
        canvas.drawRect(Rect.fromLTWH(0, laneTop, size.width, rowH), Paint()..color = StudioColors.cyan.withValues(alpha: 0.05));
      }
      final step = _mtNiceStep(pxPerSec);
      final first = (scrollSec / step).floor() * step;
      for (double tSec = first; tSec <= scrollSec + (size.width - leftW) / pxPerSec + step; tSec += step) {
        final x = leftW + (tSec - scrollSec) * pxPerSec;
        if (x < leftW || x > size.width + 2) continue;
        canvas.drawLine(Offset(x, laneTop), Offset(x, laneTop + rowH), Paint()..color = StudioColors.lineSoft..strokeWidth = 0.8);
      }
      for (final c in _clipList(t)) {
        final cid = c['id']?.toString();
        final dragging = cid == dragClipId;
        final dragTargetIdx = dragging && dragPreviewTrackId != null && dragPreviewTrackId != t['id']?.toString()
            ? tracks.indexWhere((e) => e['id']?.toString() == dragPreviewTrackId)
            : -1;
        final drawLaneTop = dragTargetIdx >= 0 ? rulerH - scrollY + dragTargetIdx * rowH : laneTop;
        if (dragging && dragTargetIdx >= 0) {
          if (drawLaneTop + rowH < rulerH || drawLaneTop > lanesBottom) continue;
          canvas.drawRect(Rect.fromLTWH(leftW, drawLaneTop, size.width - leftW, rowH), Paint()..color = StudioColors.cyan.withValues(alpha: 0.08));
        }
        final start = dragging ? dragPreviewStart : dblOf(c['timelineStartSec']);
        final end = dragging ? dragPreviewEnd : dblOf(c['endSec'], start + dblOf(c['durationSec']));
        final x1 = leftW + (start - scrollSec) * pxPerSec;
        final x2 = leftW + (end - scrollSec) * pxPerSec;
        if (x2 < leftW - 2 || x1 > size.width + 2) continue;
        final rect = Rect.fromLTRB(math.max(leftW + 1, x1), drawLaneTop + 4, math.min(size.width - 1, x2), drawLaneTop + rowH - 5);
        if (rect.width <= 0.5) continue;
        final base = dragTargetIdx >= 0 ? _trackColor(dragTargetIdx) : _trackColor(i);
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));
        canvas.drawRRect(rrect, Paint()..color = base.withValues(alpha: dragging ? 0.30 : 0.20));
        // 只使用原生按视口扫描 PCM 得到的真实波形；未加载/加载中只画轻量占位，不回退工程粗波。
        // 拖拽移动片段时保留已加载的真实波形，并按预览位移平移对齐（不再突然消失/回退）。
        final detail = clipWaves[cid ?? ''];
        if (detail != null) {
          final waveRect = Rect.fromLTRB(rect.left + 1, rect.top + 13, rect.right - 1, rect.bottom - 3);
          if (waveRect.width > 1 && waveRect.height > 4) {
            canvas.save();
            canvas.clipRRect(RRect.fromRectAndRadius(waveRect, const Radius.circular(5)));
            paintStudioWaveDetail(
              canvas,
              detail: detail,
              plotRect: waveRect,
              originX: leftW,
              scrollSec: scrollSec - (dragging ? dragShiftSec : 0.0),
              pxPerSec: pxPerSec,
              waveScale: clipWaveScale,
              color: base.withValues(alpha: 0.92),
              splitChannels: false,
            );
            canvas.restore();
          }
        } else if (rect.width > 18 && rect.height > 22) {
          final cy = rect.center.dy + 3;
          final linePaint = Paint()
            ..color = base.withValues(alpha: 0.28)
            ..strokeWidth = 1;
          canvas.save();
          canvas.clipRRect(rrect);
          canvas.drawLine(Offset(rect.left + 7, cy), Offset(rect.right - 7, cy), linePaint);
          if (rect.width > 54 && rect.height > 42) {
            _mtText(canvas, '加载真实波形…', Offset(rect.left + 8, cy - 6), 8, base.withValues(alpha: 0.6));
          }
          canvas.restore();
        }
        if (dblOf(c['fadeInSec']) > 0.02) {
          final fi = dblOf(c['fadeInSec']) * pxPerSec;
          if (fi > 2) {
            final path = Path()
              ..moveTo(rect.left, rect.bottom - 2)
              ..lineTo(math.min(rect.right, rect.left + fi), rect.top + 2);
            canvas.drawPath(path, Paint()..color = StudioColors.green.withValues(alpha: 0.8)..style = PaintingStyle.stroke..strokeWidth = 1.2);
          }
        }
        if (dblOf(c['fadeOutSec']) > 0.02) {
          final fo = dblOf(c['fadeOutSec']) * pxPerSec;
          if (fo > 2) {
            final path = Path()
              ..moveTo(rect.right, rect.bottom - 2)
              ..lineTo(math.max(rect.left, rect.right - fo), rect.top + 2);
            canvas.drawPath(path, Paint()..color = StudioColors.green.withValues(alpha: 0.8)..style = PaintingStyle.stroke..strokeWidth = 1.2);
          }
        }
        final sel = cid == selectedClipId;
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = sel ? StudioColors.amber : base.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = sel ? 1.8 : 1.0,
        );
        if (sel && !dragging && rect.width > 26) {
          final hp = Paint()..color = StudioColors.amber;
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(rect.left + 3, rect.center.dy), width: 4, height: 20), const Radius.circular(2)), hp);
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(rect.right - 3, rect.center.dy), width: 4, height: 20), const Radius.circular(2)), hp);
        }
        final title = _ellipsis('${t['name'] ?? '片段'}${dblOf(c['gainDb']) != 0 ? ' · ${dblOf(c['gainDb']) > 0 ? '+' : ''}${dblOf(c['gainDb']).toStringAsFixed(1)}dB' : ''}', (rect.width / 6.5).floor().clamp(0, 26));
        if (title.isNotEmpty) {
          canvas.save();
          canvas.clipRect(rect);
          _mtText(canvas, title, Offset(rect.left + 8, rect.top + 4), 9.5, sel ? StudioColors.amber : StudioColors.ink, bold: true);
          canvas.restore();
        }
      }
      final header = Rect.fromLTWH(0, laneTop, leftW, rowH);
      canvas.drawRect(header, Paint()..color = StudioColors.panel2);
      canvas.drawRect(Rect.fromLTWH(0, laneTop, 3, rowH), Paint()..color = _trackColor(i));
      canvas.drawLine(Offset(0, laneTop + rowH), Offset(size.width, laneTop + rowH), Paint()..color = StudioColors.line..strokeWidth = 1);
      canvas.drawLine(Offset(leftW, laneTop), Offset(leftW, laneTop + rowH), Paint()..color = StudioColors.line..strokeWidth = 1);
      _mtText(canvas, _ellipsis(t['name']?.toString() ?? '音轨', 8), Offset(9, laneTop + 5), 11.5, StudioColors.ink, bold: true);
      _mtText(canvas, '${_clipList(t).length} 段 · ${dblOf(t['peakDb']).toStringAsFixed(0)} dB', Offset(9, laneTop + 21), 8.5, StudioColors.muted);
      final muted = t['mute'] == true;
      final mRect = RRect.fromRectAndRadius(Rect.fromLTWH(8, laneTop + 40, 25, 22), const Radius.circular(6));
      canvas.drawRRect(mRect, Paint()..color = muted ? StudioColors.coral : StudioColors.panel3);
      canvas.drawRRect(mRect, Paint()..color = muted ? StudioColors.coral : StudioColors.line..style = PaintingStyle.stroke..strokeWidth = 1);
      _mtText(canvas, 'M', Offset(16, laneTop + 45), 10, muted ? const Color(0xFF1A0507) : StudioColors.soft, bold: true);
      final solo = t['solo'] == true;
      final sRect = RRect.fromRectAndRadius(Rect.fromLTWH(35, laneTop + 40, 25, 22), const Radius.circular(6));
      canvas.drawRRect(sRect, Paint()..color = solo ? StudioColors.amber : StudioColors.panel3);
      canvas.drawRRect(sRect, Paint()..color = solo ? StudioColors.amber : StudioColors.line..style = PaintingStyle.stroke..strokeWidth = 1);
      _mtText(canvas, 'S', Offset(43, laneTop + 45), 10, solo ? const Color(0xFF1A1200) : StudioColors.soft, bold: true);
      final fRect = RRect.fromRectAndRadius(Rect.fromLTWH(62, laneTop + 38, 28, 26), const Radius.circular(6));
      canvas.drawRRect(fRect, Paint()..color = StudioColors.panel2);
      canvas.drawRRect(fRect, Paint()..color = StudioColors.violet.withValues(alpha: 0.75)..style = PaintingStyle.stroke..strokeWidth = 1);
      _mtText(canvas, 'FX', Offset(67, laneTop + 46), 9, StudioColors.violet, bold: true);
    }
    canvas.restore();

    _paintRuler(canvas, size);

    final px = leftW + (playhead - scrollSec) * pxPerSec;
    if (px >= leftW && px <= size.width + 2) {
      final paint = Paint()..color = StudioColors.coral..strokeWidth = 1.6;
      canvas.drawLine(Offset(px, 0), Offset(px, size.height), paint);
      final tri = Path()
        ..moveTo(px - 5, 0)
        ..lineTo(px + 5, 0)
        ..lineTo(px, 8)
        ..close();
      canvas.drawPath(tri, Paint()..color = StudioColors.coral);
    }

    final totalH = tracks.length * rowH;
    final viewH = size.height - rulerH;
    if (totalH > viewH) {
      final barH = math.max(22.0, viewH * viewH / totalH);
      final top = rulerH + (viewH - barH) * (scrollY / math.max(1.0, totalH - viewH));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(size.width - 4, top, 3, barH), const Radius.circular(2)),
        Paint()..color = StudioColors.soft,
      );
    }
  }

  void _paintRuler(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, rulerH), Paint()..color = StudioColors.bg2);
    canvas.drawRect(Rect.fromLTWH(0, 0, leftW, rulerH), Paint()..color = StudioColors.panel2);
    canvas.drawLine(Offset(0, rulerH), Offset(size.width, rulerH), Paint()..color = StudioColors.line..strokeWidth = 1);
    canvas.drawLine(Offset(leftW, 0), Offset(leftW, rulerH), Paint()..color = StudioColors.line..strokeWidth = 1);
    _mtText(canvas, '轨道', Offset(10, 7), 10, StudioColors.soft, bold: true);
    _mtText(canvas, '${tracks.length} 轨', Offset(48, 8), 8.5, StudioColors.muted);
    final step = _mtNiceStep(pxPerSec);
    final first = (scrollSec / step).floor() * step;
    for (double t = first; t <= scrollSec + (size.width - leftW) / pxPerSec + step; t += step) {
      final x = leftW + (t - scrollSec) * pxPerSec;
      if (x < leftW - 1 || x > size.width + 10) continue;
      canvas.drawLine(Offset(x, rulerH - 6), Offset(x, rulerH), Paint()..color = StudioColors.muted..strokeWidth = 1);
      _mtText(canvas, _mtTickLabel(t, step), Offset(x + 3, 6), 8.5, StudioColors.soft);
    }
  }

  @override
  bool shouldRepaint(covariant _MultiPainter old) => true;
}

void _mtText(Canvas canvas, String s, Offset at, double size, Color color, {bool bold = false}) {
  final tp = TextPainter(
    text: TextSpan(text: tr(s), style: TextStyle(fontSize: size, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w400, fontFeatures: const [FontFeature.tabularFigures()])),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  tp.paint(canvas, at);
}

String _ellipsis(String s, int maxChars) {
  if (maxChars <= 0) return '';
  if (s.length <= maxChars) return s;
  return '${s.substring(0, math.max(0, maxChars - 1))}…';
}

double _mtNiceStep(double pxPerSec) {
  const steps = [0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0];
  for (final s in steps) {
    if (s * pxPerSec >= 62) return s;
  }
  return 120.0;
}

String _mtTickLabel(double t, double step) {
  final m = (t / 60).floor();
  final s = t - m * 60;
  if (step < 1) return '${m.toString().padLeft(2, '0')}:${s.toStringAsFixed(2).padLeft(5, '0')}';
  return '${m.toString().padLeft(2, '0')}:${s.round().toString().padLeft(2, '0')}';
}
// ---------------------------------------------------------------------------
// 空间定位控件：2D 声场俯视图（听者在下方，拖动圆点设置方位角与距离）
// ---------------------------------------------------------------------------

String _azLabel(double az) {
  final a = az.abs();
  if (a < 12) return '正前';
  if (a > 168) return '正后';
  if (a <= 90) return az < 0 ? '左${a > 60 ? '前' : ''}' : '右${a > 60 ? '前' : ''}';
  return az < 0 ? '左后' : '右后';
}

Widget _spacePreset(String label, double az, double dist, VoidCallback onTap) {
  return GestureDetector(
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: StudioColors.panel3,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: StudioColors.line),
      ),
      child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
    ),
  );
}

class _SpacePad extends StatelessWidget {
  final double azimuth;
  final double distance;
  final void Function(double azimuth, double distance) onChanged;

  const _SpacePad({required this.azimuth, required this.distance, required this.onChanged});

  void _handle(Offset local, Size size) {
    final listener = Offset(size.width / 2, size.height - 16);
    final radius = size.height * 0.40;
    final dx = local.dx - listener.dx;
    final dy = listener.dy - local.dy; // 向上为正（前方）
    final dist = (math.sqrt(dx * dx + dy * dy) / radius).clamp(0.0, 1.0);
    double az;
    if (dist < 0.06) {
      az = 0;
    } else {
      // atan2(dx, dy)：正右为 +90°，正后为 ±180°
      az = math.atan2(dx, dy) * 180.0 / math.pi;
    }
    onChanged(az.clamp(-180.0, 180.0).toDouble(), dist.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      height: 150,
      child: LayoutBuilder(builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (d) => _handle(d.localPosition, size),
          onPanUpdate: (d) => _handle(d.localPosition, size),
          child: CustomPaint(painter: _SpacePadPainter(azimuth: azimuth, distance: distance)),
        );
      }),
    );
  }
}

class _SpacePadPainter extends CustomPainter {
  final double azimuth;
  final double distance;
  _SpacePadPainter({required this.azimuth, required this.distance});

  @override
  void paint(Canvas canvas, Size size) {
    final listener = Offset(size.width / 2, size.height - 16);
    final radius = size.height * 0.40;
    final line = Paint()
      ..color = StudioColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    // 背景声场圆
    canvas.drawCircle(listener, radius, Paint()..color = StudioColors.panel3.withValues(alpha: 0.55));
    canvas.drawCircle(listener, radius, line);
    canvas.drawCircle(listener, radius * 0.5, line..color = StudioColors.line.withValues(alpha: 0.7));
    // 轴线
    final axis = Paint()
      ..color = StudioColors.line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(listener.dx - radius, listener.dy), Offset(listener.dx + radius, listener.dy), axis);
    canvas.drawLine(Offset(listener.dx, listener.dy - radius), Offset(listener.dx, listener.dy + radius), axis);
    // 方位刻度点
    for (final deg in [-135.0, -90.0, -45.0, 0.0, 45.0, 90.0, 135.0, 180.0]) {
      final a = deg * math.pi / 180.0;
      final p = Offset(listener.dx + math.sin(a) * radius, listener.dy - math.cos(a) * radius);
      canvas.drawCircle(p, 1.6, Paint()..color = StudioColors.muted);
    }
    // 听者
    canvas.drawCircle(listener, 5.5, Paint()..color = StudioColors.ink);
    canvas.drawCircle(listener, 2.2, Paint()..color = StudioColors.panel);
    // 连线
    final a = azimuth * math.pi / 180.0;
    final dot = Offset(listener.dx + math.sin(a) * distance * radius, listener.dy - math.cos(a) * distance * radius);
    canvas.drawLine(listener, dot, Paint()..color = StudioColors.cyan.withValues(alpha: 0.4)..strokeWidth = 1.2);
    // 声源点（带光晕）
    canvas.drawCircle(dot, 14, Paint()..color = StudioColors.cyan.withValues(alpha: 0.16));
    canvas.drawCircle(dot, 8, Paint()..color = StudioColors.cyan.withValues(alpha: 0.35));
    canvas.drawCircle(dot, 5, Paint()..color = StudioColors.cyan);
    canvas.drawCircle(dot, 2, Paint()..color = StudioColors.panel);
  }

  @override
  bool shouldRepaint(covariant _SpacePadPainter old) => old.azimuth != azimuth || old.distance != distance;
}
