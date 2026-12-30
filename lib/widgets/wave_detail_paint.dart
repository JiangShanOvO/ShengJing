import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../studio_models.dart';
import 'studio_kit.dart';

/// 绘制原生按视口返回的真实波形（AU 式）：
/// - peaks 模式：每个采样列按真实 PCM 的 [min,max] 画竖线，列宽按缩放自动贴合像素，不插值造假；
/// - samples 模式：放大到采样级时把真实采样点连成折线，间距足够时画出采样点圆点；
/// - 立体声且 [splitChannels] 为 true 时上下分 L / R 两条独立声道；
/// - [waveScale] 是纯显示高度倍率：1.0 按当前可见区峰值自动填满（不截断），>1 拉伸并允许超出绘图区被裁剪；
///   不会修改任何音频数值。
void paintStudioWaveDetail(
  Canvas canvas, {
  required StudioWaveDetail detail,
  required Rect plotRect,
  required double originX,
  required double scrollSec,
  required double pxPerSec,
  required double waveScale,
  required Color color,
  bool splitChannels = true,
  bool laneLabels = false,
}) {
  if (plotRect.width <= 1 || plotRect.height <= 1 || detail.data.isEmpty) return;
  final lanes = splitChannels ? detail.channelCount.clamp(1, 2) : 1;
  final visStart = scrollSec + (plotRect.left - originX) / pxPerSec;
  final visEnd = scrollSec + (plotRect.right - originX) / pxPerSec;

  // 1) 当前可见区峰值（用于 1.0× 自动填满高度，不截断）
  double maxAbs = 0.0;
  void consider(double v) {
    final a = v.abs();
    if (a > maxAbs) maxAbs = a;
  }

  if (detail.isSamples) {
    final sr = detail.sampleRate;
    for (var ch = 0; ch < lanes && ch < detail.data.length; ch++) {
      final d = detail.data[ch];
      final k0 = ((visStart - detail.timelineStartSec) * sr).floor().clamp(0, math.max(0, d.length - 1)).toInt();
      final k1 = ((visEnd - detail.timelineStartSec) * sr).ceil().clamp(0, math.max(0, d.length - 1)).toInt();
      for (var k = k0; k <= k1 && k < d.length; k++) {
        consider(d[k]);
      }
    }
  } else {
    final cols = detail.columns;
    final binDur = detail.spanSec / math.max(1, cols);
    final a = math.max(visStart, detail.startSec);
    final b = math.min(visEnd, detail.endSec);
    if (b > a) {
      final c0 = ((a - detail.startSec) / binDur).floor().clamp(0, cols - 1).toInt();
      final c1 = ((b - detail.startSec) / binDur).ceil().clamp(c0 + 1, cols).toInt();
      for (var ch = 0; ch < lanes && ch < detail.data.length; ch++) {
        final d = detail.data[ch];
        for (var c = c0; c < c1 && c * 2 + 1 < d.length; c++) {
          consider(d[c * 2]);
          consider(d[c * 2 + 1]);
        }
      }
    }
  }
  final scale = waveScale / (maxAbs > 1e-9 ? maxAbs : 1.0);

  canvas.save();
  canvas.clipRect(plotRect);

  final gap = lanes > 1 ? 6.0 : 0.0;
  final laneH = (plotRect.height - gap * (lanes - 1)) / lanes;
  for (var lane = 0; lane < lanes; lane++) {
    final laneTop = plotRect.top + lane * (laneH + gap);
    final laneRect = Rect.fromLTWH(plotRect.left, laneTop, plotRect.width, laneH);
    final center = laneRect.center.dy;
    final amp = math.max(2.0, laneRect.height / 2 - 4);
    // 声道零线
    canvas.drawLine(
      Offset(laneRect.left, center),
      Offset(laneRect.right, center),
      Paint()
        ..color = StudioColors.lineSoft
        ..strokeWidth = 1,
    );
    if (lanes > 1) {
      final sepY = lane * (laneH + gap) + laneH + gap / 2;
      if (lane < lanes - 1) {
        canvas.drawLine(
          Offset(laneRect.left, sepY),
          Offset(laneRect.right, sepY),
          Paint()
            ..color = StudioColors.line
            ..strokeWidth = 0.8,
        );
      }
    }
    if (laneLabels) {
      final tp = TextPainter(
        text: TextSpan(
          text: lanes > 1 ? (lane == 0 ? 'L' : 'R') : 'M',
          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: StudioColors.muted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(laneRect.left + 5, laneRect.top + 3));
    }

    if (lane >= detail.data.length) continue;
    final data = detail.data[lane];

    if (detail.isSamples) {
      final sr = detail.sampleRate;
      final k0 = ((visStart - detail.timelineStartSec) * sr).floor().clamp(0, math.max(0, data.length - 1)).toInt();
      final k1 = ((visEnd - detail.timelineStartSec) * sr).ceil().clamp(0, math.max(0, data.length - 1)).toInt();
      if (data.isEmpty || k1 < k0) continue;
      final path = Path();
      var started = false;
      for (var k = k0; k <= k1 && k < data.length; k++) {
        final t = detail.timelineStartSec + k / sr;
        final x = originX + (t - scrollSec) * pxPerSec;
        final y = center - (data[k] * scale).clamp(-4.0, 4.0) * amp;
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.35
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
      // 采样点足够疏时标出每个真实采样点（AU 采样级视图特征）
      final spacing = pxPerSec / sr;
      if (spacing >= 2.2) {
        final dot = Paint()..color = color;
        final r = (spacing * 0.2).clamp(1.2, 2.4).toDouble();
        for (var k = k0; k <= k1 && k < data.length; k++) {
          final t = detail.timelineStartSec + k / sr;
          final x = originX + (t - scrollSec) * pxPerSec;
          final y = center - (data[k] * scale).clamp(-4.0, 4.0) * amp;
          canvas.drawCircle(Offset(x, y), r, dot);
        }
      }
      continue;
    }

    // peaks 模式：一列一根真实 min/max 竖线，间距贴合像素
    final cols = detail.columns;
    final binDur = detail.spanSec / math.max(1, cols);
    final a = math.max(visStart, detail.startSec);
    final b = math.min(visEnd, detail.endSec);
    if (b <= a) continue;
    final c0 = ((a - detail.startSec) / binDur).floor().clamp(0, cols - 1).toInt();
    final c1 = ((b - detail.startSec) / binDur).ceil().clamp(c0 + 1, cols).toInt();
    final spacing = pxPerSec * binDur;
    final strokeW = (spacing * 1.14).clamp(0.7, 16.0).toDouble();
    final path = Path();
    var any = false;
    for (var c = c0; c < c1 && c * 2 + 1 < data.length; c++) {
      final x = originX + (detail.startSec + (c + 0.5) * binDur - scrollSec) * pxPerSec;
      if (x < plotRect.left - strokeW || x > plotRect.right + strokeW) continue;
      final mn = data[c * 2];
      final mx = data[c * 2 + 1];
      if (mn == 0.0 && mx == 0.0) continue;
      var yTop = center - (mx * scale).clamp(-4.0, 4.0) * amp;
      var yBottom = center - (mn * scale).clamp(-4.0, 4.0) * amp;
      if ((yBottom - yTop).abs() < 0.45) {
        final mid = (yTop + yBottom) / 2;
        yTop = mid - 0.3;
        yBottom = mid + 0.3;
      }
      path.moveTo(x, yTop);
      path.lineTo(x, yBottom);
      any = true;
    }
    if (any) {
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeCap = StrokeCap.butt
          ..isAntiAlias = true,
      );
    }
  }
  canvas.restore();
}