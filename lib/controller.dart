import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'bridge.dart';
import 'error_text.dart';
import 'log.dart';
import 'models.dart';
import 'recording_processing.dart';

enum RecorderPhase { idle, preparing, recording, paused, resuming, stopping }

RecorderPhase parseRecorderPhase(String? s) {
  switch (s) {
    case 'preparing':
      return RecorderPhase.preparing;
    case 'recording':
      return RecorderPhase.recording;
    case 'paused':
      return RecorderPhase.paused;
    case 'resuming':
      return RecorderPhase.resuming;
    case 'stopping':
      return RecorderPhase.stopping;
    default:
      return RecorderPhase.idle;
  }
}

class BootstrapData {
  final int sdk;
  final String model;
  final String manufacturer;
  final String androidRelease;
  final bool unprocessedSupported;
  final bool bluetoothScoAvailable;
  final bool flacEncoderAvailable;

  const BootstrapData({
    required this.sdk,
    required this.model,
    required this.manufacturer,
    required this.androidRelease,
    required this.unprocessedSupported,
    required this.bluetoothScoAvailable,
    required this.flacEncoderAvailable,
  });

  static const BootstrapData empty = BootstrapData(
    sdk: 0,
    model: '',
    manufacturer: '',
    androidRelease: '',
    unprocessedSupported: false,
    bluetoothScoAvailable: false,
    flacEncoderAvailable: true,
  );

  factory BootstrapData.fromMap(Map<String, dynamic> m) {
    return BootstrapData(
      sdk: (m['sdk'] as num?)?.toInt() ?? 0,
      model: m['model']?.toString() ?? '',
      manufacturer: m['manufacturer']?.toString() ?? '',
      androidRelease: m['androidRelease']?.toString() ?? '',
      unprocessedSupported: m['unprocessedSupported'] == true,
      bluetoothScoAvailable: m['bluetoothScoAvailable'] == true,
      flacEncoderAvailable: m['flacEncoderAvailable'] != false,
    );
  }

  String get deviceLine {
    final parts = [manufacturer, model].where((e) => e.isNotEmpty).join(' ');
    if (androidRelease.isEmpty) return parts;
    return '$parts · Android $androidRelease';
  }
}

class RecorderController extends ChangeNotifier {
  final RecorderBridge _bridge = RecorderBridge();
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _pollTimer;
  bool _deviceRefreshInFlight = false;
  bool _sessionsRefreshInFlight = false;
  bool _initStarted = false;
  SessionSummary? _lastSavedHandled;
  int _lastSavedAt = 0;

  final StreamController<SessionSummary> _savedController = StreamController<SessionSummary>.broadcast();
  Stream<SessionSummary> get savedStream => _savedController.stream;

  bool initialized = false;
  String? initError;
  Map<String, dynamic> permissions = <String, dynamic>{};
  bool micGranted = false;
  bool bluetoothGranted = true;
  bool notificationsGranted = true;
  BootstrapData info = BootstrapData.empty;

  List<InputDevice> devices = <InputDevice>[];
  final Map<String, InputDevice> _deviceByKey = <String, InputDevice>{};
  String _deviceSignature = '';

  RecorderSpec spec = RecorderSpec.presets.first;
  String? selectedPresetId = 'studio24';
  RecorderSpec customSpec = RecorderSpec.fallbackCustom;
  Set<String> selectedKeys = <String>{};

  // Per-track recording specifications (keyed by slotKey from PlannedTrack).
  final Map<String, RecorderSpec> trackOverrides = <String, RecorderSpec>{};

  // Optional features.
  bool monitorEnabled = false;
  bool screenAudioEnabled = false;
  bool screenCaptureGranted = false;
  bool screenCaptureSupported = true;

  // 0.2.3 录音台实时处理链（全局默认 + 按音轨 slotKey 覆盖）
  RecordingProcessingConfig processing = const RecordingProcessingConfig();
  final Map<String, RecordingProcessingConfig> trackProcessing = <String, RecordingProcessingConfig>{};

  RecordingProcessingConfig processingFor(String? slotKey) {
    if (slotKey != null && trackProcessing.containsKey(slotKey)) return trackProcessing[slotKey]!;
    return processing;
  }

  void setProcessing(RecordingProcessingConfig cfg) {
    processing = cfg;
    notifyListeners();
  }

  void setTrackProcessing(String slotKey, RecordingProcessingConfig cfg) {
    trackProcessing[slotKey] = cfg;
    notifyListeners();
  }

  void clearTrackProcessing(String slotKey) {
    trackProcessing.remove(slotKey);
    notifyListeners();
  }

  /// 环境检测（只测当前选择的设备；不写文件）。调用方必须处理返回结果。
  Future<EnvProbeResult> runEnvProbe({bool clapTest = true}) async {
    final res = await _bridge.startEnvProbe(<String, dynamic>{
      'deviceKeys': selectedKeys.toList(),
      'clapTest': clapTest,
      'maxSec': 11,
    });
    return EnvProbeResult.fromMap(res);
  }

  Future<void> stopEnvProbe() async {
    try { await _bridge.stopEnvProbe(); } catch (_) {}
  }

  /// 把环境检测的某个模块建议写入指定音轨（slotKey 为空则写全局配置）。
  RecordingProcessingConfig applyEnvSuggestion(EnvSuggestion s, RecordingProcessingConfig base) {
    final m = s.raw;
    double d(String k, double def) => m[k] is num ? (m[k] as num).toDouble() : def;
    switch (s.key) {
      case 'denoise':
        return base.copyWith(
          totalEnabled: true,
          denoiseEnabled: m['available'] == true,
          denoiseLevel: (m['level'] is num ? (m['level'] as num).toInt() : 1).clamp(1, 3),
          noiseFloorDb: m['noiseFloorDb'] is num ? (m['noiseFloorDb'] as num).toDouble() : base.noiseFloorDb,
        );
      case 'gain':
        if (m['adcClipped'] == true) {
          return base.copyWith(gainEnabled: false, gainDb: 0.0);
        }
        return base.copyWith(
          totalEnabled: true,
          gainEnabled: m['available'] == true,
          gainDb: d('gainDb', 0.0).clamp(-24.0, 36.0),
        );
      case 'eq':
        final on = m['available'] == true && m['enabled'] == true;
        return base.copyWith(
          totalEnabled: true,
          eqEnabled: on,
          eqHighpassHz: d('highpassHz', 80.0).clamp(20.0, 400.0),
          eqLowShelfDb: d('lowShelfDb', 0.0).clamp(-12.0, 12.0),
          eqHighShelfHz: d('highShelfHz', 6000.0).clamp(2000.0, 12000.0),
          eqHighShelfDb: d('highShelfDb', 0.0).clamp(-12.0, 12.0),
        );
      case 'reverb':
        final on = m['available'] == true && m['enabled'] == true;
        return base.copyWith(
          totalEnabled: true,
          reverbEnabled: on,
          reverbMix: d('mix', 0.0).clamp(0.0, 0.8),
          reverbDecayMs: d('decayMs', 800.0).clamp(100.0, 3000.0),
          reverbPredelayMs: d('predelayMs', 15.0).clamp(0.0, 80.0),
          reverbSize: d('size', 0.5).clamp(0.1, 1.0),
        );
      default:
        return base;
    }
  }

