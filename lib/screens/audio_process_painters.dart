part of 'audio_process_screen.dart';

// ===========================================================================
// 绘制器
// ===========================================================================
class _WavePainter extends CustomPainter {
  final List<double> peaks;
  final List<double> wave;
  final StudioWaveDetail? detail;
  final bool waveLoading;
  final bool waveError;
  final double waveZoom;
  final double duration, scrollSec, pxPerSec, selStart, selEnd, playhead;
  final bool hasSelection;
  final List<double> markers;
  const _WavePainter({
    required this.peaks,
    required this.wave,
    this.detail,
    this.waveLoading = false,
    this.waveError = false,
    required this.waveZoom,
    required this.duration,
    required this.scrollSec,
    required this.pxPerSec,
    required this.selStart,
    required this.selEnd,
    required this.hasSelection,
    required this.playhead,
    this.markers = const <double>[],
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = StudioColors.bg);
    const rulerH = 24.0;
    final plotTop = rulerH;
    final plotBottom = size.height - 8;
    final plotRect = Rect.fromLTRB(0, plotTop, size.width, plotBottom);
    final mid = (plotTop + plotBottom) / 2;
    final amp = (plotBottom - plotTop) / 2 - 4;
    final stereo = detail != null && detail!.channelCount >= 2 && !detail!.mix;

    // 横向幅度网格 / 立体声 L、R 声道中心线
    final grid = Paint()
      ..color = StudioColors.lineSoft
      ..strokeWidth = 1;
    if (stereo) {
      const gap = 6.0;
      final laneH = (plotBottom - plotTop - gap) / 2;
      for (var i = 0; i < 2; i++) {
        final cy = plotTop + i * (laneH + gap) + laneH / 2;
        canvas.drawLine(Offset(0, cy), Offset(size.width, cy), grid);
      }
      final sepY = plotTop + laneH + gap / 2;
      canvas.drawLine(Offset(0, sepY), Offset(size.width, sepY), Paint()..color = StudioColors.line..strokeWidth = 0.8);
    } else {
      for (var db = -24; db <= 24; db += 12) {
        final y = mid - (db / 24.0) * amp;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
        _text(canvas, '${db > 0 ? '+' : ''}$db', Offset(4, y - 6), 8, StudioColors.muted);
      }
    }

    // 时间网格
    final step = _niceStep(pxPerSec);
    final first = (scrollSec / step).floor() * step;
    for (double t = first; t <= scrollSec + size.width / pxPerSec + step; t += step) {
      final x = (t - scrollSec) * pxPerSec;
      if (x < -20 || x > size.width + 20) continue;
      canvas.drawLine(Offset(x, rulerH), Offset(x, plotBottom), grid);
      canvas.drawLine(Offset(x, rulerH), Offset(x, rulerH + 5), Paint()..color = StudioColors.muted..strokeWidth = 1);
      _text(canvas, _tickLabel(t, step), Offset(x + 3, 5), 8.5, StudioColors.muted);
    }
    canvas.drawLine(const Offset(0, rulerH), Offset(size.width, rulerH), Paint()..color = StudioColors.line);
    if (!stereo) {
      canvas.drawLine(Offset(0, mid), Offset(size.width, mid), Paint()..color = StudioColors.lineSoft..strokeWidth = 1);
    }

    // 选区高亮
    if (hasSelection && selEnd > selStart) {
      final x1 = ((selStart - scrollSec) * pxPerSec).clamp(0.0, size.width.toDouble());
      final x2 = ((selEnd - scrollSec) * pxPerSec).clamp(0.0, size.width.toDouble());
      if (x2 > x1) {
        canvas.drawRect(Rect.fromLTRB(x1, rulerH, x2, plotBottom), Paint()..color = const Color(0x33FFB454));
        final edge = Paint()..color = const Color(0xFFB8FFB454)..strokeWidth = 1.3;
        canvas.drawLine(Offset(x1, rulerH), Offset(x1, plotBottom), edge);
        canvas.drawLine(Offset(x2, rulerH), Offset(x2, plotBottom), edge);
        final handle = Paint()..color = StudioColors.amber;
        final handleY = stereo ? mid : mid;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x1, handleY), width: 5, height: 30), const Radius.circular(2)), handle);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x2, handleY), width: 5, height: 30), const Radius.circular(2)), handle);
      }
    }

    // 标记（琥珀色旗标 + 竖线）
    for (final m in markers) {
      if (duration <= 0 || m < 0 || m > duration) continue;
      final x = (m - scrollSec) * pxPerSec;
      if (x < -12 || x > size.width + 12) continue;
      canvas.drawLine(Offset(x, rulerH), Offset(x, plotBottom), Paint()..color = StudioColors.amber.withValues(alpha: 0.55)..strokeWidth = 1);
      final tri = Path()
        ..moveTo(x, rulerH)
        ..lineTo(x + 6, rulerH)
        ..lineTo(x, rulerH + 6)
        ..close();
      canvas.drawPath(tri, Paint()..color = StudioColors.amber);
    }

    // AU 式真实波形：只画从 PCM 逐列扫描得到的 detail；加载期间只显示网格+占位，不再回退旧粗波（避免打开工程时闪一下旧波形）
    if (detail != null && duration > 0 && detail!.columns > 0 && detail!.data.isNotEmpty) {
      paintStudioWaveDetail(
        canvas,
        detail: detail!,
        plotRect: plotRect,
        originX: 0,
        scrollSec: scrollSec,
        pxPerSec: pxPerSec,
        waveScale: waveZoom,
        color: StudioColors.cyan,
        splitChannels: true,
        laneLabels: true,
      );
    } else if (duration > 0) {
      // 加载中的进度提示由舞台左上角胶囊组件统一绘制，画布不再重复写字。
      final msg = waveError ? '真实波形加载失败 · 缩放或重试可重新加载' : (waveLoading ? '' : '正在准备波形…');
      if (msg.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: tr(msg), style: TextStyle(fontSize: 10.5, color: StudioColors.muted)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset((size.width - tp.width) / 2, mid - tp.height / 2));
      }
    } else {
      _text(canvas, '没有波形数据', Offset(size.width / 2 - 34, mid - 6), 11, StudioColors.muted);
    }

    // 播放头
    final px = (playhead - scrollSec) * pxPerSec;
    if (px >= -2 && px <= size.width + 2) {
      final p = Paint()..color = StudioColors.coral..strokeWidth = 1.6;
      canvas.drawLine(Offset(px, 0), Offset(px, plotBottom), p);
      final tri = Path()
        ..moveTo(px - 5, 0)
        ..lineTo(px + 5, 0)
        ..lineTo(px, 8)
        ..close();
      canvas.drawPath(tri, Paint()..color = StudioColors.coral);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.detail != detail ||
      old.peaks != peaks ||
      old.wave != wave ||
      old.waveZoom != waveZoom ||
      old.duration != duration ||
      old.scrollSec != scrollSec ||
      old.pxPerSec != pxPerSec ||
      old.selStart != selStart ||
      old.selEnd != selEnd ||
      old.hasSelection != hasSelection ||
      old.playhead != playhead ||
      old.markers != markers ||
      old.waveLoading != waveLoading ||
      old.waveError != waveError;
}

