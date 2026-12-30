import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';
import 'common.dart';

class _ConvertPreset {
  final String label;
  final String container;
  final int rate;
  final int bits;
  final int bitrate;
  final int channels;
  _ConvertPreset(this.label, this.container, this.rate, this.bits, this.bitrate, this.channels);
}

List<_ConvertPreset> _convertPresets = <_ConvertPreset>[
  _ConvertPreset('MP3 320k', 'mp3', 48000, 16, 320, 2),
  _ConvertPreset('MP3 192k', 'mp3', 44100, 16, 192, 2),
  _ConvertPreset('AAC 192k', 'm4a', 48000, 16, 192, 2),
  _ConvertPreset('WAV 24-bit', 'wav', 48000, 24, 0, 2),
  _ConvertPreset('WAV 16-bit', 'wav', 44100, 16, 0, 2),
  _ConvertPreset('FLAC 16-bit', 'flac', 48000, 16, 0, 2),
  _ConvertPreset('Opus 128k', 'ogg', 48000, 16, 128, 2),
];

/// 自定义转换输出规格：格式 / 采样率 / 位深 / 码率 / 声道。
Future<RecorderSpec?> showConvertSpecSheet(BuildContext context, RecorderSpec initial) {
  return showModalBottomSheet<RecorderSpec>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (_) => _ConvertSpecSheet(initial: initial),
  );
}

class _ConvertSpecSheet extends StatefulWidget {
  final RecorderSpec initial;
  _ConvertSpecSheet({required this.initial});

  @override
  State<_ConvertSpecSheet> createState() => _ConvertSpecSheetState();
}

class _ConvertSpecSheetState extends State<_ConvertSpecSheet> {
  late String _container;
  late int _rate;
  late int _bits;
  late int _bitrate;
  late int _channels;

  @override
  void initState() {
    super.initState();
    _container = widget.initial.container;
    _rate = widget.initial.sampleRate;
    _bits = widget.initial.bitDepth;
    _bitrate = widget.initial.bitrateKbps > 0 ? widget.initial.bitrateKbps : RecorderSpec.defaultBitrate(_container);
    _channels = widget.initial.channels.clamp(1, 2);
    _normalize();
  }

  void _normalize() {
    final c = _container.toLowerCase();
    final rates = RecorderSpec.ratesForContainer(c);
    if (c == 'ogg') _rate = 48000;
    if (!rates.contains(_rate)) _rate = rates.contains(48000) ? 48000 : (rates.contains(44100) ? 44100 : rates.last);
    final bits = RecorderSpec.bitsForContainer(c);
    if (!bits.contains(_bits)) _bits = bits.contains(24) ? 24 : bits.first;
    if (isLossyContainer(c)) {
      final brs = RecorderSpec.bitratesForContainer(c);
      if (!brs.contains(_bitrate)) _bitrate = RecorderSpec.defaultBitrate(c);
    } else {
      _bitrate = 0;
    }
    if (_channels != 1 && _channels != 2) _channels = 2;
  }

  void _setContainer(String c) {
    setState(() {
      _container = c;
      _normalize();
    });
  }

  void _applyPreset(_ConvertPreset p) {
    setState(() {
      _container = p.container;
      _rate = p.rate;
      _bits = p.bits;
      _bitrate = p.bitrate;
      _channels = p.channels;
      _normalize();
    });
  }

