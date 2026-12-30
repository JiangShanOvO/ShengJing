import 'dart:math' as math;

Map<String, dynamic> asStringMap(dynamic v) {
  if (v is Map) {
    final out = <String, dynamic>{};
    v.forEach((key, value) => out[key.toString()] = value);
    return out;
  }
  return <String, dynamic>{};
}

List<Map<String, dynamic>> asMapList(dynamic v) {
  if (v is List) {
    return v.whereType<Map>().map((e) => asStringMap(e)).toList();
  }
  return <Map<String, dynamic>>[];
}

List<int> asIntList(dynamic v) {
  if (v is List) {
    return v.whereType<num>().map((e) => e.toInt()).toList();
  }
  return <int>[];
}

List<String> asStringList(dynamic v) {
  if (v is List) return v.map((e) => e?.toString() ?? '').toList();
  return <String>[];
}

List<double> asDoubleList(dynamic v) {
  if (v is List) return v.whereType<num>().map((e) => e.toDouble()).toList();
  return <double>[];
}

String? nullableText(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  if (s.isEmpty || s == 'null') return null;
  return s;
}

String _trimNumber(double v) {
  final s = v.toStringAsFixed(3);
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

String formatKhzNum(int rate) {
  if (rate % 1000 == 0) return '${rate ~/ 1000}';
  return _trimNumber(rate / 1000);
}

String formatKhz(int rate) => '${formatKhzNum(rate)} kHz';

String formatHz(int rate) => '$rate Hz';

String channelLabel(int c) {
  if (c >= 2) return c == 2 ? '立体声' : '$c 声道';
  return '单声道';
}

String containerLabel(String container) {
  switch (container.toLowerCase()) {
    case 'wav':
      return 'WAV';
    case 'flac':
      return 'FLAC';
    case 'pcm':
      return 'RAW PCM';
    case 'm4a':
      return 'AAC';
    case 'aac':
      return 'AAC (ADTS)';
    case 'mp3':
      return 'MP3';
    case 'ogg':
      return 'Opus';
    default:
      return container.toUpperCase();
  }
}

bool isLossyContainer(String container) {
  final c = container.toLowerCase();
  return c == 'm4a' || c == 'aac' || c == 'mp3' || c == 'ogg';
}

String containerLong(String container) {
  switch (container.toLowerCase()) {
    case 'wav':
      return '无损 PCM 容器';
    case 'flac':
      return '无损压缩';
    case 'pcm':
      return '纯裸流 PCM';
    case 'm4a':
      return 'AAC 有损压缩 · .m4a';
    case 'aac':
      return 'AAC ADTS 有损压缩 · .aac';
    case 'mp3':
      return 'MP3 (MPEG-1 Layer III) 有损压缩 · .mp3';
    case 'ogg':
      return 'Opus 有损压缩 · .ogg';
    default:
      return container;
  }
}

String containerExtension(String container) =>
    container.toLowerCase() == 'pcm' ? 'pcm' : container.toLowerCase();

String bitDepthLabel(int bits) => bits == 32 ? '32-bit float' : '$bits-bit';

String formatDurationMs(int ms) {
  if (ms <= 0) return '00:00';
  final total = ms ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '${m.toString().padLeft(2, '0')}:$ss';
}

String formatTimerPrecise(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final totalSec = safe ~/ 1000;
  final m = totalSec ~/ 60;
  final s = totalSec % 60;
  final tenth = (safe % 1000) ~/ 100;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.$tenth';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

String twoDigits(int n) => n.toString().padLeft(2, '0');

String formatDateTime(int ms, {bool compact = false}) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final base = '${d.year}-${twoDigits(d.month)}-${twoDigits(d.day)} ${twoDigits(d.hour)}:${twoDigits(d.minute)}';
  if (!compact) return '$base:${twoDigits(d.second)}';
  return base;
}

String friendlyDateTime(int ms, {DateTime? now}) {
  if (ms <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  final hm = '${twoDigits(d.hour)}:${twoDigits(d.minute)}';
  if (diff == 0) return '今天 $hm';
  if (diff == 1) return '昨天 $hm';
  if (d.year == ref.year) return '${d.month}月${d.day}日 $hm';
  return '${d.year}年${d.month}月${d.day}日 $hm';
}

double normalizeDb(double db) {
  if (db <= -60 || db.isNaN) return 0;
  if (db >= 0) return 1;
  return ((db + 60) / 60).clamp(0.0, 1.0).toDouble();
}

String dbfsText(double db) {
  if (db <= -119) return '—';
  return '${db.toStringAsFixed(1)} dB';
}

String categoryName(String category) {
  switch (category) {
    case 'builtin':
      return '内置';
    case 'bluetooth':
      return '蓝牙';
    case 'usb':
      return 'USB-C';
    case 'wired':
      return '有线';
    default:
      return category;
  }
}

// ---------------------------------------------------------------------------
// Recording specification
// ---------------------------------------------------------------------------

class RecorderSpec {
  final String id;
  final String name;
  final String desc;
  final String tag;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final String container;
  final int bitrateKbps;
  final bool isCustom;

  const RecorderSpec({
    required this.id,
    required this.name,
    required this.desc,
    required this.tag,
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    required this.container,
    this.bitrateKbps = 0,
    this.isCustom = false,
  });

  bool get isLossy => isLossyContainer(container);
  String get rateLabel => formatKhz(sampleRate);
  String get bitsLabel => bitDepthLabel(bitDepth);
  String get channelsLabel => channelLabel(channels);
  String get containerText => containerLabel(container);
  String get codecText => isLossy ? '$containerText $bitrateKbps kbps' : containerText;
  String get fullFormat => isLossy
      ? '$rateLabel · $channelsLabel · $codecText'
      : '$rateLabel · $bitsLabel · $channelsLabel · $containerText';
  String get shortFormat => isLossy
      ? '$rateLabel · $channelsLabel · $codecText'
      : '$rateLabel · $bitsLabel · $channelsLabel';

  Map<String, dynamic> toArgs() => <String, dynamic>{
        'sampleRate': sampleRate,
        'bitDepth': bitDepth,
        'channels': channels,
        'container': container,
        'bitrateKbps': bitrateKbps,
        'presetName': name,
      };

  RecorderSpec copyWith({
    String? id,
    String? name,
    String? desc,
    String? tag,
    int? sampleRate,
    int? bitDepth,
    int? channels,
    String? container,
    int? bitrateKbps,
    bool? isCustom,
  }) {
    return RecorderSpec(
      id: id ?? this.id,
      name: name ?? this.name,
      desc: desc ?? this.desc,
      tag: tag ?? this.tag,
      sampleRate: sampleRate ?? this.sampleRate,
      bitDepth: bitDepth ?? this.bitDepth,
      channels: channels ?? this.channels,
      container: container ?? this.container,
      bitrateKbps: bitrateKbps ?? this.bitrateKbps,
      isCustom: isCustom ?? this.isCustom,
    );
  }

  static const List<RecorderSpec> presets = <RecorderSpec>[
    RecorderSpec(
      id: 'studio24',
      name: '原声基准',
      desc: 'WAV 48 kHz / 24-bit 单声道 · 保留完整动态',
      tag: '推荐',
      sampleRate: 48000,
      bitDepth: 24,
      channels: 1,
      container: 'wav',
    ),
    RecorderSpec(
      id: 'stereo24',
      name: '立体声母带',
      desc: 'WAV 48 kHz / 24-bit 立体声 · 播客与音乐',
      tag: '立体声',
      sampleRate: 48000,
      bitDepth: 24,
      channels: 2,
      container: 'wav',
    ),
    RecorderSpec(
      id: 'wav16',
      name: '通用 16-bit',
      desc: 'WAV 44.1 kHz / 16-bit 立体声 · 兼容性最好',
      tag: 'CD',
      sampleRate: 44100,
      bitDepth: 16,
      channels: 2,
      container: 'wav',
    ),
    RecorderSpec(
      id: 'lossless16',
      name: 'FLAC 无损',
      desc: 'FLAC 48 kHz / 16-bit 单声道 · 体积更小',
      tag: '无损',
      sampleRate: 48000,
      bitDepth: 16,
      channels: 1,
      container: 'flac',
    ),
    RecorderSpec(
      id: 'flac96',
      name: 'Hi-Res FLAC',
      desc: 'FLAC 96 kHz / 16-bit 立体声 · 高解析无损',
      tag: 'Hi-Res',
      sampleRate: 96000,
      bitDepth: 16,
      channels: 2,
      container: 'flac',
    ),
    RecorderSpec(
      id: 'hi96',
      name: '96k 声卡',
      desc: 'WAV 96 kHz / 24-bit 单声道 · 外接声卡',
      tag: 'USB 声卡',
      sampleRate: 96000,
      bitDepth: 24,
      channels: 1,
      container: 'wav',
    ),
    RecorderSpec(
      id: 'hi192',
      name: '192k 母带',
      desc: 'WAV 192 kHz / 24-bit 立体声 · 高端外接声卡',
      tag: '192k',
      sampleRate: 192000,
      bitDepth: 24,
      channels: 2,
      container: 'wav',
    ),
    RecorderSpec(
      id: 'raw16',
      name: '随身语音',
      desc: 'RAW PCM 16 kHz / 16-bit 裸流 · 小体积原声',
      tag: 'RAW',
      sampleRate: 16000,
      bitDepth: 16,
      channels: 1,
      container: 'pcm',
    ),
    RecorderSpec(
      id: 'float32',
      name: 'Float32 母带',
      desc: 'RAW PCM 48 kHz / 32-bit float · 仅支持浮点采集的设备',
      tag: '浮点',
      sampleRate: 48000,
      bitDepth: 32,
      channels: 1,
      container: 'pcm',
    ),
    RecorderSpec(
      id: 'aac128',
      name: 'AAC 播客',
      desc: 'AAC 48 kHz / 128 kbps 单声道 · 有损压缩',
      tag: '有损',
      sampleRate: 48000,
      bitDepth: 16,
      channels: 1,
      container: 'm4a',
      bitrateKbps: 128,
    ),
    RecorderSpec(
      id: 'aac256',
      name: 'AAC 高质量',
      desc: 'AAC 44.1 kHz / 256 kbps 立体声 · 有损压缩',
      tag: 'AAC',
      sampleRate: 44100,
      bitDepth: 16,
      channels: 2,
      container: 'm4a',
      bitrateKbps: 256,
    ),
    RecorderSpec(
      id: 'opus96',
      name: 'Opus 语音',
      desc: 'Opus 48 kHz / 96 kbps 单声道 · 低码率清晰',
      tag: 'Opus',
      sampleRate: 48000,
      bitDepth: 16,
      channels: 1,
      container: 'ogg',
      bitrateKbps: 96,
    ),
    RecorderSpec(
      id: 'opus192',
      name: 'Opus 音乐',
      desc: 'Opus 48 kHz / 192 kbps 立体声 · 有损压缩',
      tag: 'Opus',
      sampleRate: 48000,
      bitDepth: 16,
      channels: 2,
      container: 'ogg',
      bitrateKbps: 192,
    ),
    RecorderSpec(
      id: 'aac64',
      name: 'AAC 轻量',
      desc: 'AAC 24 kHz / 64 kbps 单声道 · 备忘/长访谈',
      tag: '省空间',
      sampleRate: 24000,
      bitDepth: 16,
      channels: 1,
      container: 'm4a',
      bitrateKbps: 64,
    ),
    RecorderSpec(
      id: 'mp3_128',
      name: 'MP3 标准',
      desc: 'MP3 44.1 kHz / 128 kbps 单声道 · 通用有损格式',
      tag: 'MP3',
      sampleRate: 44100,
      bitDepth: 16,
      channels: 1,
      container: 'mp3',
      bitrateKbps: 128,
    ),
    RecorderSpec(
      id: 'mp3_320',
      name: 'MP3 高质量',
      desc: 'MP3 44.1 kHz / 320 kbps 立体声 · 接近无损听感',
      tag: 'MP3',
      sampleRate: 44100,
      bitDepth: 16,
      channels: 2,
      container: 'mp3',
      bitrateKbps: 320,
    ),
    RecorderSpec(
      id: 'mp3_64',
      name: 'MP3 轻量',
      desc: 'MP3 24 kHz / 64 kbps 单声道 · 语音备忘录',
      tag: '省空间',
      sampleRate: 24000,
      bitDepth: 16,
      channels: 1,
      container: 'mp3',
      bitrateKbps: 64,
    ),
    RecorderSpec(
      id: 'aac_adts128',
      name: 'AAC 裸流',
      desc: 'AAC ADTS 48 kHz / 128 kbps 单声道 · .aac 通用裸流',
      tag: 'AAC',
      sampleRate: 48000,
      bitDepth: 16,
      channels: 1,
      container: 'aac',
      bitrateKbps: 128,
    ),
  ];

  static const RecorderSpec fallbackCustom = RecorderSpec(
    id: 'custom',
    name: '自定义规格',
    desc: '自行设定采样率、位深、声道、格式与码率',
    tag: '自定义',
    sampleRate: 48000,
    bitDepth: 24,
    channels: 1,
    container: 'wav',
    isCustom: true,
  );

  static List<int> commonRates = const <int>[
    8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000, 384000,
  ];

  static const List<int> aacBitrates = <int>[32, 48, 64, 96, 128, 160, 192, 256, 320];
  static const List<int> opusBitrates = <int>[24, 32, 48, 64, 96, 128, 160, 192, 256];

  static const List<int> mp3Bitrates = <int>[32, 64, 96, 128, 160, 192, 256, 320];
  static const List<int> mp3Rates = <int>[8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000];
  static const List<int> aacRates = <int>[8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 64000, 88200, 96000];

  static List<int> ratesForContainer(String container) {
    final c = container.toLowerCase();
    if (c == 'ogg') return const <int>[48000];
    if (c == 'mp3') return mp3Rates;
    if (c == 'm4a' || c == 'aac') return aacRates;
    return commonRates;
  }

  static List<int> bitsForContainer(String container) {
    switch (container.toLowerCase()) {
      case 'wav':
        return const <int>[16, 24];
      case 'pcm':
        return const <int>[16, 24, 32];
      default:
        return const <int>[16];
    }
  }

  static List<int> bitratesForContainer(String container) {
    final c = container.toLowerCase();
    if (c == 'ogg') return opusBitrates;
    if (c == 'mp3') return mp3Bitrates;
    return aacBitrates;
  }

  static int defaultBitrate(String container) => container.toLowerCase() == 'ogg' ? 96 : 128;

  /// Normalizes container-specific constraints after a user changes format/rate/bit depth.
  RecorderSpec normalized() {
    final c = container.toLowerCase();
    var r = sampleRate;
    var b = bitDepth;
    var br = bitrateKbps;
    if (c == 'ogg') r = 48000;
    if (c == 'flac' || isLossyContainer(c)) b = 16;
    if (c == 'wav' && b == 32) b = 24;
    if (isLossyContainer(c)) {
      final opts = bitratesForContainer(c);
      if (br <= 0) br = defaultBitrate(c);
      if (!opts.contains(br)) {
        br = opts.reduce((a, x) => (x - br).abs() < (a - br).abs() ? x : a);
      }
    } else {
      br = 0;
    }
    return copyWith(sampleRate: r, bitDepth: b, container: c, bitrateKbps: br);
  }
}

// ---------------------------------------------------------------------------
// Input device
// ---------------------------------------------------------------------------

class InputDevice {
  final String key;
  final int id;
  final int type;
  final String address;
  final String productName;
  final String name;
  final String shortName;
  final String detail;
  final String category;
  final String badge;
  final List<int> sampleRates;
  final List<int> encodings;
  final List<int> channelCounts;
  final List<int> bitDepths;
  final int maxChannels;

  const InputDevice({
    required this.key,
    required this.id,
    required this.type,
    required this.address,
    required this.productName,
    required this.name,
    required this.shortName,
    required this.detail,
    required this.category,
    required this.badge,
    required this.sampleRates,
    required this.encodings,
    required this.channelCounts,
    required this.bitDepths,
    required this.maxChannels,
  });

  factory InputDevice.fromMap(Map<String, dynamic> m) {
    final rates = asIntList(m['sampleRates']).toList()..sort();
    final chans = asIntList(m['channelCounts']).toList()..sort();
    final depths = asIntList(m['bitDepths']).toList()..sort();
    return InputDevice(
      key: m['key']?.toString() ?? '',
      id: (m['id'] as num?)?.toInt() ?? 0,
      type: (m['type'] as num?)?.toInt() ?? 0,
      address: m['address']?.toString() ?? '',
      productName: m['productName']?.toString() ?? '',
      name: m['name']?.toString() ?? '音频输入',
      shortName: m['shortName']?.toString() ?? m['name']?.toString() ?? '音频输入',
      detail: m['detail']?.toString() ?? '',
      category: m['category']?.toString() ?? 'usb',
      badge: m['badge']?.toString() ?? '',
      sampleRates: rates,
      encodings: asIntList(m['encodings']),
      channelCounts: chans,
      bitDepths: depths.isEmpty ? <int>[16] : depths,
      maxChannels: (m['maxChannels'] as num?)?.toInt() ?? (chans.isEmpty ? 1 : chans.last),
    );
  }

  bool get isBuiltin => category == 'builtin';
  bool get isBluetooth =>
      category == 'bluetooth' ||
      type == 7 || // TYPE_BLUETOOTH_SCO
      type == 26; // TYPE_BLE_HEADSET
  bool get isUsb => category == 'usb';
  bool get isWired => category == 'wired';

  int get builtinRank {
    final a = address.toLowerCase();
    if (a.contains('bottom') || a.contains('main')) return 0;
    if (a.contains('back') || a.contains('rear')) return 1;
    return 2;
  }

  int get maxRate => sampleRates.isEmpty ? 0 : sampleRates.reduce(math.max);
  int get maxDepth => bitDepths.isEmpty ? 16 : bitDepths.reduce(math.max);
  int get minRate => sampleRates.isEmpty ? 0 : sampleRates.reduce(math.min);

  String get capabilityLine {
    if (isBluetooth) {
      return 'SCO · 16-bit · 单声道';
    }
    final r = maxRate > 0 ? '最高 ${formatKhz(maxRate)}' : '采样率动态';
    return '$r · ${bitDepthLabel(maxDepth)} · ${maxChannels >= 2 ? '$maxChannels 声道' : '单声道'}';
  }

  String get capsDetail {
    final rates = sampleRates.isEmpty ? '由系统决定' : sampleRates.map(formatKhz).join(' / ');
    final channels = channelCounts.isEmpty ? '未知' : channelCounts.join(' / ');
    final bits = bitDepths.map((e) => '$e-bit').join(' / ');
    return '采样率 $rates\n位深 $bits\n声道 $channels';
  }
}

// ---------------------------------------------------------------------------
// Live recording state
// ---------------------------------------------------------------------------

class TrackState {
  final String id;
  final int index;
  final String name;
  final String deviceLabel;
  final String category;
  final String streamChannel;
  final int sampleRate;
  final int channels;
  final int bitDepth;
  final String container;
  final int bitrateKbps;
  final String slotKey;
  final String fileName;
  final double levelDb;
  final double peakHoldDb;
  final int frames;
  final int durationMs;
  final int bytes;
  final String? error;
  final List<String> warnings;
  final List<double> spectrum;
  final List<double> waveform;
  /// Whole-recording waveform computed when recording is paused (for scrubbing).
  final List<double> pausedWaveform;

  const TrackState({
    required this.id,
    required this.index,
    required this.name,
    required this.deviceLabel,
    required this.category,
    required this.streamChannel,
    required this.sampleRate,
    required this.channels,
    required this.bitDepth,
    required this.container,
    this.bitrateKbps = 0,
    this.slotKey = '',
    required this.fileName,
    required this.levelDb,
    required this.peakHoldDb,
    required this.frames,
    required this.durationMs,
    required this.bytes,
    required this.error,
    required this.warnings,
    this.spectrum = const <double>[],
    this.waveform = const <double>[],
    this.pausedWaveform = const <double>[],
  });

  factory TrackState.fromMap(Map<String, dynamic> m) {
    return TrackState(
      id: m['id']?.toString() ?? '',
      index: (m['index'] as num?)?.toInt() ?? 0,
      name: m['name']?.toString() ?? '分轨',
      deviceLabel: m['deviceLabel']?.toString() ?? '',
      category: m['category']?.toString() ?? '',
      streamChannel: m['streamChannel']?.toString() ?? '',
      sampleRate: (m['sampleRate'] as num?)?.toInt() ?? 48000,
      channels: (m['channels'] as num?)?.toInt() ?? 1,
      bitDepth: (m['bitDepth'] as num?)?.toInt() ?? 24,
      container: m['container']?.toString() ?? 'wav',
      bitrateKbps: (m['bitrateKbps'] as num?)?.toInt() ?? 0,
      slotKey: m['slotKey']?.toString() ?? '',
      fileName: m['fileName']?.toString() ?? '',
      levelDb: (m['levelDb'] as num?)?.toDouble() ?? -120,
      peakHoldDb: (m['peakHoldDb'] as num?)?.toDouble() ?? -120,
      frames: (m['frames'] as num?)?.toInt() ?? 0,
      durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      error: nullableText(m['error']),
      warnings: asStringList(m['warnings']),
      spectrum: asDoubleList(m['spectrum']),
      waveform: asDoubleList(m['waveform']),
      pausedWaveform: asDoubleList(m['pausedWaveform']),
    );
  }

  double get level01 => normalizeDb(levelDb);
  double get peak01 => normalizeDb(peakHoldDb);
  String get formatLine => isLossyContainer(container)
      ? '${formatKhz(sampleRate)} · ${channelLabel(channels)} · ${containerLabel(container)} $bitrateKbps kbps'
      : '${formatKhz(sampleRate)} · ${bitDepthLabel(bitDepth)} · ${channelLabel(channels)} · ${containerLabel(container)}';
}

class ActiveRecording {
  final String sessionId;
  final String title;
  final String presetName;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final String container;
  final String recordingMode;
  final int elapsedMs;
  final List<TrackState> tracks;
  final String? fatalError;

  const ActiveRecording({
    required this.sessionId,
    required this.title,
    required this.presetName,
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    required this.container,
    required this.recordingMode,
    required this.elapsedMs,
    required this.tracks,
    this.fatalError,
  });

  factory ActiveRecording.fromResponse(Map<String, dynamic> res) {
    final header = asStringMap(res['session']);
    return ActiveRecording(
      sessionId: header['id']?.toString() ?? '',
      title: header['title']?.toString() ?? '录音',
      presetName: header['presetName']?.toString() ?? '自定义规格',
      sampleRate: (header['sampleRate'] as num?)?.toInt() ?? 48000,
      bitDepth: (header['bitDepth'] as num?)?.toInt() ?? 24,
      channels: (header['channels'] as num?)?.toInt() ?? 1,
      container: header['container']?.toString() ?? 'wav',
      recordingMode: header['recordingMode']?.toString() ?? '多轨并发',
      elapsedMs: 0,
      tracks: asMapList(res['tracks']).map(TrackState.fromMap).toList(),
    );
  }

  factory ActiveRecording.fromTick(Map<String, dynamic> event, {ActiveRecording? previous}) {
    final tracksRaw = asMapList(event['tracks']);
    final tracks = tracksRaw.map(TrackState.fromMap).toList();
    return ActiveRecording(
      sessionId: event['sessionId']?.toString() ?? previous?.sessionId ?? '',
      title: event['title']?.toString() ?? previous?.title ?? '录音',
      presetName: previous?.presetName ?? '自定义规格',
      sampleRate: previous?.sampleRate ?? (tracks.isNotEmpty ? tracks.first.sampleRate : 48000),
      bitDepth: previous?.bitDepth ?? (tracks.isNotEmpty ? tracks.first.bitDepth : 24),
      channels: previous?.channels ?? (tracks.isNotEmpty ? tracks.first.channels : 1),
      container: previous?.container ?? (tracks.isNotEmpty ? tracks.first.container : 'wav'),
      recordingMode: previous?.recordingMode ?? '多轨并发',
      elapsedMs: (event['elapsedMs'] as num?)?.toInt() ?? previous?.elapsedMs ?? 0,
      tracks: tracks.isNotEmpty ? tracks : (previous?.tracks ?? const <TrackState>[]),
      fatalError: event['fatalError']?.toString() ?? previous?.fatalError,
    );
  }

  ActiveRecording copyWith({
    int? elapsedMs,
    String? presetName,
    List<TrackState>? tracks,
    String? fatalError,
  }) {
    return ActiveRecording(
      sessionId: sessionId,
      title: title,
      presetName: presetName ?? this.presetName,
      sampleRate: sampleRate,
      bitDepth: bitDepth,
      channels: channels,
      container: container,
      recordingMode: recordingMode,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      tracks: tracks ?? this.tracks,
      fatalError: fatalError ?? this.fatalError,
    );
  }
}

// ---------------------------------------------------------------------------
// Library / session models
// ---------------------------------------------------------------------------

class SessionSummary {
  final String id;
  final String title;
  final int createdAtMs;
  final int durationMs;
  final String status;
  final String? error;
  final int trackCount;
  final int totalBytes;
  final String presetName;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final String container;
  final bool autoNamed;
  final String folderName;
  final String downloadPath;

  const SessionSummary({
    required this.id,
    required this.title,
    required this.createdAtMs,
    required this.durationMs,
    required this.status,
    required this.error,
    required this.trackCount,
    required this.totalBytes,
    required this.presetName,
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    required this.container,
    this.autoNamed = false,
    this.folderName = '',
    this.downloadPath = '',
  });

  factory SessionSummary.fromMap(Map<String, dynamic> m) {
    return SessionSummary(
      id: m['id']?.toString() ?? '',
      title: m['title']?.toString() ?? '未命名录音',
      createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
      durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      status: m['status']?.toString() ?? 'completed',
      error: nullableText(m['error']),
      trackCount: (m['trackCount'] as num?)?.toInt() ?? 0,
      totalBytes: (m['totalBytes'] as num?)?.toInt() ?? 0,
      presetName: m['presetName']?.toString() ?? '自定义规格',
      sampleRate: (m['sampleRate'] as num?)?.toInt() ?? 48000,
      bitDepth: (m['bitDepth'] as num?)?.toInt() ?? 24,
      channels: (m['channels'] as num?)?.toInt() ?? 1,
      container: m['container']?.toString() ?? 'wav',
      autoNamed: m['autoNamed'] == true,
      folderName: m['folderName']?.toString() ?? '',
      downloadPath: m['downloadPath']?.toString() ?? '',
    );
  }

  String get formatLine =>
      '${formatKhz(sampleRate)} · ${bitDepthLabel(bitDepth)} · ${channelLabel(channels)} · ${containerLabel(container)}';

  bool get isInterrupted => status == 'interrupted' || status == 'recording';
  bool get hasError => status == 'error';
}

class SessionTrack {
  final String id;
  final int index;
  final String name;
  final String fileName;
  final String downloadName;
  final String downloadUri;
  final String downloadPath;
  final String deviceLabel;
  final String category;
  final int streamIndex;
  final String streamChannel;
  final int sampleRate;
  final int channels;
  final int bitDepth;
  final String encoding;
  final String container;
  final String mime;
  final int bitrateKbps;
  final String slotKey;
  final int bytes;
  final int frames;
  final int durationMs;
  final double peakDbfs;
  final String sourceName;
  final String routedDevice;
  final bool routedOk;
  final int startOffsetMs;
  final String status;
  final String? error;
  final List<String> warnings;
  final List<double> waveform;

  const SessionTrack({
    required this.id,
    required this.index,
    required this.name,
    required this.fileName,
    this.downloadName = '',
    this.downloadUri = '',
    this.downloadPath = '',
    required this.deviceLabel,
    required this.category,
    required this.streamIndex,
    required this.streamChannel,
    required this.sampleRate,
    required this.channels,
    required this.bitDepth,
    required this.encoding,
    required this.container,
    required this.mime,
    this.bitrateKbps = 0,
    this.slotKey = '',
    required this.bytes,
    required this.frames,
    required this.durationMs,
    required this.peakDbfs,
    required this.sourceName,
    required this.routedDevice,
    required this.routedOk,
    required this.startOffsetMs,
    required this.status,
    required this.error,
    required this.warnings,
    this.waveform = const <double>[],
  });

  factory SessionTrack.fromMap(Map<String, dynamic> m) {
    return SessionTrack(
      id: m['id']?.toString() ?? '',
      index: (m['index'] as num?)?.toInt() ?? 0,
      name: m['name']?.toString() ?? '分轨',
      fileName: m['fileName']?.toString() ?? '',
      downloadName: m['downloadName']?.toString() ?? '',
      downloadUri: m['downloadUri']?.toString() ?? '',
      downloadPath: m['downloadPath']?.toString() ?? '',
      deviceLabel: m['deviceLabel']?.toString() ?? '',
      category: m['category']?.toString() ?? '',
      streamIndex: (m['streamIndex'] as num?)?.toInt() ?? 0,
      streamChannel: m['streamChannel']?.toString() ?? '',
      sampleRate: (m['sampleRate'] as num?)?.toInt() ?? 48000,
      channels: (m['channels'] as num?)?.toInt() ?? 1,
      bitDepth: (m['bitDepth'] as num?)?.toInt() ?? 24,
      encoding: m['encoding']?.toString() ?? '',
      container: m['container']?.toString() ?? 'wav',
      mime: m['mime']?.toString() ?? '',
      bitrateKbps: (m['bitrateKbps'] as num?)?.toInt() ?? 0,
      slotKey: m['slotKey']?.toString() ?? '',
      bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      frames: (m['frames'] as num?)?.toInt() ?? 0,
      durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      peakDbfs: (m['peakDbfs'] as num?)?.toDouble() ?? -120,
      sourceName: m['sourceName']?.toString() ?? '',
      routedDevice: m['routedDevice']?.toString() ?? '',
      routedOk: m['routedOk'] == true,
      startOffsetMs: (m['startOffsetMs'] as num?)?.toInt() ?? 0,
      status: m['status']?.toString() ?? 'completed',
      error: nullableText(m['error']),
      warnings: asStringList(m['warnings']),
      waveform: asDoubleList(m['waveform']),
    );
  }

  bool get isBuiltin => category == 'builtin';
  bool get isBluetooth => category == 'bluetooth';
  bool get isScreen => category == 'screen';
  bool get isLossy => isLossyContainer(container);
  bool get isSplitChannel => streamChannel == 'L' || streamChannel == 'R';
  String get formatLine => isLossy
      ? '${formatKhz(sampleRate)} · ${channelLabel(channels)} · ${containerLabel(container)} $bitrateKbps kbps'
      : '${formatKhz(sampleRate)} · ${bitDepthLabel(bitDepth)} · ${channelLabel(channels)} · ${containerLabel(container)}';
  String get baseName {
    if (downloadName.isNotEmpty) return downloadName;
    final cut = fileName.lastIndexOf('/');
    return cut >= 0 ? fileName.substring(cut + 1) : fileName;
  }
}

class SessionStreamInfo {
  final int index;
  final String deviceTitle;
  final String category;
  final bool isBluetooth;
  final bool splitStereo;
  final String sourceName;
  final String routedDevice;
  final bool routedOk;
  final int frames;
  final String? error;

  const SessionStreamInfo({
    required this.index,
    required this.deviceTitle,
    required this.category,
    required this.isBluetooth,
    required this.splitStereo,
    required this.sourceName,
    required this.routedDevice,
    required this.routedOk,
    required this.frames,
    this.error,
  });

  factory SessionStreamInfo.fromMap(Map<String, dynamic> m) => SessionStreamInfo(
        index: (m['index'] as num?)?.toInt() ?? 0,
        deviceTitle: m['deviceTitle']?.toString() ?? '',
        category: m['category']?.toString() ?? '',
        isBluetooth: m['isBluetooth'] == true,
        splitStereo: m['splitStereo'] == true,
        sourceName: m['sourceName']?.toString() ?? '',
        routedDevice: m['routedDevice']?.toString() ?? '',
        routedOk: m['routedOk'] == true,
        frames: (m['frames'] as num?)?.toInt() ?? 0,
        error: nullableText(m['error']),
      );
}

class SessionDetail {
  final String id;
  final String title;
  final int createdAtMs;
  final int stoppedAtMs;
  final int durationMs;
  final String status;
  final String? error;
  final String presetName;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final String container;
  final String processingPolicy;
  final String splitPolicy;
  final String deviceModel;
  final String deviceManufacturer;
  final String androidRelease;
  final int sdk;
  final int totalBytes;
  final List<SessionTrack> tracks;
  final List<SessionStreamInfo> streams;
  final String downloadPath;
  final bool autoNamed;

  const SessionDetail({
    required this.id,
    required this.title,
    required this.createdAtMs,
    required this.stoppedAtMs,
    required this.durationMs,
    required this.status,
    required this.error,
    required this.presetName,
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    required this.container,
    required this.processingPolicy,
    required this.splitPolicy,
    required this.deviceModel,
    required this.deviceManufacturer,
    required this.androidRelease,
    required this.sdk,
    required this.totalBytes,
    required this.tracks,
    required this.streams,
    this.downloadPath = '',
    this.autoNamed = false,
  });

  factory SessionDetail.fromMap(Map<String, dynamic> m) {
    final req = asStringMap(m['requestedSpec']);
    final dev = asStringMap(m['device']);
    final tracks = asMapList(m['tracks']).map(SessionTrack.fromMap).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final streams = asMapList(m['streams']).map(SessionStreamInfo.fromMap).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    var total = 0;
    for (final t in tracks) {
      total += t.bytes;
    }
    return SessionDetail(
      id: m['id']?.toString() ?? '',
      title: m['title']?.toString() ?? '未命名录音',
      createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
      stoppedAtMs: (m['stoppedAtMs'] as num?)?.toInt() ?? 0,
      durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      status: m['status']?.toString() ?? 'completed',
      error: nullableText(m['error']),
      presetName: m['presetName']?.toString() ?? '自定义规格',
      sampleRate: (req['sampleRate'] as num?)?.toInt() ?? 48000,
      bitDepth: (req['bitDepth'] as num?)?.toInt() ?? 24,
      channels: (req['channels'] as num?)?.toInt() ?? 1,
      container: req['container']?.toString() ?? 'wav',
      processingPolicy: m['processingPolicy']?.toString() ?? '',
      splitPolicy: m['splitPolicy']?.toString() ?? '',
      deviceModel: dev['model']?.toString() ?? '',
      deviceManufacturer: dev['manufacturer']?.toString() ?? '',
      androidRelease: dev['androidRelease']?.toString() ?? '',
      sdk: (dev['sdk'] as num?)?.toInt() ?? 0,
      totalBytes: total,
      tracks: tracks,
      streams: streams,
      downloadPath: m['downloadPath']?.toString() ?? '',
      autoNamed: m['autoNamed'] == true,
    );
  }

  String get statusLabel {
    switch (status) {
      case 'completed':
        return '已完成';
      case 'error':
        return '异常结束';
      case 'recording':
        return '中断';
      default:
        return status;
    }
  }

  bool get isCompleted => status == 'completed';

  bool get isInterrupted => status == 'interrupted' || status == 'recording';
}

// Preview of tracks before recording starts.
class PlannedTrack {
  final int index;
  final String slotKey;
  final String name;
  final String deviceLabel;
  final String format;
  final String note;
  final String category;
  final String? channel;
  final RecorderSpec spec;
  final bool hasOverride;
  final bool isLossy;

  const PlannedTrack({
    required this.index,
    this.slotKey = '',
    required this.name,
    required this.deviceLabel,
    required this.format,
    required this.note,
    required this.category,
    this.channel,
    required this.spec,
    this.hasOverride = false,
    this.isLossy = false,
  });
}

// Options for exporting a session to other specs/formats (non-destructive copy).
class ExportOptions {
  final String mode; // tracks | mix
  final List<String> trackIds;
  final String container;
  final int sampleRate;
  final int bitDepth;
  final int bitrateKbps;
  final int channels;
  final bool gainEnabled;
  final double gainDb;
  final bool denoiseEnabled;
  final bool lowCutEnabled;
  final double lowCutHz;
  final bool limiterEnabled;

  const ExportOptions({
    this.mode = 'tracks',
    this.trackIds = const <String>[],
    this.container = 'wav',
    this.sampleRate = 48000,
    this.bitDepth = 24,
    this.bitrateKbps = 128,
    this.channels = 1,
    this.gainEnabled = false,
    this.gainDb = 0,
    this.denoiseEnabled = false,
    this.lowCutEnabled = false,
    this.lowCutHz = 80,
    this.limiterEnabled = false,
  });

  bool get isLossy => isLossyContainer(container);

  ExportOptions copyWith({
    String? mode,
    List<String>? trackIds,
    String? container,
    int? sampleRate,
    int? bitDepth,
    int? bitrateKbps,
    int? channels,
    bool? gainEnabled,
    double? gainDb,
    bool? denoiseEnabled,
    bool? lowCutEnabled,
    double? lowCutHz,
    bool? limiterEnabled,
  }) {
    return ExportOptions(
      mode: mode ?? this.mode,
      trackIds: trackIds ?? this.trackIds,
      container: container ?? this.container,
      sampleRate: sampleRate ?? this.sampleRate,
      bitDepth: bitDepth ?? this.bitDepth,
      bitrateKbps: bitrateKbps ?? this.bitrateKbps,
      channels: channels ?? this.channels,
      gainEnabled: gainEnabled ?? this.gainEnabled,
      gainDb: gainDb ?? this.gainDb,
      denoiseEnabled: denoiseEnabled ?? this.denoiseEnabled,
      lowCutEnabled: lowCutEnabled ?? this.lowCutEnabled,
      lowCutHz: lowCutHz ?? this.lowCutHz,
      limiterEnabled: limiterEnabled ?? this.limiterEnabled,
    );
  }

  Map<String, dynamic> toArgs() => <String, dynamic>{
        'mode': mode,
        'trackIds': trackIds,
        'container': container,
        'sampleRate': sampleRate,
        'bitDepth': bitDepth,
        'bitrateKbps': bitrateKbps,
        'channels': channels,
        'effects': <String, dynamic>{
          'gainEnabled': gainEnabled,
          'gainDb': gainDb,
          'denoiseEnabled': denoiseEnabled,
          'lowCutEnabled': lowCutEnabled,
          'lowCutHz': lowCutHz,
          'limiterEnabled': limiterEnabled,
        },
      };
}