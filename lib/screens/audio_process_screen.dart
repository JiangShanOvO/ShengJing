import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show FontFeature;

import '../i18n_text.dart';
import '../error_text.dart';

import '../bridge.dart';
import '../controller.dart';
import '../models.dart';
import '../native_files.dart';
import '../studio_models.dart';
import '../widgets/studio_kit.dart';
import '../widgets/studio_overview.dart';
import '../widgets/wave_detail_paint.dart';

part 'audio_process_painters.dart';
part 'audio_process_controller.dart';

// ===========================================================================
// 入口：单轨音频处理 · 工程库
// ===========================================================================
class AudioProcessScreen extends StatefulWidget {
  final RecorderController controller;
  AudioProcessScreen({super.key, required this.controller});

  @override
  State<AudioProcessScreen> createState() => _AudioProcessScreenState();
}

class _AudioProcessScreenState extends State<AudioProcessScreen> {
  final StudioBridge _bridge = StudioBridge();
  int _refreshToken = 0;

  Future<void> _createSingle(List<Map<String, dynamic>> files) async {
    final res = await _bridge.createSingle(files);
    if (!mounted) return;
    if (res['ok'] != true) throw Exception(res['error']?.toString() ?? '创建工程失败');
    await _openEditor(res);
  }

  Future<void> _openEditor(Map<String, dynamic> project) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StudioEditorScreen(bridge: _bridge, initialProject: project, fromEntry: true),
    ));
    if (mounted) setState(() => _refreshToken++);
  }

  @override
  Widget build(BuildContext context) {
    return StudioProjectLibrary(
      bridge: _bridge,
      kind: 'single',
      title: '单轨精修',
      subtitle: '导入音频新建工程 · 波形 / 频谱 / 音高 / 效果机架 · 自动保存',
      icon: Icons.graphic_eq_rounded,
      refreshToken: _refreshToken,
      onCreateFiles: _createSingle,
      onOpenProject: (p, fromEntry) => _openEditor(p),
    );
  }
}

// ===========================================================================
// 单轨专业编辑器
// ===========================================================================
class StudioEditorScreen extends StatefulWidget {
  final StudioBridge bridge;
  final Map<String, dynamic> initialProject;
  final bool fromEntry;
  StudioEditorScreen({super.key, required this.bridge, required this.initialProject, this.fromEntry = false});

  @override
  State<StudioEditorScreen> createState() => _StudioEditorScreenState();
}

class _StudioEditorScreenState extends State<StudioEditorScreen> {
  static int _viewWave = 0;
  static int _viewSpec = 1;
  static int _viewPitch = 2;

  StudioBridge get _bridge => widget.bridge;

  final StudioEditorController _c = StudioEditorController();

  Map<String, dynamic> get _project => _c.project;
  set _project(Map<String, dynamic> v) => _c.project = v;
  String get _pid => _c.pid;
  set _pid(String v) => _c.pid = v;
  String get _tid => _c.tid;
  set _tid(String v) => _c.tid = v;
  String get _trackName => _c.trackName;
  set _trackName(String v) => _c.trackName = v;
  int get _channels => _c.channels;
  set _channels(int v) => _c.channels = v;
  int get _rate => _c.rate;
  set _rate(int v) => _c.rate = v;
  double get _duration => _c.duration;
  set _duration(double v) => _c.duration = v;

  List<double> get _peaks => _c.peaks;
  set _peaks(List<double> v) => _c.peaks = v;
  List<double> get _wave => _c.wave;
  set _wave(List<double> v) => _c.wave = v;
  double get _waveZoom => _c.waveZoom;
  set _waveZoom(double v) => _c.waveZoom = v;
  StudioWaveDetail? get _waveDetail => _c.waveDetail;
  set _waveDetail(StudioWaveDetail? v) => _c.waveDetail = v;
  bool get _waveLoading => _c.waveLoading;
  set _waveLoading(bool v) => _c.waveLoading = v;
  bool get _waveError => _c.waveError;
  set _waveError(bool v) => _c.waveError = v;
  Timer? get _waveTimer => _c.waveTimer;
  set _waveTimer(Timer? v) => _c.waveTimer = v;
  int get _waveReq => _c.waveReq;
  set _waveReq(int v) => _c.waveReq = v;
  int get _revision => _c.revision;
  set _revision(int v) => _c.revision = v;
  List<double> get _markers => _c.markers;
  set _markers(List<double> v) => _c.markers = v;
  bool get _loop => _c.loop;
  set _loop(bool v) => _c.loop = v;
  bool get _autoFollow => _c.autoFollow;
  set _autoFollow(bool v) => _c.autoFollow = v;

  int get _view => _c.view;
  set _view(int v) => _c.view = v;
  bool get _dualView => _c.dualView;
  set _dualView(bool v) => _c.dualView = v;
  int get _secondView => _c.secondView;
  set _secondView(int v) => _c.secondView = v;
  bool get _handTool => _c.handTool;
  set _handTool(bool v) => _c.handTool = v;
  Map<String, dynamic>? get _loudness => _c.loudness;
  set _loudness(Map<String, dynamic>? v) => _c.loudness = v;
  bool get _loudnessLoading => _c.loudnessLoading;
  set _loudnessLoading(bool v) => _c.loudnessLoading = v;
  int get _loudReq => _c.loudReq;
  set _loudReq(int v) => _c.loudReq = v;
  double get _pxPerSec => _c.pxPerSec;
  set _pxPerSec(double v) => _c.pxPerSec = v;
  double get _scrollSec => _c.scrollSec;
  set _scrollSec(double v) => _c.scrollSec = v;
  double get _stageW => _c.stageW;
  set _stageW(double v) => _c.stageW = v;
  double get _stageH => _c.stageH;
  set _stageH(double v) => _c.stageH = v;

  double get _playhead => _c.playhead;
  set _playhead(double v) => _c.playhead = v;
  double get _selStart => _c.selStart;
  set _selStart(double v) => _c.selStart = v;
  double get _selEnd => _c.selEnd;
  set _selEnd(double v) => _c.selEnd = v;
  bool get _hasSelection => _c.hasSelection;
  set _hasSelection(bool v) => _c.hasSelection = v;
  bool get _hasFreqSel => _c.hasFreqSel;
  set _hasFreqSel(bool v) => _c.hasFreqSel = v;
  double get _selFLow => _c.selFLow;
  set _selFLow(double v) => _c.selFLow = v;
  double get _selFHigh => _c.selFHigh;
  set _selFHigh(double v) => _c.selFHigh = v;

  bool get _playing => _c.playing;
  set _playing(bool v) => _c.playing = v;
  bool get _paused => _c.paused;
  set _paused(bool v) => _c.paused = v;
  bool get _busy => _c.busy;
  set _busy(bool v) => _c.busy = v;
  bool get _previewBusy => _c.previewBusy;
  set _previewBusy(bool v) => _c.previewBusy = v;
  bool get _chainDirty => _c.chainDirty;
  set _chainDirty(bool v) => _c.chainDirty = v;
  Timer? get _poll => _c.poll;
  set _poll(Timer? v) => _c.poll = v;
  int get _previewToken => _c.previewToken;
  set _previewToken(int v) => _c.previewToken = v;

  Map<String, dynamic> get _chain => _c.chain;
  set _chain(Map<String, dynamic> v) => _c.chain = v;

  Map<String, dynamic>? get _spectro => _c.spectro;
  set _spectro(Map<String, dynamic>? v) => _c.spectro = v;
  bool get _specLoading => _c.specLoading;
  set _specLoading(bool v) => _c.specLoading = v;
  int get _specFft => _c.specFft;
  set _specFft(int v) => _c.specFft = v;
  String get _specWindow => _c.specWindow;
  set _specWindow(String v) => _c.specWindow = v;
  String get _specScale => _c.specScale;
  set _specScale(String v) => _c.specScale = v;
  double get _specDbRange => _c.specDbRange;
  set _specDbRange(double v) => _c.specDbRange = v;
  int get _specCols => _c.specCols;
  set _specCols(int v) => _c.specCols = v;
  ui.Image? get _specImage => _c.specImage;
  set _specImage(ui.Image? v) => _c.specImage = v;
  int get _specGen => _c.specGen;
  set _specGen(int v) => _c.specGen = v;

  List<Map<String, dynamic>> get _notes => _c.notes;
  set _notes(List<Map<String, dynamic>> v) => _c.notes = v;
  List<Map<String, dynamic>> get _contour => _c.contour;
  set _contour(List<Map<String, dynamic>> v) => _c.contour = v;
  bool get _pitchLoading => _c.pitchLoading;
  set _pitchLoading(bool v) => _c.pitchLoading = v;
  bool get _pitchLoaded => _c.pitchLoaded;
  set _pitchLoaded(bool v) => _c.pitchLoaded = v;
  String? get _selectedNoteId => _c.selectedNoteId;
  set _selectedNoteId(String? v) => _c.selectedNoteId = v;

  // 手势临时状态
  double get _gStartPx => _c.gStartPx;
  set _gStartPx(double v) => _c.gStartPx = v;
  double get _gStartScroll => _c.gStartScroll;
  set _gStartScroll(double v) => _c.gStartScroll = v;
  double get _gStartFocalX => _c.gStartFocalX;
  set _gStartFocalX(double v) => _c.gStartFocalX = v;
  double get _gStartFocalY => _c.gStartFocalY;
  set _gStartFocalY(double v) => _c.gStartFocalY = v;
  double get _gScaleAtSwitch => _c.gScaleAtSwitch;
  set _gScaleAtSwitch(double v) => _c.gScaleAtSwitch = v;
  double get _gPinchStartZoom => _c.gPinchStartZoom;
  set _gPinchStartZoom(double v) => _c.gPinchStartZoom = v;
  double get _gPinchVAtSwitch => _c.gPinchVAtSwitch;
  set _gPinchVAtSwitch(double v) => _c.gPinchVAtSwitch = v;
  double get _gPinchHAtSwitch => _c.gPinchHAtSwitch;
  set _gPinchHAtSwitch(double v) => _c.gPinchHAtSwitch = v;
  String get _gPinchAxis => _c.gPinchAxis;
  set _gPinchAxis(String v) => _c.gPinchAxis = v;
  String get _gMode => _c.gMode;
  set _gMode(String v) => _c.gMode = v;
  double get _gAnchorTime => _c.gAnchorTime;
  set _gAnchorTime(double v) => _c.gAnchorTime = v;
  double get _gAnchorFreq => _c.gAnchorFreq;
  set _gAnchorFreq(double v) => _c.gAnchorFreq = v;
  String? get _dragNoteId => _c.dragNoteId;
  set _dragNoteId(String? v) => _c.dragNoteId = v;
  double get _dragNoteSemis => _c.dragNoteSemis;
  set _dragNoteSemis(double v) => _c.dragNoteSemis = v;

