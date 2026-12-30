import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../studio_models.dart';
import '../theme.dart';
import 'common.dart';
import 'convert_spec_sheet.dart';

// ---------------------------------------------------------------------------
// 导出面板
// ---------------------------------------------------------------------------
Future<bool> showStudioExportSheet(
  BuildContext context,
  StudioBridge bridge,
  Map<String, dynamic> project,
) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.38),
    builder: (_) => _ExportSheet(bridge: bridge, project: project),
  );
  return ok == true;
}

class _ExportSheet extends StatefulWidget {
  final StudioBridge bridge;
  final Map<String, dynamic> project;
  _ExportSheet({required this.bridge, required this.project});

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  late RecorderSpec _spec;
  String _mode = 'mix_stereo';
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _result;

  bool get _isMulti => widget.project['kind'] == 'multi';
  List<Map<String, dynamic>> get _tracks => trackListOf(widget.project);
  int get _audibleCount {
    final tracks = _tracks;
    final anySolo = tracks.any((t) => t['solo'] == true);
    return tracks.where((t) => t['mute'] != true && (!anySolo || t['solo'] == true)).length;
  }

  @override
  void initState() {
    super.initState();
    final rate = intOf(widget.project['sampleRate'], 48000);
    _spec = RecorderSpec(
      id: 'studio_export',
      name: '自定义输出规格',
      desc: '',
      tag: '',
      sampleRate: rate > 48000 ? 48000 : (rate < 44100 ? 44100 : rate),
      bitDepth: 24,
      channels: 2,
      container: 'wav',
      bitrateKbps: 0,
      isCustom: true,
    );
  }