List<int> _specRgb(double t) {
  const cmap = <List<int>>[
    [8, 12, 28],
    [22, 44, 86],
    [24, 105, 122],
    [65, 170, 120],
    [170, 220, 80],
    [255, 238, 120],
  ];
  final x = t.clamp(0.0, 1.0) * (cmap.length - 1);
  final i = x.floor().clamp(0, cmap.length - 1);
  final j = (i + 1).clamp(0, cmap.length - 1);
  final f = x - i;
  return [
    (cmap[i][0] * (1 - f) + cmap[j][0] * f).round(),
    (cmap[i][1] * (1 - f) + cmap[j][1] * f).round(),
    (cmap[i][2] * (1 - f) + cmap[j][2] * f).round(),
  ];
}

class _SpecPainter extends CustomPainter {
  final Map<String, dynamic>? spec;
  final ui.Image? image;
  final double duration, scrollSec, pxPerSec, selStart, selEnd, selFLow, selFHigh, playhead;
  final bool hasSelection, hasFreqSel;
  const _SpecPainter({
    required this.spec,
    required this.image,
    required this.duration,
    required this.scrollSec,
    required this.pxPerSec,
    required this.selStart,
    required this.selEnd,
    required this.hasSelection,
    required this.hasFreqSel,
    required this.selFLow,
    required this.selFHigh,
    required this.playhead,
  });

