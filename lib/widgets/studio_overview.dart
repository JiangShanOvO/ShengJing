import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'studio_kit.dart';

/// 多轨总览里的一条片段（只用粗粒度包络做全览，不用于主画布）。
class OverviewClip {
  final double startSec;
  final double endSec;
  final List<double> peaks;
  const OverviewClip({required this.startSec, required this.endSec, required this.peaks});
}

/// 多轨总览里的一条轨道。
class OverviewTrackLane {
  final Color color;
  final List<OverviewClip> clips;
  const OverviewTrackLane({required this.color, required this.clips});
}

/// AU 风格的全览导航条（Zoom Navigator）：
/// - 单轨传入 [peaks]（全文件峰值包络）；多轨传入 [tracks]（各轨片段缩略）；
/// - 高亮矩形是当前主画布的时间视口，拖动矩形/点按/拖动空白可移动视口；
/// - 双击回调 [onFit]（适配全览）；同时画出选区、播放头与标记；
/// - 只负责视口滚动，不修改任何音频与选中数据。
class StudioOverviewStrip extends StatefulWidget {
  final double duration;
  final double scrollSec;
  final double visibleDur;
  final double playhead;
  final double height;
  final List<double>? peaks;
  final List<OverviewTrackLane>? tracks;
  final double? selStart;
  final double? selEnd;
  final bool hasSelection;
  final List<double> markers;
  final Color? accent;
  final ValueChanged<double> onViewStart;
  /// 拖动视口窗左右边缘时回调（新起始秒, 新可见时长）；为空则边缘仅作视觉提示。
  final void Function(double scrollSec, double visibleDur)? onViewportChanged;
  final VoidCallback? onFit;

  const StudioOverviewStrip({
    super.key,
    required this.duration,
    required this.scrollSec,
    required this.visibleDur,
    required this.playhead,
    required this.onViewStart,
    this.onViewportChanged,
    this.height = 42,
    this.peaks,
    this.tracks,
    this.selStart,
    this.selEnd,
    this.hasSelection = false,
    this.markers = const <double>[],
    this.accent,
    this.onFit,
  });

  @override
  State<StudioOverviewStrip> createState() => _StudioOverviewStripState();
}

class _StudioOverviewStripState extends State<StudioOverviewStrip> {
  double _grabOffset = 0;
  DateTime _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _panMode = ''; // move | left | right
  double _startScroll = 0;
  double _startVisible = 1;

  double get _maxScroll => math.max(0.0, widget.duration - widget.visibleDur);

  double _clampScroll(double s) => s.clamp(0.0, _maxScroll).toDouble();

  void _centerAt(double x, double width) {
    if (widget.duration <= 0 || width <= 1) return;
    final t = (x / width).clamp(0.0, 1.0) * widget.duration;
    widget.onViewStart(_clampScroll(t - widget.visibleDur / 2));
  }

  void _panStart(double x, double width) {
    _startScroll = widget.scrollSec;
    _startVisible = widget.visibleDur;
    if (widget.duration <= 0 || width <= 1) return;
    final winW = _windowWidth(width);
    final left = (widget.scrollSec / widget.duration).clamp(0.0, 1.0) * width;
    final right = left + winW;
    final canResize = widget.onViewportChanged != null && widget.visibleDur < widget.duration - 1e-4;
    // 手机上用手指拖动：把左右边缘各留出约 14px 的可抓取带（视觉抓手仍保持细窄）
    if (canResize && (x - left).abs() <= 14) {
      _panMode = 'left';
      return;
    }
    if (canResize && (x - right).abs() <= 14) {
      _panMode = 'right';
      return;
    }
    if (_maxScroll <= 1e-6) {
      _panMode = 'move';
      return;
    }
    if (x >= left - 8 && x <= left + winW + 8) {
      _panMode = 'move';
      _grabOffset = (x - left).clamp(0.0, winW).toDouble();
    } else {
      _panMode = 'move';
      _grabOffset = winW / 2;
      _centerAt(x, width);
    }
  }