  @override
  void initState() {
    super.initState();
    _adopt(widget.initialProject, fit: true);
    _loadDefaults();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadLoudness();
      _scheduleWaveDetail(immediate: true);
    });
  }

  Future<void> _loadLoudness() async {
    if (_pid.isEmpty || _tid.isEmpty) return;
    final req = ++_loudReq;
    if (mounted) _c.refresh(() => _loudnessLoading = true);
    try {
      final res = await _bridge.loudness(_pid, trackId: _tid);
      if (!mounted || req != _loudReq) return;
      _c.refresh(() {
        _loudness = res['ok'] == true ? res : null;
        _loudnessLoading = false;
      });
    } catch (_) {
      if (mounted && req == _loudReq) _c.refresh(() => _loudnessLoading = false);
    }
  }

  @override
  void dispose() {
    _waveReq++;
    _bridge.previewStop();
    _c.dispose();
    super.dispose();
  }

  Future<void> _loadDefaults() async {
    final res = await _bridge.getPresets();
    if (!mounted) return;
    if (res['ok'] == true && res['defaults'] is Map) {
      _c.refresh(() => _chain = cloneChain(res['defaults']));
    }
  }

  void _adopt(Map<String, dynamic> p, {bool fit = false}) {
    _project = asStringMap(p);
    _pid = _project['id']?.toString() ?? '';
    _revision = intOf(_project['revision']);
    _waveDetail = null;
    _waveLoading = false;
    _waveError = false;
    final rawMarkers = _project['markers'];
    _markers = rawMarkers is List
        ? (rawMarkers.map((e) => dblOf(e)).where((v) => v.isFinite && v >= 0).toList()..sort())
        : <double>[];
    _waveTimer?.cancel();
    _waveReq++;
    _rate = intOf(_project['sampleRate'], 48000).clamp(8000, 192000);
    final tracks = trackListOf(_project);
    if (tracks.isEmpty) {
      _tid = '';
      _duration = 0;
      _peaks = [];
      _wave = [];
      _channels = 1;
      _trackName = '';
    } else {
      Map<String, dynamic> t = tracks.first;
      for (final e in tracks) {
        if (e['id']?.toString() == _tid) t = e;
      }
      _tid = t['id']?.toString() ?? '';
      _trackName = t['name']?.toString() ?? '音频';
      _channels = intOf(t['channels'], 1).clamp(1, 2);
      _duration = dblOf(_project['durationSec']);
      _peaks = peakListOf(t);
      final rawWave = t['wave'];
      _wave = rawWave is List ? rawWave.map((e) => dblOf(e).clamp(-1.0, 1.0)).toList(growable: false) : <double>[];
      if (_wave.isEmpty && _peaks.isNotEmpty) {
        // 兼容旧的原生返回：把对称峰值转成 [min,max] 对
        final tmp = <double>[];
        for (final p in _peaks) {
          tmp.add(-p);
          tmp.add(p);
        }
        _wave = tmp;
      }
    }
    if (_duration <= 0) _duration = 0.01;
    _playhead = _playhead.clamp(0.0, _duration).toDouble();
    if (_hasSelection) {
      _selStart = _selStart.clamp(0.0, _duration);
      _selEnd = _selEnd.clamp(_selStart, _duration);
      if (_selEnd - _selStart < 0.01) _hasSelection = false;
    }
    _spectro = null;
    _specImage?.dispose();
    _specImage = null;
    _pitchLoaded = false;
    _notes = [];
    _contour = [];
    _selectedNoteId = null;
    if (fit) {
      _pxPerSec = 86;
      _scrollSec = 0;
    }
  }

  void _applyProject(Map<String, dynamic> p) {
    _c.refresh(() {
      _adopt(p);
      _chainDirty = false;
    });
    _ensureViewsLoaded();
    _loadLoudness();
    _scheduleWaveDetail(immediate: true);
  }

  double _visibleDur() => _stageW / _pxPerSec;
  double _maxScroll() => math.max(0.0, _duration - _visibleDur());
  double _visibleStart() => _scrollSec;
  double _visibleEnd() => math.min(_duration, _scrollSec + _visibleDur());
  double get _maxPxPerSec => math.max(4800.0, _rate * 1.6);

  // -------------------------------------------------------------------------
  // AU 式按视口真实波形（异步按需拉取，拖动时先用旧数据/缩略波，停手后替换）
  // -------------------------------------------------------------------------
  bool _detailCovers(StudioWaveDetail? d, double s, double e, double neededCols) {
    if (d == null) return false;
    final tol = math.max(0.0002, (e - s) * 0.002);
    if (d.startSec > s + tol || d.endSec < e - tol) return false;
    // 采样级数据本身就是逐采样点，只要覆盖可见区间就无需再提高列密度
    if (d.isSamples) return true;
    final colsVis = d.columns * (e - s) / math.max(1e-6, d.spanSec);
    return colsVis >= neededCols;
  }

  void _scheduleWaveDetail({bool immediate = false}) {
    _waveTimer?.cancel();
    if (!mounted) return;
    if (_pid.isEmpty || _tid.isEmpty || _duration <= 0) return;
    if (_view != _viewWave && !(_dualView && _secondView == _viewWave)) return;
    _waveTimer = Timer(Duration(milliseconds: immediate ? 0 : 70), _ensureWaveDetail);
  }

  void _ensureWaveDetail() {
    if (!mounted) return;
    if (_pid.isEmpty || _tid.isEmpty || _stageW <= 1) return;
    if (_view != _viewWave && !(_dualView && _secondView == _viewWave)) return;
    final visStart = _visibleStart().clamp(0.0, _duration).toDouble();
    final visEnd = _visibleEnd().clamp(visStart, _duration).toDouble();
    if (visEnd <= visStart) return;
    final neededCols = (_stageW * 0.9).clamp(48.0, 2400.0).toDouble();
    if (_detailCovers(_waveDetail, visStart, visEnd, neededCols)) return;
    final visDur = math.max(0.0005, _visibleDur());
    final dpr = (MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0).clamp(1.0, 3.0);
    final margin = visDur * 0.35;
    final reqStart = math.max(0.0, visStart - margin);
    final reqEnd = math.min(_duration, visEnd + margin);
    if (reqEnd <= reqStart + 1e-5) return;
    final colsTarget = _stageW * dpr * 1.5;
    final cols = (((reqEnd - reqStart) / visDur) * colsTarget).ceil().clamp(64, 2600);
    final req = ++_waveReq;
    final pid = _pid;
    final tid = _tid;
    if (mounted && (!_waveLoading || _waveError)) {
      _c.refresh(() {
        _waveLoading = true;
        _waveError = false;
      });
    }
    _bridge.waveform(pid, tid, startSec: reqStart, endSec: reqEnd, columns: cols).then((res) {
      if (!mounted || req != _waveReq || pid != _pid || tid != _tid) return;
      final d = StudioWaveDetail.fromResult(res);
      if (d == null || d.columns <= 0 || d.data.isEmpty) {
        _c.refresh(() {
          _waveLoading = false;
          _waveError = true;
        });
        return;
      }
      _c.refresh(() {
        _waveDetail = d;
        _waveLoading = false;
        _waveError = false;
      });
    }).catchError((_) {
      if (!mounted || req != _waveReq || pid != _pid || tid != _tid) return;
      _c.refresh(() {
        _waveLoading = false;
        _waveError = true;
      });
    });
  }

  /// 保持播放头在可见视口内：Audition 式自动翻页（播放头出右边界时翻到左侧 12% 处）。
  bool _followPlayhead(double pos) {
    if (!_autoFollow || _duration <= 0 || _stageW <= 1) return false;
    final vis = _visibleDur();
    final left = _scrollSec;
    final right = _scrollSec + vis;
    if (pos >= left && pos <= right - vis * 0.015) return false;
    final ns = (pos - vis * 0.12).clamp(0.0, _maxScroll()).toDouble();
    if ((ns - _scrollSec).abs() < 0.0008) return false;
    _scrollSec = ns;
    return true;
  }

  double _timeAtDx(double dx) => (_scrollSec + dx / _pxPerSec).clamp(0.0, _duration);
  double _freqAtDy(double dy, double plotH) {
    final y = (dy / plotH).clamp(0.0, 1.0);
    return 20.0 * math.pow(1000.0, 1.0 - y).toDouble();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // -------------------------------------------------------------------------
  // 播放与预览
  // -------------------------------------------------------------------------
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(Duration(milliseconds: 90), (_) async {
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
      if (moved) _scheduleWaveDetail();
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
    final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.03)).toDouble();
    final e = _hasSelection ? _selEnd : _duration;
    await _playSegment(s, e, showBusy: true);
  }

  Future<void> _playSegment(double s, double e, {bool showBusy = false, bool includeChain = true}) async {
    if (_previewBusy) return;
    final token = ++_previewToken;
    _c.refresh(() => _previewBusy = showBusy);
    try {
      final res = await _bridge.preview({
        'id': _pid,
        'startSec': s.clamp(0.0, _duration),
        'endSec': e.clamp(s + 0.02, math.max(s + 0.02, _duration)),
        'loop': _loop,
        if (includeChain) 'chain': _chain,
      });
      if (!mounted || token != _previewToken) return;
      if (res['ok'] == true) {
        var moved = false;
        _c.refresh(() {
          _playing = true;
          _paused = false;
          _playhead = dblOf(res['positionSec'], s).clamp(0.0, _duration);
          moved = _followPlayhead(_playhead);
        });
        if (moved) _scheduleWaveDetail();
        _startPolling();
      } else {
        _snack(res['error']?.toString() ?? '试听失败');
      }
    } finally {
      if (mounted && token == _previewToken) _c.refresh(() => _previewBusy = false);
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
    final target = t.clamp(0.0, _duration);
    _c.refresh(() => _playhead = target);
    if (_playing) {
      await _bridge.previewSeek(target);
    }
  }

  // -------------------------------------------------------------------------
  // 工程编辑与撤销
  // -------------------------------------------------------------------------
  Future<Map<String, dynamic>> _runEdit(Map<String, dynamic> args) async {
    if (_busy) return <String, dynamic>{'ok': false, 'error': '正在处理，请稍候'};
    await _stopPlayback();
    _c.refresh(() => _busy = true);
    try {
      final res = await _bridge.edit(<String, dynamic>{...args, 'id': _pid, 'trackId': _tid});
      if (res['ok'] == true) {
        _applyProject(res);
      } else if (mounted) {
        _snack(res['error']?.toString() ?? '处理失败');
      }
      return res;
    } finally {
      if (mounted) _c.refresh(() => _busy = false);
    }
  }

  Future<void> _commitBack() async {
    if (_busy) return;
    final ok = await showConfirmDialog(
      context,
      title: '写回多轨音轨',
      message: '将把当前精修后的音频写回原多轨工程的对应音轨（覆盖该轨原始 PCM，片段编排会重置为整段）。写入后可继续在多轨工程里撤销。',
      confirmText: '写回多轨',
    );
    if (!ok || !mounted) return;
    await _stopPlayback();
    _c.refresh(() => _busy = true);
    final res = await _bridge.commitSingleToTrack(_pid);
    if (!mounted) return;
    _c.refresh(() => _busy = false);
    if (res['ok'] == true) {
      _snack('已写回多轨音轨');
      Navigator.of(context).pop(true);
    } else {
      _snack(res['error']?.toString() ?? '写回失败');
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
      _applyProject(res);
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
      _applyProject(res);
      _snack('已重做');
    } else {
      _snack(res['error']?.toString() ?? '重做失败');
    }
  }

  void _clearSelection() {
    _c.refresh(() {
      _hasSelection = false;
      _hasFreqSel = false;
      _selStart = 0;
      _selEnd = 0;
    });
  }

  void _selectAll() {
    _c.refresh(() {
      _hasSelection = true;
      _selStart = 0;
      _selEnd = _duration;
      _scrollSec = 0;
    });
    _scheduleWaveDetail();
  }

  Future<void> _applyChain({required bool selectionOnly}) async {
    if (selectionOnly && !_hasSelection) {
      _snack('请先在波形/频谱上拖出时间选区，或选择“应用到整段”');
      return;
    }
    final res = await _runEdit({
      'op': 'effect',
      'chain': _chain,
      'selectionOnly': selectionOnly,
      if (selectionOnly) 'startSec': _selStart,
      if (selectionOnly) 'endSec': _selEnd,
    });
    if (res['ok'] == true) {
      _snack(selectionOnly ? '效果已应用到选区（可撤销）' : '效果已应用到整段（可撤销）');
    }
  }

  /// 一键降噪：自适应谱减，自动取整段最安静的 8 帧估计噪声底，标准强度一键完成，可撤销。
  Future<void> _oneTapDenoise() async {
    if (_busy) return;
    final res = await _runEdit({'op': 'denoise', 'strength': 50.0, 'selectionOnly': false});
    if (res['ok'] == true) {
      _snack('已一键降噪（自适应谱减，可撤销）');
    }
  }

  /// 人声 / 伴奏分离：Mid/Side 中央提取，二选一，可撤销。
  Future<void> _vocalSeparation() async {
    if (_busy) return;
    final mode = await showStudioSheet<String>(
      context,
      title: '人声 / 伴奏分离',
      subtitle: 'Mid/Side 中央提取（需立体声）：保留中央人声，或去除中央、保留两侧伴奏',
      maxHeightFactor: 0.46,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 26),
        shrinkWrap: true,
        children: [
          _clipTile(Icons.record_voice_over_rounded, '提取人声', '保留中央人声，减弱两侧乐器 / 伴奏', () => Navigator.pop(context, 'vocals')),
          _clipTile(Icons.music_note_rounded, '提取伴奏', '去除中央人声，保留两侧乐器 / 伴奏', () => Navigator.pop(context, 'accompaniment')),
        ],
      ),
    );
    if (mode == null || !mounted) return;
    final res = await _runEdit({'op': 'vocalsep', 'mode': mode, 'selectionOnly': false});
    if (res['ok'] == true) {
      _snack(mode == 'vocals' ? '已提取人声（可撤销）' : '已提取伴奏（可撤销）');
    }
  }

  // -------------------------------------------------------------------------
  // 频谱与音高数据
  // -------------------------------------------------------------------------
  Future<void> _loadSpectro({bool force = false}) async {
    if (_specLoading || (!force && _spectro != null)) return;
    final gen = ++_specGen;
    _c.refresh(() => _specLoading = true);
    final res = await _bridge.spectrogram(
      _pid,
      _tid,
      cols: _specCols,
      rows: 256,
      fftSize: _specFft,
      window: _specWindow,
      scale: _specScale,
      dbRange: _specDbRange,
    );
    if (!mounted || gen != _specGen) return;
    if (res['ok'] != true) {
      _c.refresh(() => _specLoading = false);
      _snack(res['error']?.toString() ?? '频谱分析失败');
      return;
    }
    // 先立即展示可交互的矢量频谱，不阻塞首帧；高分辨率位图在后台烘焙完成后无缝替换。
    _c.refresh(() {
      _specLoading = false;
      _spectro = res;
    });
    ui.Image? img;
    try {
      img = await _decodeSpecImage(res);
    } catch (_) {
      img = null;
    }
    if (img == null) return;
    if (!mounted || gen != _specGen) {
      img.dispose();
      return;
    }
    _c.refresh(() {
      _specImage?.dispose();
      _specImage = img;
    });
  }

  /// 把高分辨率频谱（默认 560×256）一次性烘焙成 RGBA 图像：
  /// 平移/缩放/播放头移动时只需一次 drawImageRect，不再每帧重画十几万个矢量矩形。
  Future<ui.Image?> _decodeSpecImage(Map<String, dynamic> spec) async {
    final cols = (spec['cols'] as List?) ?? const [];
    final rows = intOf(spec['rows'], 256);
    if (cols.isEmpty || rows <= 0) return null;
    final nCols = cols.length;
    final bytes = Uint8List(nCols * rows * 4);
    for (var c = 0; c < nCols; c++) {
      final col = cols[c];
      if (col is! List) continue;
      for (var r = 0; r < rows && r < col.length; r++) {
        final rgb = _specRgb(dblOf(col[r]).clamp(0.0, 1.0).toDouble());
        final idx = ((rows - 1 - r) * nCols + c) * 4; // 图像顶行 = 高频
        bytes[idx] = rgb[0];
        bytes[idx + 1] = rgb[1];
        bytes[idx + 2] = rgb[2];
        bytes[idx + 3] = 255;
      }
    }
    final completer = Completer<ui.Image?>();
    ui.decodeImageFromPixels(bytes, nCols, rows, ui.PixelFormat.rgba8888, (image) {
      if (!completer.isCompleted) completer.complete(image);
    }, rowBytes: nCols * 4);
    return completer.future;
  }

  Future<void> _openSpecSettings() async {
    var fft = _specFft;
    var win = _specWindow;
    var scale = _specScale;
    var db = _specDbRange;
    var cols = _specCols;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        Widget group(String title, List<Widget> children) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.muted)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: children),
              ]),
            );
        Widget chip(String label, bool active, VoidCallback onTap) => GestureDetector(
              onTap: onTap,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: active ? StudioColors.cyan.withValues(alpha: 0.18) : StudioColors.panel2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: active ? StudioColors.cyan : StudioColors.line),
                ),
                child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? StudioColors.cyan : StudioColors.soft)),
              ),
            );
        return Container(
          padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.paddingOf(ctx).bottom),
          decoration: BoxDecoration(
            color: StudioColors.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: StudioColors.line),
          ),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: StudioColors.lineStrong, borderRadius: BorderRadius.circular(100)))),
              const SizedBox(height: 12),
              Row(children: [
                Icon(Icons.tune_rounded, size: 18, color: StudioColors.cyan),
                const SizedBox(width: 7),
                Text('频谱显示设置（AU 风格）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: StudioColors.ink)),
              ]),
              const SizedBox(height: 4),
              Text('FFT 越大频率分辨率越高、时间定位越粗；动态范围只改变颜色映射，不改变音频。', style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.4)),
              const SizedBox(height: 14),
              group('FFT 大小（频率分辨率）', [
                for (final v in const [1024, 2048, 4096, 8192]) chip('$v', fft == v, () => setSheet(() => fft = v)),
              ]),
              group('窗函数（旁瓣与泄漏）', [
                for (final e in const [['hann', 'Hann 汉宁'], ['hamming', 'Hamming'], ['blackman', 'Blackman'], ['rectangular', '矩形']])
                  chip(e[1], win == e[0], () => setSheet(() => win = e[0])),
              ]),
              group('频率刻度', [
                chip('对数（更贴近听感）', scale == 'log', () => setSheet(() => scale = 'log')),
                chip('线性（频率等距）', scale == 'linear', () => setSheet(() => scale = 'linear')),
              ]),
              group('显示动态范围 dB', [
                for (final v in const [50.0, 60.0, 80.0, 96.0, 110.0]) chip('-${v.round()} dB', db == v, () => setSheet(() => db = v)),
              ]),
              group('时间采样（列数 / 时间精度）', [
                for (final e in const [[360, '标准 360'], [560, '高 560'], [720, '极致 720']]) chip(e[1] as String, cols == e[0], () => setSheet(() => cols = e[0] as int)),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(child: StudioButton(label: '恢复默认', icon: Icons.restart_alt_rounded, onTap: () => setSheet(() { fft = 2048; win = 'hann'; scale = 'log'; db = 80; cols = 560; }))),
                const SizedBox(width: 8),
                Expanded(child: StudioButton(label: '应用并重算', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx, true))),
              ]),
            ]),
          ),
        );
      }),
    );
    if (changed != true || !mounted) return;
    final isSame = fft == _specFft && win == _specWindow && scale == _specScale && db == _specDbRange && cols == _specCols;
    if (isSame) return;
    _c.refresh(() {
      _specFft = fft;
      _specWindow = win;
      _specScale = scale;
      _specDbRange = db;
      _specCols = cols;
    });
    await _loadSpectro(force: true);
  }

  Future<void> _loadPitch() async {
    if (_pitchLoading || _pitchLoaded) return;
    _c.refresh(() => _pitchLoading = true);
    final res = await _bridge.pitchNotes(_pid, _tid);
    if (!mounted) return;
    _c.refresh(() {
      _pitchLoading = false;
      _pitchLoaded = true;
      if (res['ok'] == true) {
        _notes = (res['notes'] as List? ?? []).whereType<Map>().map((e) => asStringMap(e)).toList();
        _contour = (res['contour'] as List? ?? []).whereType<Map>().map((e) => asStringMap(e)).toList();
      }
    });
    if (res['ok'] != true) _snack(res['error']?.toString() ?? '音高分析失败');
  }

  void _switchView(int v) {
    _c.refresh(() {
      _view = v;
      if (_dualView && _secondView == v) _secondView = v == _viewSpec ? _viewWave : _viewSpec;
    });
    _ensureViewsLoaded();
    _scheduleWaveDetail(immediate: true);
  }

  void _zoomBy(double factor) {
    final center = _playhead.clamp(_visibleStart(), _visibleEnd());
    final newPx = (_pxPerSec * factor).clamp(10.0, _maxPxPerSec).toDouble();
    _c.refresh(() {
      _pxPerSec = newPx;
      _scrollSec = (center - (_stageW / newPx) * 0.5).clamp(0.0, math.max(0.0, _duration - _stageW / newPx));
    });
    _scheduleWaveDetail();
  }

  void _fitView() {
    _c.refresh(() {
      _pxPerSec = (_stageW / math.max(0.05, _duration)).clamp(8.0, _maxPxPerSec).toDouble();
      _scrollSec = 0;
    });
    _scheduleWaveDetail();
  }

  /// AU 式「缩放到选区」：把当前时间选区铺满主画布宽度。
  void _zoomToSelection() {
    if (!_hasSelection || _selEnd - _selStart < 0.02) {
      _snack('请先在波形上拖出时间选区');
      return;
    }
    final span = _selEnd - _selStart;
    final newPx = (_stageW / span).clamp(10.0, _maxPxPerSec).toDouble();
    final vis = _stageW / newPx;
    _c.refresh(() {
      _pxPerSec = newPx;
      _scrollSec = ( _selStart - vis * 0.03).clamp(0.0, math.max(0.0, _duration - vis)).toDouble();
    });
    _scheduleWaveDetail(immediate: true);
  }

  void _onOverviewViewStart(double s) {
    final ns = s.clamp(0.0, _maxScroll()).toDouble();
    if ((ns - _scrollSec).abs() < 1e-4) return;
    _c.refresh(() => _scrollSec = ns);
    _scheduleWaveDetail();
  }

  /// 全览视口窗左右边缘拖动：右边缘固定/左边缘固定地调整缩放跨度
  void _onOverviewViewport(double scrollSec, double visibleDur) {
    if (_stageW <= 1 || _duration <= 0) return;
    final vis = visibleDur.clamp(0.02, _duration).toDouble();
    final newPx = (_stageW / vis).clamp(8.0, 4000.0).toDouble();
    final visNow = _stageW / newPx;
    final maxS = math.max(0.0, _duration - visNow);
    final ns = scrollSec.clamp(0.0, maxS).toDouble();
    if ((newPx - _pxPerSec).abs() < 0.01 && (ns - _scrollSec).abs() < 1e-4) return;
    _c.refresh(() {
      _pxPerSec = newPx;
      _scrollSec = ns;
    });
    _scheduleWaveDetail();
  }

  void _centerOnTime(double t) {
    final vis = _visibleDur();
    _c.refresh(() => _scrollSec = (t - vis * 0.5).clamp(0.0, _maxScroll()).toDouble());
    _scheduleWaveDetail();
  }

  Future<void> _toggleLoop() async {
    if (_busy || _previewBusy) return;
    final next = !_loop;
    _c.refresh(() => _loop = next);
    if (_playing || _paused) {
      final double s;
      final double e;
      if (_hasSelection) {
        s = _selStart;
        e = _selEnd;
      } else if (next) {
        s = 0;
        e = _duration;
      } else {
        s = _playhead.clamp(0.0, math.max(0.0, _duration - 0.03)).toDouble();
        e = _duration;
      }
      await _playSegment(s, e);
    }
  }

  Future<void> _addMarkerAtPlayhead() async {
    if (_playhead <= 0.02 || _playhead >= _duration - 0.02) {
      _snack('请先把播放头移到音频内部（距两端超过 0.02 秒）');
      return;
    }
    final at = _playhead;
    final res = await _runEdit({'op': 'addMarker', 'atSec': at});
    if (res['ok'] == true) _snack('已在 ${studioFmtTime(at)} 添加标记');
  }

  Future<void> _clearMarkers() async {
    if (_markers.isEmpty) return;
    final res = await _runEdit({'op': 'clearMarkers'});
    if (res['ok'] == true) _snack('已清除全部标记（可撤销）');
  }

  Future<void> _openMarkerSheet() async {
    await showStudioSheet<void>(
      context,
      title: '标记',
      subtitle: '在播放头位置添加时间标记；点按列表跳转到标记。标记显示在波形与全览条上，可撤销',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
        shrinkWrap: true,
        children: [
          Row(children: [
            Expanded(
              child: StudioChip(
                label: '在播放头添加标记',
                icon: Icons.flag_rounded,
                active: true,
                accent: StudioColors.amber,
                onTap: () {
                  Navigator.pop(context);
                  _addMarkerAtPlayhead();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: StudioChip(
                label: '清除全部标记',
                icon: Icons.outlined_flag_rounded,
                accent: StudioColors.coral,
                onTap: _markers.isEmpty
                    ? null
                    : () {
                        Navigator.pop(context);
                        _clearMarkers();
                      },
              ),
            ),
          ]),
          const SizedBox(height: 10),
          if (_markers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text('暂无标记 · 当前播放头 ${studioFmtTime(_playhead)}',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
            )
          else
            ...List.generate(_markers.length, (i) {
              final m = _markers[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: StudioColors.panel,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Navigator.pop(context);
                      _centerOnTime(m);
                      _seekTo(m);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
                      child: Row(children: [
                        Icon(Icons.flag_rounded, size: 15, color: StudioColors.amber),
                        const SizedBox(width: 8),
                        Expanded(child: Text('标记 ${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.ink))),
                        Text(studioFmtTime(m), style: TextStyle(fontSize: 11.5, color: StudioColors.soft, fontFeatures: const [FontFeature.tabularFigures()])),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded, size: 17, color: StudioColors.muted),
                      ]),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 舞台（波形 / 频谱 / 音高）
  // -------------------------------------------------------------------------
  String get _rateTxt => _rate % 1000 == 0 ? '${_rate ~/ 1000}' : (_rate / 1000).toStringAsFixed(1);

  String get _projTitle => _project['name']?.toString() ?? '未命名工程';

  List<Widget> _topActions() => [
        if (_project['originMultiId'] != null)
          StudioIcon(icon: Icons.save_alt_rounded, tooltip: tr('写回多轨音轨'), onTap: _busy ? null : _commitBack),
        if (_busy)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.cyan)),
          ),
        StudioIcon(icon: Icons.undo_rounded, tooltip: tr('撤销'), onTap: _busy ? null : _undo),
        StudioIcon(icon: Icons.redo_rounded, tooltip: tr('重做'), onTap: _busy ? null : _redo),
        StudioIcon(icon: Icons.ios_share_rounded, tooltip: tr('导出'), onTap: _busy ? null : _openExportSheet),
      ];

  String _loudnessShort() {
    final l = _loudness;
    if (l == null || l['isEmpty'] == true) return '';
    final integrated = dblOf(l['integratedLufs'], -70);
    final tp = dblOf(l['truePeakDb'], -120);
    return '${integrated.toStringAsFixed(1)} LUFS · TP ${tp.toStringAsFixed(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
        return StudioWorkbenchScaffold(
          topBar: landscape
              ? null
              : StudioTopBar(
                  title: _projTitle,
                  subtitle: '单轨 · $_trackName · $_rateTxt kHz · ${_channels == 2 ? '立体声' : '单声道'} · ${_busy ? '处理中…' : '自动保存 r$_revision'}',
                  actions: _topActions(),
                ),
          body: _editorBody(context),
        );
      },
    );
  }

  /// 横屏紧凑顶栏：合并标题/响度/时间/播放/循环/撤销重做/导出，把整块高度让给波形舞台。
  Widget _landscapeTopBar() {
    final loud = _loudnessShort();
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 2, 8, 2),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        StudioIcon(icon: Icons.arrow_back_ios_new_rounded, compact: true, size: 15, tooltip: tr('返回'), onTap: () => Navigator.of(context).pop()),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Text(_projTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: StudioColors.ink)),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            loud.isEmpty ? '单轨 · $_trackName · $_rateTxt kHz' : '$_rateTxt kHz · $loud LUFS',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9.6, color: StudioColors.muted, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
        if (_hasSelection)
          StudioIcon(icon: Icons.deselect_rounded, compact: true, size: 16, tooltip: tr('清除选区'), onTap: _clearSelection),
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
          onTap: _busy ? null : _togglePlay,
          tooltip: _playing ? '暂停' : (_paused ? '继续' : '播放（含机架效果）'),
        ),
        StudioIcon(icon: Icons.stop_rounded, compact: true, size: 19, tooltip: tr('停止'), onTap: _playing || _paused ? _stopPlayback : null),
        StudioIcon(icon: Icons.repeat_rounded, compact: true, size: 17, active: _loop, tooltip: tr('循环试听（选区/整段）'), onTap: _busy ? null : _toggleLoop),
        if (_project['originMultiId'] != null)
          StudioIcon(icon: Icons.save_alt_rounded, compact: true, size: 17, tooltip: tr('写回多轨音轨'), onTap: _busy ? null : _commitBack),
        if (_busy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.cyan)),
          ),
        StudioIcon(icon: Icons.undo_rounded, compact: true, size: 18, tooltip: tr('撤销'), onTap: _busy ? null : _undo),
        StudioIcon(icon: Icons.redo_rounded, compact: true, size: 18, tooltip: tr('重做'), onTap: _busy ? null : _redo),
        StudioIcon(icon: Icons.ios_share_rounded, compact: true, size: 18, tooltip: tr('导出'), onTap: _busy ? null : _openExportSheet),
      ]),
    );
  }

  Widget _editorBody(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape) {
      // 手机横屏：顶部一条紧凑控制栏 → 全宽主舞台 → 全览条 → 视图/波高缩放行 → 底部工具；不再用占宽的右侧栏
      return Column(children: [
        _landscapeTopBar(),
        Expanded(child: _stagePanel()),
        _overviewBar(compact: true),
        _viewBar(compact: true),
        _bottomTools(compact: true),
      ]);
    }
    return Column(children: [
      _transportBar(),
      _viewBar(),
      Expanded(child: _stagePanel()),
      _overviewBar(),
      _loudnessBar(),
      _selectionRibbon(),
      _bottomTools(),
    ]);
  }

  Widget _overviewBar({bool compact = false}) {
    final peaks = _peaks.isNotEmpty
        ? _peaks
        : <double>[
            for (var i = 0; i + 1 < _wave.length; i += 2) math.max(_wave[i].abs(), _wave[i + 1].abs()),
          ];
    return StudioOverviewStrip(
      height: compact ? 34 : 40,
      duration: _duration,
      scrollSec: _scrollSec.clamp(0.0, _maxScroll()).toDouble(),
      visibleDur: _visibleDur().clamp(0.01, math.max(0.01, _duration)).toDouble(),
      playhead: _playhead,
      peaks: peaks,
      selStart: _selStart,
      selEnd: _selEnd,
      hasSelection: _hasSelection,
      markers: _markers,
      accent: StudioColors.cyan,
      onViewStart: _onOverviewViewStart,
      onViewportChanged: _onOverviewViewport,
      onFit: _fitView,
    );
  }

  Widget _stagePanel() {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return Padding(
      padding: landscape ? const EdgeInsets.fromLTRB(8, 2, 8, 2) : const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Container(
        decoration: BoxDecoration(
          color: StudioColors.bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: StudioColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Positioned.fill(child: _buildStage()),
          if (_busy || _specLoading || _pitchLoading)
            Positioned.fill(
              child: Container(
                color: StudioColors.overlay,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: StudioColors.cyan)),
                    SizedBox(height: 10),
                    Text(_busy ? '离线渲染处理中…' : (_specLoading ? '正在生成频谱图…' : '正在检测音符与音高曲线…'),
                        style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
                  ]),
                ),
              ),
            ),
          if (_previewBusy)
            Positioned(
              top: 32,
              right: 10,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(8), border: Border.all(color: StudioColors.line)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.8, color: StudioColors.amber)),
                  SizedBox(width: 6),
                  Text('渲染试听', style: TextStyle(fontSize: 10, color: StudioColors.amber)),
                ]),
              ),
            ),
          if (_waveLoading &&
              !_busy &&
              !_specLoading &&
              !_pitchLoading &&
              (_view == _viewWave || (_dualView && _secondView == _viewWave)))
            Positioned(
              left: 10,
              top: 26,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: StudioColors.panel.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: StudioColors.line),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6, color: StudioColors.cyan)),
                    const SizedBox(width: 6),
                    Text('正在加载真实波形…', style: TextStyle(fontSize: 9.8, color: StudioColors.soft)),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _loudnessBar() {
    String txt;
    Color col = StudioColors.green;
    final l = _loudness;
    if (_loudnessLoading && l == null) {
      txt = '响度计量中…';
      col = StudioColors.muted;
    } else if (l == null || l['isEmpty'] == true) {
      txt = '响度：暂无音频数据';
      col = StudioColors.muted;
    } else {
      final integrated = dblOf(l['integratedLufs'], -70);
      final tp = dblOf(l['truePeakDb'], -120);
      final rms = dblOf(l['rmsDb'], -120);
      final lra = dblOf(l['lra']);
      final momentary = l['momentary'];
      double mNow = integrated;
      if (momentary is List && momentary.isNotEmpty) {
        final idx = (_playhead / math.max(0.01, dblOf(l['blockSec'], 0.1))).round().clamp(0, momentary.length - 1);
        mNow = dblOf(momentary[idx], integrated);
      }
      txt = '综合 ${integrated.toStringAsFixed(1)} LUFS · 瞬时 ${mNow.toStringAsFixed(1)} · TP ${tp.toStringAsFixed(1)} dBTP · RMS ${rms.toStringAsFixed(1)} dBFS · LRA ${lra.toStringAsFixed(1)} LU';
      col = tp > -0.1 ? StudioColors.coral : (integrated > -9 ? StudioColors.amber : (integrated < -30 ? StudioColors.cyan : StudioColors.green));
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(10), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Icon(Icons.volume_up_rounded, size: 13, color: col),
        const SizedBox(width: 5),
        Expanded(child: Text(txt, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: col, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]),
    );
  }

  Future<void> _openWaveHeightSheet() async {
    await showStudioSheet<void>(
      context,
      title: '波形显示',
      subtitle: 'AU 式真实波形；高度 1.0× 自动适配可见区不截断，也可在波形上双指上下张合拉伸波高（仅显示，不改音频数值）',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ParamSlider(
              label: '波形显示高度（仅显示）',
              value: _waveZoom.clamp(0.25, 8.0).toDouble(),
              min: 0.25,
              max: 8.0,
              decimals: 2,
              unit: '×',
              hint: '1.00× = 自动填满可见区全范围（按可见区最大振幅归一化）',
              accent: StudioColors.cyan,
              onChanged: (v) => _c.refresh(() => _waveZoom = v),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: StudioChip(label: '自动 1.0×', active: (_waveZoom - 1.0).abs() < 0.01, accent: StudioColors.green, onTap: () => _c.refresh(() => _waveZoom = 1.0))),
              const SizedBox(width: 6),
              Expanded(child: StudioChip(label: '2.0×', active: (_waveZoom - 2.0).abs() < 0.01, accent: StudioColors.amber, onTap: () => _c.refresh(() => _waveZoom = 2.0))),
              const SizedBox(width: 6),
              Expanded(child: StudioChip(label: '4.0×', active: (_waveZoom - 4.0).abs() < 0.01, accent: StudioColors.coral, onTap: () => _c.refresh(() => _waveZoom = 4.0))),
            ]),
          ]),
        );
      }),
    );
  }

  Widget _transportBar() {
    return Container(
      margin: EdgeInsets.fromLTRB(10, 6, 10, 2),
      padding: EdgeInsets.fromLTRB(12, 8, 8, 8),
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
            Row(children: [
              Container(width: 5, height: 5, decoration: BoxDecoration(color: _chainDirty ? StudioColors.amber : StudioColors.green, shape: BoxShape.circle)),
              SizedBox(width: 4),
              Expanded(
                child: Text(_chainDirty ? '机架已改动 · 试听与导出将生效' : (_hasSelection ? '将播放选区' : '将播放整段 / 播放头起'),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: StudioColors.muted)),
              ),
            ]),
          ]),
        ),
        StudioIcon(
          icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 26,
          color: StudioColors.onAccent,
          active: true,
          onTap: _busy ? null : _togglePlay,
          tooltip: _playing ? '暂停' : (_paused ? '继续' : '播放（含机架效果）'),
        ),
        SizedBox(width: 2),
        StudioIcon(icon: Icons.stop_rounded, tooltip: tr('停止'), onTap: _playing || _paused ? _stopPlayback : null),
        StudioIcon(
          icon: Icons.skip_previous_rounded,
          tooltip: tr('回到选区/开头'),
          onTap: () => _seekTo(_hasSelection ? _selStart : 0),
        ),
        StudioIcon(
          icon: Icons.repeat_rounded,
          tooltip: _loop ? '循环试听：开（选区或整段）' : '循环试听：关',
          active: _loop,
          size: 19,
          onTap: _busy ? null : _toggleLoop,
        ),
      ]),
    );
  }

  Widget _viewBar({bool compact = false}) {
    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        StudioChip(label: '波形', icon: Icons.show_chart_rounded, active: _view == _viewWave, onTap: () => _switchView(_viewWave)),
        SizedBox(width: 6),
        StudioChip(label: '频谱', icon: Icons.grain_rounded, active: _view == _viewSpec, onTap: () => _switchView(_viewSpec)),
        SizedBox(width: 6),
        StudioChip(label: '音高', icon: Icons.music_note_rounded, active: _view == _viewPitch, onTap: () => _switchView(_viewPitch)),
        SizedBox(width: 6),
        StudioChip(
          label: '双图',
          icon: Icons.vertical_split_rounded,
          active: _dualView,
          accent: StudioColors.violet,
          onTap: () {
            _c.refresh(() {
              _dualView = !_dualView;
              if (_dualView && _secondView == _view) _secondView = _view == _viewSpec ? _viewWave : _viewSpec;
            });
            _ensureViewsLoaded();
            _scheduleWaveDetail(immediate: true);
          },
        ),
        if (_dualView) ...[
          SizedBox(width: 6),
          StudioChip(
            label: '副图：${_viewLabel(_secondView)}',
            icon: Icons.swap_vert_rounded,
            active: true,
            accent: StudioColors.amber,
            onTap: () {
              _c.refresh(() {
                var nxt = (_secondView + 1) % 3;
                if (nxt == _view) nxt = (nxt + 1) % 3;
                _secondView = nxt;
              });
              _ensureViewsLoaded();
              _scheduleWaveDetail(immediate: true);
            },
          ),
        ],
        if (compact && _hasSelection) ...[
          SizedBox(width: 6),
          StudioChip(label: '清除选区', icon: Icons.deselect_rounded, accent: StudioColors.amber, onTap: _clearSelection),
        ],
      ]),
    );

    final amp = StudioWaveAmpBar(
      value: _waveZoom,
      min: 0.25,
      max: 8.0,
      accent: StudioColors.cyan,
      compact: compact,
      onChanged: (v) => _c.refresh(() => _waveZoom = v),
      onReset: () => _c.refresh(() => _waveZoom = 1.0),
      onOpenSheet: _openWaveHeightSheet,
    );

    final coreIcons = <Widget>[
      StudioIcon(
        icon: _handTool ? Icons.pan_tool_alt_rounded : Icons.touch_app_rounded,
        active: _handTool,
        compact: compact,
        size: 18,
        tooltip: _handTool ? '平移工具（点按切回选择）' : '选择工具（点按切到平移）',
        onTap: () => _c.refresh(() => _handTool = !_handTool),
      ),
      StudioIcon(icon: Icons.zoom_out_rounded, compact: compact, size: 18, tooltip: tr('缩小'), onTap: () => _zoomBy(0.72)),
      StudioIcon(icon: Icons.zoom_in_rounded, compact: compact, size: 18, tooltip: tr('放大'), onTap: () => _zoomBy(1.38)),
      StudioIcon(icon: Icons.fit_screen_rounded, compact: compact, size: 18, tooltip: tr('适配全览'), onTap: _fitView),
    ];
    final extraIcons = <Widget>[
      StudioIcon(
        icon: Icons.sync_rounded,
        active: _autoFollow,
        compact: compact,
        size: 18,
        tooltip: _autoFollow ? '自动跟随播放：开（播放时翻页跟随）' : '自动跟随播放：关',
        onTap: () => _c.refresh(() => _autoFollow = !_autoFollow),
      ),
      StudioIcon(
        icon: Icons.zoom_in_map_rounded,
        compact: compact,
        size: 18,
        tooltip: tr('缩放到选区'),
        onTap: _hasSelection && _selEnd - _selStart > 0.02 ? _zoomToSelection : null,
      ),
    ];

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 3, 6, 2),
        child: Row(children: [
          Expanded(child: chips),
          const SizedBox(width: 6),
          SizedBox(width: 190, child: amp),
          ...extraIcons,
          ...coreIcons,
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Column(children: [
        chips,
        const SizedBox(height: 5),
        Row(children: [
          Expanded(child: amp),
          ...extraIcons,
          ...coreIcons,
        ]),
      ]),
    );
  }

  String _viewLabel(int v) => v == _viewWave ? '波形' : (v == _viewSpec ? '频谱' : '音高');

  void _ensureViewsLoaded() {
    final views = <int>{_view, if (_dualView) _secondView};
    if (views.contains(_viewSpec) && _spectro == null && !_specLoading) _loadSpectro();
    if (views.contains(_viewPitch) && !_pitchLoaded && !_pitchLoading) _loadPitch();
  }

  Widget _buildStage() {
    return LayoutBuilder(builder: (context, c) {
      _stageW = c.maxWidth;
      if (!_dualView) {
        _stageH = c.maxHeight;
        return _stageFor(_view);
      }
      final paneH = math.max(60.0, (c.maxHeight - 7) / 2);
      _stageH = paneH;
      return Column(children: [
        Expanded(child: _stageFor(_view)),
        Container(height: 1, color: StudioColors.line),
        Expanded(child: IgnorePointer(child: _stageFor(_secondView))),
      ]);
    });
  }

  Widget _stageFor(int v) {
    if (v == _viewWave) return _waveStage();
    if (v == _viewSpec) return _specStage();
    return _pitchStage();
  }

  void _onScaleStart(ScaleStartDetails d) {
    _gStartPx = _pxPerSec;
    _gStartScroll = _scrollSec;
    _gStartFocalX = d.localFocalPoint.dx;
    _gStartFocalY = d.localFocalPoint.dy;
    _gScaleAtSwitch = 1.0;
    _gPinchStartZoom = _waveZoom;
    _gPinchVAtSwitch = 1.0;
    _gPinchHAtSwitch = 1.0;
    _gPinchAxis = '';
    _gAnchorTime = _timeAtDx(d.localFocalPoint.dx);
    if (d.pointerCount >= 2) {
      _gMode = 'pinch';
      return;
    }
    if (_view == _viewPitch) {
      final hit = _noteAt(d.localFocalPoint);
      if (hit != null && !_handTool) {
        _gMode = 'pitchDrag';
        _dragNoteId = hit['id']?.toString();
        _dragNoteSemis = 0;
        _c.refresh(() => _selectedNoteId = _dragNoteId);
        return;
      }
      _gMode = 'pan';
      return;
    }
    if (_handTool) {
      _gMode = 'pan';
      return;
    }
    _gMode = _view == _viewSpec ? 'specSelect' : 'select';
    if (_view == _viewSpec) {
      final plotH = math.max(1.0, _stageH - 24);
      _gAnchorFreq = _freqAtDy((d.localFocalPoint.dy - 24).clamp(0.0, plotH), plotH);
    }
  }

  double _midiAtPy(double dy) {
    final plotTop = 24.0;
    final plotH = math.max(1.0, _stageH - plotTop - 10);
    final range = _pitchRange();
    final lo = range[0], hi = range[1];
    return hi - ((dy - plotTop) / plotH).clamp(0.0, 1.0) * (hi - lo);
  }

  Map<String, dynamic>? _noteAt(Offset p) {
    if (p.dx < 34) return null;
    final midi = _midiAtPy(p.dy);
    final t = _timeAtDx(p.dx);
    Map<String, dynamic>? best;
    double bestScore = 1e9;
    for (final n in _notes) {
      final ns = dblOf(n['startSec']), ne = dblOf(n['endSec']);
      final nm = dblOf(n['medianMidi'], dblOf(n['midi'], 60));
      if (t >= ns - 0.03 && t <= ne + 0.03 && (midi - nm).abs() <= 1.5) {
        final score = (midi - nm).abs();
        if (score < bestScore) {
          bestScore = score;
          best = n;
        }
      }
    }
    return best;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      if (_gMode != 'pinch') {
        _gMode = 'pinch';
        _gStartPx = _pxPerSec;
        _gStartScroll = _scrollSec;
        _gStartFocalX = d.localFocalPoint.dx;
        _gScaleAtSwitch = d.scale == 0 ? 1.0 : d.scale;
        _gPinchStartZoom = _waveZoom;
        _gPinchVAtSwitch = d.verticalScale == 0 ? 1.0 : d.verticalScale;
        _gPinchHAtSwitch = d.horizontalScale == 0 ? 1.0 : d.horizontalScale;
        _gPinchAxis = '';
      }
      final relV = d.verticalScale / (_gPinchVAtSwitch == 0 ? 1.0 : _gPinchVAtSwitch);
      final relH = d.horizontalScale / (_gPinchHAtSwitch == 0 ? 1.0 : _gPinchHAtSwitch);
      // 波形视图：双指上下张合 = 拉伸/压缩波形显示高度（仅显示，不改音频数值）；
      // 双指左右张合 = 时间轴缩放。首次出现明显方向后锁定，避免抖动。
      if (_view == _viewWave) {
        if (_gPinchAxis.isEmpty) {
          final dv = relV > 0 ? math.log(relV).abs() : 0.0;
          final dh = relH > 0 ? math.log(relH).abs() : 0.0;
          if (math.max(dv, dh) > 0.025) {
            if (dv > dh * 1.18) {
              _gPinchAxis = 'amp';
            } else {
              // 斜向/横向捏合默认时间缩放，保持常见双指缩放操作可用
              _gPinchAxis = 'time';
            }
          }
        }
        if (_gPinchAxis == 'amp') {
          final nz = (_gPinchStartZoom * relV).clamp(0.25, 8.0).toDouble();
          if ((nz - _waveZoom).abs() > 0.0005) {
            _c.refresh(() => _waveZoom = nz);
          }
          return;
        }
        if (_gPinchAxis.isEmpty) return;
      }
      final rel = d.scale / (_gScaleAtSwitch == 0 ? 1.0 : _gScaleAtSwitch);
      final newPx = (_gStartPx * rel).clamp(10.0, _maxPxPerSec).toDouble();
      final anchorTime = _gStartScroll + _gStartFocalX / _gStartPx;
      final newScroll = (anchorTime - d.localFocalPoint.dx / newPx).clamp(0.0, math.max(0.0, _duration - _stageW / newPx)).toDouble();
      _c.refresh(() {
        _pxPerSec = newPx;
        _scrollSec = newScroll;
      });
      _scheduleWaveDetail();
      return;
    }
    if (_gMode == 'pinch') return;
    if (_gMode == 'pitchDrag' && _dragNoteId != null) {
      final range = _pitchRange();
      final plotH = math.max(1.0, _stageH - 24 - 10);
      final deltaMidi = -(d.localFocalPoint.dy - _gStartFocalY) / plotH * (range[1] - range[0]);
      _c.refresh(() => _dragNoteSemis = deltaMidi.clamp(-12.0, 12.0).toDouble());
      return;
    }
    if (_gMode == 'pan') {
      final newScroll = (_gStartScroll - (d.localFocalPoint.dx - _gStartFocalX) / _pxPerSec).clamp(0.0, _maxScroll());
      _c.refresh(() => _scrollSec = newScroll);
      _scheduleWaveDetail();
      return;
    }
    if (_gMode == 'select') {
      final t = _timeAtDx(d.localFocalPoint.dx);
      _c.refresh(() {
        _hasSelection = true;
        _hasFreqSel = false;
        _selStart = math.min(_gAnchorTime, t);
        _selEnd = math.max(_gAnchorTime, t);
        if (_selEnd - _selStart < 0.008) _hasSelection = false;
      });
      return;
    }
    if (_gMode == 'specSelect') {
      final t = _timeAtDx(d.localFocalPoint.dx);
      final plotH = math.max(1.0, _stageH - 24);
      final f = _freqAtDy((d.localFocalPoint.dy - 24).clamp(0.0, plotH), plotH);
      _c.refresh(() {
        _hasSelection = true;
        _hasFreqSel = true;
        _selStart = math.min(_gAnchorTime, t);
        _selEnd = math.max(_gAnchorTime, t);
        _selFLow = math.min(_gAnchorFreq, f);
        _selFHigh = math.max(_gAnchorFreq, f);
        if (_selEnd - _selStart < 0.008 && (_selFHigh / math.max(1.0, _selFLow)) < 1.02) _hasSelection = false;
      });
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final mode = _gMode;
    _gMode = '';
    _gPinchAxis = '';
    if (mode == 'pinch' || mode == 'pan' || mode == 'select') {
      _scheduleWaveDetail();
    }
    if (mode == 'pitchDrag' && _dragNoteId != null) {
      final id = _dragNoteId!;
      final semis = _dragNoteSemis;
      _c.refresh(() {
        _dragNoteId = null;
        _dragNoteSemis = 0;
      });
      if (semis.abs() > 0.04) _applyNoteDrag(id, semis);
    }
  }

  Future<void> _applyNoteDrag(String noteId, double semis) async {
    Map<String, dynamic>? note;
    for (final n in _notes) {
      if (n['id']?.toString() == noteId) {
        note = n;
        break;
      }
    }
    if (note == null) return;
    final res = await _runEdit({
      'op': 'notePitch',
      'startSec': dblOf(note['startSec']),
      'endSec': dblOf(note['endSec']),
      'semitones': semis,
    });
    if (res['ok'] == true) {
      _snack('已${semis > 0 ? '升' : '降'}调 ${semis.abs().toStringAsFixed(2)} 半音（可撤销）');
    }
  }

  Widget _waveStage() {
    return LayoutBuilder(builder: (context, c) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          if (d.localPosition.dy < 24) {
            _seekTo(_timeAtDx(d.localPosition.dx));
          } else {
            _seekTo(_timeAtDx(d.localPosition.dx));
          }
        },
        onDoubleTap: _fitView,
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: CustomPaint(
          painter: _WavePainter(
            peaks: _peaks,
            wave: _wave,
            detail: _waveDetail,
            waveLoading: _waveLoading,
            waveError: _waveError,
            waveZoom: _waveZoom,
            duration: _duration,
            scrollSec: _scrollSec,
            pxPerSec: _pxPerSec,
            selStart: _selStart,
            selEnd: _selEnd,
            hasSelection: _hasSelection,
            playhead: _playhead,
            markers: _markers,
          ),
          child: SizedBox.expand(),
        ),
      );
    });
  }

  Widget _specStage() {
    final winLabel = switch (_specWindow) { 'hamming' => 'Hamming', 'blackman' => 'Blackman', 'rectangular' => '矩形', _ => 'Hann' };
    final info = 'FFT $_specFft · $winLabel · ${_specScale == 'log' ? '对数' : '线性'} · -${_specDbRange.round()} dB';
    return LayoutBuilder(builder: (context, c) {
      if (_spectro == null && !_specLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _loadSpectro());
      }
      return Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _seekTo(_timeAtDx(d.localPosition.dx)),
            onDoubleTap: _fitView,
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            child: CustomPaint(
              painter: _SpecPainter(
                spec: _spectro,
                image: _specImage,
                duration: _duration,
                scrollSec: _scrollSec,
                pxPerSec: _pxPerSec,
                selStart: _selStart,
                selEnd: _selEnd,
                hasSelection: _hasSelection,
                hasFreqSel: _hasFreqSel,
                selFLow: _selFLow,
                selFHigh: _selFHigh,
                playhead: _playhead,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        if (_specLoading)
          Positioned(
            left: 42,
            top: 31,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: StudioColors.panel.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(100), border: Border.all(color: StudioColors.line)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: StudioColors.cyan)),
                const SizedBox(width: 5),
                Text('重算频谱…', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: StudioColors.soft)),
              ]),
            ),
          ),
        Positioned(
          right: 6,
          top: 31,
          child: GestureDetector(
            key: const ValueKey('spec_display_settings'),
            onTap: _openSpecSettings,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: StudioColors.panel.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: StudioColors.lineStrong.withValues(alpha: 0.7)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.tune_rounded, size: 12, color: StudioColors.cyan),
                const SizedBox(width: 4),
                Text(info, style: TextStyle(fontSize: 9.2, fontWeight: FontWeight.w700, color: StudioColors.soft)),
                const SizedBox(width: 2),
                Icon(Icons.expand_more_rounded, size: 13, color: StudioColors.cyan),
              ]),
            ),
          ),
        ),
      ]);
    });
  }

  List<double> _pitchRange() {
    if (_notes.isEmpty) return [48, 72];
    double lo = 1000, hi = -1000;
    for (final n in _notes) {
      final m = dblOf(n['medianMidi'], dblOf(n['midi'], 60));
      lo = math.min(lo, m);
      hi = math.max(hi, m);
    }
    var a = (lo.floor() - 2).clamp(24, 96);
    var b = (hi.ceil() + 2).clamp(24, 108);
    if (b - a < 12) {
      final mid = (a + b) ~/ 2;
      a = (mid - 6).clamp(24, 90);
      b = a + 12;
    }
    return [a.toDouble(), b.toDouble()];
  }

  void _onPitchTap(TapUpDetails d) {
    final plotTop = 24.0;
    final plotH = math.max(1.0, _stageH - plotTop - 10);
    final range = _pitchRange();
    final lo = range[0], hi = range[1];
    final midi = hi - ((d.localPosition.dy - plotTop) / plotH).clamp(0.0, 1.0) * (hi - lo);
    final t = _timeAtDx(d.localPosition.dx);
    Map<String, dynamic>? hit;
    for (final n in _notes) {
      final ns = dblOf(n['startSec']), ne = dblOf(n['endSec']);
      final nm = dblOf(n['medianMidi'], dblOf(n['midi'], 60));
      if (t >= ns - 0.02 && t <= ne + 0.02 && (midi - nm).abs() <= 1.1) {
        hit = n;
        break;
      }
    }
    if (hit != null) {
      _c.refresh(() => _selectedNoteId = hit!['id']?.toString());
      _openNoteSheet(hit);
    } else {
      _c.refresh(() => _selectedNoteId = null);
      _seekTo(t);
    }
  }

  Widget _pitchStage() {
    return LayoutBuilder(builder: (context, c) {
      if (!_pitchLoaded && !_pitchLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _loadPitch());
      }
      final range = _pitchRange();
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _onPitchTap,
        onDoubleTap: _fitView,
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: Stack(children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _PitchPainter(
                notes: _notes,
                contour: _contour,
                duration: _duration,
                scrollSec: _scrollSec,
                pxPerSec: _pxPerSec,
                loMidi: range[0],
                hiMidi: range[1],
                playhead: _playhead,
                selectedNoteId: _selectedNoteId,
                dragNoteId: _dragNoteId,
                dragSemis: _dragNoteSemis,
              ),
            ),
          ),
          if (_pitchLoaded && _notes.isEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 18,
              child: Text('未检测到稳定音符（需要 60 ms 以上、有明显音高的浊音段）；长音/唱歌/哼鸣更容易检测。',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: StudioColors.soft, height: 1.5)),
            ),
          Positioned(
            left: 10,
            top: 28,
            child: Row(children: [
              StudioChip(label: '全部自动修音', icon: Icons.auto_fix_high_rounded, active: true, accent: StudioColors.amber, onTap: _pitchLoaded && _notes.isNotEmpty && !_busy ? _autoCorrectPitch : null),
              SizedBox(width: 6),
              if (_notes.isNotEmpty) Text('${_notes.length} 个音符 · 上下拖动音符改音高 · 点按精修', style: TextStyle(fontSize: 10, color: StudioColors.muted)),
            ]),
          ),
        ]),
      );
    });
  }

  Widget _selectionRibbon() {
    final has = _hasSelection && _selEnd > _selStart;
    final dur = has ? _selEnd - _selStart : 0.0;
    return Container(
      margin: EdgeInsets.fromLTRB(10, 4, 10, 2),
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Icon(Icons.fact_check_rounded, size: 14, color: has ? StudioColors.amber : StudioColors.muted),
        SizedBox(width: 5),
        Expanded(
          child: Text(
            has
                ? '选区 ${studioFmtTime(_selStart)} → ${studioFmtTime(_selEnd)} · 时长 ${studioFmtTime(dur)}${_hasFreqSel ? ' · 频段 ${_selFLow.round()}–${_selFHigh.round()} Hz' : ''}'
                : (_view == _viewSpec ? '在频谱上拖出「时间 × 频率」选区；双指缩放，手形工具平移' : (_view == _viewPitch ? '点按音符 blob 可单独修音高；双指缩放时间轴' : '拖动建立时间选区；双指横向缩放时间轴，双指上下张合拉伸波高（仅显示）')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: has ? StudioColors.amber : StudioColors.soft, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
        if (has) ...[
          StudioChip(label: '清除', onTap: _clearSelection),
          SizedBox(width: 4),
        ],
        StudioChip(label: '全选', onTap: _selectAll),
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
          _toolBtn('剪辑', Icons.content_cut_rounded, _openClipSheet, StudioColors.cyan, compact: compact),
          _toolBtn('修复', Icons.healing_rounded, _openRepairMenu, StudioColors.green, compact: compact),
          _toolBtn('降噪', Icons.noise_control_off_rounded, _oneTapDenoise, StudioColors.green, compact: compact),
          _toolBtn('人声', Icons.record_voice_over_rounded, _vocalSeparation, StudioColors.teal, compact: compact),
          _toolBtn('效果机架', Icons.tune_rounded, _openRackSheet, StudioColors.violet, compact: compact),
          _toolBtn('EQ', Icons.equalizer_rounded, _openEqSheet, StudioColors.amber, compact: compact),
          _toolBtn('音高', Icons.music_note_rounded, () => _switchView(_viewPitch), StudioColors.teal, compact: compact),
          _toolBtn('标记', Icons.flag_rounded, _openMarkerSheet, StudioColors.amber, compact: compact),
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
            padding: compact ? EdgeInsets.symmetric(horizontal: 9, vertical: 6) : EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.35)),
            ),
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

  // -------------------------------------------------------------------------
  // 剪辑面板
  // -------------------------------------------------------------------------
  Future<void> _openClipSheet() async {
    await showStudioSheet<void>(
      context,
      title: '剪辑 · 波形工具',
      subtitle: '对选区或整段执行非破坏式离线编辑，源文件保留；每一步均可撤销',
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 26),
        shrinkWrap: true,
        children: [
          _selSummaryCard(),
          SizedBox(height: 10),
          _clipTile(Icons.crop_rounded, '裁剪到选区', '只保留选区内容，其余删除', () => _editWithSelection('trim', requireSel: true, toast: '已裁剪到选区')),
          _clipTile(Icons.delete_outline_rounded, '删除选区（前移）', '移除选区并把后面内容接上', () => _editWithSelection('delete', requireSel: true, toast: '已删除选区')),
          _clipTile(Icons.volume_off_rounded, '静音选区', '保留时间长度，把选区样本置零', () => _editWithSelection('silence', requireSel: true, toast: '选区已静音')),
          _clipTile(Icons.repeat_rounded, '复制并插入到播放头', '复制选区，原位置保留', _duplicateSelection),
          _clipTile(Icons.swap_vert_rounded, '反转选区', '时间倒放', () => _editWithSelection('reverse', requireSel: true, toast: '选区已反转')),
          _clipTile(Icons.invert_colors_rounded, '极性反相', '波形上下翻转 180°（对选区或整段）', () => _editWithSelection('invert', requireSel: false, toast: '已反相')),
          _clipTile(Icons.graphic_eq_rounded, '全部自动修音（音高）', '按检测到的音符吸附到最近半音', () {
            Navigator.pop(context);
            _autoCorrectPitch();
          }),
          _clipTile(Icons.timer_rounded, '插入静音', '在播放头插入指定时长静音', _askInsertSilence),
          _clipTile(Icons.audiotrack_rounded, '淡入淡出', '对选区或整段加淡入淡出', _askFade),
          _clipTile(Icons.add_to_queue_rounded, '插入 / 拼接音频文件', '在播放头插入另一段音频', _insertAudio),
          _clipTile(Icons.tune_rounded, '增益（整段/选区）', '对整段或选区统一提升/衰减 dB', _askGain),
        ],
      ),
    );
  }

  Widget _selSummaryCard() {
    final has = _hasSelection && _selEnd > _selStart;
    return Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Icon(has ? Icons.check_circle_rounded : Icons.info_outline_rounded, color: has ? StudioColors.amber : StudioColors.muted, size: 18),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            has ? '当前选区 ${studioFmtTime(_selStart)} → ${studioFmtTime(_selEnd)}（${studioFmtTime(_selEnd - _selStart)}）' : '未建立时间选区：不依赖选区的操作将作用于整段',
            style: TextStyle(fontSize: 11.5, color: has ? StudioColors.ink : StudioColors.soft, height: 1.4),
          ),
        ),
      ]),
    );
  }

  Widget _clipTile(IconData icon, String title, String sub, VoidCallback onTap) {
    return Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: Material(
        color: StudioColors.panel,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _busy
              ? null
              : () {
                  Navigator.pop(context);
                  onTap();
                },
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: StudioColors.cyan.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, color: StudioColors.cyan, size: 18),
              ),
              SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                  SizedBox(height: 2),
                  Text(sub, style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: StudioColors.muted),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _editWithSelection(String op, {bool requireSel = false, String? toast, Map<String, dynamic> extra = const {}}) async {
    final res = await _runEdit({
      'op': op,
      if (_hasSelection && _selEnd > _selStart) ...{'startSec': _selStart, 'endSec': _selEnd},
      ...extra,
    });
    if (res['ok'] == true && toast != null) _snack(toast);
  }

  Future<void> _duplicateSelection() async {
    if (!_hasSelection || _selEnd - _selStart < 0.01) {
      _snack('请先在波形上选择要复制的片段');
      return;
    }
    await _editWithSelection('duplicate', extra: {'atSec': _playhead, 'startSec': _selStart, 'endSec': _selEnd});
    _snack('已复制并插入到播放头');
  }

  Future<void> _askInsertSilence() async {
    final dur = await showNumberDialog(context, '插入静音时长（秒）', 0.5, min: 0.005, max: 60, unit: 's');
    if (dur == null) return;
    final res = await _runEdit({'op': 'insertSilence', 'atSec': _playhead, 'durationSec': dur});
    if (res['ok'] == true) _snack('已在播放头插入静音');
  }

  Future<void> _askFade() async {
    final fi = await showNumberDialog(context, '淡入时长（秒）', 0.15, min: 0, max: 30, unit: 's');
    if (fi == null) return;
    final fo = await showNumberDialog(context, '淡出时长（秒）', 0.15, min: 0, max: 30, unit: 's');
    if (fo == null) return;
    final res = await _runEdit({
      'op': 'fade',
      if (_hasSelection) ...{'startSec': _selStart, 'endSec': _selEnd},
      'fadeInSec': fi,
      'fadeOutSec': fo,
    });
    if (res['ok'] == true) _snack('已应用淡入淡出');
  }

  Future<void> _askGain() async {
    final db = await showNumberDialog(context, '增益（dB）', 0, min: -36, max: 36, unit: 'dB');
    if (db == null || db.abs() < 0.01) return;
    final res = await _runEdit({
      'op': 'effect',
      'selectionOnly': _hasSelection,
      if (_hasSelection) ...{'startSec': _selStart, 'endSec': _selEnd},
      'chain': {...defaultEffectChain(), 'gainDb': db},
    });
    if (res['ok'] == true) _snack('已应用 ${db.toStringAsFixed(1)} dB 增益');
  }

  Future<void> _insertAudio() async {
    try {
      final files = await pickStudioAudioFiles(multiple: false);
      if (files == null || files.isEmpty) return;
      final res = await _runEdit({'op': 'insert', 'file': files.first, 'atSec': _playhead});
      if (res['ok'] == true) _snack('已在播放头插入音频');
    } catch (e) {
      _snack(friendlyError(e, fallback: '插入失败'));
    }
  }

  // -------------------------------------------------------------------------
  // 修复菜单（频谱选区快捷 + 修复效果入口）
  // -------------------------------------------------------------------------
  Future<void> _openRepairMenu() async {
    await showStudioSheet<void>(
      context,
      title: '修复 · 频谱 / 降噪 / 去爆音',
      subtitle: '先采集噪声或框选频谱问题区域，再执行修复；所有处理离线可撤销',
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 26),
        shrinkWrap: true,
        children: [
          _selSummaryCard(),
          SizedBox(height: 8),
          if (_view == _viewSpec)
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                _hasSelection && _hasFreqSel
                    ? '已选频段 ${_selFLow.round()}–${_selFHigh.round()} Hz · ${studioFmtTime(_selEnd - _selStart)}'
                    : '切到「频谱」视图并拖出「时间 × 频率」矩形，可对局部频段做衰减或静音',
                style: TextStyle(fontSize: 10.5, color: StudioColors.amber, height: 1.4),
              ),
            ),
          _clipTile(Icons.graphic_eq_rounded, '按频谱选区衰减频段', '在所选时间范围内削减所选频段（最窄可到单个谐波附近）', _attenuateSelectedBand),
          _clipTile(Icons.layers_clear_rounded, '按频谱选区静音时间', '将所选时间段的能量置零（可直接去除咔嗒/背景尖峰）', () => _editWithSelection('silence', requireSel: true, toast: '所选时间段已静音')),
          _clipTile(Icons.center_focus_strong_rounded, '保留频谱选区时间（裁剪）', '只保留选中时间段，其余删除', () => _editWithSelection('trim', requireSel: true, toast: '已裁剪到选区')),
          Divider(color: StudioColors.line, height: 18),
          _clipTile(Icons.noise_control_off_rounded, 'DeNoise 降噪', '采集噪声样本 → 过减/谱底/平滑控制', _openDeNoiseSheet),
          _clipTile(Icons.bolt_rounded, 'DeHum 去嗡声 / 交流声', '50/60 Hz 基频 + 谐波 Notch', () => _openModuleSheet('dehum', 'DeHum 去嗡声', Icons.bolt_rounded, StudioColors.amber)),
          _clipTile(Icons.cleaning_services_rounded, 'DeClick 去爆音/点击声', '检测瞬态毛刺并插值修复', () => _openModuleSheet('declick', 'DeClick 去爆音', Icons.cleaning_services_rounded, StudioColors.green)),
          _clipTile(Icons.waves_rounded, 'DeReverb 去混响', '抑制房间尾音、提升干声（近似算法，建议轻度）', () => _openModuleSheet('dereverb', 'DeReverb 去混响', Icons.waves_rounded, StudioColors.violet)),
          _clipTile(Icons.record_voice_over_rounded, '去齿音 De-esser', '按 4–12 kHz 检测并压制齿音（分频带/宽带）', () => _openModuleSheet('deesser', '去齿音 De-esser', Icons.record_voice_over_rounded, StudioColors.teal)),
        ],
      ),
    );
  }

  Future<void> _attenuateSelectedBand() async {
    if (!_hasSelection || !_hasFreqSel || _selEnd - _selStart < 0.01) {
      _snack('请先在「频谱」视图拖出时间 × 频率选区');
      return;
    }
    final fLow = _selFLow.clamp(20.0, 18000.0);
    final fHigh = _selFHigh.clamp(fLow + 10.0, 20000.0);
    final center = math.sqrt(fLow * fHigh);
    final bwOct = math.log(fHigh / fLow) / math.ln2;
    final q = math.sqrt(math.pow(2, bwOct).toDouble()) / math.max(0.001, math.pow(2, bwOct).toDouble() - 1);
    final c = defaultEffectChain();
    final eq = c['eq'] as Map<String, dynamic>;
    eq['enabled'] = true;
    final bands = eq['bands'] as List;
    final b = bands[0] as Map<String, dynamic>;
    b['enabled'] = true;
    b['type'] = 'bell';
    b['freq'] = center;
    b['gainDb'] = -24.0;
    b['q'] = q.clamp(0.3, 36.0);
    final res = await _runEdit({
      'op': 'effect',
      'chain': c,
      'selectionOnly': true,
      'startSec': _selStart,
      'endSec': _selEnd,
    });
    if (res['ok'] == true) _snack('已衰减 ${fLow.round()}–${fHigh.round()} Hz 频段（24 dB）');
  }

  Future<void> _openDeNoiseSheet() async {
    final sub = _chain['denoise'] as Map<String, dynamic>;
    await showStudioSheet<void>(
      context,
      title: 'DeNoise · 频域降噪',
      subtitle: '先从选区/开头采集纯噪声样本，再设定降噪量；非稳态背景音需要局部修复',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        void sync() {
          setSheet(() {});
          _c.refresh(() => _chainDirty = true);
        }

        return ListView(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 26),
          shrinkWrap: true,
          children: [
            _switchRow('启用 DeNoise', sub['enabled'] == true, (v) {
              sub['enabled'] = v;
              sync();
            }),
            Row(children: [
              StudioChip(label: '采样噪声（Print）', active: sub['mode'] != 'adaptive', onTap: () {
                sub['mode'] = 'print';
                sync();
              }),
              SizedBox(width: 6),
              StudioChip(label: '自适应跟踪（Adaptive）', active: sub['mode'] == 'adaptive', onTap: () {
                sub['mode'] = 'adaptive';
                sync();
              }),
            ]),
            SizedBox(height: 8),
            Container(
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('噪声样本：${dblOf(sub['noiseSampleStartSec']).toStringAsFixed(2)} s → ${dblOf(sub['noiseSampleEndSec']).toStringAsFixed(2)} s',
                    style: TextStyle(fontSize: 11, color: StudioColors.ink)),
                SizedBox(height: 6),
                Row(children: [
                  StudioButton(
                    label: '用当前选区作噪声样本',
                    icon: Icons.graphic_eq_rounded,
                    compact: true,
                    onTap: _hasSelection && _selEnd - _selStart >= 0.15
                        ? () {
                            sub['noiseSampleStartSec'] = _selStart;
                            sub['noiseSampleEndSec'] = math.min(_selEnd, _selStart + 2.0);
                            sync();
                            _snack('已把选区设为噪声打印区间（建议 0.3–1 秒纯底噪）');
                          }
                        : null,
                  ),
                ]),
                SizedBox(height: 4),
                Text('建议选择 0.5–2 秒只有底噪、没有说话/音乐的片段作为噪声样本。', style: TextStyle(fontSize: 10, color: StudioColors.muted)),
              ]),
            ),
            SizedBox(height: 8),
            ParamSlider(label: '降噪量 Reduction', value: dblOf(sub['reductionDb'], 18).clamp(0.0, 40.0).toDouble(), min: 0, max: 40, decimals: 1, unit: ' dB', hint: '越大越干净但更容易出金属声', accent: StudioColors.green, onChanged: (v) {
              sub['reductionDb'] = v;
              sub['strength'] = (v / 0.45).clamp(0.0, 100.0);
              sync();
            }),
            ParamSlider(label: '谱底 Floor', value: dblOf(sub['floorDb'], -40).clamp(-70.0, -6.0).toDouble(), min: -70, max: -6, decimals: 0, unit: ' dB', hint: '允许的最低残留底噪', accent: StudioColors.green, onChanged: (v) {
              sub['floorDb'] = v;
              sync();
            }),
            ParamSlider(label: '过减 / 强度', value: dblOf(sub['strength'], 40).clamp(0.0, 100.0).toDouble(), min: 0, max: 100, decimals: 0, unit: ' %', hint: '谱减过减因子 1.0–3.0 的映射', accent: StudioColors.green, onChanged: (v) {
              sub['strength'] = v;
              sync();
            }),
            ParamSlider(label: '时间/频率平滑 Smoothing', value: dblOf(sub['smooth'], 50).clamp(0.0, 95.0).toDouble(), min: 0, max: 95, decimals: 0, unit: ' %', hint: '抑制音乐噪声', accent: StudioColors.green, onChanged: (v) {
              sub['smooth'] = v;
              sync();
            }),
            ParamSlider(label: '干湿混合 Mix', value: dblOf(sub['mix'], 100).clamp(0.0, 100.0).toDouble(), min: 0, max: 100, decimals: 0, unit: ' %', accent: StudioColors.green, onChanged: (v) {
              sub['mix'] = v;
              sync();
            }),
            SizedBox(height: 6),
            Row(children: [
              Expanded(child: StudioButton(label: '试听 5 秒', icon: Icons.play_arrow_rounded, onTap: () {
                Navigator.pop(context);
                final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
                _playSegment(s, math.min(_duration, (_hasSelection ? _selEnd : s + 5.0)), showBusy: true);
              })),
              SizedBox(width: 8),
              Expanded(child: StudioButton(label: '应用到整段', icon: Icons.done_all_rounded, primary: true, onTap: _busy ? null : () => _applyChain(selectionOnly: false))),
            ]),
          ],
        );
      }),
    );
  }

  // -------------------------------------------------------------------------
  // 效果机架
  // -------------------------------------------------------------------------
  static List<Map<String, dynamic>> _rackItems = [
    {'key': 'eq', 'title': '参数均衡器 EQ', 'sub': '10 段 Bell/Shelf + 高/低通 · 交互曲线', 'icon': Icons.equalizer_rounded, 'color': StudioColors.amber},
    {'key': 'denoise', 'title': 'DeNoise 降噪', 'sub': '频域谱减 · 降噪量/谱底/平滑/干湿', 'icon': Icons.noise_control_off_rounded, 'color': StudioColors.green},
    {'key': 'dehum', 'title': 'DeHum 去嗡声', 'sub': '50/60 Hz 基频 + 1–12 次谐波 Notch', 'icon': Icons.bolt_rounded, 'color': StudioColors.amber},
    {'key': 'declick', 'title': 'DeClick 去爆音', 'sub': '瞬态毛刺检测与插值修复', 'icon': Icons.cleaning_services_rounded, 'color': StudioColors.green},
    {'key': 'dereverb', 'title': 'DeReverb 去混响', 'sub': '抑制尾音 · 干声强调（近似算法）', 'icon': Icons.waves_rounded, 'color': StudioColors.violet},
    {'key': 'deesser', 'title': 'De-esser 去齿音', 'sub': '3–14 kHz 频段检测 · 分频带 / 宽带', 'icon': Icons.record_voice_over_rounded, 'color': StudioColors.teal},
    {'key': 'compressor', 'title': 'Compressor 压缩器', 'sub': '阈值/比例/膝点/起音/释放/RMS·Peak/侧链 HPF/并联', 'icon': Icons.compress_rounded, 'color': StudioColors.cyan},
    {'key': 'gate', 'title': 'Gate 噪声门 / 扩展器', 'sub': '阈值/范围/比例/保持/迟滞', 'icon': Icons.sensor_door_rounded, 'color': StudioColors.cyan},
    {'key': 'limiter', 'title': 'Limiter 限幅 / 真峰值保护', 'sub': 'Ceiling / 前视 / 释放 / True Peak', 'icon': Icons.vertical_align_top_rounded, 'color': StudioColors.coral},
    {'key': 'chorus', 'title': 'Chorus 合唱 / 镶边', 'sub': '速率 / 深度 / 延迟 / 混合', 'icon': Icons.gesture_rounded, 'color': StudioColors.violet},
    {'key': 'reverb', 'title': 'Reverb 混响', 'sub': '衰减 / 预延迟 / 阻尼 / 干湿', 'icon': Icons.blur_on_rounded, 'color': StudioColors.violet},
    {'key': 'distortion', 'title': 'Distortion 失真 / 过载', 'sub': '软削波 / 硬削波 / 过载 · 驱动 / 音色', 'icon': Icons.graphic_eq_rounded, 'color': StudioColors.coral},
    {'key': 'delay', 'title': 'Delay 延迟 / 回声', 'sub': '延迟时间 / 反馈 / 干湿', 'icon': Icons.more_time_rounded, 'color': StudioColors.cyan},
    {'key': 'tremolo', 'title': 'Tremolo 颤音', 'sub': '幅度 LFO 调制 · 速率 / 深度', 'icon': Icons.waves_rounded, 'color': StudioColors.teal},
    {'key': 'phaser', 'title': 'Phaser 相位', 'sub': '移相扫频 · 级数 / 反馈 / 干湿', 'icon': Icons.cyclone_rounded, 'color': StudioColors.violet},
    {'key': 'center', 'title': '中央提取 / 立体声宽度', 'sub': 'Mid/Side 保留中央人声或扩宽声场', 'icon': Icons.surround_sound_rounded, 'color': StudioColors.teal},
    {'key': 'normalize', 'title': '峰值标准化', 'sub': '把峰值归一化到目标 dBFS', 'icon': Icons.straighten_rounded, 'color': StudioColors.green},
  ];

  String _fnv1a(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  Future<void> _exportPreset(Map<String, dynamic> p) async {
    try {
      final name = p['name']?.toString() ?? '预设';
      final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim().isEmpty ? '预设' : name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
      final presetBody = <String, dynamic>{
        'name': name,
        'desc': p['desc']?.toString() ?? '',
        'category': p['category']?.toString() ?? (p['builtin'] == true ? '内置' : '自定义'),
        'tags': p['tags'] is List ? p['tags'] : <String>[],
        'chain': p['chain'] is Map ? Map<String, dynamic>.from(p['chain'] as Map) : <String, dynamic>{},
      };
      final exportObj = <String, dynamic>{
        'format': 'voicemirror-preset',
        'schemaVersion': 1,
        'app': '声镜',
        'exportedAt': DateTime.now().toIso8601String(),
        'preset': presetBody,
        'checksum': _fnv1a(jsonEncode(presetBody)),
      };
      final tmpDir = Directory.systemTemp.createTempSync('sjpreset_');
      final f = File('${tmpDir.path}/$safe.sjpreset');
      await f.writeAsString(const JsonEncoder.withIndent('  ').convert(exportObj), flush: true);
      final saved = await NativeFiles.saveToDownloads(f.path, name: '$safe.sjpreset', mime: 'application/json', dir: '声镜/预设', workspace: 'preset');
      try { tmpDir.deleteSync(recursive: true); } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(saved != null ? '已导出预设到：$saved' : '导出预设失败：无法写入下载目录')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出预设失败：$e')));
    }
  }

  Future<Map<String, dynamic>?> _importPreset() async {
    try {
      final res = await RecorderBridge().openDocumentPicker(kind: 'preset', multiple: false);
      if (res['ok'] != true) {
        if (res['cancelled'] != true && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['error']?.toString() ?? '未选择文件')));
        }
        return null;
      }
      final files = (res['files'] as List?)?.whereType<Map>().toList() ?? <Map>[];
      if (files.isEmpty) return null;
      final path = files.first['path']?.toString() ?? '';
      final bytes = await NativeFiles.readBytes(path);
      if (bytes == null || bytes.isEmpty) throw '无法读取所选文件';
      if (bytes.length > 512 * 1024) throw '预设文件过大（超过 512 KB），不像是有效的 .sjpreset 文件';
      final text = utf8.decode(bytes);
      Map<String, dynamic> root;
      try {
        final decoded = jsonDecode(text);
        if (decoded is! Map) throw '格式不是 JSON 对象';
        root = Map<String, dynamic>.from(decoded);
      } catch (_) {
        throw '预设文件不是有效的 JSON，无法导入';
      }
      if (root['format'] != 'voicemirror-preset') throw '这不是声镜效果链预设文件（缺少 format=voicemirror-preset）';
      final schema = (root['schemaVersion'] as num?)?.toInt() ?? 1;
      if (schema > 1) throw '预设文件版本过高（schemaVersion=$schema），请升级声镜后再导入';
      final preset = root['preset'];
      if (preset is! Map || preset['chain'] is! Map) throw '预设文件缺少效果链内容';
      final cs = root['checksum']?.toString();
      if (cs != null && cs.isNotEmpty) {
        final expect = _fnv1a(jsonEncode(preset));
        if (expect != cs) throw '预设文件校验失败：内容可能已损坏或被修改';
      }
      final updated = await widget.bridge.importPreset(text);
      if (mounted) {
        final warnings = (updated['warnings'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
        final imported = updated['imported'] is Map ? Map<String, dynamic>.from(updated['imported'] as Map) : null;
        final msg = StringBuffer('已导入预设「${imported?['name'] ?? '导入的预设'}」');
        if (warnings.isNotEmpty) msg.write('；${warnings.join('；')}');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg.toString())));
      }
      return updated;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '导入预设失败'))));
      }
      return null;
    }
  }

  Future<void> _openPresetSheet() async {
    Map<String, dynamic> data;
    try {
      data = await widget.bridge.getPresets();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '读取预设失败'))));
      }
      return;
    }
    if (!mounted) return;
    var current = data;
    final searchCtrl = TextEditingController();
    var query = '';
    var filter = 'all'; // all | custom | builtin
    final applied = await showStudioSheet<Map<String, dynamic>>(
      context,
      title: '效果链预设库',
      subtitle: '保存/载入完整效果机架；点按载入不会立刻改写音频，确认后再“应用到音频”。支持导出/导入 .sjpreset',
      maxHeightFactor: 0.86,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        Future<void> saveCurrent() async {
          final name = await showRenameDialog(ctx, '', title: '预设名称');
          if (name == null || name.trim().isEmpty) return;
          const finalDesc = '自定义预设 · 保存自当前效果机架';
          try {
            final updated = await widget.bridge.savePreset(name.trim(), finalDesc, _chain, category: '自定义');
            setSheet(() => current = updated);
            if (mounted) {
              final existed = ((data['custom'] as List?) ?? const []).any((e) => e is Map && e['name'] == name.trim());
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(existed ? '同名预设已覆盖（包含各模块开关状态与全部参数）' : '已保存预设「${name.trim()}」')));
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '保存预设失败'))));
            }
          }
        }

        Future<void> doAction(String action, Map<String, dynamic> p) async {
          final id = p['id']?.toString() ?? '';
          final name = p['name']?.toString() ?? '未命名预设';
          try {
            if (action == 'apply') {
              Navigator.pop(ctx, p);
              return;
            }
            if (action == 'update') {
              final ok = await showConfirmDialog(ctx, title: '更新预设', message: '用当前机架参数与开关状态覆盖「$name」？', confirmText: '更新');
              if (ok != true) return;
              final updated = await widget.bridge.updatePreset(id, _chain, desc: p['desc']?.toString());
              setSheet(() => current = updated);
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已更新预设「$name」')));
            } else if (action == 'rename') {
              final newName = await showRenameDialog(ctx, name, title: '重命名预设');
              if (newName == null || newName.trim().isEmpty || newName.trim() == name) return;
              final updated = await widget.bridge.renamePreset(id, newName.trim());
              setSheet(() => current = updated);
            } else if (action == 'duplicate') {
              final updated = await widget.bridge.duplicatePreset(id);
              setSheet(() => current = updated);
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制为自定义预设，可修改参数')));
            } else if (action == 'export') {
              await _exportPreset(p);
            } else if (action == 'delete') {
              final ok = await showConfirmDialog(ctx, title: '删除预设', message: '删除自定义预设「$name」？', confirmText: '删除', danger: true);
              if (ok != true) return;
              final updated = await widget.bridge.deletePreset(id);
              setSheet(() => current = updated);
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))));
            }
          }
        }

        List<Map<String, dynamic>> castList(dynamic v) => (v is List) ? v.whereType<Map>().map((e) => asStringMap(e)).toList() : <Map<String, dynamic>>[];
        final builtin = castList(current['builtin']);
        final custom = castList(current['custom']);
        bool match(Map<String, dynamic> p) {
          if (filter == 'custom' && p['builtin'] == true) return false;
          if (filter == 'builtin' && p['builtin'] != true) return false;
          if (query.isEmpty) return true;
          final hay = '${p['name'] ?? ''} ${p['desc'] ?? ''} ${(p['tags'] is List) ? (p['tags'] as List).join(' ') : ''}'.toLowerCase();
          return hay.contains(query.toLowerCase());
        }

        Widget chip(String key, String label, int count) {
          final sel = filter == key;
          return InkWell(
            borderRadius: BorderRadius.circular(100),
            onTap: () => setSheet(() => filter = key),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: sel ? StudioColors.cyan.withValues(alpha: 0.22) : StudioColors.panel,
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: sel ? StudioColors.cyan : StudioColors.line),
              ),
              child: Text('$label $count', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: sel ? StudioColors.cyan : StudioColors.soft)),
            ),
          );
        }

        Widget tile(Map<String, dynamic> p, {required bool isBuiltin}) {
          final name = p['name']?.toString() ?? '未命名预设';
          final desc = p['desc']?.toString() ?? '';
          final tags = (p['tags'] is List) ? (p['tags'] as List).map((e) => e.toString()).where((e) => e.isNotEmpty).take(4).toList() : <String>[];
          final category = p['category']?.toString() ?? (isBuiltin ? '内置' : '自定义');
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: StudioColors.panel,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => Navigator.pop(ctx, p),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 4, 11),
                  child: Row(children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: (isBuiltin ? StudioColors.cyan : StudioColors.amber).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(isBuiltin ? Icons.auto_awesome_rounded : Icons.bookmark_rounded, size: 17, color: isBuiltin ? StudioColors.cyan : StudioColors.amber),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: StudioColors.ink))),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(color: StudioColors.line.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(5)),
                            child: Text(isBuiltin ? '内置 · 只读' : category, style: TextStyle(fontSize: 9, color: StudioColors.soft, fontWeight: FontWeight.w600)),
                          ),
                        ]),
                        if (desc.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.35)),
                        ],
                        if (tags.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Wrap(spacing: 4, runSpacing: 3, children: tags.map((t) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(color: StudioColors.cyan.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)),
                            child: Text('#$t', style: TextStyle(fontSize: 9, color: StudioColors.cyan, fontWeight: FontWeight.w600)),
                          )).toList()),
                        ],
                      ]),
                    ),
                    PopupMenuButton<String>(
                      tooltip: tr('预设操作'),
                      color: StudioColors.panel,
                      icon: Icon(Icons.more_horiz_rounded, color: StudioColors.muted, size: 20),
                      onSelected: (a) => doAction(a, p),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'apply', child: Text('应用（载入机架）', style: TextStyle(fontSize: 12.5, color: StudioColors.ink))),
                        if (!isBuiltin) PopupMenuItem(value: 'update', child: Text('更新为当前机架', style: TextStyle(fontSize: 12.5, color: StudioColors.ink))),
                        if (!isBuiltin) PopupMenuItem(value: 'rename', child: Text('重命名', style: TextStyle(fontSize: 12.5, color: StudioColors.ink))),
                        PopupMenuItem(value: 'duplicate', child: Text(isBuiltin ? '复制为自定义预设' : '复制', style: TextStyle(fontSize: 12.5, color: StudioColors.ink))),
                        PopupMenuItem(value: 'export', child: Text('导出 .sjpreset', style: TextStyle(fontSize: 12.5, color: StudioColors.ink))),
                        if (!isBuiltin) PopupMenuItem(value: 'delete', child: Text('删除', style: TextStyle(fontSize: 12.5, color: StudioColors.coral))),
                      ],
                    ),
                  ]),
                ),
              ),
            ),
          );
        }

        final filteredCustom = custom.where(match).toList();
        final filteredBuiltin = builtin.where(match).toList();
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Column(children: [
              Row(children: [
                Expanded(child: StudioButton(label: '保存当前机架为预设', icon: Icons.bookmark_add_rounded, onTap: saveCurrent)),
                const SizedBox(width: 8),
                StudioButton(label: '导入', icon: Icons.file_download_outlined, onTap: () async {
                  final updated = await _importPreset();
                  if (updated != null) setSheet(() => current = updated);
                }),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: searchCtrl,
                style: TextStyle(fontSize: 12.5, color: StudioColors.ink),
                decoration: InputDecoration(
                  hintText: tr('搜索预设名称、说明或标签'),
                  hintStyle: TextStyle(fontSize: 12, color: StudioColors.muted),
                  prefixIcon: Icon(Icons.search_rounded, size: 18, color: StudioColors.muted),
                  isDense: true,
                  filled: true,
                  fillColor: StudioColors.panel,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: StudioColors.line)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: StudioColors.line)),
                ),
                onChanged: (v) => setSheet(() => query = v.trim()),
              ),
              const SizedBox(height: 8),
              Row(children: [
                chip('all', '全部', custom.length + builtin.length),
                const SizedBox(width: 6),
                chip('custom', '我的', custom.length),
                const SizedBox(width: 6),
                chip('builtin', '内置', builtin.length),
              ]),
            ]),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              children: [
                if (filter != 'builtin') ...[
                  if (custom.isNotEmpty) Text('我的预设（可增删改）', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: StudioColors.amber, letterSpacing: 0.5)),
                  if (custom.isNotEmpty) const SizedBox(height: 6),
                  ...filteredCustom.map((p) => tile(p, isBuiltin: false)),
                  if (filteredCustom.isEmpty) Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(query.isEmpty ? '还没有自定义预设：保存当前机架后即可在此更新、重命名、复制或导出。' : '没有匹配「$query」的自定义预设', style: TextStyle(fontSize: 11.2, color: StudioColors.muted, height: 1.4)),
                  ),
                  const SizedBox(height: 4),
                ],
                if (filter != 'custom') ...[
                  Text('内置预设（只读，可复制为自定义预设）', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: StudioColors.cyan, letterSpacing: 0.5)),
                  const SizedBox(height: 6),
                  ...filteredBuiltin.map((p) => tile(p, isBuiltin: true)),
                  if (filteredBuiltin.isEmpty) Text('没有匹配「$query」的内置预设', style: TextStyle(fontSize: 11.2, color: StudioColors.muted)),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(14, 6, 14, 10 + MediaQuery.of(context).padding.bottom * 0.3),
            child: Text('点按预设载入机架；右上角 ··· 可更新为当前机架/重命名/复制/导出/删除。导出格式 .sjpreset 只含参数与开关，不含任何音频。', style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
          ),
        ]);
      }),
    );
    searchCtrl.dispose();
    if (applied == null || !mounted) return;
    _c.refresh(() {
      _chain = cloneChain(applied['chain']);
      _chainDirty = true;
    });
    Navigator.of(context).pop();
    _openRackSheet();
  }

  Future<void> _openRackSheet() async {
    await showStudioSheet<void>(
      context,
      title: '效果机架 · 离线渲染',
      subtitle: '开启/旁路各效果并调整参数；试听与导出自动按当前机架渲染，点“应用到音频”可写入工程（可撤销）',
      trailing: [
        StudioButton(
          label: '预设',
          compact: true,
          icon: Icons.bookmarks_rounded,
          onTap: _openPresetSheet,
        ),
        const SizedBox(width: 6),
        StudioButton(
          label: '重置',
          compact: true,
          onTap: () {
            _c.refresh(() {
              _chain = defaultEffectChain();
              _chainDirty = true;
            });
            Navigator.pop(context);
            _openRackSheet();
          },
        ),
      ],
      child: StatefulBuilder(builder: (ctx, setSheet) {
        int enabledCount = 0;
        for (final it in _rackItems) {
          final k = it['key'] as String;
          if (k == 'eq') {
            if ((_chain['eq'] as Map)['enabled'] == true) enabledCount++;
          } else if ((_chain[k] as Map)['enabled'] == true) {
            enabledCount++;
          }
        }
        final globalOn = dblOf(_chain['gainDb']).abs() > 0.01 || dblOf(_chain['highpassHz']) > 0 || dblOf(_chain['lowpassHz']) > 0 || dblOf(_chain['stereoWidth'], 1) != 1 || _chain['dcRemove'] == true || _chain['invertPolarity'] == true;
        if (globalOn) enabledCount++;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
                  child: Row(children: [
                    Icon(_chainDirty ? Icons.circle : Icons.check_circle_rounded, size: 10, color: _chainDirty ? StudioColors.amber : StudioColors.green),
                    const SizedBox(width: 6),
                    Expanded(child: Text('已启用 $enabledCount 个模块${_chainDirty ? ' · 机架已改动' : ''} · 推荐顺序：修复 → EQ → 去齿音 → 动态 → 空间/变调 → 限幅/标准化', style: TextStyle(fontSize: 10.5, color: StudioColors.soft, height: 1.35))),
                  ]),
                ),
                const SizedBox(height: 8),
                _rackCard('global', '通道 · 电平 · 滤波器', '增益 / 高切低切 / 立体声宽度 / 直流 / 极性', Icons.tune_rounded, StudioColors.cyan, globalOn, onChanged: (v) {}, onTap: _openGlobalSheet, hideSwitch: true),
                ..._rackItems.map((it) {
                  final k = it['key'] as String;
                  final bool on = k == 'eq' ? (_chain['eq'] as Map)['enabled'] == true : (_chain[k] as Map)['enabled'] == true;
                  return _rackCard(k, it['title'] as String, it['sub'] as String, it['icon'] as IconData, it['color'] as Color, on, onChanged: (v) {
                    if (k == 'eq') {
                      (_chain['eq'] as Map<String, dynamic>)['enabled'] = v;
                    } else {
                      (_chain[k] as Map<String, dynamic>)['enabled'] = v;
                    }
                    _c.refresh(() => _chainDirty = true);
                    setSheet(() {});
                  }, onTap: k == 'eq' ? _openEqSheet : () => _openModuleSheet(k, it['title'] as String, it['icon'] as IconData, it['color'] as Color));
                }),
              ],
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(14, 9, 14, 10 + MediaQuery.of(context).padding.bottom * 0.3),
            decoration: BoxDecoration(color: StudioColors.panel, border: Border(top: BorderSide(color: StudioColors.line))),
            child: Row(children: [
              Expanded(
                child: StudioButton(
                  label: '试听 5 秒（含机架）',
                  icon: Icons.play_arrow_rounded,
                  onTap: () {
                    Navigator.pop(context);
                    final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
                    _playSegment(s, math.min(_duration, (_hasSelection ? _selEnd : s + 5.0)), showBusy: true);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StudioButton(
                  label: _hasSelection ? '应用到选区' : '应用到整段',
                  icon: Icons.done_all_rounded,
                  primary: true,
                  onTap: _busy
                      ? null
                      : () {
                          final sel = _hasSelection;
                          Navigator.pop(context);
                          _applyChain(selectionOnly: sel);
                        },
                ),
              ),
            ]),
          ),
        ]);
      }),
    );
  }

  Widget _rackCard(String key, String title, String sub, IconData icon, Color color, bool on, {required ValueChanged<bool> onChanged, VoidCallback? onTap, bool hideSwitch = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: StudioColors.panel,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: on ? color.withValues(alpha: 0.45) : StudioColors.line),
            ),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 19, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.ink)),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: StudioColors.muted, height: 1.3)),
                ]),
              ),
              if (!hideSwitch)
                Transform.scale(
                  scale: 0.78,
                  child: Switch(
                    value: on,
                    activeColor: color,
                    activeTrackColor: color.withValues(alpha: 0.35),
                    inactiveThumbColor: StudioColors.muted,
                    inactiveTrackColor: StudioColors.line,
                    onChanged: _busy ? null : onChanged,
                  ),
                )
              else
                Icon(Icons.chevron_right_rounded, color: StudioColors.muted, size: 20),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _openGlobalSheet() async {
    await showStudioSheet<void>(
      context,
      title: '通道 · 电平 · 滤波器',
      subtitle: '全局增益/高通/低通/立体声宽度/直流与极性',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        void sync() {
          setSheet(() {});
          _c.refresh(() => _chainDirty = true);
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
          shrinkWrap: true,
          children: [
            ParamSlider(label: '增益 Gain', value: dblOf(_chain['gainDb']).clamp(-24.0, 24.0).toDouble(), min: -24, max: 24, unit: ' dB', accent: StudioColors.cyan, onChanged: (v) {
              _chain['gainDb'] = v;
              sync();
            }),
            ParamSlider(label: '高通 High-Pass（低切）', value: dblOf(_chain['highpassHz']).clamp(0.0, 500.0).toDouble(), min: 0, max: 500, decimals: 0, unit: ' Hz', hint: '0=关闭；人声常设 70–100 Hz', accent: StudioColors.cyan, onChanged: (v) {
              _chain['highpassHz'] = v;
              sync();
            }),
            ParamSlider(label: '低通 Low-Pass（高切）', value: dblOf(_chain['lowpassHz']).clamp(0.0, 20000.0).toDouble(), min: 0, max: 20000, decimals: 0, unit: ' Hz', hint: '0=关闭', accent: StudioColors.cyan, onChanged: (v) {
              _chain['lowpassHz'] = v;
              sync();
            }),
            ParamSlider(label: '立体声宽度 Stereo Width', value: dblOf(_chain['stereoWidth'], 1).clamp(0.0, 2.0).toDouble(), min: 0, max: 2, decimals: 2, unit: '×', hint: '1.0=原始，0=单声道', accent: StudioColors.teal, onChanged: (v) {
              _chain['stereoWidth'] = v;
              sync();
            }),
            _switchRow('移除直流偏移 DC Remove', _chain['dcRemove'] == true, (v) {
              _chain['dcRemove'] = v;
              sync();
            }),
            _switchRow('极性反相 Invert Polarity', _chain['invertPolarity'] == true, (v) {
              _chain['invertPolarity'] = v;
              sync();
            }),
            const SizedBox(height: 6),
            StudioButton(label: '试听 5 秒', icon: Icons.play_arrow_rounded, onTap: () {
              Navigator.pop(context);
              final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
              _playSegment(s, math.min(_duration, (_hasSelection ? _selEnd : s + 5.0)), showBusy: true);
            }),
          ],
        );
      }),
    );
  }

  /// 混响环境预设：一键切换常见空间（size/decay/damping/preDelay/wetDb）。
  static const Map<String, Map<String, double>> _reverbEnvs = {
    '房间 Room': {'size': 0.30, 'decaySec': 0.6, 'damping': 60.0, 'preDelayMs': 5.0, 'wetDb': -16.0},
    '大厅 Hall': {'size': 0.65, 'decaySec': 2.2, 'damping': 35.0, 'preDelayMs': 18.0, 'wetDb': -13.0},
    '大堂/教堂 Church': {'size': 1.0, 'decaySec': 4.2, 'damping': 25.0, 'preDelayMs': 30.0, 'wetDb': -11.0},
    '板式 Plate': {'size': 0.50, 'decaySec': 1.6, 'damping': 20.0, 'preDelayMs': 10.0, 'wetDb': -15.0},
    '弹簧 Spring': {'size': 0.22, 'decaySec': 2.0, 'damping': 50.0, 'preDelayMs': 8.0, 'wetDb': -16.0},
  };

  static const Map<String, List<_ParamSpec>> _moduleSpecs = {
    'dehum': [
      _ParamSpec('harmonics', '谐波数量 Harmonics', 1, 12, 0, '', '基频及其整数倍 Notch'),
      _ParamSpec('q', 'Notch Q', 5, 80, 0, '', '越高越窄，减少对邻近音色影响'),
      _ParamSpec('mix', '混合 Mix', 0, 100, 0, '%', ''),
    ],
    'declick': [
      _ParamSpec('thresholdDb', '检测阈值', -60, -10, 1, ' dB', '越低越容易触发修复'),
      _ParamSpec('maxWidthMs', '最大点击宽度', 0.2, 5, 1, ' ms', ''),
      _ParamSpec('strength', '修复强度', 0, 100, 0, '%', ''),
    ],
    'dereverb': [
      _ParamSpec('decay', '尾音抑制', 0, 100, 0, '%', '增大降低混响尾音'),
      _ParamSpec('dry', '干声比例', 0, 100, 0, '%', ''),
    ],
    'deesser': [
      _ParamSpec('freqHz', '检测中心频率', 3000, 14000, 0, ' Hz', '男声 5–8k / 女声 6–10k'),
      _ParamSpec('thresholdDb', '阈值', -60, 0, 1, ' dB', ''),
      _ParamSpec('rangeDb', '最大衰减', 0, 18, 1, ' dB', ''),
      _ParamSpec('attackMs', '起音 Attack', 0.2, 50, 1, ' ms', ''),
      _ParamSpec('releaseMs', '释放 Release', 10, 500, 0, ' ms', ''),
    ],
    'compressor': [
      _ParamSpec('thresholdDb', '阈值 Threshold', -60, 0, 1, ' dB', ''),
      _ParamSpec('ratio', '比例 Ratio', 1, 20, 1, ':1', ''),
      _ParamSpec('kneeDb', '膝点 Knee', 0, 24, 1, ' dB', ''),
      _ParamSpec('attackMs', '起音 Attack', 0.1, 200, 1, ' ms', ''),
      _ParamSpec('releaseMs', '释放 Release', 10, 2000, 0, ' ms', ''),
      _ParamSpec('makeupDb', '补偿增益 Makeup', -12, 24, 1, ' dB', ''),
      _ParamSpec('hpfHz', '侧链高通 HPF', 20, 500, 0, ' Hz', '减少低频误触发'),
      _ParamSpec('mix', '并联混合 Mix', 0, 100, 0, '%', ''),
    ],
    'gate': [
      _ParamSpec('thresholdDb', '阈值 Threshold', -80, 0, 1, ' dB', ''),
      _ParamSpec('rangeDb', '衰减范围 Range', -80, 0, 1, ' dB', ''),
      _ParamSpec('ratio', '扩展比例 Ratio', 1, 10, 1, ':1', ''),
      _ParamSpec('attackMs', '起音 Attack', 0.01, 50, 2, ' ms', ''),
      _ParamSpec('holdMs', '保持 Hold', 0, 500, 0, ' ms', ''),
      _ParamSpec('releaseMs', '释放 Release', 10, 2000, 0, ' ms', ''),
      _ParamSpec('hysteresisDb', '迟滞 Hysteresis', 0, 12, 1, ' dB', ''),
    ],
    'limiter': [
      _ParamSpec('ceilingDb', '上限 Ceiling', -12, 0, 1, ' dBTP', '常用 -1.0 dBTP'),
      _ParamSpec('releaseMs', '释放 Release', 1, 1000, 0, ' ms', ''),
      _ParamSpec('lookaheadMs', '前视 Lookahead', 0, 10, 1, ' ms', ''),
    ],
    'chorus': [
      _ParamSpec('rateHz', '速率 Rate', 0.01, 10, 2, ' Hz', ''),
      _ParamSpec('depthMs', '深度 Depth', 0, 20, 1, ' ms', ''),
      _ParamSpec('delayMs', '延迟 Delay', 1, 50, 1, ' ms', ''),
      _ParamSpec('mix', '混合 Mix', 0, 100, 0, '%', ''),
    ],
    'reverb': [
      _ParamSpec('decaySec', '衰减 Decay', 0.1, 10, 1, ' s', 'RT60 混响尾长'),
      _ParamSpec('preDelayMs', '预延迟 Pre-delay', 0, 250, 0, ' ms', '干声与早期反射之间的间隔'),
      _ParamSpec('size', '房间大小 Size', 0.1, 1.0, 2, '', '小=近场/房间，大=大堂/教堂'),
      _ParamSpec('damping', '高频阻尼 Damping', 0, 100, 0, '%', '越大高频衰减越快、音色越暖'),
      _ParamSpec('dryDb', '干声 Dry', -60, 6, 1, ' dB', '原始信号电平'),
      _ParamSpec('wetDb', '湿声 Wet', -60, 6, 1, ' dB', '混响信号电平'),
    ],
    'distortion': [
      _ParamSpec('drive', '驱动 Drive', 0, 100, 0, '%', '失真量，越大越烈'),
      _ParamSpec('tone', '音色 Tone', 0, 100, 0, '%', '越小高频越暗'),
      _ParamSpec('mix', '混合 Mix', 0, 100, 0, '%', '干湿比例'),
    ],
    'delay': [
      _ParamSpec('timeMs', '延迟时间 Time', 20, 2000, 0, ' ms', '回声间隔'),
      _ParamSpec('feedback', '反馈 Feedback', 0, 95, 0, '%', '回声重复次数'),
      _ParamSpec('mix', '混合 Mix', 0, 100, 0, '%', '干湿比例'),
    ],
    'tremolo': [
      _ParamSpec('rateHz', '速率 Rate', 0.1, 20, 1, ' Hz', '音量起伏速度'),
      _ParamSpec('depth', '深度 Depth', 0, 100, 0, '%', '起伏幅度'),
    ],
    'phaser': [
      _ParamSpec('rateHz', '速率 Rate', 0.05, 5, 2, ' Hz', '扫频速度'),
      _ParamSpec('depth', '深度 Depth', 0, 100, 0, '%', '扫频范围'),
      _ParamSpec('feedback', '反馈 Feedback', 0, 90, 0, '%', '谐振强度'),
      _ParamSpec('mix', '混合 Mix', 0, 100, 0, '%', '干湿比例'),
      _ParamSpec('stages', '级数 Stages', 2, 12, 0, '', '移相阶数，越高越浓'),
    ],
    'center': [
      _ParamSpec('centerGain', '中央 Mid 增益', 0, 2, 2, '×', '1.0=保留中央，0=去除中央'),
      _ParamSpec('sideGain', '两侧 Side 增益', 0, 2, 2, '×', '0=去两侧，1=保留'),
    ],
    'normalize': [
      _ParamSpec('targetDb', '目标峰值', -24, 0, 1, ' dBFS', '常用 -1.0'),
      _ParamSpec('dither', 'TPDF 抖动 Dither', 0, 1, 0, '', '≥0.5 开启，降低 16bit 量化失真'),
    ],
  };

  Future<void> _openModuleSheet(String key, String title, IconData icon, Color color) async {
    final sub = _chain[key] as Map<String, dynamic>;
    final specs = _moduleSpecs[key] ?? const <_ParamSpec>[];
    await showStudioSheet<void>(
      context,
      title: title,
      subtitle: '所有参数即时写入机架；关闭面板后可点“试听”听效果，或“应用”离线写入（可撤销）',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        void sync() {
          setSheet(() {});
          _c.refresh(() => _chainDirty = true);
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
          shrinkWrap: true,
          children: [
            _switchRow('启用 / 旁路模块', sub['enabled'] == true, (v) {
              sub['enabled'] = v;
              sync();
            }),
            if (key == 'dehum')
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Text('基频：', style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
                  StudioChip(label: '50 Hz（中国/欧洲）', active: dblOf(sub['baseHz'], 50) == 50, onTap: () {
                    sub['baseHz'] = 50.0;
                    sync();
                  }),
                  const SizedBox(width: 6),
                  StudioChip(label: '60 Hz（美洲/日本部分）', active: dblOf(sub['baseHz'], 50) == 60, onTap: () {
                    sub['baseHz'] = 60.0;
                    sync();
                  }),
                ]),
              ),
            if (key == 'compressor')
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Text('检测器：', style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
                  StudioChip(label: 'RMS（更贴近响度）', active: (sub['detector']?.toString() ?? 'rms') == 'rms', onTap: () {
                    sub['detector'] = 'rms';
                    sync();
                  }),
                  const SizedBox(width: 6),
                  StudioChip(label: 'Peak（峰值更快）', active: sub['detector'] == 'peak', onTap: () {
                    sub['detector'] = 'peak';
                    sync();
                  }),
                ]),
              ),
            if (key == 'deesser') ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Text('模式：', style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
                  StudioChip(label: '分频带 Split', active: (sub['mode']?.toString() ?? 'split') == 'split', onTap: () {
                    sub['mode'] = 'split';
                    sync();
                  }),
                  const SizedBox(width: 6),
                  StudioChip(label: '宽带 Wide', active: sub['mode'] == 'wide', onTap: () {
                    sub['mode'] = 'wide';
                    sync();
                  }),
                ]),
              ),
              _switchRow('仅监听齿音频段（Listen）', sub['listen'] == true, (v) {
                sub['listen'] = v;
                sync();
              }),
            ],
            if (key == 'limiter')
              _switchRow('真峰值检测 / 过采样保护', sub['truePeak'] != false, (v) {
                sub['truePeak'] = v;
                sync();
              }),
            if (key == 'reverb') ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('环境预设', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
              ),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in _reverbEnvs.entries)
                  StudioChip(
                    label: e.key,
                    accent: color,
                    onTap: () {
                      e.value.forEach((k, v) => sub[k] = v);
                      sync();
                    },
                  ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Text('自定义预设', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft))),
                TextButton.icon(
                  onPressed: () => _saveReverbPreset(ctx, sub),
                  icon: const Icon(Icons.bookmark_add_rounded, size: 16),
                  label: const Text('保存当前'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    if (mounted) await _openPresetSheet();
                  },
                  icon: const Icon(Icons.bookmarks_rounded, size: 16),
                  label: const Text('预设库'),
                ),
              ]),
              const SizedBox(height: 2),
            ],
            if (key == 'distortion')
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Text('模式：', style: TextStyle(fontSize: 11.5, color: StudioColors.soft)),
                  StudioChip(label: '软削波 Soft', active: (sub['mode']?.toString() ?? 'soft') == 'soft', onTap: () {
                    sub['mode'] = 'soft';
                    sync();
                  }),
                  const SizedBox(width: 6),
                  StudioChip(label: '硬削波 Hard', active: sub['mode'] == 'hard', onTap: () {
                    sub['mode'] = 'hard';
                    sync();
                  }),
                  const SizedBox(width: 6),
                  StudioChip(label: '过载 Overdrive', active: sub['mode'] == 'overdrive', onTap: () {
                    sub['mode'] = 'overdrive';
                    sync();
                  }),
                ]),
              ),
            if (specs.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Text('该模块暂无额外参数', style: TextStyle(fontSize: 12, color: StudioColors.muted))),
            ...specs.map((s) {
              final v = dblOf(sub[s.key], (s.min + s.max) / 2);
              return ParamSlider(
                label: s.label,
                value: v.clamp(s.min, s.max).toDouble(),
                min: s.min,
                max: s.max,
                decimals: s.decimals,
                unit: s.unit,
                hint: s.hint,
                accent: color,
                onChanged: (nv) {
                  sub[s.key] = nv;
                  sync();
                },
              );
            }),
            if (key == 'center')
              Padding(
                padding: EdgeInsets.only(top: 2, bottom: 8),
                child: Text('说明：中央提取适用于立体声源（Mid/Side）。单声道无法分离人声与背景；复杂背景音需要专用分离模型。', style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.45)),
              ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: '试听 5 秒',
                  icon: Icons.play_arrow_rounded,
                  onTap: () {
                    Navigator.pop(context);
                    final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
                    _playSegment(s, math.min(_duration, (_hasSelection ? _selEnd : s + 5.0)), showBusy: true);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StudioButton(
                  label: _hasSelection ? '应用到选区' : '应用到整段',
                  icon: Icons.done_all_rounded,
                  primary: true,
                  onTap: _busy
                      ? null
                      : () {
                          final sel = _hasSelection;
                          Navigator.pop(context);
                          _applyChain(selectionOnly: sel);
                        },
                ),
              ),
            ]),
          ],
        );
      }),
    );
  }

  /// 把当前混响参数保存为命名预设（只保存 reverb 模块，其余模块保持旁路）。
  Future<void> _saveReverbPreset(BuildContext ctx, Map<String, dynamic> sub) async {
    final name = await showRenameDialog(ctx, '', title: '混响预设名称');
    if (name == null || name.trim().isEmpty) return;
    final chain = defaultEffectChain();
    final rv = Map<String, dynamic>.from(sub);
    rv['size'] = dblOf(rv['size'], 0.5);
    rv['dryDb'] = dblOf(rv['dryDb'], 0.0);
    rv['wetDb'] = dblOf(rv['wetDb'], 0.0);
    chain['reverb'] = rv;
    try {
      await _bridge.savePreset(name.trim(), '混响预设', chain);
      if (mounted) _snack('已保存混响预设「${name.trim()}」');
    } catch (e) {
      if (mounted) _snack(friendlyError(e, fallback: '保存预设失败'));
    }
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 3, 4, 3),
        decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.ink))),
          Transform.scale(
            scale: 0.8,
            child: Switch(value: value, activeColor: StudioColors.cyan, activeTrackColor: StudioColors.cyan.withValues(alpha: 0.35), inactiveThumbColor: StudioColors.muted, inactiveTrackColor: StudioColors.line, onChanged: _busy ? null : onChanged),
          ),
        ]),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // EQ 编辑器
  // -------------------------------------------------------------------------
  Future<void> _openEqSheet() async {
    await showStudioSheet<void>(
      context,
      title: '参数均衡器 · 10 段 + HP/LP',
      subtitle: '在曲线上拖动节点：左右改频率、上下改增益；下方选择频段后精调类型/Q/通道，点数字可键盘输入',
      maxHeightFactor: 0.93,
      child: _EqEditor(
        chain: _chain,
        accent: StudioColors.amber,
        hasSelection: _hasSelection,
        onChanged: () => _c.refresh(() => _chainDirty = true),
        onPreview: () {
          Navigator.pop(context);
          final s = _hasSelection ? _selStart : _playhead.clamp(0.0, math.max(0.0, _duration - 0.05)).toDouble();
          _playSegment(s, math.min(_duration, (_hasSelection ? _selEnd : s + 5.0)), showBusy: true);
        },
        onApplySelection: _busy ? null : () {
          Navigator.pop(context);
          _applyChain(selectionOnly: true);
        },
        onApplyAll: _busy ? null : () {
          Navigator.pop(context);
          _applyChain(selectionOnly: false);
        },
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 音高：音符编辑与自动修音
  // -------------------------------------------------------------------------
  Future<void> _autoCorrectPitch() async {
    if (!_pitchLoaded || _pitchLoading) {
      await _loadPitch();
    }
    if (_notes.isEmpty) {
      _snack('没有检测到可修正的音符');
      return;
    }
    final edits = <Map<String, dynamic>>[];
    for (final n in _notes) {
      final cents = dblOf(n['cents']);
      if (cents.abs() >= 6.0) {
        edits.add({'startSec': dblOf(n['startSec']), 'endSec': dblOf(n['endSec']), 'semitones': 0.0, 'cents': -cents});
      }
    }
    if (edits.isEmpty) {
      _snack('所有音符已在 ±6 cents 内，无需修正');
      return;
    }
    final ok = await showConfirmDialog(
      context,
      title: '全部自动修音',
      message: '将把 ${edits.length} 个偏差 ≥ 6 cents 的音符音高中心吸附到最近半音，保留音符内自然颤音/漂移。每个音符单独做离线相位声码器变调并做 25 ms 干湿交叉淡化；可撤销。',
      confirmText: '开始修音',
    );
    if (!ok) return;
    final res = await _runEdit({'op': 'pitchBatch', 'edits': edits});
    if (res['ok'] == true) {
      _snack('已校正 ${edits.length} 个音符的音高（可撤销）');
      _pitchLoaded = false;
      _loadPitch();
    }
  }

  Future<void> _openNoteSheet(Map<String, dynamic> note) async {
    double semi = 0;
    double cents = 0;
    final id = note['id']?.toString() ?? '';
    await showStudioSheet<void>(
      context,
      title: '音符 ${note['note'] ?? ''} · ${dblOf(note['medianF0']).toStringAsFixed(1)} Hz',
      subtitle: '区间 ${studioFmtTime(dblOf(note['startSec']), ms: false)} → ${studioFmtTime(dblOf(note['endSec']), ms: false)} · 偏差 ${dblOf(note['cents']).toStringAsFixed(1)} cents · ${dblOf(note['levelDb']).toStringAsFixed(1)} dBFS',
      child: StatefulBuilder(builder: (ctx, setSheet) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          shrinkWrap: true,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
              child: Row(children: [
                Icon(Icons.music_note_rounded, color: StudioColors.teal, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '检测音高 ${note['note']} · 中位 MIDI ${dblOf(note['medianMidi']).toStringAsFixed(2)}；${dblOf(note['cents']) >= 0 ? '偏高' : '偏低'} ${dblOf(note['cents']).abs().toStringAsFixed(1)} cents（1 半音=100 cents）。',
                    style: TextStyle(fontSize: 11.5, color: StudioColors.soft, height: 1.45),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            ParamSlider(label: '半音偏移', value: semi, min: -12, max: 12, decimals: 0, unit: ' 半音', accent: StudioColors.teal, onChanged: (v) => setSheet(() => semi = v.roundToDouble())),
            ParamSlider(label: '微调 Cents', value: cents, min: -100, max: 100, decimals: 0, unit: ' cents', accent: StudioColors.teal, onChanged: (v) => setSheet(() => cents = v.roundToDouble())),
            Row(children: [
              Expanded(child: StudioButton(label: '-1 半音', compact: true, onTap: () => setSheet(() => semi -= 1))),
              const SizedBox(width: 6),
              Expanded(child: StudioButton(label: '+1 半音', compact: true, onTap: () => setSheet(() => semi += 1))),
              const SizedBox(width: 6),
              Expanded(child: StudioButton(label: '吸附到最近半音', compact: true, color: StudioColors.amber, onTap: () => setSheet(() { semi = 0; cents = -dblOf(note['cents']); }))),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: '试听此音符',
                  icon: Icons.play_arrow_rounded,
                  onTap: () {
                    Navigator.pop(context);
                    _playSegment(dblOf(note['startSec']), dblOf(note['endSec']), showBusy: true);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StudioButton(
                  label: '应用修音',
                  icon: Icons.check_rounded,
                  primary: true,
                  onTap: _busy || (semi.abs() < 0.001 && cents.abs() < 0.01)
                      ? null
                      : () async {
                          Navigator.pop(context);
                          final res = await _runEdit({
                            'op': 'notePitch',
                            'startSec': dblOf(note['startSec']),
                            'endSec': dblOf(note['endSec']),
                            'semitones': semi,
                            'cents': cents,
                          });
                          if (res['ok'] == true) {
                            _snack('已修正音符 $id（可撤销）');
                            _pitchLoaded = false;
                            _loadPitch();
                          }
                        },
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Text('说明：当前版本按「音符区间内整体变调」实现 Pitch 音高中心工具，并对边界做干湿交叉淡化；音高漂移/颤音缩放、时值移动与独立 Formant 工具属于下一阶段。',
                style: TextStyle(fontSize: 10.5, color: StudioColors.muted, height: 1.5)),
          ],
        );
      }),
    );
  }

  // -------------------------------------------------------------------------
  // 导出
  // -------------------------------------------------------------------------
  Future<void> _openExportSheet() async {
    String container = 'wav';
    int bits = 24;
    int rate = _rate;
    int bitrate = 192;
    String scope = 'mix';
    String multiMode = 'stereo';
    bool useSelection = _hasSelection;
    bool exporting = false;
    Map<String, dynamic>? result;
    String? err;

    await showStudioSheet<void>(
      context,
      title: '导出音频',
      subtitle: '离线渲染整段/选区、混音或分轨；支持自定义格式、采样率、位深与码率',
      maxHeightFactor: 0.9,
      child: StatefulBuilder(builder: (ctx, setSheet) {
        final lossy = ['mp3', 'm4a', 'aac', 'ogg'].contains(container);
        final effectiveBits = container == 'wav' ? bits : 16;
        final effectiveRate = container == 'ogg' ? 48000 : rate;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          shrinkWrap: true,
          children: [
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
                          }),
                ),
            ]),
            const SizedBox(height: 10),
            if (container == 'wav')
              Wrap(spacing: 6, children: [
                for (final b in [16, 24])
                  StudioChip(label: '$b-bit PCM', active: bits == b, onTap: exporting ? null : () => setSheet(() => bits = b)),
              ]),
            if (container == 'flac')
              Padding(padding: EdgeInsets.only(bottom: 4), child: Text('FLAC 无损压缩（当前版本 16-bit）', style: TextStyle(fontSize: 10.5, color: StudioColors.muted))),
            if (lossy)
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('码率：$bitrate kbps（${container == 'ogg' ? 'Opus VBR 24–256' : '8–320'}）', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: StudioColors.soft)),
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
            Text('导出范围与方式', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.soft)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              StudioChip(label: '整段', active: !useSelection, onTap: exporting ? null : () => setSheet(() => useSelection = false)),
              StudioChip(label: _hasSelection ? '仅选区 ${studioFmtTime(_selEnd - _selStart, ms: false)}' : '仅选区（先在波形拖选）', active: useSelection && _hasSelection, onTap: exporting || !_hasSelection ? null : () => setSheet(() => useSelection = true)),
              StudioChip(label: '混音', active: scope == 'mix', accent: StudioColors.cyan, onTap: exporting ? null : () => setSheet(() => scope = 'mix')),
              StudioChip(label: '分轨', active: scope == 'tracks', accent: StudioColors.violet, onTap: exporting ? null : () => setSheet(() => scope = 'tracks')),
              StudioChip(label: '单声道', active: multiMode == 'mono', accent: StudioColors.teal, onTap: exporting ? null : () => setSheet(() => multiMode = multiMode == 'mono' ? 'stereo' : 'mono')),
            ]),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.line)),
              child: Text(
                '将导出：${container.toUpperCase()} · $effectiveRate Hz · $effectiveBits-bit${lossy ? ' · $bitrate kbps' : ''} · ${multiMode == 'mono' ? '单声道' : '立体声'} · ${scope == 'mix' ? '混音' : '分轨'} · ${useSelection && _hasSelection ? '选区' : '整段'}\n导出位置：下载/声镜/导出/工程名-处理-时间戳/',
                style: TextStyle(fontSize: 10.5, color: StudioColors.soft, height: 1.5),
              ),
            ),
            if (err != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(err!, style: TextStyle(fontSize: 11.5, color: StudioColors.danger, height: 1.45)),
              ),
            if (result != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: StudioColors.green.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: StudioColors.green.withValues(alpha: 0.4))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.check_circle_rounded, size: 16, color: StudioColors.green),
                    const SizedBox(width: 6),
                    Expanded(child: Text('导出成功 · ${result!['count'] ?? 0} 个文件', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.green))),
                  ]),
                  const SizedBox(height: 4),
                  Text('${result!['folder'] ?? ''}', style: TextStyle(fontSize: 10, color: StudioColors.soft)),
                  ...((result!['files'] as List?) ?? const []).whereType<Map>().map((f) => Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text('• ${f['name']}（${((intOf(f['bytes']) / 1024 / 1024).toStringAsFixed(2))} MB）', style: TextStyle(fontSize: 10, color: StudioColors.ink)),
                      )),
                ]),
              ),
            ],
            const SizedBox(height: 10),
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
                        'trackId': _tid,
                        'container': container,
                        'sampleRate': rate,
                        'bitDepth': container == 'wav' ? bits : 16,
                        'bitrateKbps': bitrate,
                        'scope': scope,
                        'multiMode': multiMode,
                        'channels': 2,
                        'startSec': useSelection && _hasSelection ? _selStart : 0.0,
                        'endSec': useSelection && _hasSelection ? _selEnd : _duration,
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

