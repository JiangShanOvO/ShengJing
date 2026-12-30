import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

/// Non-destructive export panel: copies the session into another sample
/// rate / bit depth / container / bitrate with optional gain, gate-denoise,
/// low cut and limiter. Original tracks are never touched.
Future<Map<String, dynamic>?> showExportSheet(BuildContext context, RecorderController controller, SessionDetail detail) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (_) => _ExportSheet(controller: controller, detail: detail),
  );
}

class _ExportSheet extends StatefulWidget {
  final RecorderController controller;
  final SessionDetail detail;
  const _ExportSheet({required this.controller, required this.detail});

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  String _mode = 'tracks';
  late Set<String> _selected;
  String _container = 'wav';
  int _rate = 48000;
  int _bits = 24;
  int _bitrate = 128;
  int _channels = 1;
  bool _gainOn = false;
  double _gainDb = 0;
  bool _denoiseOn = false;
  bool _lowCutOn = false;
  double _lowCutHz = 80;
  bool _limiterOn = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selected = widget.detail.tracks.map((t) => t.id).toSet();
    final first = widget.detail.tracks.isNotEmpty ? widget.detail.tracks.first : null;
    if (first != null) {
      _rate = first.sampleRate;
      _channels = first.channels;
      _bits = first.bitDepth;
      if (_bits > 24) _bits = 24;
    }
  }

  ExportOptions get _options {
    final ids = widget.detail.tracks.where((t) => _selected.contains(t.id)).map((t) => t.id).toList();
    return ExportOptions(
      mode: _mode,
      trackIds: ids,
      container: _container,
      sampleRate: _rate,
      bitDepth: _bits,
      bitrateKbps: _bitrate,
      channels: _mode == 'mix' ? _channels : _channels,
      gainEnabled: _gainOn,
      gainDb: _gainDb,
      denoiseEnabled: _denoiseOn,
      lowCutEnabled: _lowCutOn,
      lowCutHz: _lowCutHz,
      limiterEnabled: _limiterOn,
    );
  }

  void _pickContainer(String c) {
    HapticFeedback.selectionClick();
    setState(() {
      _container = c;
      if (c == 'flac' || isLossyContainer(c)) _bits = 16;
      if (c == 'wav' && _bits == 32) _bits = 24;
      if (c == 'ogg') _rate = 48000;
      final rates = _exportRates(c);
      if (!rates.contains(_rate)) _rate = rates.contains(48000) ? 48000 : (rates.contains(44100) ? 44100 : rates.last);
      final brs = RecorderSpec.bitratesForContainer(c);
      if (!brs.contains(_bitrate)) _bitrate = RecorderSpec.defaultBitrate(c);
      _channels = _channels.clamp(1, 2).toInt();
    });
  }

  List<int> _exportRates(String c) {
    if (c == 'ogg') return const [48000];
    if (c == 'mp3') return RecorderSpec.mp3Rates;
    if (c == 'm4a' || c == 'aac') return RecorderSpec.aacRates;
    return const [8000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000];
  }

  List<int> _exportBits(String c) {
    if (c == 'wav') return const [16, 24];
    if (c == 'pcm') return const [16, 24, 32];
    return const [16];
  }

  Future<void> _run() async {
    if (_selected.isEmpty) {
      setState(() => _error = '请至少选择一条轨道');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    HapticFeedback.mediumImpact();
    try {
      final res = await widget.controller.exportSession(widget.detail.id, _options);
      if (!mounted) return;
      if (res['ok'] == true) {
        Navigator.of(context).pop(res);
      } else {
        setState(() {
          _busy = false;
          _error = res['error']?.toString() ?? '导出失败';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(e, fallback: '导出失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final h = media.size.height * 0.9;
    final tracks = widget.detail.tracks;
    final rates = _exportRates(_container);
    final bits = _exportBits(_container);
    final lossy = isLossyContainer(_container);
    return Container(
      height: h,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 14, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('导出为其他规格 / 格式', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                        SizedBox(height: 3),
                        Text('只生成新的导出副本，原始分轨文件保持不变', style: TextStyle(fontSize: 11.8, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  CircleIconButton(
                    icon: Icons.close_rounded,
                    size: 34,
                    iconSize: 18,
                    background: AppColors.sky50,
                    borderColor: AppColors.sky100,
                    onTap: _busy ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                children: [
                  _label('导出方式', _mode == 'tracks' ? '每轨单独文件' : '混合为 1 个文件'),
                  Row(
                    children: [
                      Expanded(child: _Choice(label: '分轨导出', selected: _mode == 'tracks', onTap: () => setState(() => _mode = 'tracks'))),
                      const SizedBox(width: 8),
                      Expanded(child: _Choice(label: '整组混音导出', selected: _mode == 'mix', onTap: () => setState(() => _mode = 'mix'))),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _label(_mode == 'mix' ? '参与混音的轨道' : '选择要导出的轨道', '${_selected.length}/${tracks.length} 轨'),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final t in tracks)
                        PrimaryActionChip(
                          label: '${t.index.toString().padLeft(2, '0')} ${t.name}',
                          selected: _selected.contains(t.id),
                          onTap: () {
                            setState(() {
                              if (_selected.contains(t.id)) {
                                _selected.remove(t.id);
                              } else {
                                _selected.add(t.id);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _label('目标格式', lossy ? '有损压缩' : '无损 / 原始'),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: const [
                      ['wav', 'WAV'],
                      ['flac', 'FLAC'],
                      ['pcm', 'RAW PCM'],
                      ['mp3', 'MP3'],
                      ['m4a', 'M4A (AAC)'],
                      ['aac', 'AAC (ADTS)'],
                      ['ogg', 'OGG (Opus)'],
                    ].map((e) => PrimaryActionChip(label: e[1], selected: _container == e[0], onTap: () => _pickContainer(e[0]))).toList(),
                  ),
                  if (lossy) ...[
                    const SizedBox(height: 14),
                    _label('编码码率', '$_bitrate kbps'),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: RecorderSpec.bitratesForContainer(_container).map((br) {
                        return PrimaryActionChip(label: '$br', selected: _bitrate == br, onTap: () => setState(() => _bitrate = br));
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _label('目标采样率', formatKhz(_rate)),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: rates.map((r) => PrimaryActionChip(label: formatKhz(r), selected: _rate == r, onTap: () => setState(() => _rate = r))).toList(),
                  ),
                  const SizedBox(height: 14),
                  _label('目标位深', bitDepthLabel(_bits)),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: bits.map((b) => PrimaryActionChip(label: bitDepthLabel(b), selected: _bits == b, onTap: () => setState(() => _bits = b))).toList(),
                  ),
                  const SizedBox(height: 14),
                  _label('目标声道', _mode == 'mix' ? channelLabel(_channels) : '每条轨 ${channelLabel(_channels)}'),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [1, 2].map((ch) => PrimaryActionChip(label: channelLabel(ch), selected: _channels == ch, onTap: () => setState(() => _channels = ch))).toList(),
                  ),
                  const SizedBox(height: 18),
                  Container(height: 1, color: AppColors.line),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(Icons.auto_fix_high_rounded, size: 17, color: AppColors.blue700),
                      const SizedBox(width: 6),
                      Text('选择性处理（仅导出副本）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('以下处理只写进导出文件；录音与原始分轨不会被修改。不开启即原样转换。', style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.4)),
                  const SizedBox(height: 6),
                  _EffectTile(
                    title: '增益',
                    subtitle: _gainOn ? '${_gainDb >= 0 ? '+' : ''}${_gainDb.toStringAsFixed(1)} dB' : '保持原始电平',
                    enabled: _gainOn,
                    onChanged: (v) => setState(() => _gainOn = v),
                    trailing: _gainOn
                        ? Row(
                            children: [
                              Expanded(
                                child: Slider(
                                  value: _gainDb.clamp(-24.0, 24.0).toDouble(),
                                  min: -24,
                                  max: 24,
                                  divisions: 96,
                                  activeColor: AppColors.blue600,
                                  inactiveColor: AppColors.sky150,
                                  onChanged: (v) => setState(() => _gainDb = v),
                                ),
                              ),
                              SizedBox(
                                width: 54,
                                child: Text('${_gainDb >= 0 ? '+' : ''}${_gainDb.toStringAsFixed(1)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                              ),
                            ],
                          )
                        : null,
                  ),
                  _EffectTile(
                    title: '降噪（噪声门）',
                    subtitle: '对安静段做 −42 dB 下行扩展，压低底噪；不是谱减降噪',
                    enabled: _denoiseOn,
                    onChanged: (v) => setState(() => _denoiseOn = v),
                  ),
                  _EffectTile(
                    title: '低切',
                    subtitle: '切除 ${_lowCutHz.round()} Hz 以下低频（扫除拿麦/空调隆隆声）',
                    enabled: _lowCutOn,
                    onChanged: (v) => setState(() => _lowCutOn = v),
                    trailing: _lowCutOn
                        ? Wrap(
                            spacing: 6,
                            children: [40, 80, 120, 200].map((hz) => PrimaryActionChip(label: '$hz Hz', selected: _lowCutHz.round() == hz, onTap: () => setState(() => _lowCutHz = hz.toDouble()))).toList(),
                          )
                        : null,
                  ),
                  _EffectTile(
                    title: '限幅',
                    subtitle: '峰值限制在 −1 dBFS，避免导出增益后破音',
                    enabled: _limiterOn,
                    onChanged: (v) => setState(() => _limiterOn = v),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    NoticeBox(text: _error!, tone: 'danger', dense: true),
                  ],
                  const SizedBox(height: 12),
                  GradientButton(
                    label: _busy ? '正在导出…' : '开始导出到 下载/声镜/导出',
                    icon: Icons.ios_share_rounded,
                    loading: _busy,
                    onTap: _busy ? null : _run,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '导出会按目标规格进行流式重采样/位深转换/编码，长录音需要一些时间，请保持应用在前台。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String title, String trailing) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const Spacer(),
          Text(trailing, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.blue700)),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Choice({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.sky100 : AppColors.sky50,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.sky150, width: selected ? 1.5 : 1),
        ),
        child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? AppColors.blue800 : AppColors.inkSoft)),
      ),
    );
  }
}

class _EffectTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final Widget? trailing;
  const _EffectTile({required this.title, required this.subtitle, required this.enabled, required this.onChanged, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: enabled ? AppColors.sky50 : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: enabled ? AppColors.sky200 : AppColors.line),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.35)),
                  ],
                ),
              ),
              Switch(value: enabled, activeThumbColor: Colors.white, activeTrackColor: AppColors.blue600, onChanged: onChanged),
            ],
          ),
          if (trailing != null && enabled) Padding(padding: const EdgeInsets.only(top: 4, right: 4), child: trailing!),
        ],
      ),
    );
  }
}