import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge.dart';
import '../controller.dart';
import '../models.dart';
import '../sync_models.dart';
import '../theme.dart';

/// 多手机主从同步录音（本地局域网/热点，无外网）。
Future<void> openMultiDevice(BuildContext context, RecorderController c, {String? autoOpenSessionId}) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => MultiDeviceScreen(controller: c, autoOpenSessionId: autoOpenSessionId),
  ));
}

class MultiDeviceScreen extends StatefulWidget {
  final RecorderController controller;
  final String? autoOpenSessionId;
  const MultiDeviceScreen({super.key, required this.controller, this.autoOpenSessionId});

  @override
  State<MultiDeviceScreen> createState() => _MultiDeviceScreenState();
}

class _MultiDeviceScreenState extends State<MultiDeviceScreen> {
  final RecorderBridge _recorder = RecorderBridge();
  Timer? _timer;
  StreamSubscription<SessionSummary>? _savedSub;
  bool _busy = false;
  String _error = '';
  String _notice = '';

  // 当前角色/会话
  String _role = '';
  String _sessionId = '';
  String _sessionName = '';
  String _code = '';
  String _ip = '';
  int _port = 47831;
  String _state = 'idle';
  bool _connected = false;
  List<SyncDevice> _devices = const <SyncDevice>[];

  // 子设备
  bool _autoUpload = true;
  bool _childHasLocal = false;
  String _childLocalName = '';
  bool _childUploading = false;
  int _childUploadProgress = 0;
  String _childLastResult = '';
  String _handledRequest = '';
  bool _showUploadPrompt = false;