  static const _cmap = <List<int>>[
    [8, 12, 28],
    [22, 44, 86],
    [24, 105, 122],
    [65, 170, 120],
    [170, 220, 80],
    [255, 238, 120],
  ];

  Color _color(double t) {
    final x = t.clamp(0.0, 1.0) * (_cmap.length - 1);
    final i = x.floor();
    final j = (i + 1).clamp(0, _cmap.length - 1);
    final f = x - i;
    return Color.fromARGB(
        255,
        (_cmap[i][0] * (1 - f) + _cmap[j][0] * f).round(),
        (_cmap[i][1] * (1 - f) + _cmap[j][1] * f).round(),
        (_cmap[i][2] * (1 - f) + _cmap[j][2] * f).round());
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = StudioColors.bg);
    const rulerH = 24.0;
    final plotRect = Rect.fromLTRB(32, rulerH, size.width, size.height - 8);
    final plotW = plotRect.width;
    final plotH = plotRect.height;
    final colsList = (spec?['cols'] as List?) ?? const [];
    final rows = intOf(spec?['rows'], 256);
    final fLow = dblOf(spec?['fLow'], 30);
    final fHigh = dblOf(spec?['fHigh'], 16000);
    final linearScale = spec?['scale']?.toString() == 'linear';
    double yOfFreq(double f) {
      if (linearScale) {
        return plotRect.bottom - ((f - fLow) / math.max(1.0, fHigh - fLow)).clamp(0.0, 1.0) * plotH;
      }
      return plotRect.bottom - math.log(f.clamp(fLow, fHigh) / fLow) / math.log(fHigh / fLow) * plotH;
    }

    // 频谱图像：高分辨率数据已在载入时烘焙成 RGBA 图像，这里按可见时间窗口裁切绘制，
    // 缩放时由 GPU 双线性插值放大（与 AU 的 spectral display 类似），不重画逐列矩形。
    if (duration > 0 && (image != null || colsList.isNotEmpty)) {
      canvas.save();
      canvas.clipRect(plotRect);
      final visStart = scrollSec.clamp(0.0, duration).toDouble();
      final visEnd = (scrollSec + plotW / pxPerSec).clamp(0.0, duration).toDouble();
      if (visEnd > visStart) {
        final dx1 = plotRect.left + (visStart - scrollSec) * pxPerSec;
        final dx2 = plotRect.left + (visEnd - scrollSec) * pxPerSec;
        if (image != null) {
          final nCols = colsList.isNotEmpty ? colsList.length : image!.width;
          final sx1 = (visStart / duration * nCols).clamp(0.0, nCols.toDouble()).toDouble();
          final sx2 = (visEnd / duration * nCols).clamp(0.0, nCols.toDouble()).toDouble();
          if (sx2 > sx1 + 1e-4) {
            canvas.drawImageRect(
              image!,
              Rect.fromLTRB(sx1, 0, sx2, rows.toDouble()),
              Rect.fromLTRB(dx1, plotRect.top, dx2, plotRect.bottom),
              Paint()
                ..filterQuality = FilterQuality.medium
                ..isAntiAlias = true,
            );
          }
        } else {
          // 极少数平台图像解码失败时的回退：从高分辨率矩阵逐列绘制
          final nCols = colsList.length;
          final firstCol = (visStart / duration * (nCols - 1)).floor().clamp(0, nCols - 1);
          final lastCol = (visEnd / duration * (nCols - 1)).ceil().clamp(0, nCols - 1);
          final rowH = plotH / rows;
          for (var ci = firstCol; ci <= lastCol; ci++) {
            final col = colsList[ci];
            if (col is! List) continue;
            final t = nCols <= 1 ? 0.0 : ci / (nCols - 1) * duration;
            final x = plotRect.left + (t - scrollSec) * pxPerSec;
            final span = math.max(1.0, plotW / (nCols - 1) * duration * pxPerSec / math.max(1e-6, duration));
            final colW = math.max(1.0, (visEnd - visStart) / (nCols - 1) * pxPerSec);
            final stepCols = math.max(1, ((visEnd - visStart) / math.max(1, nCols) * pxPerSec / math.max(1.0, colW)).ceil());
            if (span > 0 && stepCols > 0 && ((ci - firstCol) % stepCols == 0 || ci == lastCol)) {
              for (var r = 0; r < rows && r < col.length; r++) {
                final v = dblOf(col[r]).clamp(0.0, 1.0).toDouble();
                final y = plotRect.bottom - (r + 1) * rowH;
                canvas.drawRect(Rect.fromLTWH(x, y, colW + 0.6, rowH + 0.5), Paint()..color = _color(v));
              }
            }
          }
        }
      }
      canvas.restore();
    } else {
      _text(canvas, '正在准备频谱数据…', Offset(size.width / 2 - 55, size.height / 2 - 6), 11, StudioColors.muted);
    }

