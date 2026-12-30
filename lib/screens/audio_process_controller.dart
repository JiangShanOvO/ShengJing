part of 'audio_process_screen.dart';

/// 单轨编辑器状态控制器（状态分层：阶段 A）。
///
/// 把「不依赖 BuildContext 的纯状态」从 `_StudioEditorScreenState` 下沉到
/// [ChangeNotifier]，UI 通过 [ListenableBuilder] 订阅；状态可独立测试、可复用。
/// 变更统一走 [refresh]（`notifyListeners`），原 State 内的 `setState` 全量重建
/// 由局部订阅替代，滚动 / 拖动时不再整棵子树重建。
class StudioEditorController extends ChangeNotifier {
  Map<String, dynamic> project = <String, dynamic>{};
  String pid = '';
  String tid = '';
  String trackName = '';
  int channels = 1;
  int rate = 48000;
  double duration = 0;

  List<double> peaks = <double>[];
  List<double> wave = <double>[];
  double waveZoom = 1.0; // 仅显示高度倍率：1.0 自动填满可见范围，不改任何音频数值
  StudioWaveDetail? waveDetail;
  bool waveLoading = false;
  bool waveError = false;
  Timer? waveTimer;
  int waveReq = 0;
  int revision = 0;
  List<double> markers = <double>[];
  bool loop = false;
  bool autoFollow = true; // AU 式播放自动翻页跟随

  int view = 0;
  bool dualView = false;
  int secondView = 1;
  bool handTool = false;
  Map<String, dynamic>? loudness;
  bool loudnessLoading = false;
  int loudReq = 0;
  double pxPerSec = 90;
  double scrollSec = 0;
  double stageW = 360;
  double stageH = 260;

  double playhead = 0;
  double selStart = 0;
  double selEnd = 0;
  bool hasSelection = false;
  bool hasFreqSel = false;
  double selFLow = 80;
  double selFHigh = 8000;

  bool playing = false;
  bool paused = false;
  bool busy = false;
  bool previewBusy = false;
  bool chainDirty = false;
  Timer? poll;
  int previewToken = 0;

  Map<String, dynamic> chain = defaultEffectChain();

  Map<String, dynamic>? spectro;
  bool specLoading = false;
  int specFft = 2048;
  String specWindow = 'hann';
  String specScale = 'log';
  double specDbRange = 80;
  int specCols = 560;
  ui.Image? specImage;
  int specGen = 0;

  List<Map<String, dynamic>> notes = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> contour = <Map<String, dynamic>>[];
  bool pitchLoading = false;
  bool pitchLoaded = false;
  String? selectedNoteId;

  // 手势临时状态
  double gStartPx = 90;
  double gStartScroll = 0;
  double gStartFocalX = 0;
  double gStartFocalY = 0;
  double gScaleAtSwitch = 1;
  double gPinchStartZoom = 1.0;
  double gPinchVAtSwitch = 1.0;
  double gPinchHAtSwitch = 1.0;
  String gPinchAxis = '';
  String gMode = '';
  double gAnchorTime = 0;
  double gAnchorFreq = 1000;
  String? dragNoteId;
  double dragNoteSemis = 0;

  /// 变更后通知刷新：替代原 State 的 `setState(fn)`，fn 内做实际状态变更。
  void refresh(VoidCallback fn) {
    fn();
    notifyListeners();
  }

  @override
  void dispose() {
    waveTimer?.cancel();
    poll?.cancel();
    specImage?.dispose();
    super.dispose();
  }
}
