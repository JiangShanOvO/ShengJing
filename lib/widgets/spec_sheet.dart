import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

Future<void> showSpecSheet(BuildContext context, RecorderController controller, {bool initialCustom = false}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (_) => SpecSheet(controller: controller, initialCustom: initialCustom),
  );
}

class SpecSheet extends StatefulWidget {
  final RecorderController controller;
  final bool initialCustom;

  SpecSheet({super.key, required this.controller, this.initialCustom = false});

  @override
  State<SpecSheet> createState() => _SpecSheetState();
}

class _SpecSheetState extends State<SpecSheet> {
  late int _tab;
  late final TextEditingController _rateCtrl;
  late int _bitDepth;
  late int _channels;
  late String _container;
  late int _bitrate;
  String? _rateError;

  bool get _flacAvailable => widget.controller.info.flacEncoderAvailable;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    final base = c.spec.isCustom ? c.spec : c.customSpec;
    _rateCtrl = TextEditingController(text: '${base.sampleRate}');
    _bitDepth = base.bitDepth;
    _channels = base.channels;
    _container = base.container;
    _bitrate = base.bitrateKbps > 0 ? base.bitrateKbps : RecorderSpec.defaultBitrate(_container);
    if (_container == 'flac') {
      if (!_flacAvailable) {
        _container = 'wav';
        if (_bitDepth == 32) _bitDepth = 24;
      } else {
        _bitDepth = 16;
      }
    }
    if (_container == 'wav' && _bitDepth == 32) _bitDepth = 24;
    if (_container == 'mp3' && !RecorderSpec.mp3Rates.contains(int.tryParse(_rateCtrl.text.trim()) ?? 0)) {
      _rateCtrl.text = '44100';
    }
    if (_container == 'aac' && !RecorderSpec.aacRates.contains(int.tryParse(_rateCtrl.text.trim()) ?? 0)) {
      _rateCtrl.text = '48000';
    }
    _bitrate = RecorderSpec.bitratesForContainer(_container).contains(_bitrate) ? _bitrate : RecorderSpec.defaultBitrate(_container);
    _tab = widget.initialCustom ? 1 : 0;
  }

  @override
  void dispose() {
    _rateCtrl.dispose();
    super.dispose();
  }

  int? get _parsedRate {
    final v = int.tryParse(_rateCtrl.text.trim());
    if (v == null) return null;
    if (v < 8000 || v > 384000) return null;
    return v;
  }

  void _selectPreset(RecorderSpec p) {
    if (p.container == 'flac' && !_flacAvailable) {
      _toast('当前设备缺少系统 FLAC 编码器，请改用 WAV 或 RAW PCM');
      return;
    }
    HapticFeedback.selectionClick();
    widget.controller.applySpec(p, presetId: p.id);
    Navigator.of(context).pop();
  }

  void _toast(String msg) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }

  void _setContainer(String c) {
    if (c == 'flac' && !_flacAvailable) {
      _toast('当前设备缺少系统 FLAC 编码器，无法创建 .flac 文件');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _container = c;
      if (c == 'flac' || isLossyContainer(c)) _bitDepth = 16;
      if (c == 'wav' && _bitDepth == 32) _bitDepth = 24;
      if (c == 'ogg') _rateCtrl.text = '48000';
      if (c == 'mp3' && !RecorderSpec.mp3Rates.contains(int.tryParse(_rateCtrl.text.trim()) ?? 0)) _rateCtrl.text = '44100';
      if (c == 'aac' && !RecorderSpec.aacRates.contains(int.tryParse(_rateCtrl.text.trim()) ?? 0)) _rateCtrl.text = '48000';
      final opts = RecorderSpec.bitratesForContainer(c);
      if (!opts.contains(_bitrate)) _bitrate = RecorderSpec.defaultBitrate(c);
      _rateError = null;
    });
  }

  void _setBits(int bits) {
    if ((_container == 'flac' || isLossyContainer(_container)) && bits != 16) {
      _toast('${containerLabel(_container)} 当前以 16-bit PCM 采集后编码；如需 24/32-bit 请选择 WAV 或 RAW PCM');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _bitDepth = bits;
      if (bits == 32 && _container != 'pcm') _container = 'pcm';
    });
  }

  void _applyCustom() {
    final rate = int.tryParse(_rateCtrl.text.trim());
    if (rate == null || rate < 8000 || rate > 384000) {
      setState(() => _rateError = '请输入 8,000–384,000 之间的采样率');
      return;
    }
    if (_container == 'flac' && !_flacAvailable) {
      _toast('当前设备缺少系统 FLAC 编码器，请改用 WAV、RAW PCM 或 MP3');
      return;
    }
    if (_container == 'mp3' && !RecorderSpec.mp3Rates.contains(rate)) {
      setState(() => _rateError = 'MP3 仅支持 ${RecorderSpec.mp3Rates.map(formatKhzNum).join(' / ')} kHz 采样率');
      return;
    }
    if (_container == 'aac' && !RecorderSpec.aacRates.contains(rate)) {
      setState(() => _rateError = 'AAC 仅支持 ${RecorderSpec.aacRates.map(formatKhzNum).join(' / ')} kHz 采样率');
      return;
    }
    final spec = RecorderSpec(
      id: 'custom',
      name: '自定义规格',
      desc: '自行设定采样率、位深、声道、格式与码率',
      tag: '自定义',
      sampleRate: _container == 'ogg' ? 48000 : rate,
      bitDepth: isLossyContainer(_container) || _container == 'flac' ? 16 : _bitDepth,
      channels: _channels,
      container: _container,
      bitrateKbps: RecorderSpec.ratesForContainer(_container).isNotEmpty ? _bitrate : 0,
      isCustom: true,
    ).normalized();
    widget.controller.applyCustomSpec(spec);
    HapticFeedback.lightImpact();
    Navigator.of(context).pop();
  }

  void _resetDefaults() {
    setState(() {
      _rateCtrl.text = '48000';
      _bitDepth = 24;
      _channels = 1;
      _container = 'wav';
      _bitrate = 128;
      _rateError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final insets = media.viewInsets.bottom;
    final maxHeight = math.max(360.0, media.size.height - insets - 16);
    final sheetHeight = math.min(media.size.height * 0.88, maxHeight);
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: Container(
        height: sheetHeight,
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          boxShadow: [BoxShadow(color: Color(0x262C5D83), blurRadius: 36, offset: Offset(0, -8))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SizedBox(height: 10),
            Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 14, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('录制规格', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                        SizedBox(height: 3),
                        Text('无损 / 有损格式预设，也可自定义采样率、位深与码率', style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.3)),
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
            Padding(
              padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
              child: Container(
                padding: EdgeInsets.all(4),
                decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(15), border: Border.all(color: AppColors.sky150)),
                child: Row(
                  children: [
                    Expanded(child: _TabButton(label: '常用预设', icon: Icons.bolt_rounded, selected: _tab == 0, onTap: () => setState(() => _tab = 0))),
                    Expanded(child: _TabButton(label: '自定义规格', icon: Icons.tune_rounded, selected: _tab == 1, onTap: () => setState(() => _tab = 1))),
                  ],
                ),
              ),
            ),
            Expanded(child: _tab == 0 ? _buildPresetList() : _buildCustomForm()),
          ],
        ),
      ),
    );
  }

  Widget _buildPresetList() {
    final controller = widget.controller;
    return ListView(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 22),
      children: [
        NoticeBox(
          text: '录音阶段不做增益、降噪或混音：WAV / RAW 为未加工的原始 PCM，FLAC 为无损压缩；MP3 由内置 LAME 软件编码器生成；M4A / AAC(ADTS) 与 OGG(Opus) 由系统硬件编码器生成，均为有损格式。',
          tone: 'info',
          icon: Icons.verified_user_rounded,
          dense: true,
        ),
        const SizedBox(height: 12),
        ...RecorderSpec.presets.map((p) {
          final disabled = p.container == 'flac' && !controller.info.flacEncoderAvailable;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _PresetCard(
              preset: p,
              selected: controller.selectedPresetId == p.id,
              disabled: disabled,
              disabledNote: disabled ? '当前设备没有系统 FLAC 编码器' : null,
              onTap: () => _selectPreset(p),
            ),
          );
        }),
        const SizedBox(height: 2),
        GestureDetector(
          onTap: () => setState(() => _tab = 1),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              color: AppColors.sky50,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.sky200),
            ),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 20, color: AppColors.blue700),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('自定义录制规格', style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      SizedBox(height: 2),
                      Text('自由设定采样率、位深、声道、格式与码率', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 22, color: AppColors.blue700),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCustomForm() {
    final currentRate = _parsedRate;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const _FieldLabel(title: '采样率', trailing: '8,000 – 384,000 Hz'),
        TextField(
          controller: _rateCtrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, fontFeatures: [FontFeature.tabularFigures()]),
          decoration: InputDecoration(
            hintText: '48000',
            suffixText: 'Hz',
            suffixStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.muted),
            errorText: _rateError,
          ),
          onChanged: (_) => setState(() => _rateError = null),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: RecorderSpec.ratesForContainer(_container).length,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (context, index) {
              final rate = RecorderSpec.ratesForContainer(_container)[index];
              final selected = currentRate == rate;
              return PrimaryActionChip(
                label: formatKhz(rate),
                selected: selected,
                onTap: () => setState(() {
                  _rateCtrl.text = '$rate';
                  _rateError = null;
                }),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '内置麦克风通常支持 8–48 kHz；96 kHz 及以上需外接声卡声明支持。Opus/OGG 固定 48 kHz；若设备能力低于所选规格，会自动按设备实际能力降级录制并提示。',
          style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.45),
        ),
        const SizedBox(height: 18),

        _FieldLabel(title: '位深', trailing: _container == 'wav' ? '16 / 24-bit' : _container == 'pcm' ? '16 / 24 / 32f' : '该格式固定 16-bit'),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(15), border: Border.all(color: AppColors.sky150)),
          child: Row(
            children: [
              Expanded(child: _SegChoice(label: '16-bit', selected: _bitDepth == 16, onTap: () => _setBits(16))),
              Expanded(child: _SegChoice(label: '24-bit', selected: _bitDepth == 24, dimmed: _container != 'wav' && _container != 'pcm', onTap: () => _setBits(24))),
              Expanded(child: _SegChoice(label: '32-bit float', selected: _bitDepth == 32, dimmed: _container != 'pcm', onTap: () => _setBits(32))),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '16-bit / 24-bit 为整数 PCM；32-bit 为 float32，仅部分外接声卡或机型支持。切换到 32-bit 时会自动改用 RAW PCM 保存。',
          style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.45),
        ),
        const SizedBox(height: 18),

        const _FieldLabel(title: '声道', trailing: '每轨声道'),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(15), border: Border.all(color: AppColors.sky150)),
          child: Row(
            children: [
              Expanded(child: _SegChoice(label: '单声道', selected: _channels == 1, onTap: () => setState(() => _channels = 1))),
              Expanded(child: _SegChoice(label: '立体声', selected: _channels == 2, onTap: () => setState(() => _channels = 2))),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '内置双麦同时勾选时会自动拆为两条单声道分轨（L / R）；蓝牙耳麦固定为 SCO 单声道；立体声设置对 USB 声卡等外接设备生效。',
          style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.45),
        ),
        const SizedBox(height: 18),

        const _FieldLabel(title: '保存格式', trailing: '无损 / 有损'),
        Row(
          children: [
            Expanded(child: _FormatTile(title: 'WAV', subtitle: '无损 PCM 容器', icon: Icons.description_outlined, selected: _container == 'wav', onTap: () => _setContainer('wav'))),
            const SizedBox(width: 7),
            Expanded(child: _FormatTile(title: 'FLAC', subtitle: _flacAvailable ? '无损压缩' : '系统无编码器', icon: Icons.layers_rounded, selected: _container == 'flac', disabled: !_flacAvailable, onTap: () => _setContainer('flac'))),
            const SizedBox(width: 7),
            Expanded(child: _FormatTile(title: 'RAW', subtitle: 'PCM 裸流', icon: Icons.memory_rounded, selected: _container == 'pcm', onTap: () => _setContainer('pcm'))),
          ],
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            Expanded(child: _FormatTile(title: 'M4A', subtitle: 'AAC 有损压缩', icon: Icons.audio_file_rounded, selected: _container == 'm4a', onTap: () => _setContainer('m4a'))),
            const SizedBox(width: 7),
            Expanded(child: _FormatTile(title: 'AAC', subtitle: 'ADTS 裸流', icon: Icons.audiotrack_rounded, selected: _container == 'aac', onTap: () => _setContainer('aac'))),
            const SizedBox(width: 7),
            Expanded(child: _FormatTile(title: 'MP3', subtitle: '通用有损格式', icon: Icons.music_note_rounded, selected: _container == 'mp3', onTap: () => _setContainer('mp3'))),
          ],
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            Expanded(child: _FormatTile(title: 'OGG', subtitle: 'Opus 有损压缩', icon: Icons.waves_rounded, selected: _container == 'ogg', onTap: () => _setContainer('ogg'))),
            const SizedBox(width: 7),
            const Expanded(child: SizedBox.shrink()),
            const SizedBox(width: 7),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        if (isLossyContainer(_container)) ...[
          const SizedBox(height: 18),
          _FieldLabel(title: '编码码率', trailing: _container == 'ogg' ? 'Opus 24–256 kbps' : _container == 'mp3' ? 'MP3 32–320 kbps' : 'AAC 32–320 kbps'),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: RecorderSpec.bitratesForContainer(_container).map((br) {
              return PrimaryActionChip(
                label: '$br kbps',
                selected: _bitrate == br,
                onTap: () => setState(() => _bitrate = br),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Text(
            'MP3 由内置软件编码器 LAME 生成（长录音保存时会比 WAV 慢）；AAC / M4A / OGG 由手机系统硬件编码器直接编码原始 PCM。若某机型不支持对应系统编码器，会自动回退保存为 WAV 16-bit 并在会话中提示。',
            style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.45),
          ),
        ],
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
          decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.sky150)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.blue700),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '将保存为 ${currentRate == null ? '无效采样率' : formatKhz(currentRate)} · ${bitDepthLabel(_bitDepth)} · ${channelLabel(_channels)} · ${containerLabel(_container)}',
                      style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.35),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '文件扩展名 .${containerExtension(_container)} · 每轨独立文件 · 应用层不做任何音频处理',
                      style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_container == 'pcm') ...[
          const SizedBox(height: 8),
          Text(
            _bitDepth == 32
                ? 'RAW 32-bit 为小端 float32（IEEE 754）裸流，无文件头；精确参数记录在会话清单中。'
                : 'RAW 为无文件头的小端有符号 PCM 裸流（.pcm）；采样率、位深、声道数记录在会话清单中。',
            style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.4),
          ),
        ],
        const SizedBox(height: 20),
        GradientButton(label: '应用自定义规格', icon: Icons.check_rounded, onTap: _applyCustom),
        const SizedBox(height: 4),
        Center(
          child: TextButton(
            onPressed: _resetDefaults,
            child: const Text('恢复默认：48 kHz · 24-bit · 单声道 · WAV'),
          ),
        ),
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        height: 40,
        decoration: BoxDecoration(
          color: selected ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          boxShadow: selected ? AppShadows.soft : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: selected ? AppColors.blue700 : AppColors.muted),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: selected ? AppColors.blue700 : AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  final RecorderSpec preset;
  final bool selected;
  final bool disabled;
  final String? disabledNote;
  final VoidCallback onTap;

  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.disabled,
    this.disabledNote,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: disabled ? 0.55 : 1,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? AppColors.sky50 : Colors.white,
          borderRadius: BorderRadius.circular(19),
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.5 : 1),
          boxShadow: selected ? AppShadows.soft : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: selected ? AppColors.blue600 : AppColors.sky100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.graphic_eq_rounded, size: 20, color: selected ? AppColors.white : AppColors.blue700),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                preset.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Pill(text: preset.tag, fontSize: 9.8, padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3), fg: selected ? AppColors.blue700 : AppColors.blue600, bg: selected ? AppColors.white : AppColors.sky50),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(preset.desc, style: TextStyle(fontSize: 11.6, color: AppColors.muted, height: 1.35)),
                        const SizedBox(height: 6),
                        Text(
                          preset.fullFormat,
                          style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3),
                        ),
                        if (disabledNote != null) ...[
                          const SizedBox(height: 4),
                          Text(disabledNote!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.warn)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected ? AppColors.blue600 : Colors.white,
                        border: Border.all(color: selected ? AppColors.blue600 : AppColors.lineStrong, width: 1.5),
                      ),
                      child: selected ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String title;
  final String? trailing;
  const _FieldLabel({required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 2, right: 2),
      child: Row(
        children: [
          Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const Spacer(),
          if (trailing != null) Text(trailing!, style: TextStyle(fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class _SegChoice extends StatelessWidget {
  final String label;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  const _SegChoice({required this.label, required this.selected, this.dimmed = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: dimmed && !selected ? 0.45 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 40,
          decoration: BoxDecoration(
            color: selected ? AppColors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: selected ? AppShadows.soft : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: selected ? AppColors.blue700 : AppColors.muted),
          ),
        ),
      ),
    );
  }
}

class _FormatTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;

  const _FormatTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    this.disabled = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: disabled ? 0.45 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? AppColors.sky50 : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.5 : 1),
          ),
          child: Column(
            children: [
              Icon(icon, size: 19, color: selected ? AppColors.blue700 : AppColors.muted),
              const SizedBox(height: 5),
              Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? AppColors.blue800 : AppColors.ink, height: 1.2)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 9.8, color: AppColors.muted, height: 1.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}