    // 坐标轴与网格
    final grid = Paint()..color = StudioColors.line..strokeWidth = 0.6;
    final labels = linearScale
        ? const <double>[100, 1000, 2500, 5000, 7500, 10000, 12500, 15000, 17500, 20000]
        : const <double>[40, 100, 250, 500, 1000, 2500, 5000, 10000, 16000];
    for (final f in labels) {
      if (f < fLow || f > fHigh) continue;
      final y = yOfFreq(f);
      canvas.drawLine(Offset(plotRect.left, y), Offset(plotRect.right, y), grid);
      _text(canvas, f >= 1000 ? '${(f / 1000).toStringAsFixed(f >= 10000 ? 1 : 1)}k' : '${f.round()}', Offset(3, y - 5), 8, StudioColors.muted);
    }
    final step = _niceStep(pxPerSec);
    final first = (scrollSec / step).floor() * step;
    for (double t = first; t <= scrollSec + size.width / pxPerSec + step; t += step) {
      final x = (t - scrollSec) * pxPerSec;
      if (x < plotRect.left - 10 || x > size.width + 10) continue;
      canvas.drawLine(Offset(x, rulerH), Offset(x, plotRect.bottom), Paint()..color = StudioColors.lineSoft..strokeWidth = 0.5);
      _text(canvas, _tickLabel(t, step), Offset(math.max(plotRect.left, x) + 3, 5), 8.5, StudioColors.soft);
    }
    canvas.drawRect(plotRect, Paint()..color = StudioColors.line..style = PaintingStyle.stroke..strokeWidth = 1);

    // 选区框
    if (hasSelection && selEnd > selStart) {
      final x1 = ((selStart - scrollSec) * pxPerSec) + plotRect.left;
      final x2 = ((selEnd - scrollSec) * pxPerSec) + plotRect.left;
      double y1 = plotRect.top, y2 = plotRect.bottom;
      if (hasFreqSel) {
        y1 = yOfFreq(selFHigh);
        y2 = yOfFreq(selFLow);
      }
      final rect = Rect.fromLTRB(math.max(plotRect.left, x1), y1.clamp(plotRect.top, plotRect.bottom), math.min(plotRect.right, x2), y2.clamp(plotRect.top, plotRect.bottom));
      if (rect.width > 1 && rect.height > 1) {
        canvas.drawRect(rect, Paint()..color = const Color(0x33FFB454));
        final border = Paint()..color = StudioColors.amber..style = PaintingStyle.stroke..strokeWidth = 1.3;
        canvas.drawRect(rect, border);
        if (hasFreqSel) {
          final tag = '${selFLow.round()}–${selFHigh.round()} Hz';
          _text(canvas, tag, Offset(rect.left + 4, rect.top + 3), 8.5, StudioColors.amber);
        }
      }
    }

    // 播放头
    final px = plotRect.left + (playhead - scrollSec) * pxPerSec;
    if (px >= plotRect.left - 2 && px <= plotRect.right + 2) {
      canvas.drawLine(Offset(px, rulerH), Offset(px, plotRect.bottom), Paint()..color = StudioColors.coral..strokeWidth = 1.6);
    }
    _text(canvas, '频率 Hz', Offset(3, rulerH + 3), 8, StudioColors.muted);
  }

  @override
  bool shouldRepaint(covariant _SpecPainter old) => true;
}

