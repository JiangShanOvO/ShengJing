import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../about_info.dart';
import '../controller.dart';
import '../guide_models.dart';
import '../models.dart';
import '../studio_models.dart';
import '../sync_models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/device_tile.dart';
import '../widgets/jelly.dart';
import '../widgets/level_meter.dart';
import '../widgets/prompter.dart';
import '../widgets/sliding_waveform.dart';
import '../widgets/spec_sheet.dart';
import '../widgets/track_spec_sheet.dart';
import 'multi_device_screen.dart';
import 'processing_chain_screen.dart';

class StudioScreen extends StatefulWidget {
  final RecorderController controller;

  StudioScreen({super.key, required this.controller});

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  final GuideBridge _guide = GuideBridge();
  RecorderPhase _lastPhase = RecorderPhase.idle;

  // 背景音（仅监听，不写入任何录音分轨）
  String _guidePath = '';
  String _guideName = '';
  int _guideDurationMs = 0;
  double _guideVolume = 0.6;
  bool _guideLoop = true;
  bool _guidePlaying = false;
  bool _guideBusy = false;
  bool _guideRestoring = false;

  @override
  void initState() {
    super.initState();
    _lastPhase = widget.controller.phase;
    widget.controller.addListener(_onControllerChanged);
    _restoreGuide();
  }

  @override
  void didUpdateWidget(covariant StudioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastPhase = widget.controller.phase;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _guide.stop();
    widget.controller.stopEnvProbe();
    super.dispose();
  }

