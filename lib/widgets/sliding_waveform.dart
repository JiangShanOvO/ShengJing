import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A scrolling waveform window inspired by the system voice recorder:
/// fixed-width rounded vertical bars, a sliding time axis and a playhead line
/// that stays in sync with the transport slider.
///
/// - When [live] is true (recording), the window follows the growing end and
///   the playhead sits at the right edge.
/// - Otherwise the window is centered on [positionMs] and the playhead stays
///   in the middle of the visible window (clamped at both ends).
/// - Two-finger pinch zooms the time window (2 s – 120 s, double-tap resets).
/// - When [onSeek] is provided, one-finger horizontal dragging scrubs the
///   position (or the overwrite point while paused).
class SlidingWaveform extends StatefulWidget {
  final List<double> waveform;
  final int durationMs;
  final int positionMs;
  final bool live;
  final bool active;
  final double height;
  final double windowSeconds;
  final String? emptyHint;
  final ValueChanged<int>? onSeek;
  final bool allowZoom;
  final double minWindowSeconds;
  final double maxWindowSeconds;

  const SlidingWaveform({
    super.key,
    required this.waveform,
    required this.durationMs,
    required this.positionMs,
    this.live = false,
    this.active = true,
    this.height = 84,
    this.windowSeconds = 12,
    this.emptyHint,
    this.onSeek,
    this.allowZoom = true,
    this.minWindowSeconds = 2,
    this.maxWindowSeconds = 120,
  });

  @override
  State<SlidingWaveform> createState() => _SlidingWaveformState();
}

class _SlidingWaveformState extends State<SlidingWaveform> {
  late double _windowSec;
  double _scaleStartWindow = 12;
  bool _pinching = false;
  bool _dragging = false;
  double? _frozenViewStartSec;
  Timer? _zoomChipTimer;
  bool _showZoomChip = false;

  // Last layout values (used to map drag coordinates to time).
  double _layoutWidth = 0;
  double _lastViewStartSec = 0;
  double _lastWindowSec = 12;

  @override
  void initState() {
    super.initState();
    _windowSec = widget.windowSeconds.clamp(widget.minWindowSeconds, widget.maxWindowSeconds).toDouble();
  }