class _ParamSpec {
  final String key;
  final String label;
  final double min;
  final double max;
  final int decimals;
  final String unit;
  final String? hint;
  const _ParamSpec(this.key, this.label, this.min, this.max, this.decimals, this.unit, this.hint);
}

// ===========================================================================
// EQ 编辑器（交互曲线 + 10 段 + HP/LP）
// ===========================================================================
class _EqEditor extends StatefulWidget {
  final Map<String, dynamic> chain;
  final Color accent;
  final bool hasSelection;
  final VoidCallback onChanged;
  final VoidCallback onPreview;
  final VoidCallback? onApplySelection;
  final VoidCallback? onApplyAll;
  const _EqEditor({
    required this.chain,
    required this.accent,
    required this.hasSelection,
    required this.onChanged,
    required this.onPreview,
    this.onApplySelection,
    this.onApplyAll,
  });

  @override
  State<_EqEditor> createState() => _EqEditorState();
}

class _EqEditorState extends State<_EqEditor> {
  int _selected = 2;
  int? _dragIdx;
  Map<String, dynamic>? _snapA;
  Map<String, dynamic>? _snapB;

  Map<String, dynamic> get _eq => widget.chain['eq'] as Map<String, dynamic>;
  List<Map<String, dynamic>> get _bands => (_eq['bands'] as List).cast<Map<String, dynamic>>();