  void _panUpdate(double x, double width) {
    if (widget.duration <= 0 || width <= 1) return;
    if (_panMode == 'left' || _panMode == 'right') {
      final dur = widget.duration;
      final minVis = math.min(dur, math.max(0.04, dur * 0.004));
      final rightFixed = (_startScroll + _startVisible).clamp(minVis, dur).toDouble();
      if (_panMode == 'left') {
        final rawLeft = (x / width).clamp(0.0, 1.0) * dur;
        final newLeft = rawLeft.clamp(0.0, math.max(0.0, rightFixed - minVis)).toDouble();
        final newVis = (rightFixed - newLeft).clamp(minVis, dur).toDouble();
        widget.onViewportChanged?.call(newLeft.clamp(0.0, math.max(0.0, dur - newVis)).toDouble(), newVis);
      } else {
        final rawRight = (x / width).clamp(0.0, 1.0) * dur;
        final newRight = rawRight.clamp(math.min(dur, _startScroll + minVis), dur).toDouble();
        final newVis = (newRight - _startScroll).clamp(minVis, dur).toDouble();
        widget.onViewportChanged?.call(_startScroll.clamp(0.0, math.max(0.0, dur - newVis)).toDouble(), newVis);
      }
      return;
    }
    if (_maxScroll <= 1e-6) return;
    final newLeft = x - _grabOffset;
    final s = newLeft / width * widget.duration;
    widget.onViewStart(_clampScroll(s));
  }