  Future<void> _restoreGuide() async {
    if (_guideRestoring) return;
    _guideRestoring = true;
    try {
      final info = await _guide.info();
      if (!mounted || info['ok'] != true) return;
      final path = info['path']?.toString() ?? '';
      if (path.isEmpty) return;
      setState(() {
        _guidePath = path;
        _guideName = info['name']?.toString() ?? '背景音';
        _guideVolume = ((info['volume'] as num?)?.toDouble() ?? 0.6).clamp(0.0, 1.0).toDouble();
        _guideLoop = info['loop'] != false;
        _guideDurationMs = (info['durationMs'] as num?)?.toInt() ?? 0;
      });
      // 预先准备 MediaPlayer（暂停在 0ms），确保开录瞬间能立即播放。
      await _guide.load(path);
    } catch (_) {
    } finally {
      _guideRestoring = false;
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }

  void _setGuidePlaying(bool v) {
    if (!mounted || _guidePlaying == v) return;
    setState(() => _guidePlaying = v);
  }

  /// 监听录音阶段：开录自动从头播放，暂停随停，继续随播，停止回零。
  void _onControllerChanged() {
    final p = widget.controller.phase;
    if (p == _lastPhase) return;
    final prev = _lastPhase;
    _lastPhase = p;
    if (_guidePath.isEmpty) return;
    if (p == RecorderPhase.recording) {
      if (prev == RecorderPhase.paused || prev == RecorderPhase.resuming) {
        _guide.resume();
        _setGuidePlaying(true);
      } else {
        _startGuide(fromStart: true);
      }
    } else if (p == RecorderPhase.paused) {
      _guide.pause();
      _setGuidePlaying(false);
    } else if (p == RecorderPhase.stopping || p == RecorderPhase.idle) {
      _guide.stop();
      _setGuidePlaying(false);
    }
  }

  Future<void> _startGuide({bool fromStart = true}) async {
    final r = await _guide.start(fromStart: fromStart, volume: _guideVolume, loop: _guideLoop);
    if (!mounted) return;
    if (r['ok'] == true) {
      final d = (r['durationMs'] as num?)?.toInt();
      setState(() {
        _guidePlaying = true;
        if (d != null && d > 0) _guideDurationMs = d;
      });
    } else {
      _setGuidePlaying(false);
      _toast(r['error']?.toString() ?? '背景音播放失败');
    }
  }

  Future<void> _pickGuide() async {
    if (_guideBusy || widget.controller.phase != RecorderPhase.idle) return;
    setState(() => _guideBusy = true);
    try {
      final files = await pickStudioAudioFiles(multiple: false);
      if (files == null || files.isEmpty) return;
      final f = files.first;
      final uri = f['path']?.toString() ?? '';
      final name = f['name']?.toString() ?? '背景音';
      final res = await _guide.importUri(uri, name);
      if (res['ok'] != true) {
        _toast(res['error']?.toString() ?? '导入背景音失败');
        return;
      }
      final path = res['path']?.toString() ?? '';
      if (path.isEmpty) {
        _toast('导入背景音失败：未得到本地文件');
        return;
      }
      final loaded = await _guide.load(path);
      if (!mounted) return;
      setState(() {
        _guidePath = path;
        _guideName = res['name']?.toString() ?? name;
        _guidePlaying = false;
        _guideDurationMs = (loaded['durationMs'] as num?)?.toInt() ?? 0;
      });
      _toast('已导入背景音：${_guideName}（仅监听，不会录入分轨）');
    } catch (e) {
      if (mounted) _toast(friendlyError(e, fallback: '导入背景音失败'));
    } finally {
      if (mounted) setState(() => _guideBusy = false);
    }
  }

  Future<void> _toggleGuidePreview() async {
    if (_guidePath.isEmpty || _guideBusy || widget.controller.phase != RecorderPhase.idle) return;
    if (_guidePlaying) {
      await _guide.stop();
      _setGuidePlaying(false);
      return;
    }
    await _startGuide(fromStart: true);
  }

  void _setGuideVolume(double v) {
    final vol = v.clamp(0.0, 1.0).toDouble();
    setState(() => _guideVolume = vol);
    _guide.setVolume(vol);
  }

  void _toggleGuideLoop(bool v) {
    setState(() => _guideLoop = v);
    _guide.setLoop(v);
  }

  Future<void> _removeGuide() async {
    if (_guideBusy || widget.controller.phase != RecorderPhase.idle) return;
    setState(() => _guideBusy = true);
    try {
      await _guide.clear();
      if (!mounted) return;
      setState(() {
        _guidePath = '';
        _guideName = '';
        _guideDurationMs = 0;
        _guidePlaying = false;
      });
    } finally {
      if (mounted) setState(() => _guideBusy = false);
    }
  }

  Widget _guideBtn({required Key key, required String label, required IconData icon, required VoidCallback? onTap, bool primary = false}) {
    return Material(
      color: primary ? AppColors.blue700 : AppColors.sky50,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: primary ? AppColors.blue700 : AppColors.line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_guideBusy && primary)
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              else
                Icon(icon, size: 16, color: primary ? Colors.white : AppColors.blue700),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w800, color: primary ? Colors.white : AppColors.blue800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _guideCard({required bool recording}) {
    final has = _guidePath.isNotEmpty;
    final canEdit = !recording;
    final paused = recording && widget.controller.phase == RecorderPhase.paused;
    final active = recording && _guidePlaying;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.music_note_rounded, size: 20, color: AppColors.orangeDeep),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('背景音', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.15)),
                    const SizedBox(height: 2),
                    Text(
                      recording
                          ? (active
                              ? '随录音播放 · 不录入分轨'
                              : paused
                                  ? '已随录音暂停'
                                  : '仅监听 · 不录入分轨')
                          : '伴奏 / 参考音 · 开录自动播放 · 不录入分轨',
                      style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.25),
                    ),
                  ],
                ),
              ),
              if (has && recording)
                Pill(
                  text: active ? '播放中' : (paused ? '已暂停' : '待命'),
                  fg: active ? AppColors.orangeDeep : AppColors.muted,
                  bg: active ? AppColors.orangeSoft : AppColors.sky50,
                ),
            ],
          ),
          if (!has) ...[
            const SizedBox(height: 10),
            _guideBtn(
              key: const ValueKey('studio_guide_import'),
              label: _guideBusy ? '正在导入…' : '导入背景音（音频文件）',
              icon: Icons.upload_file_rounded,
              primary: true,
              onTap: canEdit && !_guideBusy ? _pickGuide : null,
            ),
            const SizedBox(height: 8),
            Text(
              '支持 MP3 / WAV / FLAC / M4A / OGG 等音频。导入后只走独立监听通道，开录自动从头播放；建议佩戴耳机，避免扬声器外放被麦克风串入。',
              style: TextStyle(fontSize: 9.8, color: AppColors.muted, height: 1.4),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_guideName.isEmpty ? '背景音' : _guideName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      if (_guideDurationMs > 0) ...[
                        const SizedBox(height: 2),
                        Text('时长 ${formatDurationMs(_guideDurationMs)}', style: TextStyle(fontSize: 10, color: AppColors.muted)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.volume_up_rounded, size: 16, color: AppColors.blue700),
                const SizedBox(width: 2),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: Slider(
                      key: const ValueKey('studio_guide_volume'),
                      value: _guideVolume.clamp(0.0, 1.0),
                      min: 0,
                      max: 1,
                      activeColor: AppColors.orange,
                      inactiveColor: AppColors.line,
                      onChanged: _setGuideVolume,
                    ),
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: Text('${(_guideVolume * 100).round()}%', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w700, color: AppColors.inkSoft, fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ],
            ),
            if (canEdit) ...[
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: _guideBtn(
                      key: const ValueKey('studio_guide_preview'),
                      label: _guidePlaying ? '停止试听' : '试听背景音',
                      icon: _guidePlaying ? Icons.stop_rounded : Icons.play_arrow_rounded,
                      primary: true,
                      onTap: _guideBusy ? null : _toggleGuidePreview,
                    ),
                  ),
                  const SizedBox(width: 7),
                  GestureDetector(
                    key: const ValueKey('studio_guide_loop'),
                    onTap: _guideBusy ? null : () => _toggleGuideLoop(!_guideLoop),
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        color: _guideLoop ? AppColors.sky100 : AppColors.sky50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.repeat_rounded, size: 15, color: _guideLoop ? AppColors.blue700 : AppColors.muted),
                          const SizedBox(width: 4),
                          Text(_guideLoop ? '循环' : '单次', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w800, color: _guideLoop ? AppColors.blue800 : AppColors.muted)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: '移除背景音',
                    child: GestureDetector(
                      key: const ValueKey('studio_guide_remove'),
                      onTap: _guideBusy ? null : _removeGuide,
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
                        child: Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.muted),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Text(
              '只走独立监听通道，开启「屏幕声」内录也不会被采集，不混入任何录音分轨；手机扬声器外放仍可能被麦克风拾取，建议佩戴耳机使用。',
              style: TextStyle(fontSize: 9.8, color: AppColors.muted, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final recording = c.phase != RecorderPhase.idle;
        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 16),
                physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _StudioHeader(spec: c.spec),
                    SizedBox(height: 14),
                    if (!c.micGranted) _PermissionCard(controller: c),
                    if (!c.micGranted) SizedBox(height: 10),
                    if (c.micGranted && !c.bluetoothGranted)
                      Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: NoticeBox(
                          text: '未授予“附近设备”权限：蓝牙耳麦可能不会出现在设备列表。',
                          tone: 'warn',
                          dense: true,
                          actionText: '授权',
                          onAction: c.requestPermissions,
                        ),
                      ),
                    if (c.deviceNotice != null && c.deviceNotice!.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: NoticeBox(
                          text: c.deviceNotice!,
                          tone: c.deviceNotice!.contains('断开') || c.deviceNotice!.contains('提前') ? 'warn' : 'info',
                          dense: true,
                          actionText: '知道了',
                          onAction: c.clearDeviceNotice,
                        ),
                      ),
                    if (c.errorMessage != null && c.errorMessage!.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: NoticeBox(
                          text: c.errorMessage!,
                          tone: 'danger',
                          actionText: '关闭',
                          onAction: c.clearError,
                        ),
                      ),
                    if (!recording) ..._buildIdle(context, c) else ..._buildRecording(context, c),
                  ],
                ),
              ),
            ),
            _RecordDeck(controller: c),
            SizedBox(height: 6),
          ],
        );
      },
    );
  }

  List<Widget> _buildIdle(BuildContext context, RecorderController c) {
    final warning = c.compatibilityWarning;
    final planned = c.plannedTracks;
    final hasBluetooth = c.devices.any((d) => d.isBluetooth);
    final hasExternal = c.devices.any((d) => d.isUsb || d.isWired);

    final tiles = <Widget>[
      ...c.devices.map((d) => DeviceQuickTile(
            device: d,
            selected: c.selectedKeys.contains(d.key),
            enabled: c.phase == RecorderPhase.idle,
            onTap: () => c.toggleDevice(d.key),
          )),
      ScreenAudioQuickTile(
        selected: c.screenAudioEnabled && c.screenCaptureGranted,
        enabled: c.phase == RecorderPhase.idle && c.screenCaptureSupported,
        statusHint: c.screenCaptureSupported ? null : '需要 Android 10+',
        onTap: () => c.toggleScreenAudio(),
      ),
      if (!hasBluetooth)
        DeviceHintTile(
          title: '连接蓝牙耳麦',
          subtitle: '系统配对后回此页刷新',
          icon: Icons.bluetooth_rounded,
          onTap: () => _refreshWithFeedback(context, c),
        ),
      if (!hasExternal)
        DeviceHintTile(
          title: 'USB-C 外接音频',
          subtitle: '耳机 / 麦克风 / 声卡即插即用',
          icon: Icons.usb_rounded,
          onTap: () => _refreshWithFeedback(context, c),
        ),
    ];

    return <Widget>[
      if (c.prompterEnabled) ...[
        PrompterPanel(controller: c),
      ],
      _SpecHero(controller: c),
      SizedBox(height: 10),
      _RawPromiseStrip(),
      SizedBox(height: 14),
      _FeatureToggles(controller: c),
      SizedBox(height: 10),
      _SyncEntryCard(controller: c),
      SizedBox(height: 10),
      ProcessingEntryCard(controller: c),
      SizedBox(height: 12),
      _guideCard(recording: false),
      SizedBox(height: 16),
      SectionHeader(
        title: '输入设备',
        subtitle: '可多选并发：内置双麦阵列、蓝牙耳麦、USB-C 外设与屏幕声',
        padding: EdgeInsets.fromLTRB(2, 0, 2, 10),
      ),
      GridView.builder(
        shrinkWrap: true,
        physics: NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: 110,
        ),
        itemCount: tiles.length,
        itemBuilder: (_, index) => tiles[index],
      ),
      SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: Text(
              '已选 ${c.selectedDevices.length} 台 · 预计 ${c.plannedTracks.length} 条分轨',
              style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: AppColors.blue700),
            ),
          ),
          SoftButton(
            label: '刷新设备',
            icon: Icons.refresh_rounded,
            dense: true,
            bg: AppColors.white,
            fg: AppColors.blue700,
            onTap: () => _refreshWithFeedback(context, c),
          ),
        ],
      ),
      if (c.devices.isEmpty) ...[
        SizedBox(height: 10),
        NoticeBox(
          text: '未发现可用输入设备。请确认已连接蓝牙耳麦或 USB-C 设备，并授予麦克风 / 蓝牙权限后刷新。',
          tone: 'warn',
          dense: true,
        ),
      ],
      if (warning != null) ...[
        SizedBox(height: 10),
        NoticeBox(text: warning, tone: 'warn', dense: true),
      ],
      if (planned.isNotEmpty) ...[
        SectionHeader(
          title: '预计生成分轨',
          subtitle: '每条分轨独立成文件 · 结束自动保存到「下载/声镜」',
          padding: EdgeInsets.fromLTRB(2, 18, 2, 10),
          trailing: Pill(text: '${planned.length} 轨', icon: Icons.layers_rounded),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(2, 0, 2, 9),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 14, color: AppColors.blue600),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  '自动命名：${c.nextTitlePreview}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.blue700),
                ),
              ),
              Text('录完可重命名', style: TextStyle(fontSize: 10.4, color: AppColors.muted)),
            ],
          ),
        ),
        _PlannedTracksCard(tracks: planned, controller: c),
      ],
    ];
  }

  List<Widget> _buildRecording(BuildContext context, RecorderController c) {
    final active = c.active;
    if (c.phase == RecorderPhase.preparing || (active == null && c.phase != RecorderPhase.recording && c.phase != RecorderPhase.paused && c.phase != RecorderPhase.resuming && c.phase != RecorderPhase.stopping)) {
      return <Widget>[
        _BusyStateCard(
          title: '正在准备输入设备',
          message: '正在打开各路采集通道并校验真实路由…\n若手机音频策略不允许该并发组合，会立即停止并说明原因。',
        ),
      ];
    }
    if (active == null) {
      return <Widget>[
        _BusyStateCard(title: '正在保存分轨', message: '正在收尾原始分轨文件，并自动保存到手机「下载/声镜」…'),
      ];
    }
    final warnings = <String>{};
    for (final t in active.tracks) {
      warnings.addAll(t.warnings);
    }
    final statusLabel = c.phase == RecorderPhase.paused
        ? '已暂停'
        : c.phase == RecorderPhase.resuming
            ? '正在恢复采集'
            : c.phase == RecorderPhase.stopping
                ? '正在保存分轨'
                : '正在录音';
    return <Widget>[
      AppCard(
        padding: EdgeInsets.fromLTRB(16, 15, 16, 15),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.white, AppColors.sky50],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _StatusDot(
                  color: c.phase == RecorderPhase.paused ? AppColors.sky500 : AppColors.orange,
                  pulse: c.phase == RecorderPhase.recording,
                ),
                SizedBox(width: 8),
                Text(statusLabel, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.blue800, letterSpacing: 0.3)),
                Spacer(),
                Pill(text: active.presetName, icon: Icons.tune_rounded),
              ],
            ),
            SizedBox(height: 9),
            Text(active.title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
            SizedBox(height: 8),
            SlidingWaveform(
              waveform: c.phase == RecorderPhase.paused ? _aggregatePausedWaveform(active.tracks) : _aggregateWaveform(active.tracks),
              durationMs: c.phase == RecorderPhase.paused ? c.overwriteMaxMs : active.elapsedMs,
              positionMs: c.phase == RecorderPhase.paused ? c.overwriteMs : active.elapsedMs,
              live: c.phase != RecorderPhase.paused,
              active: c.phase == RecorderPhase.recording,
              onSeek: c.phase == RecorderPhase.paused ? c.setOverwriteMs : null,
              height: 84,
              windowSeconds: 12,
              emptyHint: c.phase == RecorderPhase.paused && _aggregatePausedWaveform(active.tracks).isEmpty
                  ? '正在展开完整音轨波形，也可拖动下方进度条选择覆盖位置'
                  : '双指缩放时间窗 · 暂停后可拖动音轨选择覆盖位置',
            ),
            SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                Pill(text: '${active.tracks.length} 条分轨', bg: AppColors.white, border: AppColors.sky150),
                Pill(text: '${formatKhz(active.sampleRate)} · ${bitDepthLabel(active.bitDepth)}', bg: AppColors.white, border: AppColors.sky150),
                Pill(text: containerLabel(active.container), bg: AppColors.white, border: AppColors.sky150),
                Pill(
                  text: c.processing.monitorLabel(c.monitorEnabled),
                  bg: AppColors.white,
                  border: AppColors.sky150,
                  icon: Icons.tune_rounded,
                ),
                if (c.processing.effective)
                  Pill(
                    text: c.processing.shouldSaveProcessed ? '保存原始 + 处理版' : '仅保存原始',
                    bg: AppColors.white,
                    border: AppColors.sky150,
                  ),
              ],
            ),
            if (c.processing.effective && c.monitorEnabled && active.tracks.any((t) => t.category == 'bluetooth'))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '提示：蓝牙耳麦开启处理链时，耳返监听可能仍听到原声；处理版会在录音结束后另存。',
                  style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35),
                ),
              ),
            if (c.phase == RecorderPhase.paused) ...[
              SizedBox(height: 10),
              _OverwriteControl(controller: c),
            ],
            if (c.phase == RecorderPhase.stopping) ...[
              SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue600)),
                  SizedBox(width: 8),
                  Expanded(child: Text('正在收尾原始分轨并自动保存到「下载/声镜」…', style: TextStyle(fontSize: 11.8, color: AppColors.muted))),
                ],
              ),
            ],
            if (c.phase == RecorderPhase.resuming) ...[
              SizedBox(height: 10),
              NoticeBox(text: '正在恢复各路采集并重新校验路由…', tone: 'info', dense: true),
            ],
            if (active.fatalError != null) ...[
              const SizedBox(height: 10),
              NoticeBox(text: active.fatalError!, tone: 'danger', dense: true),
            ],
          ],
        ),
      ),
      if (c.prompterEnabled) ...[
        PrompterPanel(controller: c, recording: true),
      ],
      if (_guidePath.isNotEmpty) ...[
        const SizedBox(height: 10),
        _guideCard(recording: true),
      ],
      const SizedBox(height: 10),
      const _RawPromiseStrip(),
      SectionHeader(
        title: '实时分轨',
        subtitle: '每路独立电平表 + 实时频谱 · 样本直接写入各自文件',
        padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
        trailing: Pill(
          text: c.phase == RecorderPhase.recording ? '${active.tracks.length} 轨同步' : statusLabel,
          fg: c.phase == RecorderPhase.recording ? AppColors.blue700 : AppColors.muted,
          bg: c.phase == RecorderPhase.recording ? AppColors.sky100 : AppColors.sky50,
        ),
      ),
      ...active.tracks.map((t) => _LiveTrackCard(
            track: t,
            phase: c.phase,
            overwriteMs: c.phase == RecorderPhase.paused ? c.overwriteMs : null,
            overwriteMaxMs: c.phase == RecorderPhase.paused ? c.overwriteMaxMs : null,
            onSeek: c.phase == RecorderPhase.paused ? c.setOverwriteMs : null,
          )),
      if (warnings.isNotEmpty) ...[
        const SizedBox(height: 2),
        NoticeBox(text: warnings.join('\n'), tone: 'info', dense: true, icon: Icons.info_outline_rounded),
      ],
      const SizedBox(height: 6),
    ];
  }

  Future<void> _refreshWithFeedback(BuildContext context, RecorderController c) async {
    HapticFeedback.selectionClick();
    await c.refreshDevices();
    if (!context.mounted) return;
    final msg = c.deviceNotice ?? '已刷新：发现 ${c.devices.length} 个输入设备';
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }
}