class _PitchPainter extends CustomPainter {
  final List<Map<String, dynamic>> notes, contour;
  final double duration, scrollSec, pxPerSec, playhead, loMidi, hiMidi;
  final String? selectedNoteId;
  final String? dragNoteId;
  final double dragSemis;
  const _PitchPainter({
    required this.notes,
    required this.contour,
    required this.duration,
    required this.scrollSec,
    required this.pxPerSec,
    required this.loMidi,
    required this.hiMidi,
    required this.playhead,
    required this.selectedNoteId,
    this.dragNoteId,
    this.dragSemis = 0,
  });

  static const _names = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

  String _noteName(int midi) => '${_names[((midi % 12) + 12) % 12]}${midi ~/ 12 - 1}';

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = StudioColors.bg);
    const rulerH = 24.0;
    const left = 34.0;
    final plot = Rect.fromLTRB(left, rulerH, size.width - 4, size.height - 8);
    final span = math.max(1.0, hiMidi - loMidi);
    double yOf(double midi) => plot.top + (hiMidi - midi) / span * plot.height;
    double xOf(double t) => plot.left + (t - scrollSec) * pxPerSec;

    // 半音横向网格
    for (var m = loMidi.floor(); m <= hiMidi.ceil(); m++) {
      final y = yOf(m.toDouble());
      final isC = m % 12 == 0;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), Paint()..color = isC ? StudioColors.line : StudioColors.lineSoft..strokeWidth = isC ? 1.0 : 0.7);
      if (isC || (m % 2 == 0 && plot.height / span > 13)) {
        _text(canvas, _noteName(m), Offset(4, y - 5), 8, isC ? StudioColors.soft : StudioColors.muted);
      }
    }
    // 时间网格
    final step = _niceStep(pxPerSec);
    final first = (scrollSec / step).floor() * step;
    for (double t = first; t <= scrollSec + size.width / pxPerSec + step; t += step) {
      final x = xOf(t);
      if (x < plot.left - 5 || x > size.width + 5) continue;
      canvas.drawLine(Offset(x, rulerH), Offset(x, plot.bottom), Paint()..color = StudioColors.lineSoft..strokeWidth = 0.8);
      _text(canvas, _tickLabel(t, step), Offset(math.max(plot.left, x) + 3, 5), 8.5, StudioColors.muted);
    }
    canvas.drawLine(const Offset(0, rulerH), Offset(size.width, rulerH), Paint()..color = StudioColors.line);
    canvas.drawRect(plot, Paint()..color = StudioColors.line..style = PaintingStyle.stroke..strokeWidth = 1);

    canvas.save();
    canvas.clipRect(plot);

    // 原始 F0 曲线
    if (contour.isNotEmpty) {
      final path = Path();
      var started = false;
      double lastT = -100;
      for (final p in contour) {
        final t = dblOf(p['t']);
        final m = dblOf(p['midi']);
        if (m < loMidi - 1 || m > hiMidi + 1) {
          started = false;
          continue;
        }
        final x = xOf(t), y = yOf(m);
        if (!started || t - lastT > 0.08) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
        lastT = t;
      }
      canvas.drawPath(path, Paint()..color = StudioColors.cyan.withValues(alpha: 0.53)..style = PaintingStyle.stroke..strokeWidth = 1.2);
    }

    // 音符 blob
    for (final n in notes) {
      final s = dblOf(n['startSec']);
      final e = dblOf(n['endSec']);
      final isDrag = n['id']?.toString() == dragNoteId;
      final midi = dblOf(n['medianMidi'], dblOf(n['midi'], 60)) + (isDrag ? dragSemis : 0);
      final x1 = xOf(s), x2 = xOf(e);
      if (x2 < plot.left - 20 || x1 > plot.right + 20) continue;
      final y = yOf(midi);
      final h = math.max(12.0, math.min(24.0, plot.height / span * 0.78));
      final rect = RRect.fromRectAndRadius(Rect.fromLTRB(x1 + 1, y - h / 2, math.max(x1 + 5, x2 - 1), y + h / 2), const Radius.circular(7));
      final sel = n['id']?.toString() == selectedNoteId;
      if (isDrag) {
        final ghost = RRect.fromRectAndRadius(Rect.fromLTRB(x1 + 1, yOf(dblOf(n['medianMidi'], dblOf(n['midi'], 60))) - h / 2, math.max(x1 + 5, x2 - 1), yOf(dblOf(n['medianMidi'], dblOf(n['midi'], 60))) + h / 2), const Radius.circular(7));
        canvas.drawRRect(ghost, Paint()..color = StudioColors.cyan.withValues(alpha: 0.18));
      }
      canvas.drawRRect(
        rect,
        Paint()..color = isDrag ? StudioColors.green : (sel ? StudioColors.amber : StudioColors.cyanDeep.withValues(alpha: 0.62)),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = isDrag ? StudioColors.green : (sel ? StudioColors.amber : StudioColors.cyanDeep)..style = PaintingStyle.stroke..strokeWidth = 1.0,
      );
      final label = isDrag
          ? '${dragSemis >= 0 ? '+' : ''}${dragSemis.toStringAsFixed(2)} st'
          : '${n['note'] ?? _noteName(midi.round())} ${dblOf(n['cents']) >= 0 ? '+' : ''}${dblOf(n['cents']).toStringAsFixed(0)}c';
      if (x2 - x1 > 42 || isDrag) _text(canvas, label, Offset(x1 + 6, y - 6), 8.5, isDrag ? const Color(0xFF04131F) : (sel ? const Color(0xFF1A1200) : StudioColors.ink));
    }
    canvas.restore();

    // 播放头
    final px = xOf(playhead);
    if (px >= plot.left - 2 && px <= plot.right + 2) {
      canvas.drawLine(Offset(px, rulerH), Offset(px, plot.bottom), Paint()..color = StudioColors.coral..strokeWidth = 1.6);
    }
    _text(canvas, '音高', Offset(4, rulerH + 3), 8, StudioColors.muted);
  }

  @override
  bool shouldRepaint(covariant _PitchPainter old) => true;
}

