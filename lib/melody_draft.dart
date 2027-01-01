import 'dart:convert';

import 'notation_painter.dart';

/// 0.2.3 可编辑旋律草稿：哼作与扒谱共用同一数据模型。
class DraftNote {
  String id;
  double start;
  double dur;
  int pitch;
  double vel;
  double? confidence;
  bool humanEdited;
  String source; // extract / user

  DraftNote({
    String? id,
    required this.start,
    required this.dur,
    required this.pitch,
    this.vel = 0.85,
    this.confidence,
    this.humanEdited = false,
    this.source = 'extract',
  }) : id = id ?? 'n_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  static int _seq = 0;

  ScoreNote toScoreNote() => ScoreNote(start, dur, pitch, vel);

  DraftNote clone({bool newId = true}) => DraftNote(
        id: newId ? null : id,
        start: start,
        dur: dur,
        pitch: pitch,
        vel: vel,
        confidence: confidence,
        humanEdited: humanEdited,
        source: source,
      );

  bool get needsConfirm => (confidence != null && confidence! < 0.58) && !humanEdited;

  Map<String, dynamic> toJson() => {
        'id': id,
        'start': start,
        'dur': dur,
        'pitch': pitch,
        'vel': vel,
        'confidence': confidence,
        'humanEdited': humanEdited,
        'source': source,
      };

  factory DraftNote.fromJson(Map<String, dynamic> m) => DraftNote(
        id: m['id']?.toString(),
        start: (m['start'] as num?)?.toDouble() ?? 0,
        dur: (m['dur'] as num?)?.toDouble() ?? 0.25,
        pitch: (m['pitch'] as num?)?.toInt() ?? 60,
        vel: (m['vel'] as num?)?.toDouble() ?? 0.85,
        confidence: (m['confidence'] as num?)?.toDouble(),
        humanEdited: m['humanEdited'] == true,
        source: m['source']?.toString() ?? 'extract',
      );
}

class MelodyDraft {
  String title;
  double bpm;
  int timeNum;
  int timeDen;
  int keyPc;
  double grid; // 1/4 拍 = 0.25
  String sourceType; // hum | transcribe | midi
  String sourceInfo;
  DateTime createdAt;
  DateTime updatedAt;
  final List<DraftNote> notes;
  final List<DraftNote> originalNotes;

  MelodyDraft({
    this.title = '未命名旋律草稿',
    this.bpm = 100,
    this.timeNum = 4,
    this.timeDen = 4,
    this.keyPc = 0,
    this.grid = 0.25,
    this.sourceType = 'hum',
    this.sourceInfo = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    List<DraftNote>? notes,
    List<DraftNote>? originalNotes,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        notes = notes ?? <DraftNote>[],
        originalNotes = originalNotes ?? <DraftNote>[];

  static double? confidenceFromRaw(Map raw) {
    for (final k in const ['confidence', 'conf', 'prob']) {
      final v = raw[k];
      if (v is num) return v.toDouble().clamp(0.0, 1.0);
    }
    if (raw['cents'] is num) {
      final c = (raw['cents'] as num).toDouble().abs();
      return (1.0 - c / 50.0).clamp(0.15, 0.99);
    }
    return null;
  }

  factory MelodyDraft.fromScoreNotes(
    List<ScoreNote> notes, {
    List<Map<String, dynamic>> rawNotes = const <Map<String, dynamic>>[],
    String title = '未命名旋律草稿',
    double bpm = 100,
    int keyPc = 0,
    String sourceType = 'hum',
    String sourceInfo = '',
  }) {
    final list = <DraftNote>[];
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      double? conf;
      if (i < rawNotes.length) conf = confidenceFromRaw(rawNotes[i]);
      list.add(DraftNote(start: n.start, dur: n.dur, pitch: n.pitch, vel: n.vel, confidence: conf));
    }
    return MelodyDraft(
      title: title,
      bpm: bpm,
      keyPc: keyPc,
      sourceType: sourceType,
      sourceInfo: sourceInfo,
      notes: list,
      originalNotes: list.map((e) => e.clone(newId: false)).toList(),
    );
  }

  List<ScoreNote> toScoreNotes() => notes.map((e) => e.toScoreNote()).toList();

  List<DraftNote> snapshot() => notes.map((e) => e.clone(newId: false)).toList();

  void restoreSnapshot(List<DraftNote> snap) {
    notes
      ..clear()
      ..addAll(snap.map((e) => e.clone(newId: false)));
    updatedAt = DateTime.now();
  }

  double get totalBeats {
    var m = 0.0;
    for (final n in notes) {
      if (n.start + n.dur > m) m = n.start + n.dur;
    }
    return m;
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 1,
        'title': title,
        'bpm': bpm,
        'timeNum': timeNum,
        'timeDen': timeDen,
        'keyPc': keyPc,
        'grid': grid,
        'sourceType': sourceType,
        'sourceInfo': sourceInfo,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'notes': notes.map((e) => e.toJson()).toList(),
        'originalNotes': originalNotes.map((e) => e.toJson()).toList(),
      };

  factory MelodyDraft.fromJson(Map<String, dynamic> m) {
    return MelodyDraft(
      title: m['title']?.toString() ?? '未命名旋律草稿',
      bpm: (m['bpm'] as num?)?.toDouble() ?? 100,
      timeNum: (m['timeNum'] as num?)?.toInt() ?? 4,
      timeDen: (m['timeDen'] as num?)?.toInt() ?? 4,
      keyPc: (m['keyPc'] as num?)?.toInt() ?? 0,
      grid: (m['grid'] as num?)?.toDouble() ?? 0.25,
      sourceType: m['sourceType']?.toString() ?? 'hum',
      sourceInfo: m['sourceInfo']?.toString() ?? '',
      notes: (m['notes'] as List? ?? const []).whereType<Map>().map((e) => DraftNote.fromJson(Map<String, dynamic>.from(e))).toList(),
      originalNotes: (m['originalNotes'] as List? ?? const []).whereType<Map>().map((e) => DraftNote.fromJson(Map<String, dynamic>.from(e))).toList(),
    );
  }

  String encode() => jsonEncode(toJson());
}