class _StudioHeader extends StatelessWidget {
  final RecorderSpec spec;
  const _StudioHeader({required this.spec});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '录音台',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.12, letterSpacing: 0.6),
              ),
              const SizedBox(height: 3),
              Text(
                '多轨原声录制 · 无损 / 有损格式 · v${AboutInfo.version}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppColors.muted, letterSpacing: 0.2),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(100), border: Border.all(color: AppColors.line)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_user_rounded, size: 14, color: AppColors.blue700),
              SizedBox(width: 4),
              Text('原声直录', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.blue700)),
            ],
          ),
        ),
      ],
    );
  }
}

class _PermissionCard extends StatelessWidget {
  final RecorderController controller;
  const _PermissionCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.mic_off_rounded, size: 19, color: AppColors.danger),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('需要麦克风权限', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    SizedBox(height: 3),
                    Text('声镜只在本机保存原始音频，不联网上传。授权后才能开始多轨录音。', style: TextStyle(fontSize: 11.6, color: AppColors.inkSoft, height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: '授权麦克风与蓝牙权限',
                  icon: Icons.lock_open_rounded,
                  height: 40,
                  fontSize: 12.6,
                  onTap: controller.requestPermissions,
                ),
              ),
              const SizedBox(width: 8),
              SoftButton(
                label: '系统设置',
                bg: AppColors.white,
                fg: AppColors.inkSoft,
                onTap: controller.openAppSettings,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpecHero extends StatelessWidget {
  final RecorderController controller;
  const _SpecHero({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.spec;
    final selected = c.selectedPresetId != null;
    return AppCard(
      onTap: () {
        HapticFeedback.selectionClick();
        showSpecSheet(context, c);
      },
      padding: const EdgeInsets.fromLTRB(18, 15, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('录制规格', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.5)),
              const SizedBox(width: 7),
              Pill(
                text: selected ? '已选预设' : '自定义',
                fontSize: 9.6,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                fg: selected ? AppColors.blue700 : AppColors.warn,
                bg: selected ? AppColors.sky100 : AppColors.warnSoft,
              ),
              const Spacer(),
              SoftButton(label: '更改', icon: Icons.tune_rounded, dense: true),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Pill(text: s.isCustom ? '自定义' : s.tag, fontSize: 9.8, padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.rateLabel,
                      style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.02, letterSpacing: -0.8, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${s.bitsLabel} · ${s.channelsLabel}',
                      style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.25),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: AppColors.sky50,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.sky150),
                ),
                child: Column(
                  children: [
                    Icon(Icons.graphic_eq_rounded, size: 19, color: AppColors.blue700),
                    const SizedBox(height: 3),
                    Text(s.containerText, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.1)),
                    const SizedBox(height: 2),
                    Text('每轨独立', style: TextStyle(fontSize: 9.4, color: AppColors.muted, height: 1.1)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: AppColors.line),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.folder_outlined, size: 16, color: AppColors.blue600),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${s.containerText} · ${containerLong(s.container)} · 应用层原样写入',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w500, color: AppColors.blue800),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.mutedLight),
            ],
          ),
        ],
      ),
    );
  }
}

