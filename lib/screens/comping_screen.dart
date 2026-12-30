import 'package:material_ui/material_ui.dart';
import '../error_text.dart';

import '../studio_models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Comping 拼接工作台：把同一段唱/奏的多条 take（多轨工程里的多条音轨）按时间段挑最佳，
/// 接缝自动交叉淡化，生成一条新的「拼接音轨」追加回该多轨工程。
class CompingScreen extends StatefulWidget {
  final bool active;
  const CompingScreen({super.key, this.active = true});

  @override
  State<CompingScreen> createState() => _CompingScreenState();
}

class _CompingScreenState extends State<CompingScreen> {
  final StudioBridge _bridge = StudioBridge();

  bool _busy = false;
  String _busyText = '';
  String? _msg;

  List<Map<String, dynamic>> _projects = <Map<String, dynamic>>[];
  String? _pid;
  String _name = '';
  List<_Take> _takes = <_Take>[];
  double _dur = 0;
  List<double> _bounds = <double>[];
  List<int> _pick = <int>[];
  double _crossMs = 8;
  int _segCount = 8;

  @override
  void initState() {
    super.initState();
    _loadProjects();
  }

  Future<void> _loadProjects() async {
    try {
      final r = await _bridge.listProjects('multi');
      if (r['ok'] == true && r['projects'] is List) {
        _projects = (r['projects'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _setBusy(bool v, [String t = '']) => setState(() {
        _busy = v;
        _busyText = t;
        if (v) _msg = null;
      });

  Future<void> _chooseProject() async {
    await _loadProjects();
    if (!mounted) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.66,
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(ctx).bottom),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(100))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              Text('选择多轨工程（每个 take 一条音轨）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const Spacer(),
              TextButton.icon(
                key: const ValueKey('comping_import'),
                onPressed: () => Navigator.pop(ctx, '__import'),
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: const Text('导入多条 take'),
              ),
            ]),
          ),
          Expanded(
            child: _projects.isEmpty
                ? Center(child: Text('还没有多轨工程；点「导入多条 take」一次选多个音频文件', style: TextStyle(fontSize: 12, color: AppColors.muted)))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemCount: _projects.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final p = _projects[i];
                      final dur = ((p['durationSec'] as num?)?.toDouble() ?? 0);
                      return Material(
                        color: AppColors.sky50,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.pop(ctx, p['folder']?.toString() ?? ''),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(children: [
                              Icon(Icons.layers_rounded, size: 18, color: AppColors.blue700),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(p['name']?.toString() ?? '未命名', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
                                  Text('${p['trackCount'] ?? 0} 轨 · ${studioFmtTime(dur, ms: false)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                                ]),
                              ),
                              Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.mutedLight),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    if (picked == '__import') {
      await _importTakes();
    } else {
      await _openProject(picked);
    }
  }

  Future<void> _importTakes() async {
    try {
      final files = await pickStudioAudioFiles(multiple: true);
      if (files == null || files.isEmpty) return;
      if (files.length < 2) {
        if (mounted) setState(() => _msg = '请至少选择 2 条 take 一起导入');
        return;
      }
      _setBusy(true, '正在创建多轨工程…');
      final r = await _bridge.createMulti(files, name: '拼接 ${files.length} take');
      if (!mounted) return;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '创建失败');
      _setBusy(false);
      await _openProject(r['folder']?.toString() ?? '');
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '导入失败'));
      }
    }
  }

  Future<void> _openProject(String folder) async {
    if (folder.isEmpty) return;
    _setBusy(true, '正在读取多轨工程…');
    try {
      final r = await _bridge.openProject(folder);
      if (!mounted) return;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '打开失败');
      final tracks = (r['tracks'] as List? ?? const []).whereType<Map>().toList();
      final takes = <_Take>[];
      var maxDur = 0.0;
      for (final t in tracks) {
        final m = Map<String, dynamic>.from(t);
        if (m['empty'] == true) continue;
        final d = (m['timelineDurationSec'] as num?)?.toDouble() ?? (m['durationSec'] as num?)?.toDouble() ?? 0.0;
        if (d > maxDur) maxDur = d;
        takes.add(_Take(id: m['id']?.toString() ?? '', name: m['name']?.toString() ?? '音轨', dur: d));
      }
      if (takes.isEmpty) throw Exception('工程里没有可用的音轨');
      setState(() {
        _pid = r['id']?.toString() ?? '';
        _name = r['name']?.toString() ?? '';
        _takes = takes;
        _dur = maxDur;
      });
      _applyEqualSplit();
      _setBusy(false);
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '打开失败'));
      }
    }
  }

  void _applyEqualSplit() {
    if (_dur <= 0) return;
    final n = _segCount.clamp(2, 64);
    final step = _dur / n;
    setState(() {
      _bounds = [for (var i = 0; i <= n; i++) (i == n ? _dur : step * i)];
      _pick = List<int>.filled(n, 0);
    });
  }

  double get _segLen => (_bounds.length > 1 && _bounds[0] >= 0) ? (_bounds[1] - _bounds[0]) : 0;

  void _togglePick(int segIdx) {
    final n = _takes.length;
    if (n == 0) return;
    setState(() => _pick[segIdx] = (_pick[segIdx] + 1) % n);
  }

  Future<void> _render() async {
    final pid = _pid;
    if (pid == null || _busy || _bounds.length < 2) return;
    final segs = <Map<String, dynamic>>[];
    for (var i = 0; i + 1 < _bounds.length; i++) {
      final take = _takes[_pick[i].clamp(0, _takes.length - 1)];
      segs.add({'trackId': take.id, 'startSec': _bounds[i], 'endSec': _bounds[i + 1]});
    }
    _setBusy(true, '正在拼接并叠加交叉淡化…');
    try {
      final r = await _bridge.comp(pid, segs, name: '拼接音轨', crossfadeMs: _crossMs);
      if (!mounted) return;
      if (r['ok'] != true) throw Exception(r['error']?.toString() ?? '拼接失败');
      _setBusy(false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('拼接完成'),
          content: Text('已把 ${segs.length} 段拼成新音轨「拼接音轨」追加到工程末尾（接缝 ${_crossMs.round()} ms 交叉淡化）。\n\n回到多轨里把它 solo 起来听，或静音原 take。', style: const TextStyle(fontSize: 12.5, height: 1.5)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        _setBusy(false);
        setState(() => _msg = friendlyError(e, fallback: '拼接失败'));
      }
    }
  }

  Widget _chip(String label, bool active, VoidCallback onTap, {Key? key}) => GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.sky100 : AppColors.sky50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? AppColors.blue700 : AppColors.line),
          ),
          child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: active ? AppColors.blue800 : AppColors.inkSoft)),
        ),
      );

  static const List<Color> _palette = <Color>[
    Color(0xFF2F6BFF),
    Color(0xFF00A884),
    Color(0xFFF59E0B),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFF06B6D4),
    Color(0xFFEF4444),
  ];

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        AppCard(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.call_split_rounded, size: 20, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('拼接工作台 · Comping', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(height: 1),
                  Text('多条 take 按时间段挑最好的那一条，接缝自动交叉淡化', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                ]),
              ),
            ]),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('comping_pick'),
              onPressed: _busy ? null : _chooseProject,
              icon: const Icon(Icons.folder_open_rounded, size: 17),
              label: Text(_pid == null ? '选择多轨工程 / 导入多条 take' : '更换工程', maxLines: 1, overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.blue800,
                side: BorderSide(color: AppColors.lineStrong),
                minimumSize: const Size.fromHeight(42),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
              ),
            ),
            if (_pid != null) ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink))),
                Text('${_takes.length} 条 take · ${studioFmtTime(_dur, ms: false)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
              ]),
            ],
          ]),
        ),
        if (_pid != null) ...[
          const SizedBox(height: 12),
          AppCard(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('时间分段', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final n in const <int>[2, 4, 8, 16])
                  _chip('均分 $n 段', _segCount == n && (_bounds.length - 1) == n, () {
                    _segCount = n;
                    _applyEqualSplit();
                  }),
                _chip('按 2 秒分段', false, () {
                  _segCount = (_dur / 2).ceil().clamp(2, 96);
                  _applyEqualSplit();
                }),
              ]),
              const SizedBox(height: 10),
              Text('每段点按切换到下一条 take（颜色即 take）：', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
              const SizedBox(height: 6),
              Wrap(spacing: 4, runSpacing: 4, children: [
                for (var i = 0; i < _pick.length; i++)
                  GestureDetector(
                    key: ValueKey('comping_seg_$i'),
                    onTap: () => _togglePick(i),
                    child: Container(
                      width: math_max(46, 300 / _pick.length - 4),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: _palette[_pick[i] % _palette.length].withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _palette[_pick[i] % _palette.length], width: 1.1),
                      ),
                      child: Column(children: [
                        Text('${_bounds[i].toStringAsFixed(1)}s', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: AppColors.muted)),
                        Text('T${_pick[i] + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: _palette[_pick[i] % _palette.length])),
                      ]),
                    ),
                  ),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (var t = 0; t < _takes.length; t++)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.line)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: _palette[t % _palette.length], shape: BoxShape.circle)),
                      const SizedBox(width: 5),
                      Text('T${t + 1} ${_takes[t].name}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                    ]),
                  ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Text('接缝交叉淡化 ${_crossMs.round()} ms', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
                Expanded(
                  child: Slider(
                    value: _crossMs,
                    min: 0,
                    max: 30,
                    divisions: 15,
                    activeColor: AppColors.blue700,
                    inactiveColor: AppColors.line,
                    onChanged: (v) => setState(() => _crossMs = v),
                  ),
                ),
              ]),
              const SizedBox(height: 4),
              SizedBox(
                height: 44,
                child: FilledButton.icon(
                  key: const ValueKey('comping_render'),
                  onPressed: _busy ? null : _render,
                  icon: const Icon(Icons.merge_rounded, size: 18),
                  label: Text('生成拼接音轨（${_pick.length} 段）'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.blue700,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (_busy || _msg != null) ...[
                const SizedBox(height: 9),
                Row(children: [
                  if (_busy) ...[SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.blue700)), const SizedBox(width: 7)],
                  Expanded(child: Text(_busy ? _busyText : _msg!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _busy ? AppColors.blue700 : AppColors.orangeDeep))),
                ]),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          NoticeBox(
            icon: Icons.info_outline_rounded,
            text: '拼接是按时间线逐段取源（包含每条 take 自己的电平和效果链），相邻段首尾相接时自动交叉淡化；有空档的段落保持原样留空。生成的新音轨追加在原工程最后，原 take 不会被改动，可随时撤销。',
          ),
        ],
      ],
    );
  }
}

double math_max(double a, double b) => a > b ? a : b;

class _Take {
  final String id;
  final String name;
  final double dur;
  _Take({required this.id, required this.name, required this.dur});
}