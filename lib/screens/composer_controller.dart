part of 'composer_screen.dart';

/// 编曲编辑器状态控制器（状态分层：阶段 A）。
///
/// 把「不依赖 BuildContext 的纯状态 + 变更逻辑」从 State 下沉到 [ChangeNotifier]，
/// UI 通过 [ListenableBuilder] 订阅，状态可独立测试、可复用。
/// 变更统一走 [mutate]（进撤销栈）或 [refresh]（仅通知刷新，不进撤销栈）。
class ComposerEditorController extends ChangeNotifier {
  String root = '';
  Map<String, dynamic> project = defaultComposerProject();
  int selectedTrack = 0;
  double noteLen = 1.0;
  int octaveBase = 48;
  Map? selNote;
  final List<Map> selNotes = <Map>[];
  double beatWidth = 52.0;
  String rollTool = 'tap';
  Rect? marqueeRect;
  Offset? panStart;
  List<MoveSnap>? moveSnapshot;
  List<Map<String, dynamic>> clipNotes = <Map<String, dynamic>>[];
  double clipSpan = 0;
  double resizeBaseDur = 0.5;
  double resizeAccum = 0;
  bool loaded = false;
  String saveState = '已自动保存';
  bool busy = false;
  String busyText = '';
  bool previewing = false;
  String? error;
  final List<Map<String, dynamic>> undoStack = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> redoStack = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> get tracks {
    final raw = project['tracks'];
    if (raw is List) return raw.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  Map<String, dynamic>? get selTrack {
    final t = tracks;
    if (t.isEmpty) return null;
    return t[selectedTrack.clamp(0, t.length - 1)];
  }

  void clearSelection() {
    selNote = null;
    selNotes.clear();
  }

  void selectOnly(Map? note) {
    selNotes.clear();
    if (note != null) selNotes.add(note);
    selNote = note;
  }

  /// 当前吸附步长：大音符保持半拍栅格，1/4、1/8、1/16 拍音符自动细化到对应精度。
  double snapBeat() => math.min(0.5, math.max(0.0625, noteLen));

  /// 选中音符 ± 按钮的步长：小音符用自身时值，大音符用半拍。
  double durStep() => math.min(0.5, math.max(0.0625, noteLen));

  /// 找到与该音高区间冲突的音符（用于选中提示/定位）。
  Map? overlapNote(List list, int pitch, double start, double dur, {Map? except}) {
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
  double maxDurFor(List list, Map note, int steps) {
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

  double clampDurFor(List list, Map note, double want, int steps) {
    final maxDur = maxDurFor(list, note, steps);
    const q = 0.0625;
    final maxUnits = math.max(1, (maxDur / q + 1e-6).floor());
    final units = (want / q).round().clamp(1, maxUnits);
    return units * q;
  }

  Map<String, dynamic> deepCopyProject() => jsonDecode(jsonEncode(project)) as Map<String, dynamic>;

  void pushSnapshot() {
    undoStack.add(deepCopyProject());
    if (undoStack.length > 50) undoStack.removeAt(0);
    redoStack.clear();
  }

  /// 项目内容变更：进撤销栈 + 通知刷新。
  void mutate(VoidCallback fn) {
    pushSnapshot();
    fn();
    notifyListeners();
  }

  /// 仅通知刷新（不进撤销栈）：用于 _error、_saveState、_busy 等瞬态 UI 状态。
  void refresh(VoidCallback fn) {
    fn();
    notifyListeners();
  }

  bool get canUndo => undoStack.isNotEmpty && !busy;

  bool get canRedo => redoStack.isNotEmpty && !busy;

  void undo() {
    if (!canUndo) return;
    redoStack.add(deepCopyProject());
    project = undoStack.removeLast();
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    undoStack.add(deepCopyProject());
    project = redoStack.removeLast();
    notifyListeners();
  }
}