class _EqCurvePainter extends CustomPainter {
  final Map<String, dynamic> chain;
  final List<Map<String, dynamic>> bands;
  final int selected;
  final bool active;
  final Color accent;
  const _EqCurvePainter({required this.chain, required this.bands, required this.selected, required this.active, required this.accent});

  static double _w(double v) => 2 * math.pi * v / 48000.0;

  static List<double> _coeff(String type, double f, double g, double q) {
    f = f.clamp(20.0, 20000.0);
    q = q.clamp(0.1, 36.0);
    final w = _w(f);
    final cs = math.cos(w), sn = math.sin(w);
    final a = math.pow(10, g / 40).toDouble();
    final alpha = sn / (2 * q);
    switch (type) {
      case 'highpass':
        final a0 = 1 + alpha;
        return [(1 + cs) / 2 / a0, -(1 + cs) / a0, (1 + cs) / 2 / a0, -2 * cs / a0, (1 - alpha) / a0];
      case 'lowpass':
        final a0 = 1 + alpha;
        return [(1 - cs) / 2 / a0, (1 - cs) / a0, (1 - cs) / 2 / a0, -2 * cs / a0, (1 - alpha) / a0];
      case 'notch':
        final a0 = 1 + alpha;
        return [1 / a0, -2 * cs / a0, 1 / a0, -2 * cs / a0, (1 - alpha) / a0];
      case 'bandpass':
        final a0 = 1 + alpha;
        return [alpha / a0, 0.0, -alpha / a0, -2 * cs / a0, (1 - alpha) / a0];
      case 'lowshelf':
        final alpha2 = sn / (2 * q);
        final beta = 2 * math.sqrt(a) * alpha2;
        final a0 = (a + 1) + (a - 1) * cs + beta;
        return [
          a * ((a + 1) - (a - 1) * cs + beta) / a0,
          2 * a * ((a - 1) - (a + 1) * cs) / a0,
          a * ((a + 1) - (a - 1) * cs - beta) / a0,
          -2 * ((a - 1) + (a + 1) * cs) / a0,
          ((a + 1) + (a - 1) * cs - beta) / a0,
        ];
      case 'highshelf':
        final alpha2 = sn / (2 * q);
        final beta = 2 * math.sqrt(a) * alpha2;
        final a0 = (a + 1) - (a - 1) * cs + beta;
        return [
          a * ((a + 1) + (a - 1) * cs + beta) / a0,
          -2 * a * ((a - 1) + (a + 1) * cs) / a0,
          a * ((a + 1) + (a - 1) * cs - beta) / a0,
          2 * ((a - 1) - (a + 1) * cs) / a0,
          ((a + 1) - (a - 1) * cs - beta) / a0,
        ];
      default: // bell / peaking
        final a0 = 1 + alpha / a;
        return [(1 + alpha * a) / a0, -2 * cs / a0, (1 - alpha * a) / a0, -2 * cs / a0, (1 - alpha / a) / a0];
    }
  }