  @override
  void didUpdateWidget(covariant SlidingWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.minWindowSeconds != widget.minWindowSeconds || oldWidget.maxWindowSeconds != widget.maxWindowSeconds) {
      _windowSec = _windowSec.clamp(widget.minWindowSeconds, widget.maxWindowSeconds).toDouble();
    }
  }

  @override
  void dispose() {
    _zoomChipTimer?.cancel();
    super.dispose();
  }

  double get _maxWindowFor {
    final totalSec = widget.durationMs / 1000.0;
    final cap = widget.maxWindowSeconds;
    if (totalSec <= 0) return cap;
    return math.max(widget.minWindowSeconds, math.min(cap, math.max(totalSec, widget.minWindowSeconds)));
  }

  void _flashZoomChip() {
    _zoomChipTimer?.cancel();
    if (!_showZoomChip) setState(() => _showZoomChip = true);
    _zoomChipTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _showZoomChip = false);
    });
  }

  void _onScaleStart(ScaleStartDetails d) {
    _scaleStartWindow = _windowSec.clamp(widget.minWindowSeconds, _maxWindowFor).toDouble();
    _pinching = false;
    if (d.pointerCount <= 1 && widget.onSeek != null && widget.durationMs > 0) {
      _dragging = true;
      _frozenViewStartSec = _lastViewStartSec;
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (!widget.allowZoom && !_dragging) return;
    if (d.pointerCount >= 2) {
      if (!widget.allowZoom) return;
      _pinching = true;
      _dragging = false;
      final next = (_scaleStartWindow / math.max(0.05, d.scale)).clamp(widget.minWindowSeconds, _maxWindowFor).toDouble();
      if ((next - _windowSec).abs() > 0.01) {
        setState(() {
          _windowSec = next;
          _frozenViewStartSec = null;
          _showZoomChip = true;
        });
        _flashZoomChip();
      } else {
        _flashZoomChip();
      }
      return;
    }
    if (_pinching) return; // don't jump into scrubbing after lifting one finger from a pinch
    if (widget.onSeek != null && widget.durationMs > 0 && _layoutWidth > 0) {
      final frac = (d.localFocalPoint.dx / _layoutWidth).clamp(0.0, 1.0);
      final viewStart = _frozenViewStartSec ?? _lastViewStartSec;
      final ms = ((viewStart + frac * _lastWindowSec) * 1000.0).round().clamp(0, widget.durationMs);
      // Ensure a rebuild keeps the frozen window under the finger while dragging.
      if (!_dragging || _frozenViewStartSec == null) {
        setState(() {
          _dragging = true;
          _frozenViewStartSec = viewStart;
        });
      }
      widget.onSeek!(ms);
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_dragging || _pinching || _frozenViewStartSec != null) {
      setState(() {
        _dragging = false;
        _pinching = false;
        _frozenViewStartSec = null;
      });
    }
  }

  void _resetZoom() {
    if (!widget.allowZoom) return;
    final base = widget.windowSeconds.clamp(widget.minWindowSeconds, widget.maxWindowSeconds).toDouble();
    setState(() {
      _windowSec = base;
      _frozenViewStartSec = null;
    });
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    final total = math.max(widget.durationMs, 0);
    final pos = widget.positionMs.clamp(0, math.max(total, 1)).toDouble();
    final window = _windowSec.clamp(widget.minWindowSeconds, _maxWindowFor).toDouble();
    double viewStart;
    double x;
    if (_dragging && _frozenViewStartSec != null) {
      viewStart = _frozenViewStartSec!.clamp(0.0, math.max(0.0, total / 1000.0 - window)).toDouble();
      x = ((pos / 1000.0 - viewStart) / window).clamp(0.0, 1.0);
    } else if (widget.live) {
      final span = math.max(total / 1000.0, window);
      viewStart = math.max(0.0, span - window);
      x = ((pos / 1000.0 - viewStart) / window).clamp(0.0, 1.0);
    } else {
      final maxStart = math.max(0.0, total / 1000.0 - window);
      viewStart = ((pos / 1000.0 - window / 2).clamp(0.0, maxStart)).toDouble();
      x = ((pos / 1000.0 - viewStart) / window).clamp(0.0, 1.0);
    }
    _lastViewStartSec = viewStart;
    _lastWindowSec = window;
    final empty = widget.waveform.isEmpty;
    // 短录音的默认时间窗本身就会被压到总时长，不能因此常驻显示缩放角标。
    final defaultWindow = math.min(widget.windowSeconds, _maxWindowFor).clamp(widget.minWindowSeconds, widget.maxWindowSeconds).toDouble();
    final zoomed = (window - defaultWindow).abs() > 0.05;

    return LayoutBuilder(
      builder: (context, constraints) {
        _layoutWidth = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          onDoubleTap: widget.allowZoom ? _resetZoom : null,
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                Column(
                  children: [
                    SizedBox(
                      height: 15,
                      child: CustomPaint(
                        painter: _AxisPainter(
                          viewStartSec: viewStart,
                          windowSec: window,
                          totalSec: total / 1000.0,
                          hasAudio: !empty || widget.live,
                        ),
                        size: const Size(double.infinity, 15),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          color: AppColors.sky50.withValues(alpha: 0.65),
                          child: CustomPaint(
                            painter: _SlidingWavePainter(
                              waveform: widget.waveform,
                              totalMs: total.toDouble(),
                              posMs: pos,
                              live: widget.live,
                              viewStartMs: viewStart * 1000.0,
                              windowMs: window * 1000.0,
                              playhead: x,
                              active: widget.active,
                              empty: empty,
                            ),
                            size: Size.infinite,
                          ),
                        ),
                      ),
                    ),
                    if (empty && widget.emptyHint != null) ...[
                      const SizedBox(height: 4),
                      Text(widget.emptyHint!, style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                    ],
                  ],
                ),
                if ((zoomed || _showZoomChip) && widget.allowZoom)
                  Positioned(
                    right: 6,
                    top: 21,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.blue600.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          '${window < 10 ? window.toStringAsFixed(1) : window.round()}s · 双指缩放',
                          style: const TextStyle(fontSize: 9.2, fontWeight: FontWeight.w700, color: Colors.white, height: 1.2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AxisPainter extends CustomPainter {
  final double viewStartSec;
  final double windowSec;
  final double totalSec;
  final bool hasAudio;

  _AxisPainter({required this.viewStartSec, required this.windowSec, required this.totalSec, required this.hasAudio});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final paintTick = Paint()
      ..color = AppColors.sky200
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final textStyle = TextStyle(fontSize: 9.6, fontWeight: FontWeight.w600, color: AppColors.mutedLight, fontFeatures: [FontFeature.tabularFigures()]);
    final step = windowSec <= 4 ? 0.5 : windowSec <= 8 ? 1.0 : windowSec <= 20 ? 2.0 : windowSec <= 60 ? 5.0 : 10.0;
    final first = (viewStartSec / step).ceil() * step;
    for (double t = first; t <= viewStartSec + windowSec + 0.001; t += step) {
      if (hasAudio && t > totalSec + 0.001) continue;
      final x = ((t - viewStartSec) / windowSec) * size.width;
      if (x < 0 || x > size.width) continue;
      canvas.drawLine(Offset(x, 11), Offset(x, 15), paintTick);
      final label = _fmt(t, step);
      final tp = TextPainter(text: TextSpan(text: label, style: textStyle), textDirection: TextDirection.ltr)..layout();
      var lx = x - tp.width / 2;
      if (lx < 0) lx = 0;
      if (lx + tp.width > size.width) lx = size.width - tp.width;
      tp.paint(canvas, Offset(lx, -2));
    }
  }

  String _fmt(double sec, double step) {
    final total = sec.round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    if (step < 1) {
      final tenth = ((sec - sec.floor()) * 10).round().clamp(0, 9);
      return '$m:ss.$tenth';
    }
    return '$m:$s';
  }

  @override
  bool shouldRepaint(covariant _AxisPainter old) =>
      old.viewStartSec != viewStartSec || old.windowSec != windowSec || old.totalSec != totalSec || old.hasAudio != hasAudio;
}

class _SlidingWavePainter extends CustomPainter {
  final List<double> waveform;
  final double totalMs;
  final double posMs;
  final double viewStartMs;
  final double windowMs;
  final double playhead;
  final bool active;
  final bool empty;
  final bool live;

  _SlidingWavePainter({
    required this.waveform,
    required this.totalMs,
    required this.posMs,
    required this.viewStartMs,
    required this.windowMs,
    required this.playhead,
    required this.active,
    required this.empty,
    required this.live,
  });

  double _sample(double ms) {
    if (waveform.isEmpty) return 0;
    if (waveform.length == 1) return waveform.first.clamp(0.0, 1.0).toDouble();
    if (totalMs <= 0) return 0;
    final f = (ms / totalMs) * (waveform.length - 1);
    final i0 = f.floor().clamp(0, waveform.length - 1);
    final i1 = (i0 + 1).clamp(0, waveform.length - 1);
    final t = f - i0;
    final v = waveform[i0] * (1 - t) + waveform[i1] * t;
    return v.clamp(0.0, 1.0).toDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const gap = 3.0;
    final barW = 3.0;
    final count = math.max(8, ((size.width - 16) / (barW + gap)).floor());
    final usable = count * (barW + gap) - gap;
    final left = (size.width - usable) / 2;
    final midY = size.height / 2 + 1;
    final maxHalf = (size.height - 12) / 2;

    final playedPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF4DB8FF), Color(0xFF0C7BF0), Color(0xFF4DB8FF)],
      ).createShader(Rect.fromLTWH(0, 4, size.width, size.height - 8));
    final unplayedPaint = Paint()..color = AppColors.sky300.withValues(alpha: 0.62);
    final ghostPaint = Paint()..color = AppColors.sky150.withValues(alpha: 0.8);

    final stepMs = windowMs / count;
    for (var i = 0; i < count; i++) {
      final ms = viewStartMs + (i + 0.5) * stepMs;
      final cx = left + i * (barW + gap) + barW / 2;
      final inRange = !empty && ms >= 0 && ms <= totalMs + stepMs * 0.5;
      final v = inRange ? _sample(ms.clamp(0.0, math.max(totalMs, 1))) : (empty ? 0.08 : 0.0);
      final amplitude = inRange ? (0.08 + 0.92 * math.pow(v.clamp(0.0, 1.0), 0.72).toDouble()) : (empty ? 0.07 : 0.05);
      final half = (amplitude * maxHalf).clamp(1.8, maxHalf).toDouble();
      final rect = RRect.fromRectAndRadius(Rect.fromLTRB(cx - barW / 2, midY - half, cx + barW / 2, midY + half), const Radius.circular(2));
      final isPlayed = !live && ms <= posMs;
      canvas.drawRRect(rect, inRange ? (isPlayed ? playedPaint : unplayedPaint) : ghostPaint);
    }

    // center baseline ticks for the empty state
    if (empty) {
      final dot = Paint()..color = AppColors.sky200;
      for (var i = 0; i < count; i += 2) {
        final cx = left + i * (barW + gap) + barW / 2;
        canvas.drawCircle(Offset(cx, midY), 1.1, dot);
      }
      return;
    }

    // playhead line + caps
    final px = playhead * size.width;
    final line = Paint()
      ..color = active ? AppColors.orange : AppColors.orangeDeep
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(px, 5), Offset(px, size.height - 5), line);
    final cap = Paint()..color = active ? AppColors.orange : AppColors.orangeDeep;
    canvas.drawCircle(Offset(px, 6.5), 3.4, cap);
    canvas.drawCircle(Offset(px, size.height - 6.5), 3.4, cap);
  }

  @override
  bool shouldRepaint(covariant _SlidingWavePainter old) =>
      old.posMs != posMs ||
      old.viewStartMs != viewStartMs ||
      old.windowMs != windowMs ||
      old.playhead != playhead ||
      old.totalMs != totalMs ||
      old.active != active ||
      old.empty != empty ||
      old.waveform.length != waveform.length ||
      !identical(old.waveform, waveform);
}