class _RawPromiseStrip extends StatelessWidget {
  const _RawPromiseStrip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: AppColors.sky150),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
            child: Icon(Icons.verified_user_rounded, size: 17, color: AppColors.blue700),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: TextStyle(fontSize: 11.8, color: AppColors.inkSoft, height: 1.35, fontWeight: FontWeight.w500),
                children: [
                  TextSpan(text: '原声直录  ', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.blue800, fontSize: 12.2)),
                  TextSpan(text: '录音阶段不做增益、降噪、混音或重采样；WAV / RAW 为原始 PCM，FLAC 为无损压缩，MP3 / M4A / AAC / OGG 仅做有损编码'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlannedTracksCard extends StatelessWidget {
  final List<PlannedTrack> tracks;
  final RecorderController controller;
  const _PlannedTracksCard({required this.tracks, required this.controller});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(13, 4, 13, 4),
      shadow: true,
      radius: 20,
      child: Column(
        children: List<Widget>.generate(tracks.length, (i) {
          final t = tracks[i];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 27,
                      height: 27,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: t.hasOverride ? AppColors.orangeSoft : AppColors.sky100, borderRadius: BorderRadius.circular(9)),
                      child: Text(
                        t.index.toString().padLeft(2, '0'),
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: t.hasOverride ? AppColors.orangeDeep : AppColors.blue700, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                              ),
                              if (t.channel != null) ...[
                                const SizedBox(width: 6),
                                Pill(
                                  text: '${t.channel} 声道',
                                  fontSize: 9.4,
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                ),
                              ],
                              if (t.hasOverride) ...[
                                const SizedBox(width: 6),
                                Pill(
                                  text: '独立规格',
                                  fontSize: 9.4,
                                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  fg: AppColors.orangeDeep,
                                  bg: AppColors.orangeSoft,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(t.format, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                          const SizedBox(height: 2),
                          Text(t.note, style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.3)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    SoftButton(
                      label: t.hasOverride ? '改规格' : '规格',
                      icon: Icons.tune_rounded,
                      dense: true,
                      bg: t.hasOverride ? AppColors.orangeSoft : AppColors.sky50,
                      fg: t.hasOverride ? AppColors.orangeDeep : AppColors.blue700,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        showTrackSpecSheet(context, controller, t);
                      },
                    ),
                  ],
                ),
              ),
              if (i != tracks.length - 1) Container(height: 1, color: AppColors.line),
            ],
          );
        }),
      ),
    );
  }
}