  static double _magDb(List<double> c, double f, double fs) {
    final w = 2 * math.pi * f / fs;
    final cr = math.cos(w), sr = math.sin(w);
    final cr2 = math.cos(2 * w), sr2 = math.sin(2 * w);
    final nr = c[0] + c[1] * cr + c[2] * cr2;
    final ni = -(c[1] * sr + c[2] * sr2);
    final dr = 1 + c[3] * cr + c[4] * cr2;
    final di = -(c[3] * sr + c[4] * sr2);
    return 20.0 * math.log((nr * nr + ni * ni) / math.max(1e-12, dr * dr + di * di)) / math.ln10 * 10;
  }

  List<double> _filterChain(Map<String, dynamic> chain, List<Map<String, dynamic>> bands, double f, double fs) {
    final out = <double>[];
    if (chain['highpassHz'] is num && (chain['highpassHz'] as num) > 10) {
      out.addAll(_coeff('highpass', dblOf(chain['highpassHz']), 0, 0.707));
    }
    if (chain['lowpassHz'] is num && (chain['lowpassHz'] as num) > 100) {
      out.addAll(_coeff('lowpass', dblOf(chain['lowpassHz']), 0, 0.707));
    }
    for (final b in bands) {
      if (b['enabled'] != true) continue;
      final type = b['type']?.toString() ?? 'bell';
      if ((type == 'bell' || type == 'lowshelf' || type == 'highshelf') && dblOf(b['gainDb']).abs() < 0.01) continue;
      out.addAll(_coeff(type, dblOf(b['freq'], 1000), dblOf(b['gainDb']), dblOf(b['q'], 1)));
    }
    return out;
  }

  double _totalDb(List<double> filters, double f, double fs) {
    var sum = 0.0;
    for (var i = 0; i + 4 < filters.length; i += 5) {
      sum += _magDb(filters.sublist(i, i + 5), f, fs);
    }
    return sum;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const left = 30.0, top = 16.0, right = 8.0, bottom = 20.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    double xOf(double f) => left + math.log(f / 20.0) / math.log(1000.0) * w;
    double yOf(double db) => top + (1.0 - (db.clamp(-24.0, 24.0) + 24.0) / 48.0) * h;
    double fOf(double x) => 20.0 * math.pow(1000.0, ((x - left) / w).clamp(0.0, 1.0)).toDouble();

    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = StudioColors.bg);
    // 网格
    for (final f in [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]) {
      final x = xOf(f.toDouble());
      canvas.drawLine(Offset(x, top), Offset(x, top + h), Paint()..color = StudioColors.lineSoft..strokeWidth = 1);
      _text(canvas, f >= 1000 ? '${(f / 1000).toStringAsFixed(f >= 10000 ? 0 : 1)}k' : '$f', Offset(x - 8, top + h + 3), 8, StudioColors.muted);
    }
    for (var db = -24.0; db <= 24.0; db += 12) {
      final y = yOf(db);
      canvas.drawLine(Offset(left, y), Offset(left + w, y), Paint()..color = db == 0 ? StudioColors.line : StudioColors.lineSoft..strokeWidth = db == 0 ? 1.1 : 1);
      _text(canvas, '${db > 0 ? '+' : ''}${db.round()}', Offset(3, y - 5), 8, StudioColors.muted);
    }
    // 响应曲线
    if (active) {
      final filters = _filterChain(chain, bands, 1000, 48000);
      final path = Path();
      final fill = Path();
      for (var px = 0; px <= w.round(); px += 2) {
        final f = fOf(left + px);
        final db = _totalDb(filters, f, 48000).clamp(-28.0, 28.0).toDouble();
        final x = left + px, y = yOf(db);
        if (px == 0) {
          path.moveTo(x, y);
          fill.moveTo(x, yOf(0));
          fill.lineTo(x, y);
        } else {
          path.lineTo(x, y);
          fill.lineTo(x, y);
        }
      }
      fill.lineTo(left + w, yOf(0));
      fill.close();
      canvas.drawPath(fill, Paint()..color = accent.withValues(alpha: 0.13));
      canvas.drawPath(path, Paint()..color = accent..style = PaintingStyle.stroke..strokeWidth = 2.0);
    } else {
      _text(canvas, 'EQ 总开关关闭 · 下方节点仅预览形状', Offset(size.width / 2 - 82, top + h / 2), 10, StudioColors.muted);
    }