  RecorderSpec _result() {
    _normalize();
    return RecorderSpec(
      id: 'convert_target',
      name: '自定义输出规格',
      desc: '',
      tag: '',
      sampleRate: _rate,
      bitDepth: _bits,
      channels: _channels,
      container: _container,
      bitrateKbps: isLossyContainer(_container) ? _bitrate : 0,
      isCustom: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.9;
    final c = _container.toLowerCase();
    final lossy = isLossyContainer(c);
    final rates = RecorderSpec.ratesForContainer(c);
    final bits = RecorderSpec.bitsForContainer(c);
    final bitrates = RecorderSpec.bitratesForContainer(c);
    final spec = _result();

    return Container(
      padding: EdgeInsets.fromLTRB(18, 10, 18, 14 + bottom),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x262C9DFF), blurRadius: 30, offset: Offset(0, -8))],
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
            SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                  child: Icon(Icons.tune_rounded, size: 20, color: AppColors.blue700),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('输出规格', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                      SizedBox(height: 2),
                      Text('格式、采样率、位深、码率与声道均可自定义', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
                    ],
                  ),
                ),
                IconButton(onPressed: () => Navigator.of(context).pop(), icon: Icon(Icons.close_rounded, color: AppColors.muted), tooltip: '关闭'),
              ],
            ),
            SizedBox(height: 4),
            Flexible(
              child: SingleChildScrollView(
                physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('快捷预设'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _convertPresets.map((p) {
                        final active = p.container == _container && p.rate == _rate && p.bits == _bits && p.channels == _channels && (!isLossyContainer(p.container) || p.bitrate == _bitrate);
                        return _ChoiceChip(label: p.label, selected: active, onTap: () => _applyPreset(p));
                      }).toList(),
                    ),
                    _label('输出格式'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <String>['wav', 'flac', 'mp3', 'm4a', 'aac', 'ogg', 'pcm'].map((k) {
                        return _ChoiceChip(
                          label: _containerName(k),
                          sub: _containerKind(k),
                          selected: _container == k,
                          onTap: () => _setContainer(k),
                        );
                      }).toList(),
                    ),
                    _label('采样率'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: rates.map((r) {
                        return _ChoiceChip(label: formatKhzNum(r), sub: 'kHz', selected: _rate == r, onTap: () => setState(() => _rate = r));
                      }).toList(),
                    ),
                    _label('位深'),
                    if (bits.length <= 1)
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
                        child: Text('${bitDepthLabel(bits.first)}（${containerLabel(c)} 固定 16-bit 编码）', style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: bits.map((b) {
                          return _ChoiceChip(label: bitDepthLabel(b), selected: _bits == b, onTap: () => setState(() => _bits = b));
                        }).toList(),
                      ),
                    if (lossy) ...[
                      _label('码率'),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: bitrates.map((br) {
                          return _ChoiceChip(label: '$br', sub: 'kbps', selected: _bitrate == br, onTap: () => setState(() => _bitrate = br));
                        }).toList(),
                      ),
                    ],
                    _label('声道'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _ChoiceChip(label: '单声道', sub: 'Mono', selected: _channels == 1, onTap: () => setState(() => _channels = 1)),
                        _ChoiceChip(label: '立体声', sub: 'Stereo', selected: _channels == 2, onTap: () => setState(() => _channels = 2)),
                      ],
                    ),
                    if (c == 'pcm') ...[
                      SizedBox(height: 12),
                      NoticeBox(
                        text: 'RAW PCM 只有裸采样数据，没有文件头。之后导入或分析时需要手动指定相同的采样率、位深与声道数，否则会出现噪声或变调。',
                        tone: 'warn',
                        dense: true,
                      ),
                    ],
                    if (c == 'ogg') ...[
                      SizedBox(height: 12),
                      NoticeBox(text: 'Opus (.ogg) 固定使用 48 kHz 采样，码率 24–256 kbps。', tone: 'info', dense: true),
                    ],
                    if (c == 'flac') ...[
                      SizedBox(height: 12),
                      NoticeBox(text: 'FLAC 为 16-bit 无损压缩，可在保持无损的前提下明显减小体积。', tone: 'info', dense: true),
                    ],
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                      child: Row(
                        children: [
                          Icon(Icons.description_outlined, size: 16, color: AppColors.blue700),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              '输出：${spec.fullFormat}',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.35),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
                      child: Text('取消', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: GradientButton(
                    label: '使用此规格',
                    icon: Icons.check_rounded,
                    height: 46,
                    fontSize: 13.4,
                    onTap: () => Navigator.of(context).pop(_result()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _containerName(String k) => containerLabel(k);

  String _containerKind(String k) {
    if (k == 'wav') return '无损 PCM';
    if (k == 'flac') return '无损压缩';
    if (k == 'pcm') return '裸流';
    return '有损压缩';
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink)),
      );
}

class _ChoiceChip extends StatelessWidget {
  final String label;
  final String? sub;
  final bool selected;
  final VoidCallback onTap;
  const _ChoiceChip({required this.label, this.sub, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.sky100 : Colors.white,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.4 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w600, color: selected ? AppColors.blue800 : AppColors.inkSoft, height: 1.15),
            ),
            if (sub != null) ...[
              const SizedBox(width: 4),
              Text(sub!, style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w500, color: selected ? AppColors.blue700 : AppColors.muted, height: 1.15)),
            ],
          ],
        ),
      ),
    );
  }
}