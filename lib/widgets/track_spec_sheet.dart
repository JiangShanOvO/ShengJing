import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

/// Per-track recording spec sheet: lets one track use its own format, sample
/// rate, bit depth, channel layout and bitrate while other tracks keep theirs.
Future<void> showTrackSpecSheet(BuildContext context, RecorderController controller, PlannedTrack track) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (_) => _TrackSpecSheet(controller: controller, track: track),
  );
}

class _TrackSpecSheet extends StatefulWidget {
  final RecorderController controller;
  final PlannedTrack track;
  _TrackSpecSheet({required this.controller, required this.track});

  @override
  State<_TrackSpecSheet> createState() => _TrackSpecSheetState();
}

class _TrackSpecSheetState extends State<_TrackSpecSheet> {
  late String _container;
  late int _rate;
  late int _bits;
  late int _channels;
  late int _bitrate;

  bool get _isScreen => widget.track.category == 'screen';

  @override
  void initState() {
    super.initState();
    final base = (widget.controller.trackOverrides[widget.track.slotKey] ?? widget.controller.effectiveSpecForSlot(widget.track.slotKey)).normalized();
    _container = base.container;
    _rate = widget.controller.effectiveSpecForSlot(widget.track.slotKey).sampleRate;
    _bits = base.bitDepth;
    _channels = base.channels;
    _bitrate = base.bitrateKbps > 0 ? base.bitrateKbps : RecorderSpec.defaultBitrate(_container);
    final ratesForContainer = RecorderSpec.ratesForContainer(_container);
    if (!ratesForContainer.contains(_rate)) {
      _rate = ratesForContainer.contains(48000) ? 48000 : (ratesForContainer.contains(44100) ? 44100 : ratesForContainer.last);
    }
  }

  RecorderSpec get _draft => RecorderSpec(
        id: 'track-${widget.track.slotKey}',
        name: '轨道独立规格',
        desc: '${widget.track.name} 独立使用的录制规格',
        tag: '独立',
        sampleRate: _isScreen ? 48000 : _rate,
        bitDepth: _bits,
        channels: _isScreen ? 2 : _channels,
        container: _container,
        bitrateKbps: _bitrate,
        isCustom: true,
      ).normalized();

  void _pickContainer(String c) {
    HapticFeedback.selectionClick();
    setState(() {
      _container = c;
      if (c == 'flac' || isLossyContainer(c)) _bits = 16;
      if (c == 'wav' && _bits == 32) _bits = 24;
      if (c == 'ogg') _rate = 48000;
      final rates = RecorderSpec.ratesForContainer(c);
      if (!rates.contains(_rate)) _rate = rates.contains(48000) ? 48000 : (rates.contains(44100) ? 44100 : rates.last);
      final brs = RecorderSpec.bitratesForContainer(c);
      if (!brs.contains(_bitrate)) _bitrate = RecorderSpec.defaultBitrate(c);
    });
  }

  void _apply() {
    HapticFeedback.lightImpact();
    widget.controller.setTrackOverride(widget.track.slotKey, _draft);
    Navigator.of(context).pop();
  }

  void _followGlobal() {
    widget.controller.clearTrackOverride(widget.track.slotKey);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxH = media.size.height * 0.86;
    final draft = _draft;
    final hasOverride = widget.controller.trackOverrides.containsKey(widget.track.slotKey);
    final rates = RecorderSpec.ratesForContainer(_container);
    final bits = RecorderSpec.bitsForContainer(_container);
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 10),
            Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 14, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('本轨独立规格', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                        SizedBox(height: 3),
                        Text('仅作用于「${widget.track.name}」，其余音轨继续跟随全局规格', style: TextStyle(fontSize: 11.8, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  CircleIconButton(
                    icon: Icons.close_rounded,
                    size: 34,
                    iconSize: 18,
                    background: AppColors.sky50,
                    borderColor: AppColors.sky100,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
                children: [
                  if (_isScreen) ...[
                    NoticeBox(text: '屏幕音频轨固定以 48 kHz · 16-bit · 立体声采集，不可更改。', tone: 'info', dense: true),
                    const SizedBox(height: 10),
                  ],
                  _label('录制格式', draft.isLossy ? '有损压缩' : '无损 / 原始'),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: const [
                      ['wav', 'WAV'],
                      ['flac', 'FLAC'],
                      ['pcm', 'RAW'],
                      ['mp3', 'MP3'],
                      ['m4a', 'M4A (AAC)'],
                      ['aac', 'AAC (ADTS)'],
                      ['ogg', 'OGG (Opus)'],
                    ].map((e) => PrimaryActionChip(label: e[1], selected: _container == e[0], onTap: _isScreen ? null : () => _pickContainer(e[0]))).toList(),
                  ),
                  if (draft.isLossy) ...[
                    const SizedBox(height: 14),
                    _label('码率', '${draft.bitrateKbps} kbps'),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: RecorderSpec.bitratesForContainer(_container).map((br) {
                        return PrimaryActionChip(label: '$br', selected: _bitrate == br, onTap: _isScreen ? null : () => setState(() => _bitrate = br));
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _label('采样率', formatKhz(_rate)),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: rates.map((r) {
                      return PrimaryActionChip(label: formatKhz(r), selected: _rate == r, onTap: _isScreen ? null : () => setState(() => _rate = r));
                    }).toList(),
                  ),
                  if (!_isScreen) ...[
                    const SizedBox(height: 14),
                    _label('位深', bitDepthLabel(_bits)),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: bits.map((b) {
                        return PrimaryActionChip(label: bitDepthLabel(b), selected: _bits == b, onTap: () => setState(() => _bits = b));
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    _label('每轨声道', channelLabel(_channels)),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [1, 2].map((ch) {
                        return PrimaryActionChip(label: channelLabel(ch), selected: _channels == ch, onTap: () => setState(() => _channels = ch));
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.sky150)),
                    child: Row(
                      children: [
                        Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.blue700),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '将录制为 ${draft.fullFormat}',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '若该轨所接设备能力低于所选规格，会自动按设备实际能力降级录制并在音轨卡片标注，不会阻止录音。每轨先写原始时间线，停止时按各自格式独立编码、独立保存为分轨文件。',
                    style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.45),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (hasOverride)
                        Expanded(
                          child: SoftButton(
                            label: '重置为跟随全局',
                            icon: Icons.restart_alt_rounded,
                            bg: AppColors.sky50,
                            fg: AppColors.blue700,
                            onTap: _followGlobal,
                          ),
                        ),
                      if (hasOverride) const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: GradientButton(label: '应用到本轨', icon: Icons.check_rounded, onTap: _apply),
                      ),
                    ],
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