  static const List<Map<String, String>> _eqTypes = [
    {'key': 'bell', 'label': 'Bell 钟形'},
    {'key': 'lowshelf', 'label': 'Low Shelf'},
    {'key': 'highshelf', 'label': 'High Shelf'},
    {'key': 'highpass', 'label': 'High Pass'},
    {'key': 'lowpass', 'label': 'Low Pass'},
    {'key': 'notch', 'label': 'Notch'},
    {'key': 'bandpass', 'label': 'Band Pass'},
  ];

  void _touch() {
    widget.onChanged();
    setState(() {});
  }

  void _select(int idx) => setState(() => _selected = idx);

  int _idxFromPosition(Offset pos, Size size) {
    const left = 30.0, top = 16.0, right = 8.0, bottom = 20.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    double best = 999;
    int? hit;
    for (var i = 0; i < _bands.length; i++) {
      final b = _bands[i];
      if (b['enabled'] != true) continue;
      final f = dblOf(b['freq'], 1000).clamp(20.0, 20000.0).toDouble();
      final g = dblOf(b['gainDb']).clamp(-24.0, 24.0).toDouble();
      final x = left + math.log(f / 20.0) / math.log(1000.0) * w;
      final y = top + (1.0 - (g + 24.0) / 48.0) * h;
      final d = (pos.dx - x).abs() + (pos.dy - y).abs() * 0.45;
      if (d < best && d < 34) {
        best = d;
        hit = i;
      }
    }
    if (hit == null && _selected >= 10) hit = _selected;
    return hit ?? _selected;
  }

