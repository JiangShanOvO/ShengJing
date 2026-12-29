import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:material_ui/material_ui.dart';

import '../metronome_bridge.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 节拍器：纯本地原生 AudioTrack 计时发声，由前台服务维持，退到后台 / 锁屏也能持续走拍。
class MetronomeScreen extends StatefulWidget {
  final bool active;
  const MetronomeScreen({super.key, this.active = true});

  @override
  State<MetronomeScreen> createState() => _MetronomeScreenState();
}

class _MetronomeScreenState extends State<MetronomeScreen> {
  final MetronomeBridge _bridge = MetronomeBridge.instance;

  double _bpm = 100;
  int _beats = 4;
  int _sub = 1;
  bool _accent = true;
  double _volume = 0.8;
  String _sound = 'wood';

  bool _running = false;
  bool _busy = false;
  int _beat = 0;
  int _subIdx = 0;
  Timer? _poll;
  final List<DateTime> _taps = <DateTime>[];
  String? _msg;

  static const List<int> _beatOptions = <int>[2, 3, 4, 5, 6, 7, 9, 12];
  static const List<int> _subOptions = <int>[1, 2, 3, 4];
  static const Map<int, String> _subLabels = <int, String>{
    1: '四分音符',
    2: '八分音符',
    3: '三连音',
    4: '十六分音符',
  };
  static const Map<String, String> _soundLabels = <String, String>{
    'wood': '木鱼',
    'beep': '电子',
    'click': '咔嗒',
    'drum': '鼓点',
    'ping': '叮',
  };

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MetronomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 页面切走时只停止界面轮询，原生节拍器继续在后台响
    if (!widget.active) _poll?.cancel();
  }

  Future<void> _restore() async {
    final st = await _bridge.status();
    if (!mounted) return;
    setState(() {
      _running = st.running;
      _bpm = st.bpm.clamp(20.0, 300.0);
      _beats = _beatOptions.contains(st.beatsPerBar) ? st.beatsPerBar : 4;
      _beat = st.beat;
      _subIdx = st.sub;
    });
    if (_running) _startPoll();
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 45), (_) async {
      final st = await _bridge.status();
      if (!mounted) return;
      if (!st.running) {
        _poll?.cancel();
        if (_running) setState(() => _running = false);
        return;
      }
      if (st.beat != _beat || st.sub != _subIdx) {
        setState(() {
          _beat = st.beat;
          _subIdx = st.sub;
        });
      }
    });
  }

  Future<void> _toggle() async {
    if (_busy) return;
    if (_running) {
      await _bridge.stop();
      _poll?.cancel();
      if (!mounted) return;
      setState(() {
        _running = false;
        _beat = 0;
        _subIdx = 0;
      });
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final ok = await _bridge.start(
      bpm: _bpm,
      beatsPerBar: _beats,
      subdivision: _sub,
      accent: _accent,
      volume: _volume,
      sound: _sound,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _running = ok;
      if (!ok) _msg = '无法启动节拍器，请检查音频输出设备';
    });
    if (ok) _startPoll();
  }

  void _pushUpdate() {
    if (!_running) return;
    _bridge.update(
      bpm: _bpm,
      beatsPerBar: _beats,
      subdivision: _sub,
      accent: _accent,
      volume: _volume,
      sound: _sound,
    );
  }

  void _tap() {
    final now = DateTime.now();
    if (_taps.isNotEmpty && now.difference(_taps.last).inMilliseconds > 2200) _taps.clear();
    _taps.add(now);
    if (_taps.length > 6) _taps.removeAt(0);
    if (_taps.length >= 2) {
      var sum = 0;
      for (var i = 1; i < _taps.length; i++) {
        sum += _taps[i].difference(_taps[i - 1]).inMilliseconds;
      }
      final avg = sum / (_taps.length - 1);
      if (avg > 150) {
        final bpm = (60000 / avg).clamp(20.0, 300.0);
        setState(() => _bpm = double.parse(bpm.toStringAsFixed(1)));
        _pushUpdate();
      }
    }
    setState(() {});
  }

  void _nudge(double delta) {
    setState(() => _bpm = (_bpm + delta).clamp(20.0, 300.0));
    _pushUpdate();
  }

  Widget _section(String title, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 7, top: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.ink)),
          if (hint != null) ...[
            const SizedBox(width: 8),
            Expanded(child: Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: AppColors.muted))),
          ],
        ]),
      );

  Widget _pill({required String label, required bool active, required VoidCallback onTap, Key? key}) => GestureDetector(
        key: key,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.sky100 : AppColors.sky50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? AppColors.blue700 : AppColors.line),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: active ? AppColors.blue800 : AppColors.inkSoft),
          ),
        ),
      );

  Widget _beatDots() {
    return SizedBox(
      height: 44,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var b = 0; b < _beats; b++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 90),
                  width: b == 0 ? 22 : 16,
                  height: b == 0 ? 22 : 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (_running && b == _beat)
                        ? (b == _accent && _accent ? AppColors.orange : AppColors.blue700)
                        : AppColors.sky150,
                    border: Border.all(color: b == 0 ? AppColors.orange.withValues(alpha: 0.55) : AppColors.lineStrong, width: 1.2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accentBeat = _running && _beat == 0 && _subIdx == 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        AppCard(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.timer_outlined, size: 20, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('节拍器', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(height: 1),
                  Text(
                    _running ? '后台播放中 · 切到其他应用或锁屏仍会继续走拍' : '后台播放 · 离线原生发声 · 无广告无需联网',
                    style: TextStyle(fontSize: 10.5, color: _running ? AppColors.blue700 : AppColors.muted, fontWeight: _running ? FontWeight.w700 : FontWeight.w500),
                  ),
                ]),
              ),
              Switch(
                value: _running,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.blue700,
                onChanged: _busy ? null : (_) => _toggle(),
              ),
            ]),
            const SizedBox(height: 6),
            _beatDots(),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    _bpm.toStringAsFixed(_bpm == _bpm.roundToDouble() ? 0 : 1),
                    style: TextStyle(
                      fontSize: 58,
                      height: 1.0,
                      fontWeight: FontWeight.w900,
                      color: accentBeat ? AppColors.orangeDeep : AppColors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('BPM', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.muted)),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              _roundBtn(icon: Icons.remove_rounded, onTap: () => _nudge(-1)),
              Expanded(
                child: Slider(
                  value: _bpm.clamp(20.0, 300.0),
                  min: 20,
                  max: 300,
                  activeColor: AppColors.blue700,
                  inactiveColor: AppColors.line,
                  onChanged: (v) {
                    setState(() => _bpm = double.parse(v.toStringAsFixed(1)));
                    _pushUpdate();
                  },
                ),
              ),
              _roundBtn(icon: Icons.add_rounded, onTap: () => _nudge(1)),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _tap,
                  icon: const Icon(Icons.touch_app_outlined, size: 17),
                  label: const Text('Tap 测速'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.blue800,
                    side: BorderSide(color: AppColors.lineStrong),
                    minimumSize: const Size.fromHeight(42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('metronome_toggle'),
                  onPressed: _busy ? null : _toggle,
                  icon: Icon(_running ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
                  label: Text(_running ? '停止' : '开始'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _running ? AppColors.orange : AppColors.blue700,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ),
              ),
            ]),
            if (_msg != null) ...[
              const SizedBox(height: 8),
              Text(_msg!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.orangeDeep)),
            ],
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _section('拍号', hint: '每小节拍数，第一拍自动重音'),
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final b in _beatOptions)
                _pill(
                  key: ValueKey('metronome_beat_$b'),
                  label: '$b/4',
                  active: _beats == b,
                  onTap: () {
                    setState(() {
                      _beats = b;
                      _beat = 0;
                    });
                    _pushUpdate();
                  },
                ),
            ]),
            const SizedBox(height: 14),
            _section('细分', hint: '每个主拍细分成几声响'),
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final s in _subOptions)
                _pill(
                  key: ValueKey('metronome_sub_$s'),
                  label: _subLabels[s]!,
                  active: _sub == s,
                  onTap: () {
                    setState(() => _sub = s);
                    _pushUpdate();
                  },
                ),
            ]),
            const SizedBox(height: 14),
            _section('音色'),
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final e in _soundLabels.entries)
                _pill(
                  label: e.value,
                  active: _sound == e.key,
                  onTap: () {
                    setState(() => _sound = e.key);
                    _pushUpdate();
                  },
                ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Text('首拍重音', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
              const Spacer(),
              Switch(
                value: _accent,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.blue700,
                onChanged: (v) {
                  setState(() => _accent = v);
                  _pushUpdate();
                },
              ),
            ]),
            Row(children: [
              Text('音量', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
              Expanded(
                child: Slider(
                  value: _volume,
                  activeColor: AppColors.blue700,
                  inactiveColor: AppColors.line,
                  onChanged: (v) {
                    setState(() => _volume = v);
                    _pushUpdate();
                  },
                ),
              ),
              SizedBox(
                width: 36,
                child: Text('${(_volume * 100).round()}%', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.inkSoft, fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        NoticeBox(
          icon: Icons.tips_and_updates_outlined,
          text: '节拍器以 48 kHz 采样数计时，不依赖界面刷新：即使界面掉帧或切到后台，拍点也不会漂移。开始后通知栏会常驻「声镜节拍器」，可在通知里一键停止。',
        ),
      ],
    );
  }

  Widget _roundBtn({required IconData icon, required VoidCallback onTap}) => Material(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
            child: Icon(icon, size: 20, color: AppColors.blue800),
          ),
        ),
      );
}