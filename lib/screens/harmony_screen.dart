import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge.dart';
import '../live_models.dart';
import '../models.dart';
import '../theme.dart';

class _ChordTemplate {
  final String quality;
  final String suffix;
  final List<int> intervals;
  final List<double> weights;
  const _ChordTemplate(this.quality, this.suffix, this.intervals, this.weights);
}

const List<_ChordTemplate> _kChordTemplates = [
  _ChordTemplate('大三和弦', '', [0, 4, 7], [1.0, 0.9, 0.85]),
  _ChordTemplate('小三和弦', 'm', [0, 3, 7], [1.0, 0.9, 0.85]),
  _ChordTemplate('大七和弦', 'maj7', [0, 4, 7, 11], [1.0, 0.8, 0.8, 0.45]),
  _ChordTemplate('小七和弦', 'm7', [0, 3, 7, 10], [1.0, 0.8, 0.8, 0.45]),
  _ChordTemplate('属七和弦', '7', [0, 4, 7, 10], [1.0, 0.8, 0.75, 0.6]),
  _ChordTemplate('减三和弦', 'dim', [0, 3, 6], [1.0, 0.85, 0.8]),
  _ChordTemplate('增三和弦', 'aug', [0, 4, 8], [1.0, 0.85, 0.8]),
  _ChordTemplate('挂二和弦', 'sus2', [0, 2, 7], [1.0, 0.85, 0.85]),
  _ChordTemplate('挂四和弦', 'sus4', [0, 5, 7], [1.0, 0.85, 0.85]),
  _ChordTemplate('大六和弦', '6', [0, 4, 7, 9], [1.0, 0.8, 0.8, 0.4]),
  _ChordTemplate('小三和弦加六', 'm6', [0, 3, 7, 9], [1.0, 0.8, 0.8, 0.4]),
];

class HarmonyScreen extends StatefulWidget {
  final bool active;
  const HarmonyScreen({super.key, this.active = true});

  @override
  State<HarmonyScreen> createState() => _HarmonyScreenState();
}

class _HarmonyScreenState extends State<HarmonyScreen> {
  final LiveBridge _live = LiveBridge();
  final RecorderBridge _rec = RecorderBridge();
  Timer? _timer;
  bool _starting = false;
  bool _running = false;
  bool _reading = false;
  String? _error;
  List<Map<String, dynamic>> _devices = [];
  int _deviceId = 0;
  List<double> _chroma = List<double>.filled(12, 0);
  double _pitch = 0;
    double _levelDb = -90;