/// Ear-monitor + screen-audio switches and teleprompter entry shown while idle.
class _FeatureToggles extends StatelessWidget {
  final RecorderController controller;
  const _FeatureToggles({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(13, 6, 8, 6),
      radius: 20,
      shadow: true,
      child: Column(
        children: [
          _toggleRow(
            icon: Icons.headphones_rounded,
            title: '耳返监听',
            subtitle: c.monitorEnabled ? '已开启：戴耳机可实时听到采集到的声音（不会写回录音）' : '戴耳机实时监听采集原声，避免外放引起啸叫',
            value: c.monitorEnabled,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              c.setMonitorEnabled(v);
            },
          ),
          Container(height: 1, color: AppColors.line),
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              showPrompterSheet(context, c);
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
                    child: Icon(Icons.chrome_reader_mode_rounded, size: 17, color: AppColors.blue700),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('提词器', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                        const SizedBox(height: 2),
                        Text(
                          c.prompterEnabled ? '已开启 · 点此编辑内容、字号、速度或预览' : '可选开启：提前输入内容，录音时自动滚动提词',
                          style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.35),
                        ),
                      ],
                    ),
                  ),
                  Icon(c.prompterEnabled ? Icons.check_circle_rounded : Icons.chevron_right_rounded, size: 20, color: c.prompterEnabled ? AppColors.blue600 : AppColors.mutedLight),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toggleRow({required IconData icon, required String title, required String subtitle, required bool value, required ValueChanged<bool>? onChanged}) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
          child: Icon(icon, size: 17, color: AppColors.blue700),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.35)),
              ],
            ),
          ),
        ),
        Switch(value: value, activeThumbColor: Colors.white, activeTrackColor: AppColors.blue600, inactiveTrackColor: AppColors.sky150, onChanged: onChanged),
      ],
    );
  }
}

