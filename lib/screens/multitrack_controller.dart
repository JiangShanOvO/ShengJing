part of 'multitrack_screen.dart';

/// 多轨编辑器状态控制器（状态分层：阶段 A）。
///
/// 把「不依赖 BuildContext 的纯状态」从 `_MultiTrackEditorScreenState` 下沉到
/// [ChangeNotifier]，UI 通过 [ListenableBuilder] 订阅；状态可独立测试、可复用。
/// 变更统一走 [refresh]（`notifyListeners`），替代原 State 的 `setState` 全量重建。
class MultiTrackEditorController extends ChangeNotifier {
  double rowH = 84; // 轨高缩放：紧凑 64 / 标准 84 / 宽松 112（只影响显示，不改音频）
  int rowHIdx = 1;

  Map<String, dynamic> project = <String, dynamic>{};
  String pid = '';
  int revision = 0;
  int rate = 48000;
  double duration = 1;

  double pxPerSec = 64;
  double scrollSec = 0;
  double scrollY = 0;
  double stageW = 360;
  double stageH = 420;
  bool fitted = false;

  double playhead = 0;
  bool playing = false;
  bool paused = false;
  bool busy = false;
  bool previewBusy = false;
  Timer? poll;
  int previewToken = 0;

  bool snap = true;
  bool edgeSnap = true;
  bool bladeTool = false;
  bool handTool = false;
  bool loop = false;
  bool autoFollow = true;
  String? selectedTrackId;
  String? selectedClipId;
  double clipWaveScale = 1.0; // 波形显示高度倍率（仅显示，不改音频数值）

  // 每个片段的按视口真实波形缓存
  final Map<String, StudioWaveDetail> clipWaves = <String, StudioWaveDetail>{};
  final Set<String> clipWaveInFlight = <String>{};
  Timer? waveTimer;
  int waveGen = 0;

  // 手势
  String gMode = '';
  double gStartPx = 64;
  double gStartScroll = 0;
  double gStartScrollY = 0;
  double gStartFocalX = 0;
  double gStartFocalY = 0;
  double gScaleAtSwitch = 1;
  double gPinchStartWave = 1.0;
  double gPinchVAtSwitch = 1.0;
  double gPinchHAtSwitch = 1.0;
  String gPinchAxis = '';

  // 片段拖拽
  String? dragClipId;
  String? dragTrackId;
  double dragOrigStart = 0;
  double dragOrigEnd = 0;
  double dragOrigSrcStart = 0;
  double dragSrcDuration = 0;
  double dragPreviewStart = 0;
  double dragPreviewEnd = 0;
  String? dragPreviewTrackId;
  bool dragChanged = false;

  /// 变更后通知刷新：替代原 State 的 `setState(fn)`，fn 内做实际状态变更。
  void refresh(VoidCallback fn) {
    fn();
    notifyListeners();
  }

  @override
  void dispose() {
    poll?.cancel();
    waveTimer?.cancel();
    super.dispose();
  }
}
