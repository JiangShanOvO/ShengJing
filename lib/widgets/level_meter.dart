import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Segmented horizontal level meter. [level] and [hold] are normalized 0..1
/// (from dBFS). Low segments are sky blue; the top end shifts to orange as a
/// gentle clip warning.
class SegmentedLevelMeter extends StatelessWidget {
  final double level;
  final double hold;
  final bool enabled;
  final int segments;
  final double height;

  const SegmentedLevelMeter({
    super.key,
    required this.level,
    this.hold = 0,
    this.enabled = true,
    this.segments = 30,
    this.height = 9,
  });

  Color _segmentColor(int index, double fraction) {
    if (fraction < 0.68) {
      return Color.lerp(AppColors.sky400, AppColors.blue600, fraction / 0.68)!;
    }
    if (fraction < 0.86) {
      return Color.lerp(AppColors.blue600, AppColors.sky500, (fraction - 0.68) / 0.18)!;
    }
    return Color.lerp(AppColors.orangeBright, AppColors.orange, (fraction - 0.86) / 0.14)!;
  }

  @override
  Widget build(BuildContext context) {
    final target = enabled ? level.clamp(0.0, 1.0).toDouble() : 0.0;
    final peak = enabled ? hold.clamp(0.0, 1.0).toDouble() : 0.0;
    return SizedBox(
      height: height,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: target),
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        builder: (context, animated, _) {
          final activeCount = (animated * segments).ceil();
          return Row(
            children: List<Widget>.generate(segments, (i) {
              final fraction = (i + 0.5) / segments;
              final lit = i < activeCount;
              final held = i < (peak * segments).ceil();
              Color color;
              if (lit) {
                color = _segmentColor(i, fraction);
              } else if (held) {
                color = _segmentColor(i, fraction).withValues(alpha: 0.34);
              } else {
                color = AppColors.sky100;
              }
              return Expanded(
                child: Container(
                  height: height,
                  margin: EdgeInsets.only(right: i == segments - 1 ? 0 : 2.2),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// Live logarithmic spectrum (28 bands, display only). Bars rise from sky blue to bright azure.
class SpectrumMeter extends StatelessWidget {
  final List<double> spectrum;
  final bool active;
  final double height;
  final String title;
  final String? statusLabel;

  const SpectrumMeter({
    super.key,
    required this.spectrum,
    this.active = true,
    this.height = 44,
    this.title = '实时频谱',
    this.statusLabel,
  });

  @override
  Widget build(BuildContext context) {
    final values = spectrum.isEmpty ? List<double>.filled(28, 0) : spectrum;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.graphic_eq_rounded, size: 14, color: active ? AppColors.blue600 : AppColors.muted),
            const SizedBox(width: 4),
            Text(
              title,
              style: TextStyle(
                fontSize: 10.8,
                fontWeight: FontWeight.w700,
                color: active ? AppColors.blue700 : AppColors.muted,
                letterSpacing: 0.2,
              ),
            ),
            const Spacer(),
            Text(
              statusLabel ?? (active ? 'LIVE' : 'PAUSED'),
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                color: active ? AppColors.blue600 : AppColors.mutedLight,
                letterSpacing: 0.7,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: height,
          width: double.infinity,
          decoration: BoxDecoration(
            color: AppColors.sky50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            painter: _SpectrumPainter(values: values, active: active),
            size: Size(double.infinity, height),
          ),
        ),
      ],
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  final List<double> values;
  final bool active;

  _SpectrumPainter({required this.values, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    const bins = 28;
    if (size.width <= 0 || size.height <= 0) return;
    final padX = 7.0;
    final baseY = size.height - 5.0;
    final maxBarH = size.height - 12.0;
    final usableW = size.width - padX * 2;
    final gap = 2.0;
    final barW = ((usableW - gap * (bins - 1)) / bins).clamp(1.5, 12.0);

    final basePaint = Paint()
      ..color = AppColors.sky200.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(padX, baseY + 1), Offset(size.width - padX, baseY + 1), basePaint);

    final lit = Paint()..shader = const LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [Color(0xFF39AFFF), Color(0xFF0F86FF), Color(0xFF7EDBFF)],
      stops: [0.0, 0.62, 1.0],
    ).createShader(Rect.fromLTWH(0, 6, size.width, maxBarH));
    final idle = Paint()..color = AppColors.sky200.withValues(alpha: 0.72);

    for (var i = 0; i < bins; i++) {
      final raw = i < values.length ? values[i] : 0.0;
      final v = active ? raw.clamp(0.0, 1.0) : (raw * 0.35).clamp(0.0, 1.0);
      final h = (2.0 + v * maxBarH).clamp(2.0, maxBarH);
      final x = padX + i * (barW + gap) + ((usableW - (barW * bins + gap * (bins - 1))) / 2);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, baseY - h, barW, h),
        Radius.circular(barW / 2),
      );
      canvas.drawRRect(rect, v > 0.025 ? lit : idle);
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) {
    if (oldDelegate.active != active) return true;
    if (oldDelegate.values.length != values.length) return true;
    for (var i = 0; i < values.length; i++) {
      if ((oldDelegate.values[i] - values[i]).abs() > 0.004) return true;
    }
    return false;
  }
}