/// Slider shown while paused: pick a position to overwrite on resume. The
/// underlying timeline is truncated to that spot and new audio is recorded from
/// there, like a tape punch-in.
class _OverwriteControl extends StatelessWidget {
  final RecorderController controller;
  const _OverwriteControl({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final maxMs = c.overwriteMaxMs;
    final value = c.overwriteMs.clamp(0, maxMs > 0 ? maxMs : 1).toDouble();
    final cut = value.round();
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(15), border: Border.all(color: AppColors.sky150)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.content_cut_rounded, size: 15, color: AppColors.blue700),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '覆盖续录位置（可拖动）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: AppColors.blue800),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '从 ${formatTimerPrecise(cut)} 继续',
                style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.blue700, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              activeTrackColor: AppColors.blue600,
              inactiveTrackColor: AppColors.sky200,
              thumbColor: AppColors.blue600,
              overlayColor: AppColors.blue600.withValues(alpha: 0.14),
            ),
            child: Slider(
              value: value,
              min: 0,
              max: maxMs > 0 ? maxMs.toDouble() : 1,
              onChanged: maxMs > 0 ? (v) => c.setOverwriteMs(v.round()) : null,
            ),
          ),
          Row(
            children: [
              Text(formatTimerPrecise(0), style: TextStyle(fontSize: 10, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
              const Spacer(),
              Text(formatTimerPrecise(maxMs), style: TextStyle(fontSize: 10, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Text(
                  cut >= maxMs
                      ? '当前在末尾继续追加（不覆盖已有内容）；可拖动音轨或上方进度条或下方滑块选择覆盖点'
                      : '继续录音将截断并覆盖 ${formatTimerPrecise(cut)} 之后的内容（约 ${formatTimerPrecise(maxMs - cut)}），可拖动音轨或进度条调整',
                  style: TextStyle(fontSize: 10.8, color: AppColors.inkSoft, height: 1.35),
                ),
              ),
              if (cut < maxMs)
                TextButton(
                  onPressed: c.resetOverwriteToEnd,
                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: const Text('回到末尾', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
class _LiveTrackCard extends StatelessWidget {
  final TrackState track;
  final RecorderPhase phase;
  final int? overwriteMs;
  final int? overwriteMaxMs;
  final ValueChanged<int>? onSeek;
  const _LiveTrackCard({
    required this.track,
    required this.phase,
    this.overwriteMs,
    this.overwriteMaxMs,
    this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final active = phase == RecorderPhase.recording;
    final paused = phase == RecorderPhase.paused;
    final pausedWave = track.pausedWaveform;
    final chLabel = track.streamChannel.isNotEmpty ? ' · ${track.streamChannel} 声道' : '';
    final subtitle = '${categoryName(track.category)}$chLabel · ${track.formatLine}';
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      margin: const EdgeInsets.only(bottom: 10),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 31,
                height: 31,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: track.error != null ? AppColors.dangerSoft : AppColors.sky100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  track.index.toString().padLeft(2, '0'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: track.error != null ? AppColors.danger : AppColors.blue700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(track.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.3, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.35)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Icon(
                  track.error != null
                      ? Icons.error_outline_rounded
                      : active
                          ? Icons.graphic_eq_rounded
                          : Icons.pause_circle_outline_rounded,
                  size: 21,
                  color: track.error != null ? AppColors.danger : active ? AppColors.blue600 : AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SlidingWaveform(
            waveform: paused ? pausedWave : track.waveform,
            durationMs: paused ? (overwriteMaxMs ?? track.durationMs) : track.durationMs,
            positionMs: paused ? (overwriteMs ?? (overwriteMaxMs ?? track.durationMs)) : track.durationMs,
            live: !paused,
            active: active,
            onSeek: paused ? onSeek : null,
            height: 72,
            windowSeconds: 8,
            emptyHint: paused && pausedWave.isEmpty ? '正在展开本轨完整波形…' : null,
          ),
          const SizedBox(height: 10),
          SegmentedLevelMeter(level: track.level01, hold: track.peak01, enabled: active, height: 9, segments: 30),
          const SizedBox(height: 11),
          SpectrumMeter(title: '本轨实时频谱', spectrum: track.spectrum, active: active, height: 44),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '当前 ${active ? dbfsText(track.levelDb) : '—'}',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.blue700, fontFeatures: [FontFeature.tabularFigures()]),
              ),
              Text(
                '峰值 ${dbfsText(track.peakHoldDb)}',
                style: TextStyle(fontSize: 11, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()]),
              ),
              Text(
                '${formatDurationMs(track.durationMs)} · ${formatBytes(track.bytes)}',
                style: TextStyle(fontSize: 11, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          if (track.error != null) ...[
            const SizedBox(height: 7),
            Text('写入异常：${track.error}', style: TextStyle(fontSize: 11.3, color: AppColors.danger, fontWeight: FontWeight.w600, height: 1.35)),
          ],
        ],
      ),
    );
  }
}

class _BusyStateCard extends StatelessWidget {
  final String title;
  final String message;
  const _BusyStateCard({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
      child: Column(
        children: [
          SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2.6, color: AppColors.blue600, backgroundColor: AppColors.sky100)),
          const SizedBox(height: 14),
          Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5)),
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final Color color;
  final bool pulse;
  const _StatusDot({required this.color, this.pulse = false});

  @override
  Widget build(BuildContext context) {
    if (!pulse) {
      return Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
    }
    return _PulseDot(color: color);
  }
}

class _PulseDot extends StatefulWidget {
  final Color color;
  const _PulseDot({required this.color});
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) {
        final t = _controller.value;
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.18 + 0.18 * t), shape: BoxShape.circle),
            ),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
          ],
        );
      },
    );
  }
}