  double _windowWidth(double width) {
    if (widget.duration <= 0) return width;
    final raw = widget.visibleDur / widget.duration * width;
    return raw.clamp(math.min(width, 14.0), width).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 2),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: StudioColors.panel2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: StudioColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth;
          final maxSc = math.max(0.0, widget.duration - widget.visibleDur);
          final sc = widget.scrollSec.clamp(0.0, maxSc).toDouble();
          final endT = math.min(widget.duration, sc + widget.visibleDur);
          return Semantics(
            container: true,
            label: '全览导航条 ${_ovFmt(sc)}–${_ovFmt(endT)}，拖动移动视口，拖动左右边缘调整视口宽度，双击适配全览',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 不用 onDoubleTap：Flutter 的双击识别会让单击延迟约 300ms。
              // 这里自行记录上一次点按时间，单击立即居中，300ms 内连点两次则适配全览。
              onTapUp: (d) {
                final now = DateTime.now();
                if (now.difference(_lastTapAt).inMilliseconds < 300) {
                  _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);
                  widget.onFit?.call();
                  return;
                }
                _lastTapAt = now;
                if (_maxScroll > 1e-6) _centerAt(d.localPosition.dx, w);
              },
              onPanStart: (d) => _panStart(d.localPosition.dx, w),
              onPanUpdate: (d) => _panUpdate(d.localPosition.dx, w),
              child: CustomPaint(
                size: Size(w, widget.height),
                painter: _OverviewPainter(
                  duration: widget.duration,
                  scrollSec: widget.scrollSec,
                  visibleDur: widget.visibleDur,
                  playhead: widget.playhead,
                  peaks: widget.peaks,
                  tracks: widget.tracks,
                  selStart: widget.selStart,
                  selEnd: widget.selEnd,
                  hasSelection: widget.hasSelection,
                  markers: widget.markers,
                  accent: widget.accent ?? StudioColors.cyan,
                  windowWidth: _windowWidth(w),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _OverviewPainter extends CustomPainter {
  final double duration;
  final double scrollSec;
  final double visibleDur;
  final double playhead;
  final List<double>? peaks;
  final List<OverviewTrackLane>? tracks;
  final double? selStart;
  final double? selEnd;
  final bool hasSelection;
  final List<double> markers;
  final Color accent;
  final double windowWidth;

  const _OverviewPainter({
    required this.duration,
    required this.scrollSec,
    required this.visibleDur,
    required this.playhead,
    required this.peaks,
    required this.tracks,
    required this.selStart,
    required this.selEnd,
    required this.hasSelection,
    required this.markers,
    required this.accent,
    required this.windowWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 1 || h <= 1) return;
    final dur = duration > 0 ? duration : 1.0;

    // 1) 全览内容（单轨包络 或 多轨片段缩略）
    final hasTracks = tracks != null && tracks!.isNotEmpty;
    if (hasTracks) {
      _paintTracks(canvas, size);
    } else if (peaks != null && peaks!.isNotEmpty) {
      _paintSingle(canvas, size);
    } else {
      final tp = TextPainter(
        text: TextSpan(text: '全览加载中…', style: TextStyle(fontSize: 9.5, color: StudioColors.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((w - tp.width) / 2, (h - tp.height) / 2));
    }

    // 2) 选区高亮
    if (hasSelection && selStart != null && selEnd != null && selEnd! > selStart!) {
      final x1 = (selStart! / dur).clamp(0.0, 1.0) * w;
      final x2 = (selEnd! / dur).clamp(0.0, 1.0) * w;
      if (x2 > x1) {
        canvas.drawRect(Rect.fromLTRB(x1, 0, x2, h), Paint()..color = StudioColors.amber.withValues(alpha: 0.16));
        final p = Paint()..color = StudioColors.amber.withValues(alpha: 0.8)..strokeWidth = 1;
        canvas.drawLine(Offset(x1, 0), Offset(x1, h), p);
        canvas.drawLine(Offset(x2, 0), Offset(x2, h), p);
      }
    }

    // 3) 标记
    for (final m in markers) {
      if (m < 0 || m > dur) continue;
      final x = (m / dur) * w;
      canvas.drawLine(Offset(x, 0), Offset(x, h), Paint()..color = StudioColors.amber.withValues(alpha: 0.7)..strokeWidth = 1);
      final tri = Path()
        ..moveTo(x, 0)
        ..lineTo(x + 5, 0)
        ..lineTo(x, 5)
        ..close();
      canvas.drawPath(tri, Paint()..color = StudioColors.amber);
    }

    // 4) 播放头
    final px = (playhead / dur).clamp(0.0, 1.0) * w;
    canvas.drawLine(Offset(px, 0), Offset(px, h), Paint()..color = StudioColors.coral..strokeWidth = 1.3);

    // 5) 视口窗：窗外压暗 + 高亮边框 + 左右抓手（AU Zoom Navigator 风格）
    final maxScroll = math.max(0.0, dur - visibleDur);
    final full = maxScroll <= 1e-6 || visibleDur >= dur - 1e-6;
    final centerX = ((scrollSec.clamp(0.0, maxScroll) + visibleDur / 2) / dur).clamp(0.0, 1.0) * w;
    final winW = windowWidth.clamp(math.min(w, 14.0), w).toDouble();
    final x1 = (centerX - winW / 2).clamp(0.0, math.max(0.0, w - winW)).toDouble();
    final x2 = x1 + winW;
    if (!full) {
      final dim = Paint()..color = StudioColors.bg.withValues(alpha: 0.62);
      if (x1 > 0) canvas.drawRect(Rect.fromLTRB(0, 0, x1, h), dim);
      if (x2 < w) canvas.drawRect(Rect.fromLTRB(x2, 0, w, h), dim);
    }
    canvas.drawRect(Rect.fromLTRB(x1, 0, x2, h), Paint()..color = accent.withValues(alpha: 0.10));
    final border = Paint()
      ..color = accent.withValues(alpha: full ? 0.55 : 0.95)
      ..style = PaintingStyle.stroke
      ..strokeWidth = full ? 1.0 : 1.6;
    canvas.drawRect(Rect.fromLTRB(x1 + 0.8, 0.8, x2 - 0.8, h - 0.8), border);
    if (!full) {
      final hp = Paint()..color = accent;
      final hh = math.min(h * 0.44, 16.0);
      final cy = h / 2;
      final hw = 3.2;
      final hx1 = (x1 + 3).clamp(x1, math.max(x1, x2 - 5));
      final hx2 = (x2 - 6.2).clamp(x1, math.max(x1, x2 - 6.2));
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(hx1 + hw / 2, cy), width: hw, height: hh), const Radius.circular(2)), hp);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(hx2 + hw / 2, cy), width: hw, height: hh), const Radius.circular(2)), hp);
    }

