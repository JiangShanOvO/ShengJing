import 'dart:math' as math;
import 'dart:typed_data';

import 'composer_engine.dart';

/// Standard MIDI File (SMF) 读写 —— 纯 Dart，无第三方依赖。
///
/// 与编曲工程的映射：工程里 `start` / `dur` 以「拍」为单位（1 拍 = 一个四分音符
/// = 60/bpm 秒），MIDI 里以 tick 为单位，本实现固定 `ticksPerQuarter = 480`，
/// 所以 tick = 拍 × 480。
const int kMidiTpq = 480;

/// 根据编曲内置乐器推断 GM Program（0–127）；只在导出时用于让电脑 DAW 有合理初始音色。
int gmProgramForInstrument(ComposerInstrumentInfo info) {
  if (info.drum) return 0;
  switch (info.engine) {
    case 'piano':
      return 0;
    case 'epiano':
      return 4;
    case 'bass':
    case 'reese':
      return 33;
    case 'strings':
      return 48;
    case 'bowed':
      return 40;
    case 'brass':
      return 56;
    case 'reed':
      return 65;
    case 'wind':
      return 73;
    case 'organ':
      return 19;
    case 'fm':
      return 11;
    case 'bell':
      return 14;
    case 'mallet':
      return 12;
    case 'steel':
      return 114;
    case 'glass':
      return 9;
    case 'vocal':
      return 52;
    case 'pluck':
    case 'ks':
      return 24;
    case 'synthLead':
    case 'saw':
    case 'square':
    case 'tri':
    case 'sine':
    case 'supersaw':
    case 'acid':
    case 'pad':
      return 80;
    default:
      return 0;
  }
}

/// 把 GM Program 粗略映射回编曲内置乐器 id（优先保证听感接近）。
String instrumentForGmProgram(int program, {bool drum = false}) {
  if (drum) return 'drums';
  if (program <= 3) return 'piano';
  if (program <= 5) return 'epiano';
  if (program >= 32 && program <= 39) return 'bass';
  if (program >= 40 && program <= 47) return 'strings';
  if (program >= 48 && program <= 55) return 'strings';
  if (program >= 56 && program <= 63) return 'trumpet';
  if (program >= 64 && program <= 67) return 'sax_alt';
  if (program >= 72 && program <= 79) return 'flute';
  if (program >= 16 && program <= 23) return 'organ';
  if (program == 11 || program == 10) return 'vibraphone';
  if (program >= 12 && program <= 15) return 'marimba';
  if (program >= 112 && program <= 119) return 'steel_drum';
  if (program >= 80 && program <= 87) return 'synthLead';
  if (program >= 88 && program <= 95) return 'pad';
  if (program >= 24 && program <= 31) return 'guitar_nylon';
  return 'piano';
}