  // 输入
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _ipCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '47831');
  List<SyncSessionRow> _history = const <SyncSessionRow>[];
  String _buildingInfo = '';

  @override
  void initState() {
    super.initState();
    _savedSub = widget.controller.savedStream.listen(_onSessionSaved);
    _refreshHistory();
    if (widget.autoOpenSessionId != null && widget.autoOpenSessionId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoOpen());
    }
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _savedSub?.cancel();
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _codeCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _autoOpen() async {
    final id = widget.autoOpenSessionId;
    if (id == null || id.isEmpty) return;
    await _run(() => SyncBridge.openSession(id), okMsg: '已打开会话，等待原设备加入后可在设备列表中申请回传缺失轨道');
  }

  Future<void> _refreshHistory() async {
    final r = await SyncBridge.listSessions();
    if (!mounted) return;
    final rows = ((r['sessions'] as List?) ?? const <dynamic>[])
        .whereType<Map>()
        .map((e) => SyncSessionRow.fromMap(e.map((k, v) => MapEntry(k.toString(), v))))
        .toList();
    setState(() => _history = rows);
  }

  Future<void> _poll() async {
    if (_busy) return;
    final r = await SyncBridge.poll();
    if (!mounted) return;
    if (r['ok'] != true) {
      if (_role.isNotEmpty) setState(() => _error = r['error']?.toString() ?? '同步状态读取失败');
      return;
    }
    final role = r['role']?.toString() ?? '';
    final wasChild = _role == 'child';
    if (role == 'master') {
      final devs = ((r['devices'] as List?) ?? const <dynamic>[])
          .whereType<Map>()
          .map((e) => SyncDevice.fromMap(e.map((k, v) => MapEntry(k.toString(), v))))
          .toList();
      setState(() {
        _role = 'master';
        _sessionId = r['sessionId']?.toString() ?? '';
        _sessionName = r['sessionName']?.toString() ?? '';
        _code = r['code']?.toString() ?? '';
        _ip = r['ip']?.toString() ?? '';
        _port = (r['port'] as num?)?.toInt() ?? 47831;
        _state = r['state']?.toString() ?? 'idle';
        _devices = devs;
        _connected = ((r['connectedCount'] as num?)?.toInt() ?? 0) > 0;
      });
    } else if (role == 'child') {
      final cmds = ((r['commands'] as List?) ?? const <dynamic>[]).map((e) => e.toString()).toList();
      final req = r['uploadRequest'];
      final result = r['uploadResult'];
      final err = r['error']?.toString() ?? '';
      final uploading = r['uploading'] == true;
      setState(() {
        _role = 'child';
        _connected = r['connected'] == true;
        _sessionId = r['sessionId']?.toString() ?? '';
        _ip = r['ip']?.toString() ?? '';
        _code = r['code']?.toString() ?? '';
        _autoUpload = r['autoUpload'] != false;
        _childHasLocal = r['hasLocalTrack'] == true;
        _childLocalName = r['localTrackName']?.toString() ?? '';
        _childUploading = uploading;
        _childUploadProgress = (r['uploadProgress'] as num?)?.toInt() ?? 0;
        if (result is Map && result.isNotEmpty) {
          _childLastResult = result['ok'] == true ? '主设备已收到回传：${result['name'] ?? ''}' : '回传失败：${result['error'] ?? '未知原因'}';
        }
        if (err.isNotEmpty) _error = err;
      });
      for (final c in cmds) {
        await _handleChildCommand(c);
      }
      if (req is Map && req.isNotEmpty && !_childUploading) {
        final key = '${req['type']}|${req['sessionId']}|${req['sessionName']}';
        if (_handledRequest != key) {
          _handledRequest = key;
          if (_autoUpload) {
            final res = await SyncBridge.respondUpload(true);
            if (res['ok'] != true) setState(() => _error = res['error']?.toString() ?? '自动回传失败');
          } else if (mounted) {
            setState(() => _showUploadPrompt = true);
          }
        }
      }
      if (!wasChild && _role == 'child') _refreshHistory();
    } else if (_role.isNotEmpty) {
      setState(() {
        _role = '';
        _sessionId = '';
        _devices = const <SyncDevice>[];
        _connected = false;
        _state = 'idle';
      });
      _refreshHistory();
    }
  }

  Future<void> _handleChildCommand(String action) async {
    final c = widget.controller;
    if (action == 'start') {
      if (c.phase != RecorderPhase.idle) return;
      if (!c.micGranted) {
        setState(() => _error = '子设备尚未授予麦克风权限，无法自动开始录音');
        return;
      }
      await c.startRecording();
      if (c.phase != RecorderPhase.recording && c.phase != RecorderPhase.preparing) {
        setState(() => _error = c.errorMessage ?? '子设备开始录音失败');
      }
    } else if (action == 'stop') {
      if (c.phase == RecorderPhase.recording || c.phase == RecorderPhase.paused) {
        await c.stopRecording();
      }
    }
  }

  Future<void> _onSessionSaved(SessionSummary summary) async {
    if (_role.isEmpty || summary.id.isEmpty) return;
    try {
      final detail = await _recorder.getSession(summary.id);
      if (detail['ok'] != true) return;
      final tracks = ((detail['tracks'] as List?) ?? const <dynamic>[])
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
      if (tracks.isEmpty) return;
      final t = tracks.first;
      final fileName = t['fileName']?.toString() ?? '';
      if (fileName.isEmpty) return;
      final res = await SyncBridge.registerLocalTrack(
        sessionId: summary.id,
        fileName: fileName,
        name: fileName,
        durationMs: summary.durationMs,
      );
      if (!mounted) return;
      if (res['ok'] != true) {
        setState(() => _error = res['error']?.toString() ?? '登记本地录音失败');
      } else if (_role == 'master') {
        setState(() => _notice = '本机轨道已登记：$fileName');
        _refreshHistory();
      }
    } catch (_) {
    }
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() fn, {String? okMsg}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
      if (okMsg != null) _notice = '';
    });
    try {
      final r = await fn();
      if (!mounted) return;
      if (r['ok'] == true) {
        if (okMsg != null) setState(() => _notice = okMsg);
        await _poll();
        await _refreshHistory();
      } else {
        setState(() => _error = r['error']?.toString() ?? '操作失败');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _host() async {
    HapticFeedback.selectionClick();
    await _run(() => SyncBridge.host(name: _nameCtrl.text.trim()), okMsg: '已创建会话，等待子设备加入');
  }

  Future<void> _join() async {
    HapticFeedback.selectionClick();
    final ip = _ipCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 47831;
    if (ip.isEmpty) {
      setState(() => _error = '请填写主设备显示的 IP 地址');
      return;
    }
    if (code.length != 6) {
      setState(() => _error = '请填写 6 位会话码');
      return;
    }
    await _run(() => SyncBridge.join(ip: ip, port: port.clamp(1, 65535), code: code, autoUpload: _autoUpload), okMsg: '已加入会话');
  }

  Future<void> _leave() async {
    await _run(() => SyncBridge.leave(), okMsg: '已退出会话');
    if (!mounted) return;
    setState(() {
      _role = '';
      _sessionId = '';
      _devices = const <SyncDevice>[];
      _connected = false;
    });
    _refreshHistory();
  }

  Future<void> _startAll() async {
    final c = widget.controller;
    if (c.phase == RecorderPhase.idle) {
      if (!c.micGranted) {
        setState(() => _error = '主设备尚未授予麦克风权限，无法开始录音');
        return;
      }
      await c.startRecording();
      if (c.phase != RecorderPhase.recording && c.phase != RecorderPhase.preparing) {
        setState(() => _error = c.errorMessage ?? '主设备开始录音失败');
        return;
      }
    }
    await _run(() => SyncBridge.command('start'), okMsg: '已通知子设备开始录音');
  }

  Future<void> _stopAll() async {
    final c = widget.controller;
    if (c.phase == RecorderPhase.recording || c.phase == RecorderPhase.paused) {
      await c.stopRecording();
    }
    await _run(() => SyncBridge.command('stop'), okMsg: '已通知子设备停止录音');
  }

  Future<void> _editOffset(SyncDevice d) async {
    final ctrl = TextEditingController(text: (d.manualOffsetMs ?? d.offsetMs ?? 0).toStringAsFixed(1));
    final res = await showDialog<double?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('手动偏移 · ${d.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('自动检测校准音：${d.offsetMs == null ? '未检出' : '${d.offsetMs!.toStringAsFixed(1)} ms'}（置信度 ${(d.confidence * 100).toStringAsFixed(0)}%）', style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: '偏移毫秒（负数为提前，填 0 取消手动）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(0), child: const Text('清除手动')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(double.tryParse(ctrl.text.trim())), child: const Text('保存')),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null) return;
    await _run(() => SyncBridge.setOffset(d.deviceId, res), okMsg: '已保存偏移');
  }

  Future<void> _buildMulti() async {
    await _run(() async {
      final r = await SyncBridge.buildMulti();
      if (r['ok'] == true) {
        final warnings = ((r['warnings'] as List?) ?? const <dynamic>[]).map((e) => e.toString()).toList();
        final proj = r['project'];
        String name = '';
        String id = '';
        if (proj is Map) {
          name = proj['name']?.toString() ?? '';
          id = proj['id']?.toString() ?? '';
        }
        setState(() {
          _buildingInfo = '已创建多轨工程${name.isEmpty ? '' : '「$name」'}${id.isEmpty ? '' : '（编号 $id）'}'
              '${warnings.isEmpty ? '' : '\n${warnings.join('\n')}'}';
        });
      }
      return r;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvasMid,
      appBar: AppBar(
        backgroundColor: AppColors.canvasMid,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppColors.ink,
        title: const Text('多机协同录音', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          if (_role.isNotEmpty)
            TextButton(
              onPressed: _busy ? null : _leave,
              child: Text(_role == 'master' ? '结束会话' : '退出'),
            ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshHistory,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              _introCard(),
              if (_error.isNotEmpty) ...[const SizedBox(height: 10), _msgCard(_error, true)],
              if (_notice.isNotEmpty) ...[const SizedBox(height: 10), _msgCard(_notice, false)],
              const SizedBox(height: 12),
              if (_role == 'master') _masterBody() else if (_role == 'child') _childBody() else _entryBody(),
              const SizedBox(height: 16),
              _historyCard(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _introCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.devices_rounded, size: 18, color: AppColors.blue700),
          const SizedBox(width: 6),
          Text('一台主设备 + 多台子设备', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.blue700)),
        ]),
        const SizedBox(height: 6),
        Text(
          '所有通信只在同一局域网/热点内进行，不经过外网。主设备负责统一开始/停止、校准音与对齐；子设备各自本地录音，录音结束后可选择自动回传或保留本机（重连后在录音库中再申请回传）。',
          style: TextStyle(fontSize: 12, height: 1.45, color: AppColors.ink.withValues(alpha: 0.82)),
        ),
      ]),
    );
  }

  Widget _msgCard(String text, bool error) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: error ? AppColors.orange.withValues(alpha: 0.10) : AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: error ? AppColors.orange.withValues(alpha: 0.4) : AppColors.line),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(error ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 16, color: error ? AppColors.orangeDeep : AppColors.blue700),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12, height: 1.4, color: error ? AppColors.orangeDeep : AppColors.ink))),
      ]),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.muted)),
      );

  Widget _entryBody() {
    return Column(children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.wifi_tethering_rounded, size: 18, color: AppColors.orangeDeep),
            const SizedBox(width: 6),
            Text('作为主设备', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.ink)),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: '会话名称（可选）', hintText: '例如：乐队排练 第一段'),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _host,
              icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
              label: Text(_busy ? '请稍候…' : '创建会话并等待加入'),
            ),
          ),
          const SizedBox(height: 8),
          Text('主设备同时也会使用本机麦克风录音；子设备加入后输入主设备显示的热点/局域网 IP、端口与 6 位会话码。', style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.4)),
        ]),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.link_rounded, size: 18, color: AppColors.blue700),
            const SizedBox(width: 6),
            Text('作为子设备加入', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.ink)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              flex: 3,
              child: TextField(controller: _ipCtrl, keyboardType: TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: '主设备 IP', hintText: '例如 192.168.43.1')),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: TextField(controller: _portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '端口')),
            ),
          ]),
          const SizedBox(height: 8),
          TextField(controller: _codeCtrl, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: '6 位会话码', counterText: '')),
          const SizedBox(height: 4),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _autoUpload,
            onChanged: (v) => setState(() => _autoUpload = v),
            title: const Text('录音结束后自动回传主设备', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text('关闭后录音只保留在本机，主设备申请或重连后再确认上传', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _join,
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text(_busy ? '请稍候…' : '加入主设备会话'),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _masterBody() {
    return Column(children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.cell_tower_rounded, size: 18, color: AppColors.orangeDeep),
            const SizedBox(width: 6),
            Expanded(child: Text(_sessionName.isEmpty ? '主设备会话' : _sessionName, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.ink))),
            _pill(_state == 'recording' ? '同步录音中' : '等待/就绪', _state == 'recording'),
          ]),
          const SizedBox(height: 10),
          SelectableText('IP  $_ip', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, letterSpacing: 0.5)),
          const SizedBox(height: 4),
          SelectableText('端口  $_port    会话码  $_code', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.blue700)),
          const SizedBox(height: 6),
          Text('让子设备手机连接同一个 Wi-Fi 或主设备热点，在声镜「多机协同录音」里选择“作为子设备加入”并填写上面的信息。', style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.4)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(SyncBridge.playCalibrationTone, okMsg: '已播放 1 kHz 校准音约 100 ms（请让子设备保持录音状态）'),
              icon: const Icon(Icons.graphic_eq_rounded, size: 16),
              label: const Text('播放校准音'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(() => SyncBridge.command('prepare'), okMsg: '已通知子设备准备'),
              icon: const Icon(Icons.notifications_active_outlined, size: 16),
              label: const Text('通知准备'),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy || widget.controller.phase != RecorderPhase.idle ? null : _startAll,
                icon: const Icon(Icons.fiber_manual_record_rounded, size: 18),
                label: const Text('全部开始'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _stopAll,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text('全部停止'),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Text('也可以照常去「录音台」开始录音：主设备开录时会自动通知在线的子设备一起开录，停止时一起停止。', style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.4)),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: Text('设备（${_devices.length}）', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: AppColors.ink))),
        Text('在线 ${_devices.where((d) => d.isMaster || d.online).length}', style: TextStyle(fontSize: 12, color: AppColors.muted)),
      ]),
      const SizedBox(height: 6),
      ..._devices.map((d) => _deviceCard(d)),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _busy ? null : _buildMulti,
          icon: const Icon(Icons.library_music_rounded, size: 18),
          label: const Text('创建多轨工程（按校准音对齐）'),
        ),
      ),
      if (_buildingInfo.isNotEmpty) ...[
        const SizedBox(height: 8),
        _msgCard(_buildingInfo, false),
      ],
      const SizedBox(height: 6),
      Text('校准音自动检测每个子设备轨道中 1 kHz 短音的起点，计算相对主设备起点的偏移并裁剪对齐；未检出或置信度低时会提示，可在对应设备上手动输入偏移毫秒后重新创建。', style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.45)),
    ]);
  }

  Widget _pill(String text, bool hot) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: (hot ? AppColors.orange : AppColors.sky500).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: hot ? AppColors.orangeDeep : AppColors.blue700)),
    );
  }

  Widget _deviceCard(SyncDevice d) {
    final online = d.isMaster || d.online;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(d.isMaster ? Icons.phone_android_rounded : (online ? Icons.smartphone_rounded : Icons.smartphone_outlined), size: 17, color: online ? AppColors.blue700 : AppColors.muted),
          const SizedBox(width: 6),
          Expanded(child: Text('${d.name}${d.isMaster ? '（本机·主）' : ''}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.ink))),
          _pill(d.isMaster ? (d.status == 'uploaded' ? '已登记' : (d.state == 'recording' ? '录音中' : '本机')) : d.statusLabel, alphaHot(d.status)),
        ]),
        const SizedBox(height: 5),
        Text(
          d.isMaster
              ? (d.uploadedName.isEmpty ? '尚未登记本机轨道' : '本机文件：${d.uploadedName}')
              : '状态：${d.statusLabel}${d.hasLocalTrack ? ' · 本机已有录音${d.localTrackName.isEmpty ? '' : '（${d.localTrackName}）'}' : ''}'
                  '${d.uploadedName.isEmpty ? '' : ' · 已收到：${d.uploadedName}'}'
                  '${d.status == 'uploading' ? ' · $d.uploadProgress%' : ''}',
          style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.4),
        ),
        if (!d.isMaster) ...[
          const SizedBox(height: 4),
          Text('对齐偏移：${d.effectiveMs}${d.manualOffsetMs != null ? '（手动）' : ''}${d.offsetMs != null && d.confidence > 0 ? ' · 置信度 ${(d.confidence * 100).toStringAsFixed(0)}%' : ''}', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(
              label: Text('自动回传', style: TextStyle(fontSize: 11.5, color: d.autoUpload ? AppColors.blue700 : AppColors.muted)),
              selected: d.autoUpload,
              onSelected: _busy ? null : (v) => _run(() => SyncBridge.setAutoUpload(d.deviceId, v), okMsg: '已${v ? '开启' : '关闭'} ${d.name} 自动回传'),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            TextButton(
              onPressed: _busy ? null : () => _run(() => SyncBridge.requestUpload(d.deviceId), okMsg: '已向 ${d.name} 发送回传申请，等待对方确认/自动回传'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('申请回传', style: TextStyle(fontSize: 12)),
            ),
            TextButton(
              onPressed: _busy ? null : () => _editOffset(d),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('偏移…', style: TextStyle(fontSize: 12)),
            ),
          ]),
        ],
      ]),
    );
  }

  bool alphaHot(String status) => status == 'recording' || status == 'uploaded';

  Widget _childBody() {
    return Column(children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.link_rounded, size: 18, color: _connected ? AppColors.blue700 : AppColors.orangeDeep),
            const SizedBox(width: 6),
            Expanded(child: Text('子设备 · ${_connected ? '已连接主设备' : '连接已断开'}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.ink))),
            _pill(widget.controller.phase == RecorderPhase.recording ? '本机录音中' : '待命', widget.controller.phase == RecorderPhase.recording),
          ]),
          const SizedBox(height: 6),
          Text('主设备：$_ip:${_port == 47831 ? '' : _port}${_port == 47831 ? _port : ''} · 会话码 $_code', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
          const SizedBox(height: 6),
          Text(
            '主设备开始录音时本机会同步开录，停止时同步结束。${_autoUpload ? '录音结束后会自动回传主设备。' : '自动回传已关闭：录音只留在本机，主设备申请后由你确认是否上传；也可重连后再上传。'}',
            style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.45),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _autoUpload,
            onChanged: (v) async {
              setState(() => _autoUpload = v);
              _toast(v ? '已开启自动回传' : '已关闭自动回传：录音仅保留在本机');
            },
            title: const Text('录音结束后自动回传', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text('关闭时每台子设备独立生效', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
          ),
          const SizedBox(height: 4),
          Text(
            _childHasLocal
                ? '本机待回传录音：${_childLocalName.isEmpty ? '已保存' : _childLocalName}${_childUploading ? ' · 上传中 $_childUploadProgress%' : ''}'
                : '本机尚未保存本次会话的录音',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.4),
          ),
          if (_childLastResult.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(_childLastResult, style: TextStyle(fontSize: 12, color: AppColors.blue700)),
          ],
          if (_childUploading) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _childUploadProgress <= 0 ? null : _childUploadProgress / 100),
          ],
          if (_showUploadPrompt) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('主设备申请回传本机录音，是否同意上传？', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _respond(false), child: const Text('拒绝'))),
                  const SizedBox(width: 8),
                  Expanded(child: FilledButton(onPressed: _busy ? null : () => _respond(true), child: const Text('同意上传'))),
                ]),
              ]),
            ),
          ],
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy || _childUploading || !_childHasLocal || !_connected ? null : () => _run(SyncBridge.uploadLocal, okMsg: '已开始回传本机录音'),
                icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                label: const Text('立即回传'),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Text('如果暂时没有网络/主设备不在线，可以先留在本机；下次两台设备再连上同一会话时，主设备在设备列表中点“申请回传”，本机确认后上传。', style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.45)),
        ]),
      ),
    ]);
  }

  Future<void> _respond(bool accept) async {
    setState(() => _showUploadPrompt = false);
    await _run(() => SyncBridge.respondUpload(accept), okMsg: accept ? '已同意，开始回传' : '已拒绝回传');
  }

  Widget _historyCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.history_rounded, size: 17, color: AppColors.blue700),
          const SizedBox(width: 6),
          Text('多机会话记录', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: AppColors.ink)),
        ]),
        const SizedBox(height: 4),
        Text('会话与占位轨保存在本机；重新打开后可等待原班设备加入并申请回传缺失轨道。', style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.4)),
        const SizedBox(height: 6),
        if (_history.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('还没有多机会话记录。', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
          )
        else
          ..._history.map((s) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: AppColors.canvasMid, borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(s.name, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.ink))),
                      _pill(s.isOpen ? '当前会话' : '${s.trackCount}/${s.devices.length} 轨', s.isOpen),
                    ]),
                    const SizedBox(height: 3),
                    Text('${s.timeLabel} · 会话码 ${s.code} · 缺少 ${s.missingCount} 条轨', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                    if (!s.isOpen)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _busy || _role == 'child' ? null : () => _run(() => SyncBridge.openSession(s.sessionId), okMsg: '已重新打开会话：${s.name}，等待子设备加入'),
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                          child: const Text('打开会话', style: TextStyle(fontSize: 12)),
                        ),
                      ),
                  ]),
                ),
              )),
      ]),
    );
  }
}