    // 6) 左上角小标签与视口时间（弱化，不抢波形）
    _ovText(canvas, '全览', const Offset(6, 3), 8.2, StudioColors.muted.withValues(alpha: 0.85), bold: true);
    final endT = math.min(dur, scrollSec.clamp(0.0, maxScroll) + visibleDur);
    final label = '${_ovFmt(scrollSec.clamp(0.0, maxScroll))}–${_ovFmt(endT)}';
    final tp = TextPainter(
      text: TextSpan(text: label, style: TextStyle(fontSize: 8.2, color: StudioColors.muted.withValues(alpha: 0.9), fontFeatures: const [FontFeature.tabularFigures()])),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(w - tp.width - 6, 3));
  }

  void _paintSingle(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final p = peaks!;
    double maxP = 1e-9;
    for (final v in p) {
      final a = v.abs();
      if (a > maxP) maxP = a;
    }
    final top = Path();
    final bottom = Path();
    final n = math.min(math.max(24, w.round()), 360);
    final cy = h * 0.55;
    final amp = math.max(2.0, h * 0.42);
    top.moveTo(0, cy);
    for (var i = 0; i < n; i++) {
      final x = i / (n - 1) * w;
      final fi = (i / (n - 1)) * (p.length - 1);
      final a = fi.floor().clamp(0, p.length - 1);
      final b = (a + 1).clamp(0, p.length - 1);
      final f = fi - fi.floor();
      final v = ((p[a].abs() * (1 - f) + p[b].abs() * f) / maxP).clamp(0.0, 1.0);
      top.lineTo(x, cy - v * amp);
    }
    top.lineTo(w, cy);
    top.close();
    bottom.moveTo(0, cy);
    for (var i = 0; i < n; i++) {
      final x = i / (n - 1) * w;
      final fi = (i / (n - 1)) * (p.length - 1);
      final a = fi.floor().clamp(0, p.length - 1);
      final b = (a + 1).clamp(0, p.length - 1);
      final f = fi - fi.floor();
      final v = ((p[a].abs() * (1 - f) + p[b].abs() * f) / maxP).clamp(0.0, 1.0);
      bottom.lineTo(x, cy + v * amp);
    }
    bottom.lineTo(w, cy);
    bottom.close();
    canvas.drawPath(top, Paint()..color = accent.withValues(alpha: 0.34));
    canvas.drawPath(bottom, Paint()..color = accent.withValues(alpha: 0.22));
    canvas.drawLine(Offset(0, cy), Offset(w, cy), Paint()..color = StudioColors.line..strokeWidth = 0.8);
  }

  void _paintTracks(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final lanes = tracks!.take(8).toList(growable: false);
    final pad = 3.0;
    final laneH = math.max(2.0, (h - pad * 2) / lanes.length);
    for (var i = 0; i < lanes.length; i++) {
      final lane = lanes[i];
      final cy = pad + i * laneH + laneH / 2;
      final amp = math.max(1.0, laneH / 2 - 1.2);
      for (final c in lane.clips) {
        if (c.endSec <= c.startSec || duration <= 0) continue;
        final x1 = (c.startSec / duration).clamp(0.0, 1.0) * w;
        final x2 = (c.endSec / duration).clamp(0.0, 1.0) * w;
        if (x2 - x1 < 0.8) continue;
        canvas.drawRect(Rect.fromLTRB(x1, pad + i * laneH, x2, pad + (i + 1) * laneH), Paint()..color = lane.color.withValues(alpha: 0.14));
        if (c.peaks.isEmpty) continue;
        double maxP = 1e-9;
        for (final v in c.peaks) {
          final a = v.abs();
          if (a > maxP) maxP = a;
        }
        final top = Path();
        final n = math.max(2, (x2 - x1).round().clamp(2, 220));
        top.moveTo(x1, cy);
        for (var k = 0; k < n; k++) {
          final x = x1 + (x2 - x1) * k / (n - 1);
          final fi = (k / (n - 1)) * (c.peaks.length - 1);
          final a = fi.floor().clamp(0, c.peaks.length - 1);
          final b = (a + 1).clamp(0, c.peaks.length - 1);
          final f = fi - fi.floor();
          final v = ((c.peaks[a].abs() * (1 - f) + c.peaks[b].abs() * f) / maxP).clamp(0.0, 1.0);
          top.lineTo(x, cy - v * amp);
        }
        top.lineTo(x2, cy);
        top.close();
        canvas.drawPath(top, Paint()..color = lane.color.withValues(alpha: 0.72));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OverviewPainter old) {
    return old.duration != duration ||
        old.scrollSec != scrollSec ||
        old.visibleDur != visibleDur ||
        old.playhead != playhead ||
        old.peaks != peaks ||
        old.tracks != tracks ||
        old.selStart != selStart ||
        old.selEnd != selEnd ||
        old.hasSelection != hasSelection ||
        old.markers != markers ||
        old.accent != accent ||
        old.windowWidth != windowWidth;
  }
}

void _ovText(Canvas canvas, String s, Offset at, double size, Color color, {bool bold = false}) {
  final tp = TextPainter(
    text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, at);
}

String _ovFmt(double sec) {
  final s = sec.isFinite && sec > 0 ? sec : 0.0;
  final m = s ~/ 60;
  final r = s - m * 60;
  return '${m.toString().padLeft(2, '0')}:${r.toStringAsFixed(1).padLeft(4, '0')}';
}
