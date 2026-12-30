import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'music_glyphs.dart';
import 'theme.dart';

/// 扒谱器显示的谱式：钢琴卷帘 / 五线谱 / 简谱 / 五线谱+简谱。
enum NotationView { roll, staff, jianpu, both }

/// 谱面上的一个音符（节拍单位：start / dur 以拍计）。
class ScoreNote {
  double start;
  double dur;
  int pitch;
  double vel;
  ScoreNote(this.start, this.dur, this.pitch, this.vel);

  String get name {
    const names = <String>['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
    return '${names[pitch % 12]}${pitch ~/ 12 - 1}';
  }
}

/// 简谱记法：degree 为 1-7 或带 #/b 的变化音，octave 为相对中音区的八度（正为高音点，负为低音点）。
class JianpuInfo {
  final String degree;
  final int octave;
  const JianpuInfo(this.degree, this.octave);
}

/// 五线谱拼写：letter 0-6 对应 C D E F G A B，alter 为 -1(降)/0(还原)/+1(升)。
class SpelledPitch {
  final int letter;
  final int alter;
  const SpelledPitch(this.letter, this.alter);
}

/// 支持调号（大调主音音级 0=C … 11=B）。
const List<MapEntry<String, int>> kNotationKeys = <MapEntry<String, int>>[
  MapEntry('C', 0),
  MapEntry('G', 7),
  MapEntry('D', 2),
  MapEntry('F', 5),
  MapEntry('Bb', 10),
  MapEntry('Eb', 3),
];

String keyDisplayName(int keyPc) {
  for (final e in kNotationKeys) {
    if (e.value == keyPc) return e.key;
  }
  const names = <String>['C', 'Db', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
  return names[keyPc % 12];
}

/// 调号升降号数量：正数为升号个数，负数为降号个数（覆盖 12 个大调）。
int keySigCount(int keyPc) {
  const sharp = <int, int>{0: 0, 7: 1, 2: 2, 9: 3, 4: 4, 11: 5, 6: 6};
  const flat = <int, int>{5: -1, 10: -2, 3: -3, 8: -4, 1: -5};
  final p = ((keyPc % 12) + 12) % 12;
  if (sharp.containsKey(p)) return sharp[p]!;
  if (flat.containsKey(p)) return flat[p]!;
  return 0;
}

/// 某音名在调号中默认的升降（-1/0/+1）。
int keyAlterForLetter(int letter, int keySig) {
  if (keySig > 0) {
    const order = <int>[3, 0, 4, 1, 5, 2, 6]; // F C G D A E B
    for (var i = 0; i < keySig && i < order.length; i++) {
      if (order[i] == letter) return 1;
    }
  } else if (keySig < 0) {
    const order = <int>[6, 2, 5, 1, 4, 0, 3]; // B E A D G C F
    for (var i = 0; i < -keySig && i < order.length; i++) {
      if (order[i] == letter) return -1;
    }
  }
  return 0;
}

/// 把 MIDI 音高按调号拼写为五线谱上的音名（含升降）。
SpelledPitch spellPitch(int midi, int keyPc) {
  final pc = ((midi % 12) + 12) % 12;
  final flatKey = keySigCount(keyPc) < 0;
  const sharpTable = <List<int>>[
    [0, 0], [0, 1], [1, 0], [1, 1], [2, 0], [3, 0],
    [3, 1], [4, 0], [4, 1], [5, 0], [5, 1], [6, 0],
  ];
  const flatTable = <List<int>>[
    [0, 0], [1, -1], [1, 0], [2, -1], [2, 0], [3, 0],
    [4, -1], [4, 0], [5, -1], [5, 0], [6, -1], [6, 0],
  ];
  final row = (flatKey ? flatTable : sharpTable)[pc];
  return SpelledPitch(row[0], row[1]);
}

/// 五线谱线间位置（2 个半级 = 1 条线间距）。
/// 高音谱表以底线 E4 = 0（diatonic 30）；低音谱表以底线 G2 = 0（diatonic 18）。
int staffStepsOf(int midi, int keyPc, {bool bass = false}) {
  final sp = spellPitch(midi, keyPc);
  final octave = midi ~/ 12 - 1;
  final diatonic = octave * 7 + sp.letter;
  return diatonic - (bass ? 18 : 30);
}

/// 根据音符音域自动选谱号：中位音低于 A3（57）时用低音谱号，避免一串下加线。
bool bassClefFor(List<ScoreNote> notes) {
  if (notes.isEmpty) return false;
  final ps = notes.map((n) => n.pitch).toList()..sort();
  return ps[ps.length ~/ 2] < 57;
}

/// 简谱记法换算。
JianpuInfo jianpuOf(int midi, int keyPc) {
  final tonicMidi = 60 + (((keyPc % 12) + 12) % 12); // 主音放在第 4 八度
  final rel = midi - tonicMidi;
  final oct = (rel / 12).floor();
  final pc = ((rel % 12) + 12) % 12;
  const deg = <String>['1', '#1', '2', '#2', '3', '4', '#4', '5', '#5', '6', 'b7', '7'];
  return JianpuInfo(deg[pc], oct);
}

/// 五线谱 / 简谱绘制。横向坐标为「拍 × beatW」，左侧预留谱号、调号、拍号位置。
class ScoreNotationPainter extends CustomPainter {
  final List<ScoreNote> notes;
  final int? sel;
  final double beatW;
  final double totalBeats;
  final int keyPc;
  final NotationView mode;
  final bool dark;
  /// 可选纸张/画布底色（PDF 导出时传纯白，界面内保持默认浅蓝/深色）。
  final Color? background;

  ScoreNotationPainter({
    required this.notes,
    required this.sel,
    required this.beatW,
    required this.totalBeats,
    required this.keyPc,
    required this.mode,
    required this.dark,
    this.background,
  });

  static const double staffHeight = 156;
  static const double jianpuHeight = 140;
  static const double _lineGap = 11.0;

  /// 左侧留白（随调号升降号数量加宽，避免与拍号重叠）。
  static double leftPadFor(int keyPc) => 58.0 + keySigCount(keyPc).abs() * 8.0;

  /// 谱号字形的纵向原点（SMuFL 规范：原点在谱号所标识的那条线上）。
  /// 高音谱号 → G4 线（底线之上 1 个线距）；低音谱号 → F3 线（底线之上 3 个线距）。
  static double clefOriginY(double yBottom, {required bool bass}) =>
      bass ? yBottom - 3 * _lineGap : yBottom - 1 * _lineGap;

  static double heightFor(NotationView mode) {
    switch (mode) {
      case NotationView.staff:
        return staffHeight;
      case NotationView.jianpu:
        return jianpuHeight;
      case NotationView.both:
        return staffHeight + jianpuHeight;
      case NotationView.roll:
        return 280;
    }
  }

  Color get _ink => background != null ? const Color(0xFF1B2434) : (dark ? const Color(0xFFE6EDF7) : AppColors.ink);
  Color get _line => background != null ? const Color(0xFFC7D2E2) : (dark ? const Color(0xFF3A4A63) : AppColors.lineStrong);
  Color get _faint => background != null ? const Color(0xFFDCE4EE) : (dark ? const Color(0xFF243044) : AppColors.line);
  Color get _accent => background != null ? const Color(0xFF1F6FD6) : (dark ? const Color(0xFF7DB7FF) : AppColors.blue600);
  Color get _accentSoft => dark ? const Color(0xFF2A3A52) : AppColors.sky100;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = background ?? (dark ? const Color(0xFF111823) : AppColors.sky50);
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    if (mode == NotationView.staff || mode == NotationView.both) {
      _paintStaff(canvas, size, 0);
    }
    if (mode == NotationView.jianpu || mode == NotationView.both) {
      _paintJianpu(canvas, size, mode == NotationView.both ? staffHeight : 0);
    }
  }

  // ---------------------------------------------------------------- 五线谱

  void _paintStaff(Canvas canvas, Size size, double top) {
    final pad = leftPadFor(keyPc);
    final w = size.width;
    final y0 = top + 42.0;
    final yBottom = y0 + 4 * _lineGap;
    double yOfSteps(num steps) => yBottom - steps * (_lineGap / 2);

    final linePaint = Paint()
      ..color = _line
      ..strokeWidth = 1.0;
    for (var i = 0; i < 5; i++) {
      final y = y0 + i * _lineGap;
      canvas.drawLine(Offset(4, y), Offset(w - 4, y), linePaint);
    }
    // 竖向辅助线：小节线与轻拍线
    final beatCount = totalBeats.ceil();
    for (var b = 0; b <= beatCount; b++) {
      final x = pad + b * beatW;
      if (b % 4 == 0) {
        canvas.drawLine(Offset(x, y0 - 8), Offset(x, yBottom + 8), Paint()..color = _line..strokeWidth = 1.4);
      } else if (beatW >= 30) {
        canvas.drawLine(Offset(x, y0), Offset(x, yBottom), Paint()..color = _faint.withValues(alpha: 0.55)..strokeWidth = 0.7);
      }
    }
    final bass = bassClefFor(notes);
    // 谱号（高音 G 谱号 / 低音 F 谱号，Bravura 真实轮廓）
    // SMuFL 规范中谱号字形原点落在所指的谱线上：G 谱号在 G4 线（下数第 2 线），F 谱号在 F3 线（下数第 4 线），
    // 不能把两种谱号都对齐到中线，否则整张谱读出来的音高会错三度。
    _drawClef(canvas, 18.0, clefOriginY(yBottom, bass: bass), bass);
    // 调号（高音/低音谱表各有一套标准摆放位置）
    const sharpTreble = <int>[8, 5, 9, 6, 3, 7, 4]; // F5 C5 G5 D5 A4 E5 B4
    const flatTreble = <int>[4, 7, 3, 6, 2, 5, 1]; // B4 E5 A4 D5 G4 C5 F4
    const sharpBass = <int>[6, 3, 7, 4, 1, 5, 2]; // F3 C3 G3 D3 A2 E3 B2
    const flatBass = <int>[2, 5, 1, 4, 0, 3, -1]; // B2 E3 A2 D3 G2 C3 F2
    final sig = keySigCount(keyPc);
    if (sig != 0) {
      final posSteps = (sig > 0 ? (bass ? sharpBass : sharpTreble) : (bass ? flatBass : flatTreble));
      for (var i = 0; i < sig.abs() && i < posSteps.length; i++) {
        _drawText(
          canvas,
          sig > 0 ? '♯' : '♭',
          Offset(36 + i * 8.0, yOfSteps(posSteps[i]) - 8.5),
          TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _ink, height: 1.0),
        );
      }
    }
    // 拍号 4/4
    final tsX = pad - 17.0;
    _drawText(canvas, '4', Offset(tsX, y0 + 2.5), TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _ink, height: 1.0));
    _drawText(canvas, '4', Offset(tsX, y0 + _lineGap * 2 + 1.5), TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _ink, height: 1.0));

    // 音符
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final sp = spellPitch(n.pitch, keyPc);
      final steps = staffStepsOf(n.pitch, keyPc, bass: bass);
      final y = yOfSteps(steps);
      final x = pad + n.start * beatW;
      final headCx = x + 6.0;
      final isSel = sel == i;
      final color = isSel ? (dark ? AppColors.orange : AppColors.orangeDeep) : _accent;

      if (isSel) {
        final hw = math.max(14.0, n.dur * beatW);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x - 3, y - 12, hw + 4, 24), const Radius.circular(4)),
          Paint()..color = AppColors.orange.withValues(alpha: dark ? 0.22 : 0.16),
        );
      }
      // 加线
      final ledger = Paint()
        ..color = _line
        ..strokeWidth = 1.0;
      if (steps >= 2) {
        for (var s = 2; s <= steps; s += 2) {
          final ly = yOfSteps(s);
          canvas.drawLine(Offset(headCx - 10, ly), Offset(headCx + 10, ly), ledger);
        }
      } else if (steps <= -2) {
        for (var s = -2; s >= steps; s -= 2) {
          final ly = yOfSteps(s);
          canvas.drawLine(Offset(headCx - 10, ly), Offset(headCx + 10, ly), ledger);
        }
      }
      // 临时记号（与调号不一致时）
      final keyAlt = keyAlterForLetter(sp.letter, sig);
      if (sp.alter != keyAlt) {
        String sym;
        if (sp.alter == 0) {
          sym = '♮';
        } else if (sp.alter > 0) {
          sym = '♯';
        } else {
          sym = '♭';
        }
        _drawText(canvas, sym, Offset(headCx - 17, y - 8.5), TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color, height: 1.0));
      }
      // 符头
      final whole = n.dur >= 3.5;
      final half = n.dur >= 1.5 && n.dur < 3.5;
      final hollow = whole || half;
      canvas.save();
      canvas.translate(headCx, y);
      canvas.rotate(-0.34);
      final headRect = Rect.fromCenter(center: Offset.zero, width: 10.5, height: 7.4);
      if (hollow) {
        // 用背景色填充再描边，形成空心符头
        canvas.drawOval(headRect, Paint()..color = background ?? (dark ? const Color(0xFF111823) : AppColors.sky50));
        canvas.drawOval(headRect, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.6);
      } else {
        canvas.drawOval(headRect, Paint()..color = color);
      }
      canvas.restore();

      if (!whole) {
        final stemUp = steps < 4;
        final stemX = stemUp ? headCx + 4.6 : headCx - 4.6;
        final stemTop = stemUp ? y - 27.0 : y + 2.0;
        final stemBottom = stemUp ? y + 2.0 : y + 27.0;
        final stem = Paint()
          ..color = color
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(stemX, stemTop), Offset(stemX, stemBottom), stem);
        // 符尾：八分 1 条，十六分 2 条
        final flags = n.dur >= 0.75 ? 0 : (n.dur >= 0.375 ? 1 : 2);
        for (var f = 0; f < flags; f++) {
          final fp = Path();
          if (stemUp) {
            final fy = stemTop + f * 6.0;
            fp.moveTo(stemX, fy);
            fp.quadraticBezierTo(stemX + 8.5, fy + 3.0, stemX + 5.5, fy + 11.0);
          } else {
            final fy = stemBottom - f * 6.0;
            fp.moveTo(stemX, fy);
            fp.quadraticBezierTo(stemX + 8.5, fy - 3.0, stemX + 5.5, fy - 11.0);
          }
          canvas.drawPath(
            fp,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    }
  }

  /// 用字形轮廓绘制谱号：以 [centerY]（谱号所属谱线）为纵向原点，按谱表间距等比缩放。
  void _drawClef(Canvas canvas, double cx, double centerY, bool bass) {
    final scale = _lineGap / kGlyphUnitsPerSpace;
    final path = _buildGlyphPath(
      bass ? kGlyphFClef : kGlyphGClef,
      cx,
      centerY,
      scale,
      bass ? kGlyphFClefAdvance : kGlyphGClefAdvance,
    );
    canvas.drawPath(path, Paint()..color = _ink..style = PaintingStyle.fill);
  }

  /// 解析 music_glyphs.dart 里的紧凑路径指令（M / L / C / Z）。
  Path _buildGlyphPath(String data, double ox, double oy, double scale, double advance) {
    final path = Path();
    final tokens = data.split(' ');
    var i = 0;
    var cx = 0.0;
    var cy = 0.0;
    double tx(double v) => ox + (v - advance / 2) * scale;
    double ty(double v) => oy - v * scale;
    double num() => double.parse(tokens[i++]);
    while (i < tokens.length) {
      final c = tokens[i++];
      if (c == 'M') {
        cx = num();
        cy = num();
        path.moveTo(tx(cx), ty(cy));
      } else if (c == 'L') {
        cx = num();
        cy = num();
        path.lineTo(tx(cx), ty(cy));
      } else if (c == 'C') {
        final x1 = num();
        final y1 = num();
        final x2 = num();
        final y2 = num();
        cx = num();
        cy = num();
        path.cubicTo(tx(x1), ty(y1), tx(x2), ty(y2), tx(cx), ty(cy));
      } else if (c == 'Z') {
        path.close();
      }
    }
    return path;
  }

  // ---------------------------------------------------------------- 简谱

  void _paintJianpu(Canvas canvas, Size size, double top) {
    final pad = leftPadFor(keyPc);
    final w = size.width;
    final baseline = top + 48.0;
    final keyName = keyDisplayName(keyPc);
    _drawText(canvas, '1=$keyName', Offset(5, top + 18), TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _ink, height: 1.0));
    _drawText(canvas, '4/4', Offset(6, top + 37), TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _mutedInk, height: 1.0));

    final beatCount = totalBeats.ceil();
    for (var b = 0; b <= beatCount; b++) {
      final x = pad + b * beatW;
      if (b % 4 == 0) {
        canvas.drawLine(Offset(x, top + 12), Offset(x, top + 104), Paint()..color = _line..strokeWidth = 1.4);
      } else if (beatW >= 30) {
        canvas.drawLine(Offset(x, top + 18), Offset(x, top + 98), Paint()..color = _faint.withValues(alpha: 0.5)..strokeWidth = 0.7);
      }
    }
    final starts = <double>[];
    for (final n in notes) {
      starts.add(n.start);
    }
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final ji = jianpuOf(n.pitch, keyPc);
      final x = pad + n.start * beatW;
      final isSel = sel == i;
      final color = isSel ? (dark ? AppColors.orange : AppColors.orangeDeep) : _accent;
      final numStyle = TextStyle(fontSize: ji.degree.length > 1 ? 13.5 : 16, fontWeight: FontWeight.w800, color: color, height: 1.0);
      final tp = TextPainter(text: TextSpan(text: ji.degree, style: numStyle), textDirection: TextDirection.ltr)..layout();
      final tx = x + 1.0;
      final ty = baseline - tp.height + 2.0;
      if (isSel) {
        final hw = math.max(18.0, n.dur * beatW);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x - 3, baseline - 14, hw + 4, 30), const Radius.circular(4)),
          Paint()..color = AppColors.orange.withValues(alpha: dark ? 0.22 : 0.16),
        );
      }
      tp.paint(canvas, Offset(tx, ty));
      // 八度点
      final dotPaint = Paint()..color = color;
      if (ji.octave > 0) {
        for (var k = 0; k < ji.octave && k < 3; k++) {
          canvas.drawCircle(Offset(tx + tp.width / 2, baseline - 10.0 - 4.5 * k), 1.6, dotPaint);
        }
      } else if (ji.octave < 0) {
        for (var k = 0; k < -ji.octave && k < 3; k++) {
          canvas.drawCircle(Offset(tx + tp.width / 2, baseline + 18.0 + 4.5 * k), 1.6, dotPaint);
        }
      }
      // 减时线
      final uw = math.max(12.0, tp.width + 2);
      if (n.dur < 0.75) {
        canvas.drawLine(Offset(tx, baseline + 8.5), Offset(tx + uw, baseline + 8.5), Paint()..color = color..strokeWidth = 1.2);
        if (n.dur < 0.375) {
          canvas.drawLine(Offset(tx, baseline + 12.0), Offset(tx + uw, baseline + 12.0), Paint()..color = color..strokeWidth = 1.2);
        }
      }
      // 延长线（音符后有空拍时画「–」）
      for (var k = 1; k < n.dur - 0.45; k++) {
        final beatPos = n.start + k;
        var covered = false;
        for (final s in starts) {
          if (s > n.start + 0.05 && s <= beatPos + 0.05) {
            covered = true;
            break;
          }
        }
        if (covered) continue;
        _drawText(
          canvas,
          '–',
          Offset(x + k * beatW + 2.0, baseline - 10.0),
          TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _mutedInk, height: 1.0),
        );
      }
    }
  }

  Color get _mutedInk => background != null ? const Color(0xFF6B7A90) : (dark ? const Color(0xFF8FA3BF) : AppColors.muted);

  TextPainter _drawText(Canvas canvas, String text, Offset offset, TextStyle style) {
    final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
    tp.paint(canvas, offset);
    return tp;
  }

  @override
  bool shouldRepaint(covariant ScoreNotationPainter old) => true;
}