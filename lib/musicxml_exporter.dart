import 'notation_painter.dart';

/// MusicXML 3.1 score-partwise 导出（单旋律声部）。
/// 仅使用纯文本 XML，不依赖第三方包；第一阶段边界见方案第 8 节。
String buildMusicXml({
  required List<ScoreNote> notes,
  double bpm = 100,
  int timeNum = 4,
  int timeDen = 4,
  int keyPc = 0,
  String title = '未命名旋律',
}) {
  const divisions = 4; // 每四分音符 4 divisions（最小 1/16 = 1 division）
  final fifth = keySigCount(keyPc);
  final flatKey = fifth < 0;
  final capacity = ((timeNum * 4 * divisions) / timeDen).round().clamp(1, 64);
  final sorted = notes.where((n) => n.pitch >= 0 && n.pitch <= 127 && n.dur > 0.001).toList()
    ..sort((a, b) => a.start.compareTo(b.start));

  // 先把音符映射为绝对 division，处理重叠（后音起点不早于前一音结束）
  final events = <_Ev>[];
  var cursor = 0;
  for (final n in sorted) {
    var s = (n.start * divisions).round();
    var e = s + (n.dur * divisions).round().clamp(1, 100000);
    if (s < cursor) {
      e = e - (cursor - s);
      s = cursor;
    }
    if (e <= s) continue;
    events.add(_Ev(s, e, n.pitch));
    cursor = e;
  }

  final measures = <List<String>>[];
  var pos = 0;
  var evIdx = 0;
  var mIdx = 0;
  while (evIdx < events.length || pos < capacity) {
    final barStart = pos;
    final barEnd = barStart + capacity;
    final buf = <String>[];
    if (mIdx == 0) {
      buf.add('      <attributes>');
      buf.add('        <divisions>$divisions</divisions>');
      buf.add('        <key><fifths>$fifth</fifths><mode>major</mode></key>');
      buf.add('        <time><beats>$timeNum</beats><beat-type>$timeDen</beat-type></time>');
      buf.add('        <clef><sign>G</sign><line>2</line></clef>');
      buf.add('      </attributes>');
      buf.add('      <direction placement="above"><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>${bpm.round()}</per-minute></metronome></direction-type><sound tempo="${bpm.round()}"/></direction>');
    }
    while (pos < barEnd) {
      if (evIdx >= events.length) {
        _appendRest(buf, barEnd - pos);
        pos = barEnd;
        break;
      }
      final ev = events[evIdx];
      if (ev.start > pos) {
        final gap = (ev.start < barEnd ? ev.start : barEnd) - pos;
        _appendRest(buf, gap);
        pos += gap;
        continue;
      }
      final segEnd = ev.end < barEnd ? ev.end : barEnd;
      final segLen = segEnd - pos;
      final tieStop = ev.start < pos;
      final tieStart = ev.end > segEnd;
      _appendNote(buf, ev.midi, segLen, flatKey, tieStop: tieStop, tieStart: tieStart);
      pos = segEnd;
      if (ev.end <= segEnd) evIdx++;
    }
    measures.add(buf);
    mIdx++;
    if (mIdx > 2000) break;
  }
  if (measures.isEmpty) {
    measures.add(<String>[
      '      <attributes><divisions>$divisions</divisions><key><fifths>$fifth</fifths></key><time><beats>$timeNum</beats><beat-type>$timeDen</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>',
      '      <note><rest measure="yes"/><duration>$capacity</duration></note>',
    ]);
  }

  final xml = StringBuffer();
  xml.writeln('<?xml version="1.0" encoding="UTF-8" standalone="no"?>');
  xml.writeln('<!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 3.1 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">');
  xml.writeln('<score-partwise version="3.1">');
  xml.writeln('  <work><work-title>${_esc(title)}</work-title></work>');
  xml.writeln('  <part-list>');
  xml.writeln('    <score-part id="P1"><part-name>Melody</part-name></score-part>');
  xml.writeln('  </part-list>');
  xml.writeln('  <part id="P1">');
  for (var i = 0; i < measures.length; i++) {
    xml.writeln('    <measure number="${i + 1}">');
    for (final lineStr in measures[i]) {
      xml.writeln(lineStr);
    }
    xml.writeln('    </measure>');
  }
  xml.writeln('  </part>');
  xml.writeln('</score-partwise>');
  return xml.toString();
}