/// 编曲工程 → SMF（format 1：第 0 轨为速度/拍号，其后每轨对应一个编曲音轨）。
Uint8List composerToMidiBytes(Map<String, dynamic> project) {
  final bpm = ((project['bpm'] as num?)?.toDouble() ?? 100.0).clamp(20.0, 300.0);
  final tracks = <Map<String, dynamic>>[];
  final rawTracks = project['tracks'];
  if (rawTracks is List) {
    for (final t in rawTracks) {
      if (t is Map) tracks.add(Map<String, dynamic>.from(t));
    }
  }
  final chunks = <List<int>>[];
  // ── 第 0 轨：tempo + 4/4 拍号 ──
  final meta = <int>[];
  final usPerQuarter = (60000000.0 / bpm).round().clamp(1, 0xFFFFFF);
  meta.addAll(<int>[0x00, 0xFF, 0x51, 0x03, (usPerQuarter >> 16) & 0xFF, (usPerQuarter >> 8) & 0xFF, usPerQuarter & 0xFF]);
  meta.addAll(<int>[0x00, 0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08]);
  meta.addAll(<int>[0x00, 0xFF, 0x2F, 0x00]);
  chunks.add(meta);

  for (var ti = 0; ti < tracks.length; ti++) {
    final t = tracks[ti];
    final info = composerInstrumentOf(t['instrument']?.toString() ?? 'piano');
    final isDrum = info.drum;
    final channel = isDrum ? 9 : (ti % 8 == 0 ? 0 : (ti % 16) - 1);
    final ch = isDrum ? 9 : (channel == 9 ? 10 : (channel < 0 ? 0 : channel));
    final events = <_MidiEvent>[];
    events.add(_MidiEvent(0, 0, <int>[0xC0 | ch, isDrum ? 0 : gmProgramForInstrument(info)]));
    final notes = t['notes'];
    if (notes is List) {
      for (final raw in notes) {
        if (raw is! Map) continue;
        final start = ((raw['start'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 4096.0);
        var dur = ((raw['dur'] as num?)?.toDouble() ?? 0.5).clamp(0.02, 512.0);
        final pitch = ((raw['pitch'] as num?)?.toInt() ?? 60).clamp(0, 127);
        final vel = (((raw['vel'] as num?)?.toDouble() ?? 0.8) * 127).round().clamp(1, 127);
        final t0 = (start * kMidiTpq).round();
        var t1 = ((start + dur) * kMidiTpq).round();
        if (t1 <= t0) t1 = t0 + 1;
        events.add(_MidiEvent(t0, 2, <int>[0x90 | ch, pitch, vel]));
        events.add(_MidiEvent(t1, 1, <int>[0x80 | ch, pitch, 0]));
      }
    }
    events.sort((a, b) {
      final c = a.tick.compareTo(b.tick);
      if (c != 0) return c;
      return a.order.compareTo(b.order); // note-off 先于 note-on，避免同 tick 被误消音
    });
    final body = <int>[];
    var prev = 0;
    for (final e in events) {
      _writeVlq(body, e.tick - prev);
      prev = e.tick;
      body.addAll(e.bytes);
    }
    _writeVlq(body, 0);
    body.addAll(<int>[0xFF, 0x2F, 0x00]);
    chunks.add(body);
  }

  final out = BytesBuilder(copy: false);
  out.add(<int>[0x4D, 0x54, 0x68, 0x64]); // MThd
  out.add(_u32(6));
  out.add(_u16(1));
  out.add(_u16(chunks.length));
  out.add(_u16(kMidiTpq));
  for (final c in chunks) {
    out.add(<int>[0x4D, 0x54, 0x72, 0x6B]); // MTrk
    out.add(_u32(c.length));
    out.add(c);
  }
  return out.toBytes();
}

/// 解析 SMF（支持 format 0 / 1，可带 running status）→ 编曲工程结构。
/// 无法识别时返回 null。
Map<String, dynamic>? midiBytesToComposer(Uint8List bytes, {String? name}) {
  try {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 14) return null;
    if (_tag(bytes, 0) != 'MThd') return null;
    final headerLen = data.getUint32(4, Endian.big);
    if (headerLen < 6) return null;
    final ntrks = data.getUint16(10, Endian.big);
    final division = data.getUint16(12, Endian.big);
    if (division & 0x8000 != 0) return null; // SMPTE 时间码格式不支持
    final tpq = division == 0 ? kMidiTpq : division;

    var pos = 8 + headerLen;
    var tempoUs = 500000.0; // 默认 120 BPM
    final parsedTracks = <List<Map<String, dynamic>>>[];
    final programs = <int>[];
    final drums = <bool>[];
    while (pos + 8 <= bytes.length && parsedTracks.length < ntrks) {
      final tag = _tag(bytes, pos);
      final len = data.getUint32(pos + 4, Endian.big);
      final end = math.min(bytes.length, pos + 8 + len);
      var p = pos + 8;
      if (tag == 'MTrk') {
        final notes = <Map<String, dynamic>>[];
        var program = 0;
        var isDrum = false;
        var tick = 0;
        var running = 0;
        final active = <int, List<_OpenNote>>{};
        while (p < end) {
          final v = _readVlq(bytes, p, end);
          if (v == null) break;
          tick += v.value;
          p = v.next;
          if (p >= end) break;
          var status = bytes[p];
          if (status < 0x80) {
            status = running; // running status
          } else {
            p++;
            running = status;
          }
          if (status == 0xFF) {
            if (p >= end) break;
            final type = bytes[p++];
            final ml = _readVlq(bytes, p, end);
            if (ml == null) break;
            final mEnd = math.min(end, ml.next + ml.value);
            if (type == 0x51 && ml.value >= 3 && ml.next + 3 <= end) {
              final a = bytes[ml.next], b = bytes[ml.next + 1], c = bytes[ml.next + 2];
              final us = (a << 16) | (b << 8) | c;
              if (us > 0 && parsedTracks.isEmpty && tempoUs == 500000.0) tempoUs = us.toDouble();
            }
            p = mEnd;
            continue;
          }
          if (status == 0xF0 || status == 0xF7) {
            final sl = _readVlq(bytes, p, end);
            if (sl == null) break;
            p = math.min(end, sl.next + sl.value);
            continue;
          }
          final hi = status & 0xF0;
          final ch = status & 0x0F;
          if (hi == 0xC0 || hi == 0xD0) {
            if (p >= end) break;
            final d = bytes[p++];
            if (hi == 0xC0) {
              program = d;
              if (ch == 9) isDrum = true;
            }
            continue;
          }
          if (p + 1 >= end) break;
          final d1 = bytes[p++];
          final d2 = bytes[p++];
          if (hi == 0x90 && d2 > 0) {
            if (ch == 9) isDrum = true;
            active.putIfAbsent(d1, () => <_OpenNote>[]).add(_OpenNote(tick, d2));
          } else if (hi == 0x80 || (hi == 0x90 && d2 == 0)) {
            final list = active[d1];
            if (list != null && list.isNotEmpty) {
              final n = list.removeAt(0);
              notes.add(<String, dynamic>{
                'start': n.tick / tpq,
                'dur': math.max(0.05, (tick - n.tick) / tpq),
                'pitch': d1,
                'vel': (n.vel / 127.0).clamp(0.05, 1.0),
              });
            }
          }
        }
        // 未闭合的音符按已过时间收尾（0.5 拍）
        for (final e in active.entries) {
          for (final n in e.value) {
            notes.add(<String, dynamic>{
              'start': n.tick / tpq,
              'dur': 0.5,
              'pitch': e.key,
              'vel': (n.vel / 127.0).clamp(0.05, 1.0),
            });
          }
        }
        parsedTracks.add(notes);
        programs.add(program);
        drums.add(isDrum);
      }
      pos = end;
    }
    // 合并空轨（无音符）到有音符的轨里，或者保留？没有音符的轨对用户没意义，跳过。
    final outTracks = <Map<String, dynamic>>[];
    var maxEnd = 0.0;
    for (var i = 0; i < parsedTracks.length; i++) {
      final notes = parsedTracks[i];
      if (notes.isEmpty) continue;
      notes.sort((a, b) => (a['start'] as double).compareTo(b['start'] as double));
      for (final n in notes) {
        final e = (n['start'] as double) + (n['dur'] as double);
        if (e > maxEnd) maxEnd = e;
      }
      final inst = instrumentForGmProgram(programs[i], drum: drums[i]);
      outTracks.add(<String, dynamic>{
        'id': 'midi_${outTracks.length}',
        'name': 'MIDI ${outTracks.length + 1}',
        'instrument': inst,
        'gain': 0.85,
        'pan': 0.0,
        'mute': false,
        'solo': false,
        'notes': notes,
      });
    }
    if (outTracks.isEmpty) return null;
    final bpm = (60000000.0 / tempoUs).clamp(20.0, 300.0);
    final steps = math.min(128, math.max(8, (maxEnd * 2).ceil() + 4));
    return <String, dynamic>{
      'version': 1,
      'name': (name == null || name.trim().isEmpty) ? 'MIDI 导入' : name.trim(),
      'bpm': bpm,
      'steps': steps,
      'masterGain': 0.9,
      'tracks': outTracks,
    };
  } catch (_) {
    return null;
  }
}

/// 读取 SMF 的 BPM（用于扒谱器把时间轴对齐到节拍）。解析失败返回 null。
double? midiBpmOf(Uint8List bytes) {
  try {
    final data = ByteData.sublistView(bytes);
    var pos = 14;
    while (pos + 8 <= bytes.length) {
      final tag = _tag(bytes, pos);
      final len = data.getUint32(pos + 4, Endian.big);
      final end = math.min(bytes.length, pos + 8 + len);
      if (tag == 'MTrk') {
        var p = pos + 8;
        var tick = 0;
        while (p < end - 1) {
          final v = _readVlq(bytes, p, end);
          if (v == null) break;
          tick += v.value;
          p = v.next;
          if (p >= end) break;
          var status = bytes[p];
          if (status >= 0x80) p++;
          if (status == 0xFF && p < end) {
            final type = bytes[p++];
            final ml = _readVlq(bytes, p, end);
            if (ml == null) break;
            if (type == 0x51 && ml.value >= 3 && ml.next + 3 <= end) {
              final us = (bytes[ml.next] << 16) | (bytes[ml.next + 1] << 8) | bytes[ml.next + 2];
              if (us > 0) return (60000000.0 / us).clamp(20.0, 300.0);
            }
            p = math.min(end, ml.next + ml.value);
          } else {
            break;
          }
        }
      }
      pos = end;
    }
  } catch (_) {}
  return null;
}

class _MidiEvent {
  final int tick;
  final int order; // 1 = note off, 2 = note on, 0 = meta/program
  final List<int> bytes;
  const _MidiEvent(this.tick, this.order, this.bytes);
}

class _OpenNote {
  final int tick;
  final int vel;
  const _OpenNote(this.tick, this.vel);
}

String _tag(Uint8List b, int at) => String.fromCharCodes(<int>[b[at], b[at + 1], b[at + 2], b[at + 3]]);

List<int> _u16(int v) => <int>[(v >> 8) & 0xFF, v & 0xFF];

List<int> _u32(int v) => <int>[(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

void _writeVlq(List<int> out, int value) {
  var v = value < 0 ? 0 : value;
  final buffer = <int>[v & 0x7F];
  v >>= 7;
  while (v > 0) {
    buffer.insert(0, 0x80 | (v & 0x7F));
    v >>= 7;
  }
  out.addAll(buffer);
}

class _VlqResult {
  final int value;
  final int next;
  const _VlqResult(this.value, this.next);
}

_VlqResult? _readVlq(Uint8List b, int p, int end) {
  var value = 0;
  var i = p;
  for (var n = 0; n < 4; n++) {
    if (i >= end) return null;
    final c = b[i++];
    value = (value << 7) | (c & 0x7F);
    if (c & 0x80 == 0) return _VlqResult(value, i);
  }
  return _VlqResult(value, i);
}

// ── 编曲音符整理：量化 / 人性化 ────────────────────────────────────────────

/// 把一条音轨的音符起点/终点吸附到网格（单位：拍）。
/// 返回被改动的音符数；同音高重叠会被自动裁短到下一个同音高音符起点前。
int quantizeComposerTrack(Map<String, dynamic> track, {double grid = 0.5}) {
  final g = grid <= 0 ? 0.25 : grid;
  final raw = track['notes'];
  if (raw is! List) return 0;
  final notes = raw.whereType<Map>().toList();
  var changed = 0;
  for (final n in notes) {
    final start = (n['start'] as num?)?.toDouble() ?? 0.0;
    final dur = (n['dur'] as num?)?.toDouble() ?? 0.5;
    final qs = (start / g).round() * g;
    var qe = ((start + dur) / g).round() * g;
    if (qe <= qs) qe = qs + g;
    if ((qs - start).abs() > 1e-6 || (qe - (start + dur)).abs() > 1e-6) changed++;
    n['start'] = qs;
    n['dur'] = qe - qs;
  }
  // 同音高时间冲突裁剪（量化后可能把相邻音符压到一起）
  final byPitch = <int, List<Map>>{};
  for (final n in notes) {
    final p = (n['pitch'] as num?)?.toInt() ?? 60;
    byPitch.putIfAbsent(p, () => <Map>[]).add(n);
  }
  for (final list in byPitch.values) {
    list.sort((a, b) => ((a['start'] as num?)?.toDouble() ?? 0).compareTo((b['start'] as num?)?.toDouble() ?? 0));
    for (var i = 0; i + 1 < list.length; i++) {
      final a = list[i];
      final b = list[i + 1];
      final as0 = (a['start'] as num).toDouble();
      final as1 = as0 + (a['dur'] as num).toDouble();
      final bs0 = (b['start'] as num).toDouble();
      if (as1 > bs0 - 1e-6) {
        a['dur'] = math.max(g * 0.25, bs0 - as0);
      }
    }
  }
  return changed;
}

/// 人性化：给音符起点加轻微时间抖动、力度抖动、时值微变，去掉机械感。
/// [timingBeats] 为最大时间偏移（拍），[velRange] 为力度加减幅度（0–1）。
int humanizeComposerTrack(Map<String, dynamic> track, {double timingBeats = 0.02, double velRange = 0.06, int seed = 2026}) {
  final raw = track['notes'];
  if (raw is! List) return 0;
  final rnd = math.Random(seed);
  var changed = 0;
  for (final rawNote in raw) {
    if (rawNote is! Map) continue;
    final n = rawNote;
    final start = (n['start'] as num?)?.toDouble() ?? 0.0;
    final dur = (n['dur'] as num?)?.toDouble() ?? 0.5;
    final vel = (n['vel'] as num?)?.toDouble() ?? 0.8;
    final dt = (rnd.nextDouble() * 2 - 1) * timingBeats;
    final newStart = math.max(0.0, start + dt);
    final dv = (rnd.nextDouble() * 2 - 1) * velRange;
    n['start'] = newStart;
    n['vel'] = (vel + dv).clamp(0.15, 1.0);
    n['dur'] = math.max(0.05, dur * (0.96 + rnd.nextDouble() * 0.08));
    changed++;
  }
  return changed;
}