  String _chord = '--';
  String _chordDetail = '等待声音…';
  double _chordConf = 0;
  List<int> _chordPcs = [];
  String _pending = '';
  int _pendingCount = 0;
  final List<Map<String, dynamic>> _history = [];
  final Map<String, double> _lastSeen = {};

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
  void didUpdateWidget(covariant HarmonyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && _running) _stop();
  }

  Future<void> _init() async {
    final res = await _rec.getDevices();
    if (!mounted) return;
    final raw = res['devices'];
    final out = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(asStringMap(e));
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
          _error = '需要麦克风权限才能进行和声检测';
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
    _timer = Timer.periodic(const Duration(milliseconds: 110), (_) => _poll());
  }

  Future<void> _stop() async {
    _timer?.cancel();
    _timer = null;
    await _live.stop();
    if (!mounted) return;
    setState(() => _running = false);
  }

  Future<void> _poll() async {
    if (_reading) return;
    _reading = true;
    try {
      final r = await _live.read();
      if (!mounted) return;
      final raw = r['chroma'];
      final ch = <double>[];
      if (raw is List) {
        for (final e in raw) {
          ch.add((e as num?)?.toDouble() ?? 0.0);
        }
      }
      if (ch.length != 12) ch.addAll(List<double>.filled(12 - ch.length, 0));
      final pitch = (r['pitchHz'] as num?)?.toDouble() ?? 0;
      final lvl = (r['levelDb'] as num?)?.toDouble() ?? -90;
      setState(() {
        _chroma = ch.sublist(0, 12);
        _pitch = pitch;
                _levelDb = lvl;
        _analyzeChord(ch, lvl);
      });
    } finally {
      _reading = false;
    }
  }

  void _analyzeChord(List<double> chroma, double levelDb) {
    var sum = 0.0;
    for (final v in chroma) {
      sum += v;
    }
    if (levelDb < -55 || sum < 0.8) {
      _chordDetail = '音量过低，请靠近声源…';
      _chordConf = 0;
      return;
    }
    // 余弦相似度匹配和弦模板
    var total = 0.0;
    for (final v in chroma) {
      total += v * v;
    }
    final norm = math.sqrt(total);
    if (norm < 1e-6) return;
    var bestScore = -1.0;
    String bestName = '';
    String bestQuality = '';
    List<int> bestPcs = [];
    for (var root = 0; root < 12; root++) {
      for (final tpl in _kChordTemplates) {
        var dot = 0.0;
        var tplNorm = 0.0;
        final vec = List<double>.filled(12, 0);
        for (var i = 0; i < tpl.intervals.length; i++) {
          final pc = (root + tpl.intervals[i]) % 12;
          vec[pc] = tpl.weights[i];
          tplNorm += tpl.weights[i] * tpl.weights[i];
        }
        for (var pc = 0; pc < 12; pc++) {
          dot += chroma[pc] * vec[pc];
        }
        var score = dot / (norm * math.sqrt(tplNorm));
        // 简单偏好三和弦：小偏差下让三和弦略占优，避免挂留/七和弦误判
        if (tpl.intervals.length == 3) score += 0.012;
        if (score > bestScore) {
          bestScore = score;
          bestName = '${kNoteNames[root]}${tpl.suffix}';
          bestQuality = tpl.quality;
          bestPcs = tpl.intervals.map((i) => (root + i) % 12).toList();
        }
      }
    }
    final conf = ((bestScore - 0.55) / 0.45).clamp(0.0, 1.0).toDouble();
    _chordConf = conf;
    if (bestScore < 0.62) {
      _chordDetail = '未匹配到明确和弦（多音/噪声）';
      _pending = '';
      _pendingCount = 0;
      return;
    }
    _chordDetail = '$bestQuality · 组成音 ${bestPcs.map((p) => kNoteNames[p]).join(' ')}';
    if (bestName == _pending) {
      _pendingCount++;
    } else {
      _pending = bestName;
      _pendingCount = 1;
    }
    if (_pendingCount >= 3 && bestName != _chord) {
      _chord = bestName;
      _chordPcs = bestPcs;
      final now = DateTime.now().millisecondsSinceEpoch;
      _history.insert(0, {
        'name': _chord,
        'quality': bestQuality,
        'pcs': List<int>.from(bestPcs),
        'time': '${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}:${DateTime.now().second.toString().padLeft(2, '0')}',
        'ts': now,
      });
      if (_history.length > 12) _history.removeRange(12, _history.length);
    }
    _lastSeen[bestName] = bestScore;
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
      children: [
        _card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.queue_music_rounded, size: 19, color: AppColors.blue700),
              const SizedBox(width: 7),
              Text('实时和声检测', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              _pill(_running ? '监听中' : '已停止', _running ? AppColors.blue700 : AppColors.muted, _running ? AppColors.sky100 : AppColors.sky50),
            ]),
            const SizedBox(height: 4),
            Text('12 维音级色度 + 大三/小三/七/减/增/挂留模板余弦匹配，连续 3 帧一致才切换结果，避免抖动。',
                style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.45)),
            const SizedBox(height: 11),
            Row(children: [
              Expanded(
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.lineStrong)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: _devices.any((d) => ((d['id'] as num?)?.toInt() ?? 0) == _deviceId) ? _deviceId : null,
                      isExpanded: true,
                      isDense: true,
                      hint: Text('选择录音设备', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                      icon: Icon(Icons.expand_more_rounded, size: 18, color: AppColors.muted),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink),
                      items: [
                        for (final d in _devices)
                          DropdownMenuItem<int>(
                            value: ((d['id'] as num?)?.toInt()) ?? 0,
                            child: Text((d['name'] ?? '麦克风').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: _running ? null : (v) => setState(() => _deviceId = v ?? 0),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 40,
                child: FilledButton.icon(
                  key: const ValueKey('harmony_toggle'),
                  onPressed: _starting ? null : _toggle,
                  icon: Icon(_running ? Icons.stop_rounded : Icons.mic_rounded, size: 17),
                  label: Text(_starting ? '启动中…' : (_running ? '停止' : '开始检测')),
                  style: FilledButton.styleFrom(
                    backgroundColor: _running ? AppColors.orange : AppColors.blue700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ]),
            if (_error != null) ...[
              const SizedBox(height: 9),
              Text(_error!, style: TextStyle(fontSize: 11.5, color: AppColors.orangeDeep, fontWeight: FontWeight.w600)),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        _card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_chord, style: TextStyle(fontSize: 51, height: 1.0, fontWeight: FontWeight.w900, color: AppColors.blue800, letterSpacing: -1)),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('当前和弦', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
                    const SizedBox(height: 2),
                    Text(_chordDetail, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft, height: 1.35)),
                  ]),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: LinearProgressIndicator(
                value: _chordConf.clamp(0.0, 1.0).toDouble(),
                minHeight: 6,
                backgroundColor: AppColors.line,
                valueColor: AlwaysStoppedAnimation(AppColors.blue700),
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: Text('匹配置信度 ${(_chordConf * 100).toStringAsFixed(0)}%', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.muted, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 8),
              Text('输入 ${_levelDb.clamp(-90, 0).toStringAsFixed(0)} dB · 音高 ${_pitch > 0 ? '${_pitch.toStringAsFixed(1)}Hz' : '--'}',
                  maxLines: 1, style: TextStyle(fontSize: 10.2, color: AppColors.muted, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 14),
            SizedBox(
              height: 148,
              width: double.infinity,
              child: CustomPaint(
                painter: _ChromaPainter(chroma: _chroma, highlight: _chordPcs, chord: _chord != '--'),
              ),
            ),
            const SizedBox(height: 6),
            Text('音级色度（12 平均律）：能量越高柱越高；高亮为当前匹配和弦的组成音。',
                style: TextStyle(fontSize: 9.8, color: AppColors.muted, height: 1.4)),
          ]),
        ),
        const SizedBox(height: 10),
        _card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.history_rounded, size: 16, color: AppColors.blue700),
              const SizedBox(width: 6),
              Text('和弦进行记录', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              if (_history.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(_history.clear),
                  child: Text('清空', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                ),
            ]),
            const SizedBox(height: 8),
            if (_history.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('开始检测后，稳定识别出的和弦会按时间倒序记录在这里，可用于扒谱/编曲参考。',
                    style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.45)),
              )
            else
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final h in _history)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(h['name'].toString(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.blue800)),
                      const SizedBox(width: 5),
                      Text(h['time'].toString(), style: TextStyle(fontSize: 9.2, color: AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()])),
                    ]),
                  ),
              ]),
          ]),
        ),
      ],
    );
  }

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
}

