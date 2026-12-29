import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge.dart';
import '../live_models.dart';
import '../models.dart';
import '../theme.dart';

class TunerPreset {
  final String id;
  final String name;
  final String desc;
  final List<int> openStrings; // MIDI
  const TunerPreset(this.id, this.name, this.desc, this.openStrings);
}

const List<TunerPreset> kTunerPresets = [
  TunerPreset('chromatic', '十二平均律', '自由检测任意音高', []),
  TunerPreset('guitar', '吉他 6 弦', 'E2 · A2 · D3 · G3 · B3 · E4', [40, 45, 50, 55, 59, 64]),
  TunerPreset('bass', '贝斯 4 弦', 'E1 · A1 · D2 · G2', [28, 33, 38, 43]),
  TunerPreset('ukulele', '尤克里里', 'G4 · C4 · E4 · A4', [67, 60, 64, 69]),
  TunerPreset('violin', '小提琴', 'G3 · D4 · A4 · E5', [55, 62, 69, 76]),
  TunerPreset('cello', '大提琴', 'C2 · G2 · D3 · A3', [36, 43, 50, 57]),
  TunerPreset('erhu', '二胡', 'D4 · A4', [62, 69]),
];

class TunerScreen extends StatefulWidget {
  final bool active;
  const TunerScreen({super.key, this.active = true});

  @override
  State<TunerScreen> createState() => _TunerScreenState();
}

class _TunerScreenState extends State<TunerScreen> {
  final LiveBridge _live = LiveBridge();
  final RecorderBridge _rec = RecorderBridge();
  static const MethodChannel _prefs = MethodChannel('chenglu/prefs');
  Timer? _timer;
  bool _starting = false;
  bool _running = false;
  bool _reading = false;
  String? _error;

  List<Map<String, dynamic>> _devices = [];
  int _deviceId = 0;
  double _a4 = 440.0;
  String _presetId = 'chromatic';

  double _pitch = 0;
  double _conf = 0;
  double _levelDb = -90;
  double _tunerHz = 0;
  int _matchedString = -1;

