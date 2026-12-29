import 'dart:convert' show latin1;
import 'dart:io' show zlib;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'notation_painter.dart';

/// 扒谱器乐谱 PDF 导出：把当前谱面（五线谱 / 简谱 / 五线谱+简谱）按 A4 分页渲染为图片页，
/// 再封装成标准 PDF 字节流。纯本地、无第三方依赖；中文标题/元信息也随页面图片一起渲染，
/// 不依赖手机 PDF 阅读器的中文字体。
///
/// 说明：卷帘视图导出时默认输出「五线谱+简谱」乐谱版式（卷帘更适合屏幕交互，不适合作纸质谱）。
class ScorePdfExporter {
  ScorePdfExporter._();

  static const double pageW = 595;
  static const double pageH = 842;
  static const double margin = 36;
  static const double _renderScale = 2.5;
  static const double _beatW = 32.0;
  static const double _systemGap = 18.0;
  static const double _headerBottom = 102.0;
  static const double _footerTop = 804.0;
  // PDF 固定浅色纸张配色，不随 App 夜间模式变化
  static const Color _pdfInk = Color(0xFF1B2434);
  static const Color _pdfMuted = Color(0xFF6B7A90);
  static const Color _pdfLine = Color(0xFFC7D2E2);

  static String _viewLabel(NotationView v) {
    switch (v) {
      case NotationView.staff:
        return '五线谱';
      case NotationView.jianpu:
        return '简谱';
      case NotationView.both:
        return '五线谱+简谱';
      case NotationView.roll:
        return '五线谱+简谱';
    }
  }

  /// 取音符与系统范围 [s, e] 的交集并平移到系统内坐标（长音跨系统时在边界处切段）。
  static List<ScoreNote> sliceForSystem(List<ScoreNote> notes, double s, double e) {
    final out = <ScoreNote>[];
    for (final n in notes) {
      final a = math.max(n.start, s);
      final b = math.min(n.start + n.dur, e);
      if (b - a >= 0.02) {
        out.add(ScoreNote(a - s, b - a, n.pitch, n.vel));
      }
    }
    return out;
  }

  static String _fmtDate(DateTime t) {
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${p2(t.month)}-${p2(t.day)} ${p2(t.hour)}:${p2(t.minute)}';
  }

  /// 生成完整乐谱 PDF 字节。生成失败时抛出异常。
  static Future<Uint8List> build({
    required List<ScoreNote> notes,
    required int keyPc,
    required NotationView view,
    required double bpm,
    required double durationSec,
    String title = '',
    DateTime? now,
  }) async {
    if (notes.isEmpty) throw StateError('没有可导出的音符');
    final exportView = view == NotationView.roll ? NotationView.both : view;
    final sorted = List<ScoreNote>.from(notes)..sort((a, b) => a.start.compareTo(b.start));
    var maxEnd = 0.0;
    for (final n in sorted) {
      final e = n.start + n.dur;
      if (e > maxEnd) maxEnd = e;
    }
    final totalBeats = math.max(4.0, (maxEnd / 4.0).ceil() * 4.0);
    final contentW = pageW - margin * 2;
    final leftPad = ScoreNotationPainter.leftPadFor(keyPc);
    var beatsPerSystem = (((contentW - leftPad - 4) / _beatW) / 4).floor() * 4.0;
    if (beatsPerSystem < 4) beatsPerSystem = 4;
    final systemH = ScoreNotationPainter.heightFor(exportView);
    final bodyTop = _headerBottom + 6;
    final bodyH = _footerTop - bodyTop;
    var systemsPerPage = ((bodyH + _systemGap) / (systemH + _systemGap)).floor();
    if (systemsPerPage < 1) systemsPerPage = 1;

    // 先按系统切分，再按每页可容纳的系统数分页
    final systems = <List<ScoreNote>>[];
    final systemStarts = <double>[];
    for (double s = 0; s < totalBeats - 1e-6; s += beatsPerSystem) {
      final e = math.min(totalBeats, s + beatsPerSystem);
      systems.add(sliceForSystem(sorted, s, e));
      systemStarts.add(s);
    }
    final pageCount = (systems.length / systemsPerPage).ceil();
    final imgW = (pageW * _renderScale).round();
    final imgH = (pageH * _renderScale).round();
    final pageBytes = <Uint8List>[];
    final nowT = now ?? DateTime.now();
    final safeTitle = title.trim().isEmpty ? '声镜扒谱' : title.trim();

    for (var pi = 0; pi < pageCount; pi++) {
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      canvas.scale(_renderScale);
      canvas.drawRect(const Rect.fromLTWH(0, 0, pageW, pageH), Paint()..color = Colors.white);

      // ---- 页眉 ----
      _drawText(canvas, safeTitle, const Offset(margin, 32), const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _pdfInk, height: 1.15));
      final meta = '调号 1=${keyDisplayName(keyPc)}  ·  速度 ${bpm.round()} BPM  ·  拍号 4/4  ·  '
          '${_viewLabel(exportView)}  ·  音符 ${sorted.length} 个  ·  时长 ${durationSec.toStringAsFixed(1)} s';
      _drawText(canvas, meta, const Offset(margin, 62), const TextStyle(fontSize: 10.5, color: _pdfMuted, height: 1.2));
      _drawText(canvas, '导出时间 ${_fmtDate(nowT)}', const Offset(margin, 78), const TextStyle(fontSize: 9.5, color: _pdfMuted, height: 1.2));
      canvas.drawLine(
        const Offset(margin, _headerBottom - 4),
        const Offset(pageW - margin, _headerBottom - 4),
        Paint()..color = _pdfLine..strokeWidth = 0.8,
      );

      // ---- 谱面系统 ----
      var y = bodyTop;
      final firstSys = pi * systemsPerPage;
      final lastSys = math.min(systems.length, firstSys + systemsPerPage);
      for (var si = firstSys; si < lastSys; si++) {
        final sBeat = systemStarts[si];
        final eBeat = math.min(totalBeats, sBeat + beatsPerSystem);
        final m0 = (sBeat / 4).floor() + 1;
        final m1 = (eBeat / 4).ceil();
        final label = m0 == m1 ? '第 $m0 小节' : '第 $m0–$m1 小节';
        _drawText(canvas, label, Offset(margin, y), const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: _pdfMuted, height: 1.0));
        canvas.save();
        canvas.translate(margin, y);
        canvas.clipRect(Rect.fromLTWH(0, 0, contentW, systemH));
        ScoreNotationPainter(
          notes: systems[si],
          sel: null,
          beatW: _beatW,
          totalBeats: eBeat - sBeat,
          keyPc: keyPc,
          mode: exportView,
          dark: false,
          background: Colors.white,
        ).paint(canvas, Size(contentW, systemH));
        canvas.restore();
        y += systemH + _systemGap;
      }