class _ChromaPainter extends CustomPainter {
  final List<double> chroma;
  final List<int> highlight;
  final bool chord;
  const _ChromaPainter({required this.chroma, required this.highlight, required this.chord});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final baseY = h - 20;
    final maxBar = h - 34;
    final slot = w / 12;
    final barW = slot * 0.56;
    final paintLine = Paint()
      ..color = AppColors.line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, baseY), Offset(w, baseY), paintLine);
    for (var i = 0; i < 12; i++) {
      final v = i < chroma.length ? chroma[i].clamp(0.0, 1.0).toDouble() : 0.0;
      final x = slot * i + (slot - barW) / 2;
      final bh = math.max(2.0, v * maxBar);
      final isHi = highlight.contains(i);
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, baseY - bh, barW, bh), const Radius.circular(5));
      canvas.drawRRect(r, Paint()..color = isHi && chord ? AppColors.blue700 : AppColors.sky200);
      if (isHi && chord) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, baseY - bh, barW, bh), const Radius.circular(5)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = AppColors.blue800,
        );
      }
      final tp = TextPainter(
        text: TextSpan(
          text: kNoteNames[i],
          style: TextStyle(fontSize: 9.5, fontWeight: isHi && chord ? FontWeight.w800 : FontWeight.w600, color: isHi && chord ? AppColors.blue800 : AppColors.muted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + barW / 2 - tp.width / 2, baseY + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _ChromaPainter old) {
    if (old.chord != chord) return true;
    if (old.highlight.length != highlight.length) return true;
    for (var i = 0; i < highlight.length; i++) {
      if (old.highlight[i] != highlight[i]) return true;
    }
    for (var i = 0; i < 12; i++) {
      final a = i < old.chroma.length ? old.chroma[i] : 0.0;
      final b = i < chroma.length ? chroma[i] : 0.0;
      if ((a - b).abs() > 0.015) return true;
    }
    return false;
  }
}