    // 节点
    for (var i = 0; i < bands.length; i++) {
      final b = bands[i];
      final on = active && b['enabled'] == true;
      final type = b['type']?.toString() ?? 'bell';
      final f = dblOf(b['freq'], 1000).clamp(20.0, 20000.0).toDouble();
      final g = (type == 'highpass' || type == 'lowpass' || type == 'notch' || type == 'bandpass') ? 0.0 : dblOf(b['gainDb']).clamp(-24.0, 24.0).toDouble();
      final x = xOf(f), y = yOf(g);
      final sel = selected == i;
      final col = sel ? const Color(0xFFFFFFFF) : (on ? accent : StudioColors.muted);
      if (sel) canvas.drawCircle(Offset(x, y), 10, Paint()..color = accent.withValues(alpha: 0.25));
      canvas.drawCircle(Offset(x, y), 5.5, Paint()..color = on ? StudioColors.panel3 : StudioColors.bg2);
      canvas.drawCircle(Offset(x, y), 5.5, Paint()..color = col..style = PaintingStyle.stroke..strokeWidth = 1.6);
      _text(canvas, '${i + 1}', Offset(x - 3, y - 4.5), 7.5, col);
    }
    // HP/LP 独立标记
    if (dblOf(chain['highpassHz']) > 0) {
      final x = xOf(dblOf(chain['highpassHz']).clamp(20.0, 20000.0).toDouble());
      canvas.drawLine(Offset(x, top), Offset(x, top + h), Paint()..color = StudioColors.cyan.withValues(alpha: 0.53)..strokeWidth = 1.2);
      _text(canvas, 'HP', Offset(x + 2, top + 2), 8, StudioColors.cyan);
    }
    if (dblOf(chain['lowpassHz']) > 0) {
      final x = xOf(dblOf(chain['lowpassHz']).clamp(20.0, 20000.0).toDouble());
      canvas.drawLine(Offset(x, top), Offset(x, top + h), Paint()..color = StudioColors.cyan.withValues(alpha: 0.53)..strokeWidth = 1.2);
      _text(canvas, 'LP', Offset(x + 2, top + 2), 8, StudioColors.cyan);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter old) => true;
}

void _text(Canvas canvas, String s, Offset at, double size, Color color, {bool bold = false}) {
  final tp = TextPainter(
    text: TextSpan(text: tr(s), style: TextStyle(fontSize: size, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w400, fontFeatures: const [FontFeature.tabularFigures()])),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  tp.paint(canvas, at);
}

double _niceStep(double pxPerSec) {
  const steps = [0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0];
  for (final s in steps) {
    if (s * pxPerSec >= 64) return s;
  }
  return 60.0;
}

String _tickLabel(double t, double step) {
  final m = (t / 60).floor();
  final s = t - m * 60;
  if (step < 1) return '${m.toString().padLeft(2, '0')}:${s.toStringAsFixed(2).padLeft(5, '0')}';
  return '${m.toString().padLeft(2, '0')}:${s.round().toString().padLeft(2, '0')}';
}