class _RecordDeck extends StatelessWidget {
  final RecorderController controller;
  const _RecordDeck({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final idle = c.phase == RecorderPhase.idle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: AppCard(
        padding: EdgeInsets.fromLTRB(18, idle ? 13 : 14, idle ? 14 : 14, idle ? 13 : 13),
        radius: 28,
        shadow: true,
        child: idle ? _buildIdle(context, c) : _buildActive(context, c),
      ),
    );
  }

  Widget _buildIdle(BuildContext context, RecorderController c) {
    final warning = c.compatibilityWarning;
    final statusLabel = !c.micGranted ? '等待麦克风授权' : warning != null ? '请检查上方提示' : '准备就绪';
    final dotColor = !c.micGranted ? AppColors.warn : warning != null ? AppColors.warn : AppColors.ok;
    final summary = c.plannedTracks.isNotEmpty
        ? '${c.plannedTracks.length} 条分轨 · ${c.spec.rateLabel} · ${c.spec.bitsLabel} · ${containerLabel(c.spec.container)}'
        : '${c.spec.rateLabel} · ${c.spec.bitsLabel} · ${containerLabel(c.spec.container)}';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: dotColor),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '00:00.0',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 37,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    height: 1.02,
                    letterSpacing: -0.8,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.25)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _BigRecordButton(
          busy: c.phase == RecorderPhase.preparing || c.probing,
          onTap: () => _onRecordPressed(context, c),
        ),
      ],
    );
  }

  /// 开始录音前的多设备独立采集预检：系统无法让多台设备各自独立采集时，
  /// 先展示原因与逐台结果，征得用户同意后才合并为「一个设备采集」。
  Future<void> _onRecordPressed(BuildContext context, RecorderController c) async {
    HapticFeedback.mediumImpact();
    if (!c.micGranted) {
      await c.requestPermissions();
      return;
    }
    if (c.phase != RecorderPhase.idle) return;
    if (c.needsIndependenceProbe) {
      final probe = await c.probeMultiDevice();
      if (!context.mounted) return;
      if (probe != null && probe['independent'] != true) {
        final reason = probe['reason']?.toString() ?? probe['error']?.toString() ?? '系统无法让所选设备各自独立采集';
        final primaryKey = probe['primaryKey']?.toString();
        final primaryTitle = probe['primaryTitle']?.toString() ??
            (c.selectedDevices.isNotEmpty ? c.selectedDevices.first.name : '当前设备');
        final rows = (probe['results'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? const <Map<String, dynamic>>[];
        final agreed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            key: const ValueKey('merge-single-device-dialog'),
            title: const Text('无法让多台设备独立采集'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(reason, style: TextStyle(fontSize: 13, height: 1.45, color: AppColors.ink)),
                  if (rows.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final r in rows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              r['ok'] == true ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                              size: 15,
                              color: r['ok'] == true ? AppColors.ok : AppColors.orange,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${r['title'] ?? '设备'}${r['ok'] == true ? ' · 可独立采集' : ' · ${r['error'] ?? '不可用'}'}',
                                style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.muted),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    '是否同意改为「只用一个设备采集」、不再把它当作多个设备同时采集？\n将保留：$primaryTitle',
                    style: TextStyle(fontSize: 12.5, height: 1.45, color: AppColors.ink, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                key: const ValueKey('merge-single-device-cancel'),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('返回调整'),
              ),
              FilledButton(
                key: const ValueKey('merge-single-device-confirm'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('同意，只用一个设备'),
              ),
            ],
          ),
        );
        if (agreed != true) return;
        c.mergeToSingleDevice(primaryKey: primaryKey);
      }
    }
    await c.startRecording();
    if (c.phase == RecorderPhase.recording || c.phase == RecorderPhase.preparing) {
      // 若当前正主持多机会话，开录时同步通知在线子设备一起开始。
      unawaited(SyncBridge.command('start'));
    }
  }

  Widget _buildActive(BuildContext context, RecorderController c) {
    final phase = c.phase;
    final active = c.active;
    final paused = phase == RecorderPhase.paused;
    final preparing = phase == RecorderPhase.preparing;
    final stopping = phase == RecorderPhase.stopping;
    final resuming = phase == RecorderPhase.resuming;
    final canPause = phase == RecorderPhase.recording || phase == RecorderPhase.paused;
    final canStop = (phase == RecorderPhase.recording || phase == RecorderPhase.paused) && !stopping;
    final statusLabel = preparing
        ? '正在准备'
        : stopping
            ? '正在保存'
            : paused
                ? '已暂停'
                : resuming
                    ? '正在恢复'
                    : '正在录音';
    final dotColor = paused ? AppColors.sky500 : AppColors.orange;
    final summary = active != null
        ? '${active.tracks.length} 条分轨 · ${formatKhz(active.sampleRate)} · ${bitDepthLabel(active.bitDepth)} · ${containerLabel(active.container)}'
        : c.spec.fullFormat;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _StatusDot(color: dotColor, pulse: phase == RecorderPhase.recording),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: paused ? AppColors.blue700 : AppColors.orangeDeep),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatTimerPrecise(active?.elapsedMs ?? 0),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    height: 1.02,
                    letterSpacing: -0.8,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.1, color: AppColors.muted, height: 1.25)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _RoundControl(
          icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
          label: paused ? '继续' : '暂停',
          busy: resuming,
          onTap: canPause
              ? () async {
                  HapticFeedback.lightImpact();
                  if (paused) {
                    await c.resumeRecording();
                  } else {
                    await c.pauseRecording();
                  }
                }
              : null,
        ),
        const SizedBox(width: 11),
        _StopControl(
          enabled: canStop,
          stopping: stopping,
          onTap: canStop
              ? () async {
                  HapticFeedback.mediumImpact();
                  await c.stopRecording();
                  unawaited(SyncBridge.command('stop'));
                }
              : null,
        ),
      ],
    );
  }
}

