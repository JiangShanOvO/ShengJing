import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../bridge.dart';
import '../health_report.dart';
import '../lab_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'analysis_screen.dart';

/// 0.2.3 录音库简版「录音体检」报告页。
class HealthReportScreen extends StatefulWidget {
  final RecorderController recorder;
  final SessionSummary session;
  final SessionTrack track;

  const HealthReportScreen({
    super.key,
    required this.recorder,
    required this.session,
    required this.track,
  });

  @override
  State<HealthReportScreen> createState() => _HealthReportScreenState();
}

class _HealthReportScreenState extends State<HealthReportScreen> {
  HealthReport? _report;
  bool _loading = true;
  String? _error;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    if (!force && _report != null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await HealthReportService.loadOrCompute(session: widget.session, track: widget.track, force: force);
      if (!mounted) return;
      setState(() {
        _report = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _exportPdf() async {
    final r = _report;
    if (r == null || _exporting) return;
    HapticFeedback.selectionClick();
    setState(() => _exporting = true);
    try {
      final res = await HealthReportService.exportPdf(r);
      if (!mounted) return;
      setState(() => _exporting = false);
      if (res['ok'] == true) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('体检报告 PDF 已保存到「下载/声镜/体检报告」，可在首页「下载」中查看'),
        ));
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('导出失败：${res['error'] ?? '未知错误'}'),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('导出失败：$e')));
    }
  }

  Future<void> _openFullAnalysis() async {
    HapticFeedback.selectionClick();
    final file = LabController.fromLibraryTrack(widget.session, widget.track);
    final lab = LabController(RecorderBridge());
    lab.addAnalysisFiles([file]);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AnalysisScreen(lab: lab, recorder: widget.recorder),
    ));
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
        title: const Text('录音体检', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          IconButton(
            tooltip: '重新计算',
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: AppColors.blue600),
                      const SizedBox(height: 16),
                      Text('正在体检「${widget.track.downloadName.isNotEmpty ? widget.track.downloadName : widget.track.fileName}」…',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13.5, color: AppColors.ink, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text('复用本机音频分析引擎；再次查看会直接命中缓存', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                      const SizedBox(height: 16),
                      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
                    ],
                  ),
                ),
              )
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline_rounded, size: 36, color: AppColors.danger),
                          const SizedBox(height: 10),
                          Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AppColors.ink)),
                          const SizedBox(height: 14),
                          SoftButton(label: '重试', icon: Icons.refresh_rounded, onTap: () => _load(force: true)),
                        ],
                      ),
                    ),
                  )
                : _buildReport(_report!),
      ),
    );
  }

  Widget _buildReport(HealthReport r) {
    final severe = r.verdict.contains('明显');
    final advisory = !severe && r.verdict.contains('建议');
    final accent = severe ? AppColors.danger : (advisory ? AppColors.orangeDeep : AppColors.blue600);
    final tint = severe
        ? const Color(0xFFFFEEEE)
        : (advisory ? const Color(0xFFFFF6EB) : const Color(0xFFEAF6FF));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(severe ? Icons.warning_amber_rounded : (advisory ? Icons.build_circle_outlined : Icons.verified_rounded), color: accent, size: 22),
                    const SizedBox(width: 8),
                    Text('体检结论', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accent)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(r.verdict, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.25)),
                const SizedBox(height: 5),
                Text('${widget.session.title} · ${widget.track.downloadName.isNotEmpty ? widget.track.downloadName : widget.track.fileName}',
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                const SizedBox(height: 2),
                Text('检查时间 ${r.createdAt}', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('优先处理建议', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 8),
          if (r.suggestions.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
              child: Row(children: [
                Icon(Icons.check_circle_rounded, color: AppColors.blue600, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('暂无明显需要处理的问题，可直接使用。如需查看声线等完整指标，可转到「完整分析」。', style: TextStyle(fontSize: 12.5, color: AppColors.ink, height: 1.4))),
              ]),
            )
          else
            ...List.generate(r.suggestions.length, (i) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 22, height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
                      child: Text('${i + 1}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent)),
                    ),
                    const SizedBox(width: 9),
                    Expanded(child: Text(r.suggestions[i], style: TextStyle(fontSize: 12.8, color: AppColors.ink, height: 1.45))),
                  ],
                ),
              );
            }),
          const SizedBox(height: 8),
          Text('关键读数', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, c) {
            final two = c.maxWidth >= 520;
            final w = two ? (c.maxWidth - 10) / 2 : c.maxWidth;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: r.metrics.map((m) {
                return Container(
                  width: w,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m['label'] ?? '', style: TextStyle(fontSize: 11.2, color: AppColors.muted)),
                      const SizedBox(height: 3),
                      Text(m['value'] ?? '—', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                      if ((m['hint'] ?? '').isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(m['hint']!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.muted)),
                      ],
                    ],
                  ),
                );
              }).toList(),
            );
          }),
          if (r.eventSummary.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.location_searching_rounded, size: 17, color: AppColors.blue700),
                    const SizedBox(width: 6),
                    Text('带时间点的问题定位', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(width: 6),
                    Text('${r.eventCount} 处', style: TextStyle(fontSize: 11, color: AppColors.muted)),
                  ]),
                  const SizedBox(height: 6),
                  Text(r.eventSummary, style: TextStyle(fontSize: 12, color: AppColors.ink, height: 1.45)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SoftButton(
                  label: _exporting ? '导出中…' : '导出简版 PDF',
                  icon: Icons.picture_as_pdf_rounded,
                  onTap: _exporting ? null : _exportPdf,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SoftButton(
                  label: '完整分析',
                  icon: Icons.analytics_outlined,
                  bg: AppColors.white,
                  fg: AppColors.blue700,
                  onTap: _openFullAnalysis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(kHealthDisclaimer, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.45)),
        ],
      ),
    );
  }
}