  Future<void> _chooseSpec() async {
    final picked = await showConvertSpecSheet(context, _spec);
    if (picked != null && mounted) {
      setState(() {
        _spec = picked;
        if (_mode == 'multichannel' && _spec.container != 'wav') {
          _spec = RecorderSpec(
            id: _spec.id, name: _spec.name, desc: _spec.desc, tag: _spec.tag,
            sampleRate: _spec.sampleRate, bitDepth: _spec.bitDepth == 24 ? 24 : 16,
            channels: _spec.channels, container: 'wav', bitrateKbps: 0, isCustom: true,
          );
        }
      });
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final p = widget.project;
    final mode = _mode;
    final spec = _spec;
    final args = <String, dynamic>{
      'id': p['id'],
      'scope': mode == 'stems' ? 'tracks' : 'mix',
      'multiMode': mode == 'mix_mono' ? 'mono' : (mode == 'multichannel' ? 'multichannel' : 'stereo'),
      'container': mode == 'multichannel' ? 'wav' : spec.container,
      'sampleRate': spec.sampleRate,
      'bitDepth': spec.bitDepth,
      'bitrateKbps': spec.bitrateKbps,
      'channels': mode == 'mix_mono' ? 1 : 2,
    };
    final res = await widget.bridge.export(args);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res['ok'] == true) {
        _result = res;
      } else {
        _error = res['error']?.toString() ?? '导出失败';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.9;
    final tracks = _tracks;
    final audible = _audibleCount;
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100)))),
            SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 38, height: 38,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                  child: Icon(Icons.file_download_done_rounded, size: 20, color: AppColors.blue700),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_result != null ? '导出完成' : '导出音频', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                      SizedBox(height: 2),
                      Text(
                        _result != null ? '文件已保存到手机「下载/声镜/导出」' : '选择导出范围与输出规格，原工程与原始录音不会被覆盖',
                        style: TextStyle(fontSize: 10.8, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                if (_result == null)
                  IconButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), icon: Icon(Icons.close_rounded, color: AppColors.muted), tooltip: '关闭')
                else
                  SizedBox(width: 30),
              ],
            ),
            SizedBox(height: 10),
            Flexible(
              child: _result != null ? _buildResult() : SingleChildScrollView(
                physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Label('导出范围'),
                    Wrap(
                      spacing: 8, runSpacing: 8,
                      children: [
                        _chip('mix_stereo', _isMulti ? '混音 · 立体声' : '整段音频 · 立体声', Icons.graphic_eq_rounded),
                        _chip('mix_mono', _isMulti ? '混音 · 单声道' : '整段音频 · 单声道', Icons.multitrack_audio_rounded),
                        if (_isMulti) _chip('multichannel', '多声道（每轨 1 通道）', Icons.surround_sound_rounded),
                        if (_isMulti) _chip('stems', '分轨（每轨独立文件）', Icons.layers_rounded),
                      ],
                    ),
                    if (_mode == 'multichannel') ...[
                      SizedBox(height: 8),
                      NoticeBox(
                        text: '仅支持 WAV。当前静音/独奏规则下将写入 $audible 个声道（${audible > 8 ? '最多 8 声道，请减少音轨' : '${tracks.length} 条音轨中参与导出的数量'}）；单声道源居中，立体声源取左右平均；保留每轨增益、偏移与时间对齐。',
                        tone: audible > 8 || audible == 0 ? 'warn' : 'info',
                        dense: true,
                      ),
                    ],
                    if (_mode == 'stems') ...[
                      SizedBox(height: 8),
                      NoticeBox(text: '每条音轨单独生成一个文件，包含各自增益、声像与时间位置；文件名前会加序号。', tone: 'info', dense: true),
                    ],
                    const _Label('输出规格'),
                    AppCard(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      radius: 16,
                      shadow: false,
                      borderColor: AppColors.line,
                      onTap: _busy ? null : _chooseSpec,
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 18, color: AppColors.blue700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _mode == 'multichannel' ? 'WAV · ${formatKhz(_spec.sampleRate)} · ${bitDepthLabel(_spec.bitDepth == 24 ? 24 : 16)} · $audible 声道' : _spec.fullFormat,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3),
                                ),
                                const SizedBox(height: 2),
                                Text('支持 WAV / FLAC / MP3 / M4A / AAC / OGG / RAW，点击自定义', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                        ],
                      ),
                    ),
                    if (_mode == 'multichannel')
                      Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text('多声道导出固定为 WAV；采样率与位深可继续在规格中选择。', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                      ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      NoticeBox(text: _error!, tone: 'danger', dense: true),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_result == null)
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: _busy ? null : () => Navigator.of(context).pop(false),
                      child: Container(
                        height: 46, alignment: Alignment.center,
                        decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
                        child: Text('取消', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: GradientButton(
                      label: _busy ? '正在渲染导出…' : '开始导出',
                      icon: Icons.download_rounded,
                      loading: _busy,
                      height: 46,
                      fontSize: 13.4,
                      onTap: _busy ? null : _export,
                    ),
                  ),
                ],
              )
            else
              GradientButton(
                label: '完成',
                icon: Icons.check_rounded,
                height: 46,
                fontSize: 13.6,
                onTap: () => Navigator.of(context).pop(true),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String id, String label, IconData icon) {
    final sel = _mode == id;
    return GestureDetector(
      onTap: _busy ? null : () {
        setState(() {
          _mode = id;
          _error = null;
          if (id == 'multichannel' && _spec.container != 'wav') {
            _spec = RecorderSpec(
              id: _spec.id, name: _spec.name, desc: _spec.desc, tag: _spec.tag,
              sampleRate: _spec.sampleRate, bitDepth: _spec.bitDepth == 24 ? 24 : 16,
              channels: _spec.channels, container: 'wav', bitrateKbps: 0, isCustom: true,
            );
          }
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: sel ? AppColors.sky100 : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: sel ? AppColors.blue600 : AppColors.line, width: sel ? 1.4 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: sel ? AppColors.blue700 : AppColors.muted),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: sel ? AppColors.blue800 : AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }

  Widget _buildResult() {
    final filesRaw = _result?['files'];
    final files = filesRaw is List ? filesRaw.whereType<Map>().toList() : const <Map>[];
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.folder_rounded, size: 17, color: AppColors.blue700),
                    const SizedBox(width: 7),
                    Expanded(child: Text(_result?['folder']?.toString() ?? 'Download/声镜/导出', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.blue800))),
                  ],
                ),
                const SizedBox(height: 6),
                Text('共导出 ${files.length} 个文件 · ${_spec.channels == 1 ? '单声道' : '${_result?['channels'] ?? ''} 声道'} · ${_result?['sampleRate'] ?? ''} Hz', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ...files.map((f) => Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    Icon(Icons.audiotrack_rounded, size: 15, color: AppColors.blue600),
                    const SizedBox(width: 6),
                    Expanded(child: Text(f['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    Text(formatBytes(intOf(f['bytes'])), style: TextStyle(fontSize: 10, color: AppColors.muted)),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 效果器 / EQ / 预设 面板
// ---------------------------------------------------------------------------
Future<Map<String, dynamic>?> showStudioEffectSheet(
  BuildContext context,
  StudioBridge bridge, {
  required bool hasSelection,
  required bool stereo,
  Map<String, dynamic>? initialChain,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.38),
    builder: (_) => _EffectSheet(bridge: bridge, hasSelection: hasSelection, stereo: stereo, initialChain: initialChain),
  );
}

const Map<String, String> _eqLabels = <String, String>{
  'lowShelfDb': '低频搁架 120 Hz',
  'lowMidDb': '低中频 300 Hz',
  'midDb': '中频 1 kHz',
  'presenceDb': '临场感 3.5 kHz',
  'airDb': '空气感 10 kHz',
};

class _EffectSheet extends StatefulWidget {
  final StudioBridge bridge;
  final bool hasSelection;
  final bool stereo;
  final Map<String, dynamic>? initialChain;
  const _EffectSheet({required this.bridge, required this.hasSelection, required this.stereo, this.initialChain});

  @override
  State<_EffectSheet> createState() => _EffectSheetState();
}

class _EffectSheetState extends State<_EffectSheet> {
  int _tab = 0; // 0 普通 1 专业
  Map<String, dynamic> _chain = defaultEffectChain();
  List<Map<String, dynamic>> _builtin = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _custom = const <Map<String, dynamic>>[];
  String? _selectedPresetId;
  bool _selectionOnly = false;
  bool _loadingPresets = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectionOnly = widget.hasSelection;
    if (widget.initialChain != null && widget.initialChain!.isNotEmpty) {
      _chain = cloneChain(widget.initialChain);
      _selectedPresetId = '__track_chain__';
    } else {
      // 预置一点常用基础值，专业模式可直接调
      _chain['highpassHz'] = 80.0;
    }
    _loadPresets();
  }

  Future<void> _loadPresets() async {
    final res = await widget.bridge.getPresets();
    if (!mounted) return;
    final rawB = res['builtin'];
    final rawC = res['custom'];
    setState(() {
      _loadingPresets = false;
      _builtin = rawB is List ? rawB.whereType<Map>().map((e) => asStringMap(e)).toList() : const [];
      _custom = rawC is List ? rawC.whereType<Map>().map((e) => asStringMap(e)).toList() : const [];
      if (_selectedPresetId == null && _builtin.isNotEmpty) {
        _selectedPresetId = _builtin.first['id']?.toString();
        _chain = cloneChain(_builtin.first['chain']);
      }
    });
  }

  Map<String, dynamic> _sub(String k) => _chain[k] as Map<String, dynamic>;
  void _setRoot(String k, double v) => setState(() => _chain[k] = v);
  void _setSub(String k, String f, double v) => setState(() => _sub(k)[f] = v);
  void _setSubBool(String k, String f, bool v) => setState(() => _sub(k)[f] = v);

  void _selectPreset(Map<String, dynamic> p) {
    setState(() {
      _selectedPresetId = p['id']?.toString();
      _chain = cloneChain(p['chain']);
    });
  }

  Future<void> _saveCustom() async {
    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('保存为自定义预设', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          maxLength: 20,
          decoration: const InputDecoration(hintText: '例如：我的口播人声', counterText: ''),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    nameCtrl.dispose();
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final res = await widget.bridge.savePreset(name.trim(), '自定义效果链', _chain);
    if (!mounted) return;
    if (res['ok'] == true) {
      final rawC = res['custom'];
      setState(() {
        _saving = false;
        _custom = rawC is List ? rawC.whereType<Map>().map((e) => asStringMap(e)).toList() : const [];
        final match = _custom.where((e) => e['name']?.toString() == name.trim());
        if (match.isNotEmpty) _selectedPresetId = match.first['id']?.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已保存自定义预设「$name」')));
    } else {
      setState(() {
        _saving = false;
        _error = res['error']?.toString() ?? '保存失败';
      });
    }
  }

  Future<void> _deletePreset(String id) async {
    final res = await widget.bridge.deletePreset(id);
    if (!mounted) return;
    if (res['ok'] == true) {
      final rawC = res['custom'];
      setState(() {
        _custom = rawC is List ? rawC.whereType<Map>().map((e) => asStringMap(e)).toList() : const [];
        if (_selectedPresetId == id) _selectedPresetId = null;
      });
    } else {
      setState(() => _error = res['error']?.toString() ?? '删除失败');
    }
  }

  void _apply() {
    Navigator.of(context).pop(<String, dynamic>{
      'chain': cloneChain(_chain),
      'selectionOnly': _selectionOnly && widget.hasSelection,
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.92;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottom),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x262C9DFF), blurRadius: 30, offset: Offset(0, -8))],
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 38, height: 38,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                  child: Icon(Icons.auto_awesome_rounded, size: 20, color: AppColors.blue700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('效果器与 EQ', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                      SizedBox(height: 2),
                      Text('普通模式一键预设 · 专业模式自由调节并保存预设', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
                    ],
                  ),
                ),
                IconButton(onPressed: () => Navigator.of(context).pop(), icon: Icon(Icons.close_rounded, color: AppColors.muted), tooltip: '关闭'),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Row(
                children: [
                  Expanded(child: _modeTab(0, '普通模式', Icons.auto_awesome_rounded)),
                  Expanded(child: _modeTab(1, '专业模式', Icons.tune_rounded)),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (_loadingPresets)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.blue600)),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                  child: _tab == 0 ? _buildNormal() : _buildPro(),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              NoticeBox(text: _error!, tone: 'danger', dense: true),
            ],
            const SizedBox(height: 8),
            if (widget.hasSelection)
              _CheckRow(
                value: _selectionOnly,
                label: '仅作用于当前选区',
                sub: '关闭时作用于整条音轨',
                onChanged: (v) => setState(() => _selectionOnly = v),
              )
            else
              Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('未选定区域：本次效果作用于整条音轨（可在波形上框选后再局部处理）', style: TextStyle(fontSize: 10.6, color: AppColors.muted)),
              ),
            GradientButton(
              label: _tab == 0 ? '应用所选预设' : '应用专业效果链',
              icon: Icons.check_rounded,
              height: 47,
              fontSize: 13.5,
              onTap: _apply,
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeTab(int idx, String label, IconData icon) {
    final sel = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() => _tab = idx),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 36,
        decoration: BoxDecoration(
          color: sel ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: sel ? AppShadows.soft : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: sel ? AppColors.blue700 : AppColors.muted),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: sel ? AppColors.blue800 : AppColors.muted)),
          ],
        ),
      ),
    );
  }

  Widget _buildNormal() {
    final all = [..._builtin, ..._custom];
    if (all.isEmpty) return const Text('暂无预设');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(2, 10, 2, 8),
          child: Text('选择内置预设（点击卡片载入，再点底部应用）', style: TextStyle(fontSize: 11.4, color: AppColors.muted)),
        ),
        ..._builtin.map((p) => _presetCard(p, false)),
        if (_custom.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(2, 12, 2, 8),
            child: Text('我的自定义预设', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ),
          ..._custom.map((p) => _presetCard(p, true)),
        ],
        Padding(
          padding: EdgeInsets.only(top: 6, bottom: 4),
          child: Text('提示：降噪预设建议在音频开头保留约 0.3 秒环境底噪，谱门限会以开头片段估计噪声。单声道/双声道可用的效果会自动适配。', style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.45)),
        ),
      ],
    );
  }

  Widget _presetCard(Map<String, dynamic> p, bool custom) {
    final id = p['id']?.toString() ?? '';
    final sel = _selectedPresetId == id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: sel ? AppColors.sky50 : Colors.white,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _selectPreset(p),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: sel ? AppColors.blue600 : AppColors.line, width: sel ? 1.5 : 1),
            ),
            child: Row(
              children: [
                Container(
                  width: 34, height: 34,
                  decoration: BoxDecoration(color: sel ? AppColors.blue600 : AppColors.sky100, borderRadius: BorderRadius.circular(11)),
                  child: Icon(sel ? Icons.check_rounded : (custom ? Icons.bookmark_rounded : Icons.auto_awesome_rounded), size: 17, color: sel ? AppColors.white : AppColors.blue700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(child: Text(p['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink))),
                          if (custom) ...[
                            const SizedBox(width: 6),
                            Pill(text: '自定义', fg: AppColors.blue700, bg: AppColors.sky100, fontSize: 9, padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(p['desc']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
                    ],
                  ),
                ),
                if (custom)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '删除自定义预设',
                    onPressed: () => _deletePreset(id),
                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.muted),
                  )
                else
                  const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, {String? sub}) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(title, style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: AppColors.ink)),
            if (sub != null) ...[
              const SizedBox(width: 6),
              Expanded(child: Text(sub, style: TextStyle(fontSize: 10.2, color: AppColors.muted))),
            ],
          ],
        ),
      );

  Widget _switchRow(String label, String? sub, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: AppColors.ink)),
                if (sub != null) Text(sub, style: TextStyle(fontSize: 10.2, color: AppColors.muted, height: 1.3)),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.78,
            child: Switch(value: value, activeThumbColor: Colors.white, activeTrackColor: AppColors.blue600, onChanged: onChanged),
          ),
        ],
      ),
    );
  }

  Widget _slider(String label, double value, double min, double max, {int? divisions, required String Function(double) fmt, required ValueChanged<double> onChanged, bool enabled = true}) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          children: [
            SizedBox(width: 108, child: Text(label, maxLines: 2, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.25))),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  activeTrackColor: AppColors.blue600,
                  inactiveTrackColor: AppColors.sky150,
                  thumbColor: AppColors.blue700,
                  disabledActiveTrackColor: AppColors.sky200,
                  disabledThumbColor: AppColors.sky300,
                  overlayColor: AppColors.sky200.withValues(alpha: 0.35),
                ),
                child: Slider(value: value.clamp(min, max), min: min, max: max, divisions: divisions, onChanged: enabled ? onChanged : null),
              ),
            ),
            SizedBox(width: 50, child: Text(fmt(value), textAlign: TextAlign.right, style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: AppColors.blue800, fontFeatures: [FontFeature.tabularFigures()]))),
          ],
        ),
      ),
    );
  }

  Widget _buildPro() {
    final eq = _sub('eq');
    final denoise = _sub('denoise');
    final center = _sub('center');
    final comp = _sub('compressor');
    final chorus = _sub('chorus');
    final reverb = _sub('reverb');
    final norm = _sub('normalize');
    final lowpass = dblOf(_chain['lowpassHz'], 0);
    final dehum = dblOf(_chain['dehumHz'], 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final p in [..._builtin, ..._custom])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      onTap: () => _selectPreset(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: _selectedPresetId == p['id']?.toString() ? AppColors.sky100 : Colors.white,
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(color: _selectedPresetId == p['id']?.toString() ? AppColors.blue600 : AppColors.line),
                        ),
                        child: Text(p['name']?.toString() ?? '', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _section('滤波与增益', sub: '低切去低频轰鸣，高切去高频噪声'),
        _slider('低切 High-Pass', dblOf(_chain['highpassHz']), 0, 300, divisions: 30, fmt: (v) => v < 10 ? '关' : '${v.round()} Hz', onChanged: (v) => _setRoot('highpassHz', v < 10 ? 0 : v)),
        _slider('高切 Low-Pass', lowpass, 0, 20000, divisions: 40, fmt: (v) => v < 2000 ? '关' : '${(v / 1000).toStringAsFixed(1)} kHz', onChanged: (v) => _setRoot('lowpassHz', v < 2000 ? 0 : v)),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Row(
            children: [
              SizedBox(width: 108, child: Text('去嗡声 50/60Hz', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: AppColors.inkSoft))),
              Wrap(
                spacing: 6,
                children: [0.0, 50.0, 60.0].map((v) {
                  final sel = dehum == v;
                  return GestureDetector(
                    onTap: () => _setRoot('dehumHz', v),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: sel ? AppColors.blue600 : Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: sel ? AppColors.blue600 : AppColors.line)),
                      child: Text(v == 0 ? '关闭' : '${v.round()} Hz', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: sel ? AppColors.white : AppColors.inkSoft)),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        _slider('输入增益', dblOf(_chain['gainDb']), -24, 24, divisions: 48, fmt: (v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} dB', onChanged: (v) => _setRoot('gainDb', v)),
        _slider('立体声宽度', dblOf(_chain['stereoWidth'], 1), 0, 2, divisions: 40, fmt: (v) => '${(v * 100).round()}%', enabled: widget.stereo, onChanged: (v) => _setRoot('stereoWidth', v)),
        if (!widget.stereo) Text('单声道音轨不可用立体声宽度与中央声道提取', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),

        _section('五段 EQ', sub: '增益为 0 时不改变音色'),
        _switchRow('启用 EQ', null, eq['enabled'] == true, (v) => _setSubBool('eq', 'enabled', v)),
        for (final f in _eqLabels.keys)
          _slider(_eqLabels[f]!, dblOf(eq[f]), -12, 12, divisions: 48, fmt: (v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} dB', enabled: eq['enabled'] == true, onChanged: (v) => _setSub('eq', f, v)),

        _section('降噪 / 中央声道提取', sub: '去背景音仅双声道可用'),
        _switchRow('谱门限降噪', '以开头约 0.3 秒估计底噪轮廓', denoise['enabled'] == true, (v) => _setSubBool('denoise', 'enabled', v)),
        _slider('降噪强度', dblOf(denoise['strength'], 40), 0, 100, divisions: 20, fmt: (v) => '${v.round()}%', enabled: denoise['enabled'] == true, onChanged: (v) => _setSub('denoise', 'strength', v)),
        _switchRow('中央声道保留（除背景音）', 'Mid/Side 保留中央人声，削弱两侧伴奏/环境', center['enabled'] == true && widget.stereo, (v) {
          if (!widget.stereo) return;
          _setSubBool('center', 'enabled', v);
        }),
        _slider('中央保留', dblOf(center['centerGain'], 1), 0, 2, divisions: 20, fmt: (v) => '${(v * 100).round()}%', enabled: center['enabled'] == true && widget.stereo, onChanged: (v) => _setSub('center', 'centerGain', v)),
        _slider('两侧削弱', dblOf(center['sideGain'], 0), 0, 1, divisions: 20, fmt: (v) => '${(v * 100).round()}%', enabled: center['enabled'] == true && widget.stereo, onChanged: (v) => _setSub('center', 'sideGain', v)),

        _section('动力学压缩器', sub: '稳定音量、提升密度'),
        _switchRow('启用压缩器', null, comp['enabled'] == true, (v) => _setSubBool('compressor', 'enabled', v)),
        _slider('阈值', dblOf(comp['thresholdDb'], -20), -48, 0, divisions: 48, fmt: (v) => '${v.toStringAsFixed(1)} dB', enabled: comp['enabled'] == true, onChanged: (v) => _setSub('compressor', 'thresholdDb', v)),
        _slider('压缩比', dblOf(comp['ratio'], 3), 1, 10, divisions: 36, fmt: (v) => '${v.toStringAsFixed(1)}:1', enabled: comp['enabled'] == true, onChanged: (v) => _setSub('compressor', 'ratio', v)),
        _slider('启动 Attack', dblOf(comp['attackMs'], 10), 0.5, 100, divisions: 40, fmt: (v) => '${v.toStringAsFixed(1)} ms', enabled: comp['enabled'] == true, onChanged: (v) => _setSub('compressor', 'attackMs', v)),
        _slider('释放 Release', dblOf(comp['releaseMs'], 120), 20, 500, divisions: 48, fmt: (v) => '${v.round()} ms', enabled: comp['enabled'] == true, onChanged: (v) => _setSub('compressor', 'releaseMs', v)),
        _slider('补偿增益', dblOf(comp['makeupDb'], 0), 0, 12, divisions: 24, fmt: (v) => '+${v.toStringAsFixed(1)} dB', enabled: comp['enabled'] == true, onChanged: (v) => _setSub('compressor', 'makeupDb', v)),

        _section('合唱 Chorus / 混响 Reverb'),
        _switchRow('启用合唱（镶边加厚）', null, chorus['enabled'] == true, (v) => _setSubBool('chorus', 'enabled', v)),
        _slider('干湿比', dblOf(chorus['mix'], 25), 0, 100, divisions: 20, fmt: (v) => '${v.round()}%', enabled: chorus['enabled'] == true, onChanged: (v) => _setSub('chorus', 'mix', v)),
        _slider('调制深度', dblOf(chorus['depthMs'], 3), 0, 10, divisions: 20, fmt: (v) => '${v.toStringAsFixed(1)} ms', enabled: chorus['enabled'] == true, onChanged: (v) => _setSub('chorus', 'depthMs', v)),
        _slider('基础延迟', dblOf(chorus['delayMs'], 12), 5, 25, divisions: 20, fmt: (v) => '${v.toStringAsFixed(1)} ms', enabled: chorus['enabled'] == true, onChanged: (v) => _setSub('chorus', 'delayMs', v)),
        _slider('调制速率', dblOf(chorus['rateHz'], 0.8), 0.1, 3, divisions: 29, fmt: (v) => '${v.toStringAsFixed(2)} Hz', enabled: chorus['enabled'] == true, onChanged: (v) => _setSub('chorus', 'rateHz', v)),
        _switchRow('启用混响（Schroeder 空间）', null, reverb['enabled'] == true, (v) => _setSubBool('reverb', 'enabled', v)),
        _slider('干声 Dry', dblOf(reverb['dryDb'], 0), -60, 6, divisions: 66, fmt: (v) => '${v.toStringAsFixed(0)} dB', enabled: reverb['enabled'] == true, onChanged: (v) => _setSub('reverb', 'dryDb', v)),
        _slider('湿声 Wet', dblOf(reverb['wetDb'], -14), -60, 6, divisions: 66, fmt: (v) => '${v.toStringAsFixed(0)} dB', enabled: reverb['enabled'] == true, onChanged: (v) => _setSub('reverb', 'wetDb', v)),
        _slider('衰减时间', dblOf(reverb['decaySec'], 1.6), 0.2, 6, divisions: 29, fmt: (v) => '${v.toStringAsFixed(1)} s', enabled: reverb['enabled'] == true, onChanged: (v) => _setSub('reverb', 'decaySec', v)),

        _section('响度与峰值', sub: '归一化把峰值对齐到目标 dBFS'),
        _switchRow('峰值归一化', null, norm['enabled'] == true, (v) => _setSubBool('normalize', 'enabled', v)),
        _slider('目标峰值', dblOf(norm['targetDb'], -1), -12, 0, divisions: 24, fmt: (v) => '${v.toStringAsFixed(1)} dBFS', enabled: norm['enabled'] == true, onChanged: (v) => _setSub('normalize', 'targetDb', v)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _chain = defaultEffectChain()),
                child: Container(
                  height: 42, alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                  child: Text('重置全部参数', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: GestureDetector(
                onTap: _saving ? null : _saveCustom,
                child: Container(
                  height: 42, alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.sky200)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.bookmark_add_rounded, size: 17, color: AppColors.blue700),
                      const SizedBox(width: 5),
                      Text(_saving ? '保存中…' : '保存为自定义预设', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: AppColors.blue800)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text('说明：所有效果均为本机离线 DSP 处理；处理仅修改当前工程的工作副本，不覆盖原始录音。局部效果边缘会自动加 3 ms 微淡入淡出防止爆音。', style: TextStyle(fontSize: 10.3, color: AppColors.muted, height: 1.42)),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  final bool value;
  final String label;
  final String sub;
  final ValueChanged<bool> onChanged;
  const _CheckRow({required this.value, required this.label, required this.sub, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Container(
              width: 20, height: 20,
              decoration: BoxDecoration(color: value ? AppColors.blue600 : Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: value ? AppColors.blue600 : AppColors.lineStrong)),
              child: value ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                  const SizedBox(height: 1),
                  Text(sub, style: TextStyle(fontSize: 10.2, color: AppColors.muted, height: 1.25)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Text(text, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: AppColors.ink)),
      );
}