class _SyncEntryCard extends StatefulWidget {
  final RecorderController controller;
  const _SyncEntryCard({required this.controller});

  @override
  State<_SyncEntryCard> createState() => _SyncEntryCardState();
}

class _SyncEntryCardState extends State<_SyncEntryCard> {
  String _role = '';
  int _online = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final r = await SyncBridge.poll();
    if (!mounted) return;
    if ((r['role']?.toString() ?? '') == 'master') {
      final devs = ((r['devices'] as List?) ?? const <dynamic>[]);
      final online = devs.where((e) => e is Map && (e['isMaster'] == true || e['online'] == true)).length;
      setState(() {
        _role = 'master';
        _online = online;
      });
    } else if (_role.isNotEmpty) {
      setState(() => _role = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
            await openMultiDevice(context, widget.controller);
            _refresh();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(11)),
                child: Icon(Icons.devices_rounded, size: 19, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_role == 'master' ? '多机协同录音 · 会话进行中（$_online 台在线）' : '多机协同录音', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(_role == 'master' ? '点此查看会话码 / 播放校准音 / 申请回传与创建对齐多轨工程' : '多台手机通过 Wi-Fi 或热点统一开始、停止并按校准音对齐', style: TextStyle(fontSize: 11.4, color: AppColors.muted, height: 1.35)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class _BigRecordButton extends StatelessWidget {
  final bool busy;
  final VoidCallback onTap;
  const _BigRecordButton({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        JellyPulse(
          enabled: !busy,
          amplitude: 0.035,
          period: const Duration(milliseconds: 2200),
          child: JellyPress(
            enabled: !busy,
            pressScale: 0.9,
            pressStiffness: 560,
            releaseStiffness: 200,
            releaseDamping: 12,
            child: GestureDetector(
          onTap: busy ? null : onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppColors.orangeGradient,
              boxShadow: AppShadows.orange,
            ),
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                  )
                : const Icon(Icons.mic_rounded, size: 32, color: Colors.white),
          ),
        ),
          ),
        ),
        const SizedBox(height: 5),
        Text('开始录音', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: AppColors.orangeDeep, letterSpacing: 0.2)),
      ],
    );
  }
}

class _RoundControl extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback? onTap;
  const _RoundControl({required this.icon, required this.label, this.busy = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: enabled ? 1 : 0.42,
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: AppColors.sky50,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.sky200, width: 1.2),
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: enabled ? onTap : null,
                child: busy
                    ? Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue700))
                    : Icon(icon, size: 24, color: AppColors.blue700),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 10.3, fontWeight: FontWeight.w600, color: AppColors.muted)),
      ],
    );
  }
}

class _StopControl extends StatelessWidget {
  final bool enabled;
  final bool stopping;
  final VoidCallback? onTap;
  const _StopControl({required this.enabled, required this.stopping, this.onTap});

  @override
  Widget build(BuildContext context) {
    final active = enabled && !stopping;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: active ? 1 : 0.45,
          child: GestureDetector(
            onTap: active ? onTap : null,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: AppColors.orangeGradient,
                boxShadow: active ? AppShadows.orange : null,
              ),
              child: stopping
                  ? const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : const Icon(Icons.stop_rounded, size: 27, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text('停止保存', style: TextStyle(fontSize: 10.3, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
      ],
    );
  }
}
List<double> _aggregateWaveform(List<TrackState> tracks) => _combineWaveforms(tracks.map((t) => t.waveform).toList());

List<double> _aggregatePausedWaveform(List<TrackState> tracks) => _combineWaveforms(tracks.map((t) => t.pausedWaveform).toList());

List<double> _combineWaveforms(List<List<double>> waves) {
  var len = 0;
  for (final w in waves) {
    if (w.length > len) len = w.length;
  }
  if (len == 0) return const <double>[];
  final out = List<double>.filled(len, 0);
  for (final w in waves) {
    if (w.isEmpty) continue;
    for (var i = 0; i < len; i++) {
      final idx = w.length == len ? i : ((i / (len - 1)) * (w.length - 1)).round().clamp(0, w.length - 1);
      if (w[idx] > out[i]) out[i] = w[idx];
    }
  }
  return out;
}