  RecordingProcessingConfig applyAllEnvSuggestions(EnvProbeResult r, RecordingProcessingConfig base) {
    var cfg = base;
    for (final key in const ['denoise', 'gain', 'eq', 'reverb']) {
      final s = r.suggestions[key];
      if (s != null) cfg = applyEnvSuggestion(s, cfg);
    }
    return cfg;
  }

  // Pause + overwrite-resume position (ms) and its upper bound.
  int overwriteMs = 0;
  int overwriteMaxMs = 0;
  bool _overwriteDirty = false;

  // Teleprompter settings (optional overlay, can also be previewed while idle).
  bool prompterEnabled = false;
  String prompterText = '';
  double prompterSpeed = 1.4; // relative speed factor for auto-scroll
  double prompterFontSize = 30; // logical pixels
  bool prompterPreviewing = false;
  bool prompterRunning = false;

  List<SessionSummary> sessions = <SessionSummary>[];
  RecorderPhase phase = RecorderPhase.idle;
  ActiveRecording? active;
  String? errorMessage;
  String? deviceNotice;

  bool get isIdle => phase == RecorderPhase.idle;
  bool get isActive =>
      phase == RecorderPhase.recording ||
      phase == RecorderPhase.paused ||
      phase == RecorderPhase.resuming ||
      phase == RecorderPhase.stopping;

  // -------------------------------------------------------------------------
  // Init and lifecycle
  // -------------------------------------------------------------------------

  Future<void> init() async {
    if (_initStarted) return;
    _initStarted = true;
    _eventSub = _bridge.events().listen(_onEvent, onError: (_) {});
    try {
      permissions = await _bridge.getPermissions();
      _applyPermissions();
      if (!micGranted) {
        final p = await _bridge.requestPermissions();
        if (p['error'] == null && p.isNotEmpty) {
          permissions = p;
          _applyPermissions();
        }
      }
      await _loadBootstrap();
    } catch (e) {
      initError = friendlyError(e, fallback: '初始化失败');
      errorMessage = initError;
    }
    initialized = true;
    notifyListeners();
    _startPolling();
  }

  Future<void> _loadBootstrap() async {
    final res = await _bridge.bootstrap();
    if (res['ok'] != true) {
      errorMessage = res['error']?.toString() ?? '读取设备信息失败';
      return;
    }
    info = BootstrapData.fromMap(res);
    screenCaptureSupported = info.sdk == 0 || info.sdk >= 29;
    devices = asMapList(res['devices']).map(InputDevice.fromMap).toList();
    _rebuildDeviceIndex();
    _deviceSignature = _signatureOf(devices);
    sessions = asMapList(res['sessions']).map(SessionSummary.fromMap).toList();
    final st = res['state']?.toString() ?? 'idle';
    phase = parseRecorderPhase(st);
    if (res['active'] is Map) {
      active = ActiveRecording.fromTick(asStringMap(res['active']));
    } else if (phase == RecorderPhase.idle) {
      active = null;
    }
    _ensureSelection();
  }