class _Ev {
  int start;
  int end;
  int midi;
  _Ev(this.start, this.end, this.midi);
}

void _appendRest(List<String> buf, int dur) {
  // 大段休止拆分为整小节休止或若干小节休止，避免非法超长时值
  var left = dur;
  while (left > 0) {
    final chunk = left > 16 ? 16 : left;
    _piece('rest', 0, chunk, false, buf, tieStop: false, tieStart: false);
    left -= chunk;
  }
}

const _durTypes = <int, String>{16: 'whole', 12: 'half', 8: 'half', 6: 'quarter', 4: 'quarter', 3: 'eighth', 2: 'eighth', 1: '16th'};
const _durDots = <int, int>{12: 1, 6: 1, 3: 1};

void _appendNote(List<String> buf, int midi, int dur, bool flat, {required bool tieStop, required bool tieStart}) {
  _piece('note', midi, dur, flat, buf, tieStop: tieStop, tieStart: tieStart);
}

void _piece(String kind, int midi, int dur, bool flat, List<String> buf, {required bool tieStop, required bool tieStart}) {
  // 无法用单个常规音符表示的时值拆分为多段（休止允许拆，音高用连音线保持）
  final left = dur;
  // 尽量选最大可表示时值；16=全音符，12=附点二分，8=二分，6=附点四分，4=四分，3=附点八分，2=八分，1=十六分
  const vals = <int>[16, 12, 8, 6, 4, 3, 2, 1];
  var rem = left;
  var first = true;
  while (rem > 0) {
    var v = 0;
    for (final c in vals) {
      if (rem >= c) { v = c; break; }
    }
    if (v == 0) v = 1;
    final isFirst = first;
    final isLast = rem == v;
    final b = StringBuffer('      <note>');
    if (kind == 'rest') {
      b.write('<rest/>');
      b.write('<duration>$v</duration>');
      b.write('<voice>1</voice>');
      if (_durTypes[v] != null) b.write('<type>${_durTypes[v]}</type>');
      final dots = _durDots[v];
      if (dots != null) b.write('<dot/>');
    } else {
      final sp = _spell(midi, flat);
      b.write('<pitch><step>${sp.step}</step>');
      if (sp.alter != 0) b.write('<alter>${sp.alter}</alter>');
      b.write('<octave>${sp.octave}</octave></pitch>');
      b.write('<duration>$v</duration>');
      final ts = (tieStop && isFirst) || (!isLast);
      final te = (tieStart && isLast) || (!isLast);
      if (ts) b.write('<tie type="stop"/>');
      if (te) b.write('<tie type="start"/>');
      b.write('<voice>1</voice>');
      if (_durTypes[v] != null) b.write('<type>${_durTypes[v]}</type>');
      if (_durDots[v] != null) b.write('<dot/>');
      if (sp.alter != 0) b.write('<accidental>${sp.alter > 0 ? 'sharp' : 'flat'}</accidental>');
      if (ts || te) {
        b.write('<notations>');
        if (ts) b.write('<tied type="stop"/>');
        if (te) b.write('<tied type="start"/>');
        b.write('</notations>');
      }
    }
    b.write('</note>');
    buf.add(b.toString());
    rem -= v;
    first = false;
  }
}

class _Sp {
  final String step;
  final int alter;
  final int octave;
  const _Sp(this.step, this.alter, this.octave);
}

_Sp _spell(int midi, bool flat) {
  final pc = ((midi % 12) + 12) % 12;
  const sharpSteps = ['C', 'C', 'D', 'D', 'E', 'F', 'F', 'G', 'G', 'A', 'A', 'B'];
  const sharpAlt = [0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 0];
  const flatSteps = ['C', 'D', 'D', 'E', 'E', 'F', 'G', 'G', 'A', 'A', 'B', 'B'];
  const flatAlt = [0, -1, 0, -1, 0, 0, -1, 0, -1, 0, -1, 0];
  final step = flat ? flatSteps[pc] : sharpSteps[pc];
  final alter = flat ? flatAlt[pc] : sharpAlt[pc];
  var oct = (midi ~/ 12) - 1;
  if (pc == 0) oct = (midi ~/ 12) - 1;
  // Cb/B# 情形不会由上述表产生；保持 MIDI 八度即科学音高记号
  return _Sp(step, alter, oct);
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
