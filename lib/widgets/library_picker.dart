import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../lab_controller.dart';
import '../lab_models.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

/// 从录音库选择一条或多条已保存分轨，返回包装好的 [LabFile] 列表；取消返回 null。
Future<List<LabFile>?> showLibraryAudioPicker(
  BuildContext context,
  RecorderController controller, {
  String title = '从录音库选择音频',
  String confirmLabel = '添加所选音轨',
}) {
  controller.refreshSessions();
  return showModalBottomSheet<List<LabFile>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (ctx) => _LibraryPickerSheet(
      controller: controller,
      title: title,
      confirmLabel: confirmLabel,
    ),
  );
}

class _LibraryPickerSheet extends StatefulWidget {
  final RecorderController controller;
  final String title;
  final String confirmLabel;
  const _LibraryPickerSheet({required this.controller, required this.title, required this.confirmLabel});

  @override
  State<_LibraryPickerSheet> createState() => _LibraryPickerSheetState();
}

class _LibraryPickerSheetState extends State<_LibraryPickerSheet> {
  final Set<String> _expanded = <String>{};
  final Set<String> _selected = <String>{};
  final Map<String, SessionDetail> _details = <String, SessionDetail>{};
  final Map<String, String> _errors = <String, String>{};
  final Set<String> _loading = <String>{};

  String _key(String sessionId, String trackId) => '$sessionId/$trackId';

  Future<void> _toggleSession(SessionSummary s) async {
    if (_expanded.contains(s.id)) {
      setState(() => _expanded.remove(s.id));
      return;
    }
    setState(() => _expanded.add(s.id));
    if (_details.containsKey(s.id)) return;
    setState(() => _loading.add(s.id));
    try {
      final d = await widget.controller.fetchSession(s.id);
      if (!mounted) return;
      setState(() {
        _details[s.id] = d;
        _loading.remove(s.id);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errors[s.id] = e.toString();
        _loading.remove(s.id);
      });
    }
  }

  int get _selectedCount => _selected.length;

  List<LabFile> get _result {
    final out = <LabFile>[];
    for (final s in widget.controller.sessions) {
      final d = _details[s.id];
      if (d == null) continue;
      for (final t in d.tracks) {
        if (_selected.contains(_key(s.id, t.id)) && t.downloadPath.isNotEmpty) {
          out.add(LabController.fromLibraryTrack(s, t));
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.86;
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
          children: [
            Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                  child: Icon(Icons.library_music_rounded, size: 20, color: AppColors.blue700),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                      const SizedBox(height: 2),
                      Text('展开录音后勾选需要的分轨，每条分轨会作为独立来源', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
                    ],
                  ),
                ),
                IconButton(onPressed: () => Navigator.of(context).pop(), icon: Icon(Icons.close_rounded, color: AppColors.muted), tooltip: '关闭'),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: AnimatedBuilder(
                animation: widget.controller,
                builder: (context, _) {
                  final sessions = widget.controller.sessions;
                  if (sessions.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          Icon(Icons.inbox_rounded, size: 42, color: AppColors.sky300),
                          const SizedBox(height: 10),
                          Text('录音库还是空的', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          const SizedBox(height: 4),
                          Text('先去录一条音，保存后的分轨就会出现在这里', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                          const SizedBox(height: 12),
                          SoftButton(label: '刷新', icon: Icons.refresh_rounded, onTap: () => widget.controller.refreshSessions()),
                        ],
                      ),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 4),
                    physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                    itemCount: sessions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _sessionCard(sessions[i]),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 9, 9),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('已选 ${_selected.length} 条分轨', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                        const SizedBox(height: 2),
                        Text('原始录音文件不会被修改', style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  GradientButton(
                    label: widget.confirmLabel,
                    icon: Icons.check_rounded,
                    height: 39,
                    fontSize: 12.2,
                    onTap: _selectedCount > 0 ? () => Navigator.of(context).pop(_result) : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sessionCard(SessionSummary s) {
    final expanded = _expanded.contains(s.id);
    final detail = _details[s.id];
    final loading = _loading.contains(s.id);
    final error = _errors[s.id];
    final tracks = detail?.tracks ?? const <SessionTrack>[];
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: expanded ? AppColors.sky200 : AppColors.line),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _toggleSession(s),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.multitrack_audio_rounded, size: 19, color: AppColors.blue700),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                        const SizedBox(height: 2),
                        Text('${s.trackCount} 条分轨 · ${formatDurationMs(s.durationMs)} · ${formatDateTime(s.createdAtMs, compact: true)}', style: TextStyle(fontSize: 10.5, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  if (loading)
                    Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue600)),
                    ),
                  Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.muted),
                ],
              ),
            ),
          ),
          if (expanded && loading)
            Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Align(alignment: Alignment.centerLeft, child: Text('正在读取分轨列表…', style: TextStyle(fontSize: 11, color: AppColors.muted))),
            ),
          if (expanded && error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: NoticeBox(text: '读取失败：$error', tone: 'danger', dense: true),
            ),
          if (expanded && detail != null) ...[
            Divider(height: 1, color: AppColors.line),
            if (tracks.isEmpty)
              Padding(
                padding: EdgeInsets.all(12),
                child: Text('这条录音没有可用分轨', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
              ),
            ...tracks.map((t) {
              final key = _key(s.id, t.id);
              final enabled = t.downloadPath.isNotEmpty;
              final checked = _selected.contains(key);
              return InkWell(
                onTap: enabled
                    ? () => setState(() {
                          if (checked) {
                            _selected.remove(key);
                          } else {
                            _selected.add(key);
                          }
                        })
                    : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
                  child: Row(
                    children: [
                      Checkbox(
                        value: checked,
                        onChanged: enabled
                            ? (v) => setState(() {
                                  if (v == true) {
                                    _selected.add(key);
                                  } else {
                                    _selected.remove(key);
                                  }
                                })
                            : null,
                        activeColor: AppColors.blue600,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: enabled ? AppColors.ink : AppColors.mutedLight)),
                            const SizedBox(height: 2),
                            Text(
                              '${t.deviceLabel} · ${formatKhz(t.sampleRate)} · ${containerLabel(t.container)} · ${formatDurationMs(t.durationMs)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.3, color: AppColors.muted),
                            ),
                          ],
                        ),
                      ),
                      if (!enabled)
                        Pill(text: '文件缺失', fg: AppColors.warn, bg: AppColors.warnSoft, fontSize: 9.5, padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3))
                      else if (checked)
                        Icon(Icons.check_circle_rounded, size: 17, color: AppColors.blue600),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}