  Future<void> refreshBootstrap() async {
    try {
      await _loadBootstrap();
      errorMessage = null;
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '刷新失败');
    }
    notifyListeners();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2600), (_) {
      if (initialized && phase == RecorderPhase.idle) {
        refreshDevices(silent: true);
      }
    });
  }

  void _applyPermissions() {
    micGranted = permissions['microphone'] == true;
    bluetoothGranted = permissions['bluetooth'] != false;
    notificationsGranted = permissions['notifications'] != false;
  }

  Future<void> requestPermissions() async {
    try {
      final p = await _bridge.requestPermissions();
      if (p['error'] == null && p.isNotEmpty) {
        permissions = p;
        _applyPermissions();
        await refreshBootstrap();
      } else if (p['message'] != null) {
        errorMessage = p['message'].toString();
        notifyListeners();
      }
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '请求权限失败');
      notifyListeners();
    }
  }

  Future<void> openAppSettings() async {
    try {
      await _bridge.openAppSettings();
    } catch (e) {
      AppLog.w('打开系统设置', e);
    }
  }

  Future<void> _handleResumed() async {
    try {
      final p = await _bridge.getPermissions();
      final changed = p['microphone'] != permissions['microphone'] ||
          p['bluetooth'] != permissions['bluetooth'] ||
          p['notifications'] != permissions['notifications'];
      if (p['microphone'] != null) {
        permissions = p;
        _applyPermissions();
      }
      if (changed) notifyListeners();
      if (phase == RecorderPhase.idle) {
        await refreshDevices(silent: true);
        await refreshSessions();
      }
    } catch (e) {
      AppLog.w('恢复后刷新设备/会话', e);
    }
  }

  // -------------------------------------------------------------------------
  // Device selection
  // -------------------------------------------------------------------------

  void _rebuildDeviceIndex() {
    _deviceByKey
      ..clear()
      ..addEntries(devices.map((d) => MapEntry<String, InputDevice>(d.key, d)));
  }

  String _signatureOf(List<InputDevice> list) {
    return list
        .map((d) => '${d.key}|${d.sampleRates.join(",")}|${d.bitDepths.join(",")}|${d.maxChannels}|${d.address}')
        .join(';');
  }

  Iterable<InputDevice> get selectedDevices =>
      selectedKeys.map((k) => _deviceByKey[k]).whereType<InputDevice>();

  List<InputDevice> get _selectedBuiltins {
    final list = selectedDevices.where((d) => d.isBuiltin).toList();
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final r = a.value.builtinRank.compareTo(b.value.builtinRank);
        return r != 0 ? r : a.key.compareTo(b.key);
      });
    return indexed.map((e) => e.value).toList();
  }

  void _ensureSelection() {
    final avail = _deviceByKey.keys.toSet();
    selectedKeys.removeWhere((k) => !avail.contains(k));
    if (selectedKeys.isEmpty && phase == RecorderPhase.idle) {
      _defaultSelect();
    }
  }

  void _defaultSelect() {
    final builtins = devices.where((d) => d.isBuiltin).toList()
      ..sort((a, b) {
        final r = a.builtinRank.compareTo(b.builtinRank);
        return r != 0 ? r : a.id.compareTo(b.id);
      });
    if (builtins.length >= 2) {
      selectedKeys = <String>{builtins[0].key, builtins[1].key};
    } else if (builtins.length == 1) {
      selectedKeys = <String>{builtins.first.key};
    } else if (devices.isNotEmpty) {
      selectedKeys = <String>{devices.first.key};
    }
  }

  Future<void> refreshDevices({bool silent = false}) async {
    if (_deviceRefreshInFlight) return;
    if (phase != RecorderPhase.idle) return;
    _deviceRefreshInFlight = true;
    try {
      final res = await _bridge.getDevices();
      if (res['ok'] != true) return;
      final fresh = asMapList(res['devices']).map(InputDevice.fromMap).toList();
      final signature = _signatureOf(fresh);
      if (signature == _deviceSignature) return;
      final oldKeys = devices.map((d) => d.key).toSet();
      final removed = selectedKeys.where((k) => !fresh.any((d) => d.key == k)).toList();
      final added = fresh.where((d) => !oldKeys.contains(d.key)).toList();
      devices = fresh;
      _rebuildDeviceIndex();
      _deviceSignature = signature;
      selectedKeys.removeAll(removed);
      if (selectedKeys.isEmpty) _defaultSelect();
      if (removed.isNotEmpty) {
        deviceNotice = '${removed.length} 个输入设备已断开，已自动取消选择';
      } else if (added.isNotEmpty) {
        deviceNotice = '发现新输入设备：${added.map((e) => e.name).join('、')}';
      }
      notifyListeners();
    } catch (_) {
      // Polling failures are silent; explicit refresh shows no modal either.
    } finally {
      _deviceRefreshInFlight = false;
    }
  }

  void toggleDevice(String key) {
    if (phase != RecorderPhase.idle) return;
    if (selectedKeys.contains(key)) {
      selectedKeys.remove(key);
      deviceNotice = null;
      errorMessage = null;
      notifyListeners();
      return;
    }
    final dev = _deviceByKey[key];
    if (dev == null) return;
    if (dev.isBuiltin) {
      final count = selectedDevices.where((d) => d.isBuiltin).length;
      if (count >= 2) {
        deviceNotice = '最多同时选择 2 条内置麦克风轨道';
        notifyListeners();
        return;
      }
    }
    if (dev.isBluetooth) {
      final count = selectedDevices.where((d) => d.isBluetooth).length;
      if (count >= 1) {
        deviceNotice = '同时仅支持 1 个蓝牙耳麦（系统 SCO 限制）';
        notifyListeners();
        return;
      }
    }
    selectedKeys.add(key);
    deviceNotice = null;
    errorMessage = null;
    notifyListeners();
  }

  void clearError() {
    if (errorMessage == null) return;
    errorMessage = null;
    notifyListeners();
  }

  void clearDeviceNotice() {
    if (deviceNotice == null) return;
    deviceNotice = null;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Spec selection
  // -------------------------------------------------------------------------

  void applySpec(RecorderSpec s, {String? presetId}) {
    if (phase != RecorderPhase.idle) return;
    spec = s.normalized();
    selectedPresetId = presetId;
    errorMessage = null;
    notifyListeners();
  }

  void applyCustomSpec(RecorderSpec c) {
    customSpec = c.normalized().copyWith(
      id: 'custom',
      name: '自定义规格',
      tag: '自定义',
      desc: '自行设定采样率、位深、声道、格式与码率',
      isCustom: true,
    );
    applySpec(customSpec, presetId: null);
  }

  // -------------------------------------------------------------------------
  // Per-track spec overrides
  // -------------------------------------------------------------------------

  RecorderSpec effectiveSpecForSlot(String slotKey) => trackOverrides[slotKey] ?? spec;

  void setTrackOverride(String slotKey, RecorderSpec override) {
    if (phase != RecorderPhase.idle) return;
    var o = override.normalized().copyWith(
      id: 'track-$slotKey',
      name: '轨道独立规格',
      desc: '该音轨单独使用的录制规格与格式',
      tag: '独立',
      isCustom: true,
    );
    if (slotKey.startsWith('screen|')) {
      o = o.copyWith(sampleRate: 48000, bitDepth: 16, channels: 2);
    }
    trackOverrides[slotKey] = o;
    errorMessage = null;
    notifyListeners();
  }

  void clearTrackOverride(String slotKey) {
    if (phase != RecorderPhase.idle) return;
    if (trackOverrides.remove(slotKey) != null) {
      errorMessage = null;
      notifyListeners();
    }
  }

  void clearAllTrackOverrides() {
    if (phase != RecorderPhase.idle || trackOverrides.isEmpty) return;
    trackOverrides.clear();
    notifyListeners();
  }

  Map<String, dynamic> _trackSpecsArgs() {
    final out = <String, dynamic>{};
    trackOverrides.forEach((slot, s) {
      final n = s.normalized();
      out[slot] = <String, dynamic>{
        'sampleRate': n.sampleRate,
        'bitDepth': n.bitDepth,
        'channels': n.channels,
        'container': n.container,
        'bitrateKbps': n.bitrateKbps,
      };
    });
    return out;
  }

  // -------------------------------------------------------------------------
  // Feature toggles: ear monitor, screen audio, teleprompter, overwrite
  // -------------------------------------------------------------------------

  Future<void> setMonitorEnabled(bool enabled) async {
    monitorEnabled = enabled;
    notifyListeners();
    try {
      final res = await _bridge.setMonitor(enabled);
      if (res['ok'] == true) {
        monitorEnabled = res['enabled'] == true;
      } else {
        monitorEnabled = false;
        errorMessage = res['error']?.toString() ?? '切换耳返失败';
      }
    } catch (e) {
      monitorEnabled = false;
      errorMessage = friendlyError(e, fallback: '切换耳返失败');
    }
    notifyListeners();
  }

  Future<void> toggleScreenAudio() async {
    if (phase != RecorderPhase.idle) return;
    if (screenAudioEnabled) {
      screenAudioEnabled = false;
      screenCaptureGranted = false;
      try {
        await _bridge.releaseScreenCapture();
      } catch (_) {}
      notifyListeners();
      return;
    }
    if (!screenCaptureSupported) {
      errorMessage = '屏幕音频内录需要 Android 10 及以上系统';
      notifyListeners();
      return;
    }
    // AudioPlaybackCapture (and the foreground capture service) still requires
    // the RECORD_AUDIO runtime permission on Android, even when only screen audio is used.
    if (!micGranted) {
      try {
        await requestPermissions();
      } catch (_) {}
      if (!micGranted) {
        errorMessage = '屏幕音频内录需要先授予麦克风权限（Android 要求内录应用具备录音权限）';
        screenAudioEnabled = false;
        screenCaptureGranted = false;
        notifyListeners();
        return;
      }
    }
    try {
      final res = await _bridge.requestScreenCapture();
      if (res['ok'] == true) {
        screenAudioEnabled = true;
        screenCaptureGranted = true;
        errorMessage = null;
      } else {
        screenAudioEnabled = false;
        screenCaptureGranted = false;
        errorMessage = res['error']?.toString() ?? '未获得屏幕音频录制授权';
      }
    } catch (e) {
      screenAudioEnabled = false;
      screenCaptureGranted = false;
      errorMessage = friendlyError(e, fallback: '请求屏幕音频授权失败');
    }
    notifyListeners();
  }

  void setOverwriteMs(int ms) {
    if (phase != RecorderPhase.paused) return;
    overwriteMs = ms.clamp(0, overwriteMaxMs).toInt();
    _overwriteDirty = true;
    notifyListeners();
  }

  void resetOverwriteToEnd() {
    if (phase != RecorderPhase.paused) return;
    overwriteMs = overwriteMaxMs;
    _overwriteDirty = false;
    notifyListeners();
  }

  void setPrompterEnabled(bool enabled) {
    prompterEnabled = enabled;
    if (!enabled) {
      prompterPreviewing = false;
      prompterRunning = false;
    }
    notifyListeners();
  }

  void setPrompterText(String text) {
    prompterText = text;
    notifyListeners();
  }

  void setPrompterSpeed(double speed) {
    prompterSpeed = speed.clamp(0.2, 5.0).toDouble();
    notifyListeners();
  }

  void setPrompterFontSize(double size) {
    prompterFontSize = size.clamp(16.0, 72.0).toDouble();
    notifyListeners();
  }

  void setPrompterPreviewing(bool v) {
    prompterPreviewing = v;
    if (!v) prompterRunning = false;
    notifyListeners();
  }

  void setPrompterRunning(bool v) {
    prompterRunning = v;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Compatibility / planned tracks
  // -------------------------------------------------------------------------

int _negotiateRate(InputDevice d, int requested) {
      final rates = d.sampleRates;
      if (rates.isEmpty || rates.contains(requested)) return requested;
      final lower = rates.where((r) => r <= requested).toList();
      if (lower.isNotEmpty) return lower.reduce((a, b) => a > b ? a : b);
      return rates.reduce((a, b) => a < b ? a : b);
    }

    int _negotiateBits(InputDevice d, int requested) {
      const allowed = <int>[16, 24, 32];
      final wanted = allowed.contains(requested)
          ? requested
          : (allowed.where((b) => b <= requested).toList().isEmpty
              ? allowed.first
              : allowed.where((b) => b <= requested).reduce((a, b) => a > b ? a : b));
      final supported = d.bitDepths.isEmpty ? allowed : d.bitDepths.where(allowed.contains).toList();
      final pool = supported.isEmpty ? allowed : supported;
      final order = <int>[
        if (pool.contains(wanted)) wanted,
        ...allowed.where((b) => pool.contains(b) && b < wanted).toList().reversed,
        ...allowed.where((b) => pool.contains(b) && b > wanted),
      ];
      return order.isNotEmpty ? order.first : 16;
    }

    bool _supportsStereo(InputDevice d) =>
        d.maxChannels >= 2 && (d.channelCounts.isEmpty || d.channelCounts.contains(2));

    String _builtinLabel(InputDevice d, int index, bool multiple) {
      final a = d.address.toLowerCase();
      if (a.contains('bottom') || a.contains('main')) return '内置主麦';
      if (a.contains('back') || a.contains('rear')) return '内置副麦';
      return multiple ? '内置麦克风 ${index + 1}' : '内置麦克风';
    }

    int _btRateFor(InputDevice d, RecorderSpec req) {
      final rates = d.sampleRates;
      if (req.sampleRate <= 8000 && rates.contains(8000)) return 8000;
      if (rates.contains(16000)) return 16000;
      if (rates.contains(8000)) return 8000;
      if (rates.isNotEmpty) return rates.first;
      return req.sampleRate <= 8000 ? 8000 : 16000;
    }

    String? _adaptedNote({
      required String deviceName,
      required RecorderSpec req,
      required int rate,
      required int capBits,
      required int channels,
    }) {
      final parts = <String>[];
      final wantRate = req.container == 'ogg' ? 48000 : req.sampleRate;
      if (req.container != 'ogg' && rate != req.sampleRate) {
        parts.add('采样率 ${formatKhz(req.sampleRate)} → ${formatKhz(rate)}');
      }
      if (!req.isLossy && req.container != 'flac' && capBits < req.bitDepth) {
        parts.add('位深 ${bitDepthLabel(req.bitDepth)} → ${bitDepthLabel(capBits)}');
      }
      if (req.container == 'flac' && capBits < 16) {
        parts.add('位深 16-bit → ${bitDepthLabel(capBits)}');
      }
      if (req.channels == 2 && channels == 1) {
        parts.add('声道 立体声 → 单声道');
      }
      if (parts.isEmpty) return null;
      final tail = req.isLossy ? '（按设备实际能力采集后编码为 ${containerLabel(req.container)}）' : '（不重采样）';
      if (req.container == 'ogg' && wantRate == 48000 && parts.length == 1 && parts.first.startsWith('声道')) {
        return '$deviceName 低于所选规格，已自动适配：${parts.join('；')}$tail';
      }
      return '$deviceName 低于所选规格，已自动适配：${parts.join('；')}$tail';
    }

    RecorderSpec _reqForSlot(String slotKey) => trackOverrides[slotKey] ?? spec;

    String _plannedFormat(RecorderSpec r, {required int rate, required int capBits, required int channels}) {
      if (r.isLossy) {
        final outRate = r.container == 'ogg' ? 48000 : rate;
        return '${formatKhz(outRate)} · ${channelLabel(channels)} · ${containerLabel(r.container)} ${r.bitrateKbps} kbps';
      }
      final bits = r.container == 'flac' ? math.min(16, capBits) : math.min(r.bitDepth, capBits);
      return '${formatKhz(rate)} · ${bitDepthLabel(bits)} · ${channelLabel(channels)} · ${containerLabel(r.container)}';
    }

    /// Device capability shortfalls (lower sample rate / bit depth / channels) never block
    /// recording: the native engine negotiates down to what the device declares and records at
    /// that actual format. Only structural contradictions are reported here.
    String? get compatibilityWarning {
      if (spec.container == 'flac' && spec.bitDepth != 16) {
        return 'FLAC 无损压缩仅支持 16-bit PCM，请改用 16-bit 或选择 WAV / RAW PCM。';
      }
      if (spec.container == 'wav' && spec.bitDepth == 32) {
        return 'WAV 仅支持 16/24-bit；32-bit 请选择 RAW PCM。';
      }
      if (spec.container == 'ogg' && spec.sampleRate != 48000) {
        return 'Opus (.ogg) 固定以 48 kHz 采样，请选择 48 kHz。';
      }
      if ((spec.container == 'm4a' || spec.container == 'aac') && !RecorderSpec.aacRates.contains(spec.sampleRate)) {
        return 'AAC 采样率需为 ${RecorderSpec.aacRates.map(formatKhzNum).join(' / ')} kHz 之一。';
      }
      if (spec.container == 'mp3' && !RecorderSpec.mp3Rates.contains(spec.sampleRate)) {
        return 'MP3 采样率需为 ${RecorderSpec.mp3Rates.map(formatKhzNum).join(' / ')} kHz 之一。';
      }
      if (isLossyContainer(spec.container) && spec.bitDepth != 16) {
        return '有损压缩格式固定使用 16-bit 输入编码。';
      }
      if (selectedKeys.isEmpty && !screenAudioEnabled) return '请至少选择 1 个输入设备（麦克风或屏幕声）';
      if (devices.isEmpty && !screenAudioEnabled) return '没有检测到可用的输入设备。请检查麦克风 / 蓝牙权限，或连接外接设备后刷新。';
      final bt = selectedDevices.where((d) => d.isBluetooth).toList();
      if (bt.length > 1) return '同时仅支持 1 个蓝牙耳麦（系统 SCO 限制）';
      if (screenAudioEnabled && !screenCaptureGranted) {
        return '屏幕音频尚未获得系统录制授权，请关闭后重新打开「屏幕音频」开关并在系统弹窗中允许。';
      }
      if (screenAudioEnabled && !screenCaptureSupported) {
        return '屏幕音频内录需要 Android 10 及以上系统。';
      }
      return null;
    }

    List<PlannedTrack> get plannedTracks {
      final out = <PlannedTrack>[];
      final builtins = _selectedBuiltins;
      final bt = selectedDevices.where((d) => d.isBluetooth).toList();
      final ext = selectedDevices.where((d) => d.isUsb || d.isWired).toList();
      var idx = 1;

      void addTrack({
        required String slotKey,
        required String name,
        required String deviceLabel,
        required RecorderSpec req,
        required int rate,
        required int capBits,
        required int channels,
        required String note,
        required String category,
        String? channel,
      }) {
        final effRate = (req.isLossy && req.container == 'ogg') ? 48000 : (req.isLossy ? rate : rate);
        final effBits = req.isLossy ? 16 : math.min(req.container == 'flac' ? 16 : req.bitDepth, capBits);
        final effective = req.normalized().copyWith(
              id: 'planned-$slotKey',
              sampleRate: effRate,
              bitDepth: effBits,
              channels: channels,
              isCustom: true,
            );
        out.add(PlannedTrack(
          index: idx++,
          slotKey: slotKey,
          name: name,
          deviceLabel: deviceLabel,
          format: _plannedFormat(req, rate: rate, capBits: capBits, channels: channels),
          note: note,
          category: category,
          channel: channel,
          spec: effective,
          hasOverride: trackOverrides.containsKey(slotKey),
          isLossy: req.isLossy,
        ));
      }

      if (builtins.isNotEmpty) {
        final p = builtins.first;
        if (builtins.length >= 2) {
          final s = builtins[1];
          if (_supportsStereo(p)) {
            final slotA = '${p.key}|L';
            final slotB = '${s.key}|R';
            final rA = _reqForSlot(slotA);
            final rB = _reqForSlot(slotB);
            final rate = _negotiateRate(p, math.min(rA.sampleRate, rB.sampleRate));
            final capBits = _negotiateBits(p, math.max(rA.bitDepth, rB.bitDepth));
            final first = _builtinLabel(p, 0, true);
            final second = _builtinLabel(s, 1, true);
            final noteA = _adaptedNote(deviceName: p.name, req: rA, rate: rate, capBits: capBits, channels: 1) ??
                '双麦阵列 L/R 拆分 · 自动适配';
            addTrack(
              slotKey: slotA,
              name: '$first · L',
              deviceLabel: first,
              req: rA,
              rate: rate,
              capBits: capBits,
              channels: 1,
              note: noteA,
              category: 'builtin',
              channel: 'L',
            );
            final noteB = _adaptedNote(deviceName: s.name, req: rB, rate: rate, capBits: capBits, channels: 1) ??
                '双麦阵列 R 声道拆分 · 自动适配';
            addTrack(
              slotKey: slotB,
              name: '$second · R',
              deviceLabel: second,
              req: rB,
              rate: rate,
              capBits: capBits,
              channels: 1,
              note: noteB,
              category: 'builtin',
              channel: 'R',
            );
          } else {
            for (var i = 0; i < builtins.length; i++) {
              final d = builtins[i];
              final slot = '${d.key}|';
              final req = _reqForSlot(slot);
              final rate = _negotiateRate(d, req.sampleRate);
              final capBits = _negotiateBits(d, req.bitDepth);
              final note = _adaptedNote(deviceName: d.name, req: req, rate: rate, capBits: capBits, channels: 1) ??
                  '独立单声道采集 · 自动适配';
              addTrack(
                slotKey: slot,
                name: _builtinLabel(d, i, true),
                deviceLabel: _builtinLabel(d, i, true),
                req: req,
                rate: rate,
                capBits: capBits,
                channels: 1,
                note: note,
                category: 'builtin',
              );
            }
          }
        } else {
          final d = p;
          final slot = '${d.key}|';
          final req = _reqForSlot(slot);
          final rate = _negotiateRate(d, req.sampleRate);
          final capBits = _negotiateBits(d, req.bitDepth);
          final ch = req.channels == 2 && _supportsStereo(d) ? 2 : 1;
          final note = _adaptedNote(deviceName: d.name, req: req, rate: rate, capBits: capBits, channels: ch) ??
              '内置麦克风直采';
          addTrack(
            slotKey: slot,
            name: _builtinLabel(d, 0, false),
            deviceLabel: _builtinLabel(d, 0, false),
            req: req,
            rate: rate,
            capBits: capBits,
            channels: ch,
            note: note,
            category: 'builtin',
          );
        }
      }
      for (final d in bt) {
        final slot = '${d.key}|';
        final req = _reqForSlot(slot);
        final rate = _btRateFor(d, req);
        addTrack(
          slotKey: slot,
          name: d.name,
          deviceLabel: '蓝牙耳麦',
          req: req,
          rate: rate,
          capBits: 16,
          channels: 1,
          note: 'SCO 协议限制 16-bit 单声道 · 自动适配（${containerLabel(req.container)}${req.isLossy ? ' ${req.bitrateKbps} kbps' : ''}）',
          category: 'bluetooth',
        );
      }
      final extCounts = <String, int>{};
      for (final d in ext) {
        final baseLabel = d.shortName;
        final count = (extCounts[baseLabel] ?? 0) + 1;
        extCounts[baseLabel] = count;
        final label = count > 1 ? '$baseLabel $count' : baseLabel;
        if (_supportsStereo(d)) {
          final slotL = '${d.key}|L';
          final slotR = '${d.key}|R';
          final rL = _reqForSlot(slotL);
          final rR = _reqForSlot(slotR);
          final rate = _negotiateRate(d, math.min(rL.sampleRate, rR.sampleRate));
          final capBits = _negotiateBits(d, math.max(rL.bitDepth, rR.bitDepth));
          final noteL = _adaptedNote(deviceName: d.name, req: rL, rate: rate, capBits: capBits, channels: 1) ??
              '外接 ${d.maxChannels >= 2 ? '2' : d.maxChannels} 路输入 · 独立拆分';
          final noteR = _adaptedNote(deviceName: d.name, req: rR, rate: rate, capBits: capBits, channels: 1) ??
              '外接 ${d.maxChannels >= 2 ? '2' : d.maxChannels} 路输入 · 独立拆分';
          addTrack(
            slotKey: slotL,
            name: '$label · 输入 1',
            deviceLabel: label,
            req: rL,
            rate: rate,
            capBits: capBits,
            channels: 1,
            note: '$noteL（L）',
            category: d.category,
            channel: 'L',
          );
          addTrack(
            slotKey: slotR,
            name: '$label · 输入 2',
            deviceLabel: label,
            req: rR,
            rate: rate,
            capBits: capBits,
            channels: 1,
            note: '$noteR（R）',
            category: d.category,
            channel: 'R',
          );
        } else {
          final slot = '${d.key}|';
          final req = _reqForSlot(slot);
          final rate = _negotiateRate(d, req.sampleRate);
          final capBits = _negotiateBits(d, req.bitDepth);
          final adapted = _adaptedNote(deviceName: d.name, req: req, rate: rate, capBits: capBits, channels: 1);
          addTrack(
            slotKey: slot,
            name: '$label · 输入',
            deviceLabel: label,
            req: req,
            rate: rate,
            capBits: capBits,
            channels: 1,
            note: adapted ?? (d.isUsb ? 'USB-C 外接音频输入' : '有线耳麦输入'),
            category: d.category,
          );
        }
      }
      if (screenAudioEnabled && screenCaptureSupported) {
        const slot = 'screen|';
        final req = _reqForSlot(slot);
        addTrack(
          slotKey: slot,
          name: '屏幕音频',
          deviceLabel: '屏幕音频',
          req: req,
          rate: 48000,
          capBits: 16,
          channels: 2,
          note: screenCaptureGranted
              ? '系统屏幕内录 · MediaProjection 采集，48 kHz 立体声，可单独设置保存格式；受 DRM 保护的内容可能静音'
              : '系统屏幕内录 · 开启后需在系统弹窗中授权（Android 10+）',
          category: 'screen',
        );
      }
      return out;
    }

    /// Mirrors the native rule: only existing auto-named recordings matching 录音-N- are
    /// counted; deleted or manually renamed ones do not participate.
    String get nextTitlePreview {
      var maxNum = 0;
      final re = RegExp(r'^录音-(\d+)-');
      for (final s in sessions) {
        if (!s.autoNamed) continue;
        final m = re.firstMatch(s.title);
        final n = m == null ? null : int.tryParse(m.group(1) ?? '');
        if (n != null && n > maxNum) maxNum = n;
      }
      final labels = <String>[];
      void addLabel(String label) {
        if (label.isNotEmpty && !labels.contains(label)) labels.add(label);
      }

      final builtins = _selectedBuiltins;
      for (var i = 0; i < builtins.length; i++) {
        addLabel(_builtinLabel(builtins[i], i, builtins.length > 1));
      }
      final bt = selectedDevices.where((d) => d.isBluetooth).toList();
      if (bt.length == 1) addLabel('蓝牙耳麦');
      final ext = selectedDevices.where((d) => d.isUsb || d.isWired).toList();
      final counts = <String, int>{};
      for (final d in ext) {
        final base = d.shortName;
        final count = (counts[base] ?? 0) + 1;
        counts[base] = count;
        addLabel(count > 1 ? '$base $count' : base);
      }
      if (screenAudioEnabled && screenCaptureGranted) addLabel('屏幕音频');
      final dev = labels.isEmpty ? '设备' : labels.join('+');
      return '录音-${maxNum + 1}-$dev';
    }

  // -------------------------------------------------------------------------
  // Transport controls
  // -------------------------------------------------------------------------

  /// 构造启动录音的原生参数（与 [startRecording] 共用，预检也用同一套规格）。
  Map<String, dynamic> buildStartArgs() => <String, dynamic>{
        ...spec.toArgs(),
        'deviceKeys': selectedKeys.toList(),
        'monitor': monitorEnabled,
        'screenAudio': screenAudioEnabled && screenCaptureGranted,
        'trackSpecs': _trackSpecsArgs(),
        'processing': processing.toNativeMap(),
        'trackProcessing': trackProcessing.map((k, v) => MapEntry<String, dynamic>(k, v.toNativeMap())),
      };

  /// 多设备独立采集预检结果（最近一次）。
  Map<String, dynamic>? lastProbe;
  bool probing = false;

  /// 是否为「需要独立预检的多设备组合」：选中的硬件输入（不含屏幕内录、蓝牙 SCO）≥ 2 台。
  bool get needsIndependenceProbe =>
      selectedDevices.where((d) => !d.isBluetooth && d.category != 'screen').length >= 2;

  /// 预检当前多设备能否各自独立采集：
  /// 返回 null 表示无需预检（单设备或正在录音）；否则返回原生探测结果
  /// `{ok, independent, reason, primaryKey, primaryTitle, results:[{key,title,ok,routed,routedOk,error,rate,bits}]}`。
  Future<Map<String, dynamic>?> probeMultiDevice() async {
    if (phase != RecorderPhase.idle || !needsIndependenceProbe) return null;
    probing = true;
    notifyListeners();
    try {
      final res = await _bridge.probeInputs(buildStartArgs());
      lastProbe = res;
      return res;
    } catch (e) {
      final fallback = <String, dynamic>{
        'ok': false,
        'independent': false,
        'error': friendlyError(e, fallback: '设备预检失败'),
        'reason': friendlyError(e, fallback: '设备预检失败'),
      };
      lastProbe = fallback;
      return fallback;
    } finally {
      probing = false;
      notifyListeners();
    }
  }

  /// 用户同意「改为一个设备采集、不当作多设备」：只保留预检推荐（或当前第一台）设备。
  void mergeToSingleDevice({String? primaryKey}) {
    final key = primaryKey ?? lastProbe?['primaryKey']?.toString();
    final target = (key != null && selectedKeys.contains(key)) ? key : (selectedKeys.isEmpty ? null : selectedKeys.first);
    if (target == null) return;
    selectedKeys = <String>{target};
    final name = _deviceByKey[target]?.name ?? target;
    deviceNotice = '已改为单设备采集：$name（不再作为多设备同时采集）';
    errorMessage = null;
    notifyListeners();
  }

  Future<void> startRecording() async {
    if (phase != RecorderPhase.idle) return;
    if (!micGranted) {
      errorMessage = '尚未授予麦克风权限，请先授权后再开始录音。';
      notifyListeners();
      return;
    }
    final warning = compatibilityWarning;
    if (warning != null) {
      errorMessage = warning;
      notifyListeners();
      return;
    }
    errorMessage = null;
    phase = RecorderPhase.preparing;
    notifyListeners();
    final args = buildStartArgs();
    try {
      final res = await _bridge.startRecording(args);
      if (res['ok'] == true) {
        final rec = ActiveRecording.fromResponse(res);
        if (active == null || active!.sessionId != rec.sessionId) {
          active = rec;
        } else {
          active = active!.copyWith(presetName: rec.presetName, tracks: active!.tracks.isEmpty ? rec.tracks : active!.tracks);
        }
        if (phase == RecorderPhase.preparing) phase = RecorderPhase.recording;
        overwriteMs = 0;
        overwriteMaxMs = 0;
        _overwriteDirty = false;
        errorMessage = null;
      } else {
        errorMessage = res['error']?.toString() ?? '启动录音失败';
        if (phase == RecorderPhase.preparing) phase = RecorderPhase.idle;
        active = null;
      }
      notifyListeners();
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '启动录音失败');
      if (phase == RecorderPhase.preparing) phase = RecorderPhase.idle;
      active = null;
      notifyListeners();
    }
  }

  Future<void> pauseRecording() async {
    if (phase != RecorderPhase.recording) return;
    try {
      final res = await _bridge.pauseRecording();
      if (res['ok'] == true) {
        if (phase == RecorderPhase.recording) phase = RecorderPhase.paused;
        final elapsed = (res['elapsedMs'] as num?)?.toInt() ?? active?.elapsedMs ?? 0;
        overwriteMaxMs = elapsed;
        overwriteMs = elapsed;
        _overwriteDirty = false;
        errorMessage = null;
      } else {
        errorMessage = res['error']?.toString() ?? '暂停失败';
      }
      notifyListeners();
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '暂停失败');
      notifyListeners();
    }
  }

  Future<void> resumeRecording() async {
    if (phase != RecorderPhase.paused) return;
    final target = overwriteMs.clamp(0, overwriteMaxMs).toInt();
    phase = RecorderPhase.resuming;
    notifyListeners();
    try {
      final res = await _bridge.resumeRecording(overwriteMs: target);
      if (res['ok'] == true) {
        if (phase == RecorderPhase.resuming || phase == RecorderPhase.paused) phase = RecorderPhase.recording;
        _overwriteDirty = false;
        overwriteMaxMs = (res['elapsedMs'] as num?)?.toInt() ?? target;
        overwriteMs = overwriteMaxMs;
        errorMessage = null;
      } else {
        errorMessage = res['error']?.toString() ?? '恢复录音失败';
        if (phase == RecorderPhase.resuming) phase = RecorderPhase.paused;
      }
      notifyListeners();
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '恢复录音失败');
      if (phase == RecorderPhase.resuming) phase = RecorderPhase.paused;
      notifyListeners();
    }
  }

  Future<void> stopRecording() async {
    if (phase != RecorderPhase.recording && phase != RecorderPhase.paused) return;
    phase = RecorderPhase.stopping;
    notifyListeners();
    try {
      final res = await _bridge.stopRecording();
      if (res['ok'] == true) {
        final s = res['session'];
        if (s is Map) {
          _emitSaved(SessionSummary.fromMap(asStringMap(s)));
        }
        if (res['warning'] != null) {
          // Keep as a transient notice, library still contains partial recording.
          deviceNotice = res['warning'].toString();
        }
        active = null;
        screenAudioEnabled = false;
        screenCaptureGranted = false;
        overwriteMs = 0;
        overwriteMaxMs = 0;
        prompterRunning = false;
        if (phase == RecorderPhase.stopping) phase = RecorderPhase.idle;
        await refreshSessions();
        await refreshDevices(silent: true);
      } else {
        errorMessage = res['error']?.toString() ?? '保存失败';
        if (phase == RecorderPhase.stopping) phase = RecorderPhase.idle;
      }
      notifyListeners();
    } catch (e) {
      errorMessage = friendlyError(e, fallback: '保存录音失败');
      if (phase == RecorderPhase.stopping) phase = RecorderPhase.idle;
      active = null;
      notifyListeners();
    }
  }

  // -------------------------------------------------------------------------
  // Events from native engine
  // -------------------------------------------------------------------------

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type']?.toString();
    if (type == 'tick') {
      phase = parseRecorderPhase(e['state']?.toString());
      active = ActiveRecording.fromTick(e, previous: active);
      final elapsed = active?.elapsedMs ?? 0;
      if (phase == RecorderPhase.recording) {
        overwriteMaxMs = elapsed;
        overwriteMs = elapsed;
        _overwriteDirty = false;
      } else if (phase == RecorderPhase.paused) {
        if (overwriteMaxMs <= 0) overwriteMaxMs = elapsed;
        if (!_overwriteDirty) overwriteMs = overwriteMaxMs > 0 ? overwriteMaxMs : elapsed;
        overwriteMs = overwriteMs.clamp(0, overwriteMaxMs).toInt();
      }
      notifyListeners();
      return;
    }
    if (type == 'state') {
      final newPhase = parseRecorderPhase(e['state']?.toString());
      phase = newPhase;
      final err = e['error']?.toString();
      if (err != null && err.isNotEmpty) errorMessage = err;
      if (newPhase == RecorderPhase.idle) {
        active = null;
        notifyListeners();
        refreshSessions();
        refreshDevices(silent: true);
      } else {
        notifyListeners();
      }
      return;
    }
    if (type == 'saved') {
      final s = e['session'];
      if (s is Map) {
        _emitSaved(SessionSummary.fromMap(asStringMap(s)));
      }
      active = null;
      notifyListeners();
      refreshSessions();
      return;
    }
    if (type == 'resumed') {
      _handleResumed();
    }
  }

  void _emitSaved(SessionSummary s) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastSavedHandled != null && _lastSavedHandled!.id == s.id && now - _lastSavedAt < 4000) return;
    _lastSavedHandled = s;
    _lastSavedAt = now;
    if (!_savedController.isClosed) {
      _savedController.add(s);
    }
  }

  // -------------------------------------------------------------------------
  // Library / export / detail
  // -------------------------------------------------------------------------

  Future<void> refreshSessions() async {
    if (_sessionsRefreshInFlight) return;
    _sessionsRefreshInFlight = true;
    try {
      final res = await _bridge.getSessions();
      if (res['ok'] == true) {
        sessions = asMapList(res['sessions']).map(SessionSummary.fromMap).toList();
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _sessionsRefreshInFlight = false;
    }
  }

  Future<SessionDetail> fetchSession(String id) async {
    final res = await _bridge.getSession(id);
    if (res['ok'] != true) {
      throw Exception(res['error']?.toString() ?? '读取分轨详情失败');
    }
    return SessionDetail.fromMap(asStringMap(res['session']));
  }

  Future<ApiResult> renameSession(String id, String title) async {
    final res = await _bridge.renameSession(id, title);
    final api = ApiResult.fromMap(res);
    if (api.ok) {
      final idx = sessions.indexWhere((s) => s.id == id);
      if (idx >= 0) {
        final old = sessions[idx];
        sessions[idx] = SessionSummary(
          id: old.id,
          title: (res['session'] as Map?)?['title']?.toString() ?? title,
          createdAtMs: old.createdAtMs,
          durationMs: old.durationMs,
          status: old.status,
          error: old.error,
          trackCount: old.trackCount,
          totalBytes: old.totalBytes,
          presetName: old.presetName,
          sampleRate: old.sampleRate,
          bitDepth: old.bitDepth,
          channels: old.channels,
          container: old.container,
          autoNamed: false,
          folderName: old.folderName,
          downloadPath: old.downloadPath,
        );
        notifyListeners();
      }
    }
    return api;
  }

  Future<Map<String, dynamic>> playSession(String id, {List<String>? trackIds}) =>
      _bridge.playSession(id, trackIds: trackIds);

  Future<Map<String, dynamic>> pausePlayback() => _bridge.pausePlayback();

  Future<Map<String, dynamic>> resumePlayback() => _bridge.resumePlayback();

  Future<Map<String, dynamic>> seekPlayback(int positionMs) => _bridge.seekPlayback(positionMs);

  Future<Map<String, dynamic>> stopPlayback() => _bridge.stopPlayback();

  Future<Map<String, dynamic>> getPlaybackState() => _bridge.getPlaybackState();

  Future<Map<String, dynamic>> exportSession(String id, ExportOptions options) =>
      _bridge.exportSession(id, options);

  Future<ApiResult> deleteSession(String id) async {
    final res = await _bridge.deleteSession(id);
    if (res.ok) {
      sessions.removeWhere((s) => s.id == id);
      notifyListeners();
    }
    return res;
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _eventSub?.cancel();
    _savedController.close();
    _bridge.stopPlayback();
    super.dispose();
  }
}