      // ---- 页脚 ----
      _drawText(canvas, '声镜 · 乐谱 PDF', const Offset(margin, _footerTop + 12), const TextStyle(fontSize: 9, color: _pdfMuted, height: 1.0));
      final pageLabel = '第 ${pi + 1} / $pageCount 页';
      final tp = TextPainter(
        text: TextSpan(text: pageLabel, style: const TextStyle(fontSize: 9, color: _pdfMuted, height: 1.0)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pageW - margin - tp.width, _footerTop + 12));

      final pic = rec.endRecording();
      final img = await pic.toImage(imgW, imgH);
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      img.dispose();
      pic.dispose();
      if (bd == null) throw StateError('乐谱页面渲染失败');
      final rgba = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
      final rgb = Uint8List(imgW * imgH * 3);
      var si = 0;
      var di = 0;
      final totalPix = imgW * imgH;
      for (var k = 0; k < totalPix; k++) {
        rgb[di++] = rgba[si];
        rgb[di++] = rgba[si + 1];
        rgb[di++] = rgba[si + 2];
        si += 4;
      }
      pageBytes.add(rgb);
    }
    return buildImagePdf(pageBytes, imgW, imgH);
  }

  static TextPainter _drawText(Canvas canvas, String text, Offset at, TextStyle style) {
    final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
    tp.paint(canvas, at);
    return tp;
  }

  /// 把若干张 RGB（每像素 3 字节、行序自上而下）全页图片封装为多页 PDF 字节流。
  /// PDF 页面尺寸固定为 A4（595×842 pt），图片铺满整页。
  static Uint8List buildImagePdf(List<Uint8List> rgbPages, int imgW, int imgH) {
    if (rgbPages.isEmpty) throw StateError('没有可写入的页面');
    final need = imgW * imgH * 3;
    for (final p in rgbPages) {
      if (p.length != need) throw ArgumentError('页面像素数据长度不符：期望 $need，实际 ${p.length}');
    }
    final out = BytesBuilder(copy: false);
    final offsets = <int>[];
    void ascii(String s) => out.add(latin1.encode(s));
    void startObj(int id) {
      offsets.add(out.length);
      ascii('$id 0 obj\n');
    }

    void endObj() => ascii('\nendobj\n');

    ascii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
    final n = rgbPages.length;
    // 1 = Catalog, 2 = Pages, 每页依次占 3 个对象：Page / Contents / Image XObject
    startObj(1);
    ascii('<< /Type /Catalog /Pages 2 0 R >>');
    endObj();
    final kids = List.generate(n, (i) => '${3 + i * 3} 0 R').join(' ');
    startObj(2);
    ascii('<< /Type /Pages /Kids [$kids] /Count $n >>');
    endObj();
    for (var i = 0; i < n; i++) {
      final pageId = 3 + i * 3;
      final contentId = pageId + 1;
      final imageId = pageId + 2;
      startObj(pageId);
      ascii('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $pageW $pageH] '
          '/Resources << /XObject << /Im0 $imageId 0 R >> >> /Contents $contentId 0 R >>');
      endObj();
      final content = 'q $pageW 0 0 $pageH 0 0 cm /Im0 Do Q';
      startObj(contentId);
      ascii('<< /Length ${content.length} >>\nstream\n$content\nendstream');
      endObj();
      final compressed = Uint8List.fromList(zlib.encode(rgbPages[i]));
      startObj(imageId);
      ascii('<< /Type /XObject /Subtype /Image /Width $imgW /Height $imgH '
          '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ${compressed.length} >>\nstream\n');
      out.add(compressed);
      ascii('\nendstream');
      endObj();
    }
    final xrefPos = out.length;
    ascii('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
    for (final off in offsets) {
      ascii('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    ascii('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xrefPos\n%%EOF\n');
    return out.takeBytes();
  }
}