  TunerPreset get _preset => kTunerPresets.firstWhere((p) => p.id == _presetId, orElse: () => kTunerPresets.first);

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live.stop();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TunerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && _running) _stop();
  }

  Future<void> _init() async {
    try {
      final dynamic p = await _prefs.invokeMethod<dynamic>('getPrefs');
      final m = asStringMap(p);
      final a4 = double.tryParse(m['tuner_a4']?.toString() ?? '');
      if (a4 != null && a4 >= 300 && a4 <= 500) _a4 = a4;
    } catch (_) {}
    final res = await _rec.getDevices();
    if (!mounted) return;
    final raw = res['devices'];
    final out = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          final dm = asStringMap(e);
          if ((dm['category']?.toString() ?? '') == 'input' || dm['id'] != null) out.add(dm);
        }
      }
    }
    setState(() {
      _devices = out;
      if (out.isNotEmpty) {
        final builtIn = out.where((d) => (d['typeName'] ?? '').toString().contains('BUILTIN_MIC')).toList();
        _deviceId = ((builtIn.isNotEmpty ? builtIn.first : out.first)['id'] as num?)?.toInt() ?? 0;
      }
    });
  }

  Future<void> _saveA4() async {
    try {
      await _prefs.invokeMethod('setPref', {'key': 'tuner_a4', 'value': _a4.toStringAsFixed(1)});
    } catch (_) {}
  }

  Future<void> _toggle() async {
    if (_starting) return;
    if (_running) {
      await _stop();
      return;
    }
    setState(() {
      _starting = true;
      _error = null;
    });
    final perm = await _rec.getPermissions();
    if (perm['microphone'] != true) {
      final req = await _rec.requestPermissions();
      if (req['microphone'] != true) {
        if (!mounted) return;
        setState(() {
          _starting = false;
          _error = '需要麦克风权限才能实时检测音高';
        });
        return;
      }
    }
    final res = await _live.start(deviceId: _deviceId);
    if (!mounted) return;
    if (res['ok'] != true) {
      setState(() {
        _starting = false;
        _error = res['error']?.toString() ?? '无法启动麦克风';
      });
      return;
    }
    setState(() {
      _starting = false;
      _running = true;
      _error = null;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 90), (_) => _poll());
  }

  Future<void> _stop() async {
    _timer?.cancel();
    _timer = null;
    await _live.stop();
    if (!mounted) return;
    setState(() {
      _running = false;
      _pitch = 0;
      _conf = 0;
      _tunerHz = 0;
    });
  }

  Future<void> _poll() async {
    if (_reading) return;
    _reading = true;
    try {
      final r = await _live.read();
      if (!mounted) return;
      final hz = (r['pitchHz'] as num?)?.toDouble() ?? 0;
      final conf = (r['confidence'] as num?)?.toDouble() ?? 0;
      final lvl = (r['levelDb'] as num?)?.toDouble() ?? -90;
      setState(() {
        _pitch = hz;
        _conf = conf;
        _levelDb = lvl;
        _updateTunerTarget(hz, conf);
      });
    } finally {
      _reading = false;
    }
  }

  void _updateTunerTarget(double hz, double conf) {
    if (hz <= 0 || conf < 0.35) {
      _tunerHz = 0;
      _matchedString = -1;
      return;
    }
    final strings = _preset.openStrings;
    if (strings.isEmpty) {
      final midi = hzToMidi(hz, a4: _a4);
      _tunerHz = midiToHz(midi.roundToDouble(), a4: _a4);
      _matchedString = -1;
      return;
    }
    var bestIdx = -1;
    var bestDist = 999.0;
    for (var i = 0; i < strings.length; i++) {
      // 以半音为最近弦归属
      final d = (hzToMidi(hz, a4: _a4) - strings[i]).abs();
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    // 半音距离超过 1.6 时仍锁定最接近的弦（乐器调弦场景）
    _matchedString = bestIdx;
    _tunerHz = midiToHz(strings[bestIdx].toDouble(), a4: _a4);
  }

  void _setA4(double v) {
    setState(() => _a4 = v.clamp(415.0, 465.0));
    _saveA4();
    if (_pitch > 0) _updateTunerTarget(_pitch, _conf);
  }

  @override
  Widget build(BuildContext context) {
    final target = _tunerHz > 0 ? _tunerHz : 0.0;
    var cents = 0.0;
    var midi = 0;
    if (_pitch > 0 && _conf >= 0.35) {
      final mf = hzToMidi(_pitch, a4: _a4);
      final refMidi = target > 0 ? hzToMidi(target, a4: _a4) : mf.roundToDouble();
      midi = refMidi.round();
      cents = (mf - mf.roundToDouble()) * 100.0;
    }
    final inTune = _pitch > 0 && _conf >= 0.35 && cents.abs() <= 5.0;
    final noteLabel = _pitch > 0 && _conf >= 0.35 ? noteNameOfMidi(midi) : '--';
    final stringHit = _matchedString >= 0 && _preset.openStrings.isNotEmpty ? _matchedString : -1;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
      children: [
        _card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.tune_rounded, size: 19, color: AppColors.blue700),
              const SizedBox(width: 7),
              Text('实时调音器', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              _pill(_running ? '监听中' : '已停止', _running ? AppColors.blue700 : AppColors.muted, _running ? AppColors.sky100 : AppColors.sky50),
            ]),
            const SizedBox(height: 4),
            Text('YIN 基频检测 · 十二平均律 · A4 参考音可调；所有计算在本机完成，不录音、不上传。',
                style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.45)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: _dropdown<Map<String, dynamic>>(
                  value: _devices.isNotEmpty ? _devices.firstWhere((d) => ((d['id'] as num?)?.toInt() ?? 0) == _deviceId, orElse: () => _devices.first) : null,
                  items: _devices,
                  labelOf: (d) => (d['name'] ?? d['shortName'] ?? '麦克风').toString(),
                  onChanged: _running ? null : (d) {
                    if (d != null) setState(() => _deviceId = ((d['id'] as num?)?.toInt()) ?? 0);
                  },
                  hint: '选择录音设备',
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 122,
                child: _dropdown<TunerPreset>(
                  value: _preset,
                  items: kTunerPresets,
                  labelOf: (p) => p.name,
                  onChanged: (p) {
                    if (p != null) {
                      setState(() => _presetId = p.id);
                      if (_pitch > 0) _updateTunerTarget(_pitch, _conf);
                    }
                  },
                  hint: '律制 / 乐器',
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Row(children: [
                Expanded(
                  child: Text('A4 参考音', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                ),
                const SizedBox(width: 4),
                _miniBtn(Icons.remove_rounded, () => _setA4(_a4 - 0.1)),
                SizedBox(
                  width: 86,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('${_a4.toStringAsFixed(1)} Hz',
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.blue800, fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ),
                _miniBtn(Icons.add_rounded, () => _setA4(_a4 + 0.1)),
                const SizedBox(width: 4),
                GestureDetector(
                  key: const ValueKey('tuner_a4_reset'),
                  onTap: () => _setA4(440.0),
                  child: Text('440.0', maxLines: 1, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                ),
              ]),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: AppColors.blue600,
                inactiveTrackColor: AppColors.line,
                thumbColor: AppColors.white,
              ),
              child: Slider(
                value: _a4.clamp(415.0, 465.0),
                min: 415,
                max: 465,
                divisions: 500,
                onChanged: _setA4,
              ),
            ),
            if (_preset.openStrings.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (var i = 0; i < _preset.openStrings.length; i++)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: stringHit == i ? AppColors.blue700 : AppColors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: stringHit == i ? AppColors.blue700 : AppColors.lineStrong),
                    ),
                    child: Text(noteNameOfMidi(_preset.openStrings[i]),
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: stringHit == i ? AppColors.onAccent : AppColors.inkSoft)),
                  ),
              ]),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(fontSize: 11.5, color: AppColors.orangeDeep, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                key: const ValueKey('tuner_toggle'),
                onPressed: _starting ? null : _toggle,
                icon: Icon(_running ? Icons.stop_rounded : Icons.mic_rounded, size: 19),
                label: Text(_starting ? '正在启动…' : (_running ? '停止监听' : '开始调音')),
                style: FilledButton.styleFrom(
                  backgroundColor: _running ? AppColors.orange : AppColors.blue700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        _card(
          child: Column(children: [
            SizedBox(
              height: 228,
              child: CustomPaint(
                painter: _TunerGaugePainter(
                  cents: cents,
                  active: _pitch > 0 && _conf >= 0.35,
                  inTune: inTune,
                  color: AppColors.blue700,
                  track: AppColors.line,
                ),
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(height: 24),
                    Text(noteLabel,
                        style: TextStyle(
                            fontSize: 56,
                            height: 1.0,
                            fontWeight: FontWeight.w900,
                            color: inTune ? AppColors.blue700 : AppColors.ink,
                            letterSpacing: -1)),
                    const SizedBox(height: 5),
                    Text(
                      _pitch > 0 && _conf >= 0.35 ? '${cents >= 0 ? '+' : ''}${cents.toStringAsFixed(1)} cents' : '— cents',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: inTune ? AppColors.blue700 : AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _pitch > 0 && _conf >= 0.35 ? '${_pitch.toStringAsFixed(1)} Hz' : '等待声音…',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 2),
            Row(children: [
              Expanded(child: _metric('目标弦/音', target > 0 ? '${noteNameOfMidi(midi)} · ${target.toStringAsFixed(1)}Hz' : '--')),
              Expanded(child: _metric('置信度', '${(_conf * 100).clamp(0, 100).toStringAsFixed(0)}%')),
              Expanded(child: _metric('输入电平', '${_levelDb.clamp(-90, 0).toStringAsFixed(0)} dB')),
            ]),
          ]),
        ),
      ],
    );
  }

  Widget _miniBtn(IconData icon, VoidCallback onTap) => Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), border: Border.all(color: AppColors.line)),
            child: Icon(icon, size: 17, color: AppColors.blue700),
          ),
        ),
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

  Widget _pill(String text, Color fg, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(100)),
        child: Text(text, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fg)),
      );

  Widget _metric(String label, String value) => Column(
        children: [
          Text(label, style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.muted)),
          const SizedBox(height: 2),
          Text(value,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      );

  Widget _dropdown<T>({
    required T? value,
    required List<T> items,
    required String Function(T) labelOf,
    required ValueChanged<T?>? onChanged,
    required String hint,
  }) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.lineStrong),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          hint: Text(hint, style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
          icon: Icon(Icons.expand_more_rounded, size: 18, color: AppColors.muted),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink),
          items: [
            for (final it in items) DropdownMenuItem<T>(value: it, child: Text(labelOf(it), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _TunerGaugePainter extends CustomPainter {
  final double cents;
  final bool active;
  final bool inTune;
  final Color color;
  final Color track;
  const _TunerGaugePainter({required this.cents, required this.active, required this.inTune, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height * 0.86;
    final r = math.min(size.width * 0.42, size.height * 0.72);
    final rect = Rect.fromCircle(center: Offset(cx, cy), radius: r);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = track.withValues(alpha: 0.7);
    canvas.drawArc(rect, math.pi * 1.12, math.pi * 0.76, false, base);
    // 中心刻度(±0, ±25, ±50)
    for (var i = -5; i <= 5; i++) {
      final a = math.pi * 1.5 + (i / 5.0) * math.pi * 0.38;
      final inner = Offset(cx + math.cos(a) * (r - 12), cy + math.sin(a) * (r - 12));
      final outer = Offset(cx + math.cos(a) * (r + (i == 0 ? 3 : 0)), cy + math.sin(a) * (r + (i == 0 ? 3 : 0)));
      canvas.drawLine(inner, outer, Paint()..color = i == 0 ? color : track..strokeWidth = i == 0 ? 2 : 1);
    }
    // 绿色准音区
    final okay = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(rect, math.pi * 1.5 - 0.065, 0.13, false, okay);
    if (active) {
      final clamped = cents.clamp(-50.0, 50.0).toDouble();
      final a = math.pi * 1.5 + (clamped / 50.0) * math.pi * 0.38;
      final tip = Offset(cx + math.cos(a) * (r - 18), cy + math.sin(a) * (r - 18));
      final p = Paint()
        ..color = inTune ? color : AppColors.orange
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(cx, cy), tip, p);
      canvas.drawCircle(Offset(cx, cy), 5.5, Paint()..color = inTune ? color : AppColors.orange);
      canvas.drawCircle(tip, 5.0, Paint()..color = inTune ? color : AppColors.orange);
    }
  }

  @override
  bool shouldRepaint(covariant _TunerGaugePainter old) => old.cents != cents || old.active != active || old.inTune != inTune || old.color != color;
}