  void _updateFromDrag(int idx, Offset pos, Size size) {
    const left = 30.0, top = 16.0, right = 8.0, bottom = 20.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    final px = ((pos.dx - left) / w).clamp(0.0, 1.0);
    final freq = 20.0 * math.pow(1000.0, px).toDouble();
    if (idx < 10) {
      final b = _bands[idx];
      final type = b['type']?.toString() ?? 'bell';
      b['freq'] = freq.clamp(20.0, 20000.0);
      if (type == 'bell' || type == 'lowshelf' || type == 'highshelf' || type == 'notch' || type == 'bandpass') {
        final py = ((pos.dy - top) / h).clamp(0.0, 1.0);
        final gain = ((1.0 - py) * 48.0 - 24.0).clamp(-24.0, 24.0);
        if (type == 'bell' || type == 'lowshelf' || type == 'highshelf') b['gainDb'] = gain;
      }
    } else if (idx == 10) {
      widget.chain['highpassHz'] = freq.clamp(20.0, 1000.0);
    } else {
      widget.chain['lowpassHz'] = freq.clamp(1000.0, 20000.0);
    }
    _touch();
  }

  @override
  Widget build(BuildContext context) {
    final eqOn = _eq['enabled'] == true;
    final activeBand = _selected < 10 ? _bands[_selected] : null;
    final type = activeBand?['type']?.toString() ?? 'bell';
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          children: [
            Row(children: [
              Expanded(
                child: Text('实时响应曲线 · 拖动彩色节点调整；双击曲线重置所选频段增益', style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
              ),
              Transform.scale(
                scale: 0.78,
                child: Switch(
                  value: eqOn,
                  activeColor: StudioColors.amber,
                  activeTrackColor: StudioColors.amber.withValues(alpha: 0.35),
                  onChanged: (v) {
                    _eq['enabled'] = v;
                    _touch();
                    widget.onChanged();
                  },
                ),
              ),
            ]),
            Container(
              height: 220,
              decoration: BoxDecoration(color: StudioColors.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: StudioColors.line)),
              clipBehavior: Clip.antiAlias,
              child: LayoutBuilder(builder: (ctx, c) {
                final size = Size(c.maxWidth, c.maxHeight);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final idx = _idxFromPosition(d.localPosition, size);
                    setState(() => _selected = idx);
                  },
                  onDoubleTap: () {
                    if (_selected < 10) {
                      _bands[_selected]['gainDb'] = 0.0;
                      _touch();
                    }
                  },
                  onPanStart: (d) {
                    final idx = _idxFromPosition(d.localPosition, size);
                    _dragIdx = idx;
                    setState(() => _selected = idx);
                    if (idx < 10) _updateFromDrag(idx, d.localPosition, size);
                    else _updateFromDrag(idx, d.localPosition, size);
                  },
                  onPanUpdate: (d) {
                    final idx = _dragIdx ?? _selected;
                    _updateFromDrag(idx, d.localPosition, size);
                  },
                  onPanEnd: (_) => _dragIdx = null,
                  child: CustomPaint(
                    painter: _EqCurvePainter(
                      chain: widget.chain,
                      bands: _bands,
                      selected: _selected,
                      active: eqOn,
                      accent: widget.accent,
                    ),
                    child: const SizedBox.expand(),
                  ),
                );
              }),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < 10; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: StudioChip(
                      label: 'B${i + 1}',
                      active: _selected == i,
                      accent: eqOn ? widget.accent : StudioColors.muted,
                      onTap: () => _select(i),
                    ),
                  ),
                Padding(padding: const EdgeInsets.only(left: 4, right: 5), child: StudioChip(label: 'HP', active: _selected == 10, accent: StudioColors.cyan, onTap: () => _select(10))),
                StudioChip(label: 'LP', active: _selected == 11, accent: StudioColors.cyan, onTap: () => _select(11)),
              ]),
            ),
            const SizedBox(height: 8),
            if (_selected == 10)
              _filterPanel('高通 High-Pass（低切）', 'highpassHz', 20, 1000, 0.707, StudioColors.cyan)
            else if (_selected == 11)
              _filterPanel('低通 Low-Pass（高切）', 'lowpassHz', 1000, 20000, 0.707, StudioColors.cyan)
            else ...[
              _switchRow('频段 B${_selected + 1} 启用', activeBand!['enabled'] == true, (v) {
                activeBand['enabled'] = v;
                _touch();
              }),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final t in _eqTypes)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: StudioChip(
                        label: t['label']!,
                        active: type == t['key'],
                        accent: widget.accent,
                        onTap: () {
                          activeBand['type'] = t['key'];
                          _touch();
                        },
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  Text('通道：', style: TextStyle(fontSize: 11, color: StudioColors.soft)),
                  for (final ch in ['stereo', 'left', 'right', 'mid', 'side'])
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: StudioChip(
                        label: const {'stereo': '立体声', 'left': '左 L', 'right': '右 R', 'mid': '中 Mid', 'side': '侧 Side'}[ch]!,
                        active: (activeBand['channel']?.toString() ?? 'stereo') == ch,
                        onTap: () {
                          activeBand['channel'] = ch;
                          _touch();
                        },
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              ParamSlider(label: '频率 Frequency', value: dblOf(activeBand['freq'], 1000).clamp(20.0, 20000.0).toDouble(), min: 20, max: 20000, decimals: 0, unit: ' Hz', accent: widget.accent, onChanged: (v) {
                activeBand['freq'] = v;
                _touch();
              }),
              if (type == 'bell' || type == 'lowshelf' || type == 'highshelf')
                ParamSlider(label: '增益 Gain', value: dblOf(activeBand['gainDb']).clamp(-24.0, 24.0).toDouble(), min: -24, max: 24, decimals: 1, unit: ' dB', accent: widget.accent, onChanged: (v) {
                  activeBand['gainDb'] = v;
                  _touch();
                }),
              if (type != 'lowshelf' && type != 'highshelf')
                ParamSlider(label: 'Q / 带宽', value: dblOf(activeBand['q'], 1.0).clamp(0.1, 36.0).toDouble(), min: 0.1, max: 36, decimals: 2, hint: '窄 Q 适合单频/谐波；宽 Q 适合整体音色', accent: widget.accent, onChanged: (v) {
                  activeBand['q'] = v;
                  _touch();
                })
              else
                ParamSlider(label: '斜率形状 Q', value: dblOf(activeBand['q'], 0.7).clamp(0.3, 8.0).toDouble(), min: 0.3, max: 8, decimals: 2, accent: widget.accent, onChanged: (v) {
                  activeBand['q'] = v;
                  _touch();
                }),
              if (type == 'highpass' || type == 'lowpass')
                Row(children: [
                  Text('斜率：', style: TextStyle(fontSize: 11, color: StudioColors.soft)),
                  for (final s in [6, 12, 24, 48])
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: StudioChip(label: '$s dB/oct', active: dblOf(activeBand['slope'], 12) == s.toDouble(), onTap: () {
                        activeBand['slope'] = s.toDouble();
                        _touch();
                      }),
                    ),
                ]),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: StudioButton(
                  label: '复位本频段（增益 0）',
                  compact: true,
                  icon: Icons.restart_alt_rounded,
                  onTap: () {
                    activeBand['gainDb'] = 0.0;
                    _touch();
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: 'A 存为快照',
                  compact: true,
                  onTap: () {
                    _snapA = _copyEq();
                    _snackInSheet('已保存当前 EQ 到 A');
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: StudioButton(
                  label: 'B 存为快照',
                  compact: true,
                  onTap: () {
                    _snapB = _copyEq();
                    _snackInSheet('已保存当前 EQ 到 B');
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: StudioButton(
                  label: '切换 A / B',
                  compact: true,
                  onTap: () {
                    if (_snapA == null && _snapB == null) {
                      _snackInSheet('先分别保存 A/B 快照');
                      return;
                    }
                    final cur = _copyEq();
                    if (_snapB != null) {
                      final tmp = _snapA;
                      _snapA = cur;
                      _snapB = tmp == null ? cur : tmp;
                      widget.chain['eq'] = _copyMap(_snapB!);
                    } else if (_snapA != null) {
                      widget.chain['eq'] = _copyMap(_snapA!);
                    }
                    _touch();
                  },
                ),
              ),
            ]),
            const SizedBox(height: 6),
            ParamSlider(label: 'EQ 输出补偿 Gain', value: dblOf(_eq['outputGainDb']).clamp(-12.0, 12.0).toDouble(), min: -12, max: 12, decimals: 1, unit: ' dB', accent: StudioColors.cyan, onChanged: (v) {
              _eq['outputGainDb'] = v;
              _touch();
            }),
            const SizedBox(height: 4),
            Text('提示：HP/LP 为 12 dB/oct（二阶）；Bell/Notch/Shelf 使用 RBJ 双二阶滤波器，左/右/中/侧通道独立处理。频段 Solo 与实时频谱抓取将在下一阶段补入。',
                style: TextStyle(fontSize: 10, color: StudioColors.muted, height: 1.5)),
          ],
        ),
      ),
      Container(
        padding: EdgeInsets.fromLTRB(14, 9, 14, 10 + MediaQuery.of(context).padding.bottom * 0.3),
        decoration: BoxDecoration(color: StudioColors.panel, border: Border(top: BorderSide(color: StudioColors.line))),
        child: Row(children: [
          Expanded(child: StudioButton(label: '试听 5 秒', icon: Icons.play_arrow_rounded, onTap: widget.onPreview)),
          if (widget.hasSelection) ...[
            const SizedBox(width: 7),
            Expanded(child: StudioButton(label: '应用到选区', icon: Icons.done_rounded, onTap: widget.onApplySelection)),
          ],
          const SizedBox(width: 7),
          Expanded(child: StudioButton(label: '应用到整段', icon: Icons.done_all_rounded, primary: true, onTap: widget.onApplyAll)),
        ]),
      ),
    ]);
  }

  Widget _filterPanel(String title, String key, double min, double max, double q, Color accent) {
    final eqOn = _eq['enabled'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _switchRow('$title · ${eqOn ? '参与响应' : 'EQ 总开关未开，先打开上方开关'}', eqOn, (v) {
        _eq['enabled'] = v;
        _touch();
      }),
      const SizedBox(height: 6),
      ParamSlider(label: '$title 频率', value: dblOf(widget.chain[key], 0).clamp(min, max).toDouble(), min: min, max: max, decimals: 0, unit: ' Hz', hint: key == 'highpassHz' ? '0=关闭；点数字可输入' : '0=关闭', accent: accent, onChanged: (v) {
        widget.chain[key] = v;
        _touch();
      }),
      const SizedBox(height: 4),
      Text('说明：高通/低通是一阶/二阶滤波器组合，Q=0.707 Butterworth；对低频喷麦/隆隆声用 70–100 Hz 高通，对高频嘶声用 12–16 kHz 低通。',
          style: TextStyle(fontSize: 10, color: StudioColors.muted, height: 1.5)),
    ]);
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
      decoration: BoxDecoration(color: StudioColors.panel, borderRadius: BorderRadius.circular(11), border: Border.all(color: StudioColors.line)),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: StudioColors.ink))),
        Transform.scale(
          scale: 0.75,
          child: Switch(value: value, activeColor: StudioColors.amber, activeTrackColor: StudioColors.amber.withValues(alpha: 0.35), inactiveThumbColor: StudioColors.muted, inactiveTrackColor: StudioColors.line, onChanged: onChanged),
        ),
      ]),
    );
  }

  Map<String, dynamic> _copyEq() => _copyMap(_eq);

  Map<String, dynamic> _copyMap(Map<String, dynamic> src) {
    final out = <String, dynamic>{};
    src.forEach((k, v) {
      if (v is Map<String, dynamic>) out[k] = _copyMap(v);
      if (v is List) {
        out[k] = v.map((e) => e is Map<String, dynamic> ? _copyMap(e) : e).toList();
      } else {
        out[k] = v;
      }
    });
    return out;
  }

  void _snackInSheet(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(milliseconds: 1200)));
  }
}
