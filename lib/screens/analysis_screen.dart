import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../lab_controller.dart';
import '../lab_models.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/library_picker.dart';

const List<Color> kLabFileColors = <Color>[
  Color(0xFF168DFF),
  Color(0xFFFF7A1A),
  Color(0xFF12B5A5),
  Color(0xFF7A6FF0),
  Color(0xFFE85D8D),
  Color(0xFF37A34A),
  Color(0xFF4F6BED),
  Color(0xFFEFA51E),
];

Color labColor(int index) => kLabFileColors[index % kLabFileColors.length];

class AnalysisScreen extends StatefulWidget {
  final LabController lab;
  final RecorderController recorder;
  /// 仅当该页在底部导航中可见时为 true；隐藏时不订阅/重建庞大的结果树，避免后台分析完成时无谓掉帧。
  final bool active;
  const AnalysisScreen({super.key, required this.lab, required this.recorder, this.active = true});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  int _detailIndex = 0;
  bool _exporting = false;
  bool _showAllGroups = false;

  Future<void> _toast(String msg) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _import() async {
    final n = await widget.lab.importAnalysisAudio();
    if (!mounted) return;
    if (n > 0) {
      _toast('已添加 $n 个音频，点击「开始分析」生成对比结果');
    } else if (widget.lab.analysisError != null) {
      _toast(widget.lab.analysisError!);
    }
  }

  Future<void> _pickLibrary() async {
    final picked = await showLibraryAudioPicker(
      context,
      widget.recorder,
      title: '从录音库选择要分析的音轨',
      confirmLabel: '加入分析列表',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final n = widget.lab.addAnalysisFiles(picked);
    if (n > 0) _toast('已从录音库添加 $n 条音轨');
  }

  Future<void> _export(bool share) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final res = await widget.lab.exportAnalysisPdf(share: share);
    if (!mounted) return;
    setState(() => _exporting = false);
    if (res['ok'] == true) {
      final path = res['path']?.toString() ?? '';
      final shared = res['shared'] == true;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: Row(
            children: [
              Icon(Icons.picture_as_pdf_rounded, color: AppColors.blue700),
              SizedBox(width: 8),
              Text('分析报告已导出', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('PDF 已保存到手机「下载」文件夹：', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
              const SizedBox(height: 7),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
                child: SelectableText(path, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.blue800, height: 1.4)),
              ),
              const SizedBox(height: 8),
              Text(
                share
                    ? (shared ? '已打开系统分享面板，可直接发送给好友或保存到其他应用。' : '系统分享未打开，可到下载目录手动分享该 PDF。')
                    : '报告包含对比概览、LTAS / 频段 / 评分 / 音高图表、参数对比表与全部指标说明。',
                style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.45),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('知道了', style: TextStyle(color: AppColors.blue700, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    } else {
      _toast(res['error']?.toString() ?? '导出 PDF 失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: widget.lab,
      builder: (context, _) {
        final lab = widget.lab;
        final inputs = lab.analysisInputs;
        final analyses = lab.analyses;
        // 结果区改为懒加载 Sliver 列表：只构建/布局/绘制当前视口附近的图表与表格，
        // 每个分区独立 RepaintBoundary，分析完成 notifyListeners 时不再同步重建整棵大树。
        final sections = <Widget Function()>[];
        final gaps = <double>[];
        if (analyses.isNotEmpty) {
          sections.add(() => _buildResultsHeader(analyses));
          gaps.add(10);
          sections.add(() => _buildProfileSection(analyses));
          gaps.add(analyses.any((a) => a.profile != null) ? 10 : 0);
          sections.add(() => _buildScoreCards(analyses));
          gaps.add(10);
          sections.add(() => _buildExportBar());
          gaps.add(14);
          sections.add(() => _buildWarnings(analyses));
          gaps.add(0);
          sections.add(() => _buildEventsSection(analyses));
          gaps.add(12);
          sections.add(() => _buildLtasSection(analyses));
          gaps.add(12);
          sections.add(() => _buildBandsSection(analyses));
          gaps.add(12);
          sections.add(() => _buildRadarSection(analyses));
          gaps.add(12);
          sections.add(() => _buildF0Section(analyses));
          gaps.add(12);
          sections.add(() => _buildWaveformSection(analyses));
          gaps.add(12);
          sections.add(() => _buildFormantSeriesSection(analyses));
          gaps.add(12);
          sections.add(() => _buildH1SeriesSection(analyses));
          gaps.add(12);
          sections.add(() => _buildSpectrogramSection(analyses));
          gaps.add(12);
          sections.add(() => _buildMetricsTable(analyses));
          gaps.add(12);
          sections.add(() => _buildFooterNote());
          gaps.add(0);
        }
        return CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('音频分析', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.15, letterSpacing: 0.2)),
                    const SizedBox(height: 4),
                    Text('导入 1 个或多个音频，对比频谱、音高、声门、共鸣等声学指标，生成图表与 PDF 报告', style: TextStyle(fontSize: 11.8, color: AppColors.muted, height: 1.4)),
                    const SizedBox(height: 14),
                    _buildImportCard(lab, inputs),
                    if (lab.analysisError != null) ...[
                      const SizedBox(height: 10),
                      NoticeBox(text: lab.analysisError!, tone: 'danger', actionText: '关闭', onAction: lab.clearAnalysisError),
                    ],
                    if (lab.analysisBusy) ...[
                      const SizedBox(height: 10),
                      NoticeBox(text: lab.analysisNotice ?? '正在分析…', tone: 'info', dense: true),
                    ],
                    if (analyses.isNotEmpty && lab.analysisStale) ...[
                      const SizedBox(height: 10),
                      NoticeBox(
                        text: '分析列表已变更，下方的对比结果对应上一次分析的 ${analyses.length} 个音频。请重新点击「开始分析」更新结果。',
                        tone: 'warn',
                        dense: true,
                      ),
                    ],
                    if (analyses.isNotEmpty) const SizedBox(height: 4),
                  ],
                ),
              ),
            ),
            if (analyses.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => RepaintBoundary(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: gaps[i]),
                        child: sections[i](),
                      ),
                    ),
                    childCount: sections.length,
                    addAutomaticKeepAlives: false,
                    addRepaintBoundaries: false,
                  ),
                ),
              )
            else if (!lab.analysisBusy)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 10),
                      _buildEmptyIntro(),
                    ],
                  ),
                ),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 导入卡片
  // ---------------------------------------------------------------------------
  Widget _buildImportCard(LabController lab, List<LabFile> inputs) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(14)),
                child: Icon(Icons.troubleshoot_rounded, size: 23, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('选择要分析的音频', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                    SizedBox(height: 3),
                    Text('支持 WAV / FLAC / MP3 / M4A / AAC / OGG 等；可一次选多个', style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.35)),
                  ],
                ),
              ),
              if (inputs.isNotEmpty && !lab.analysisBusy)
                SoftButton(label: '清空', icon: Icons.clear_all_rounded, dense: true, onTap: lab.clearAnalysis),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GradientButton(
                  label: '导入音频文件',
                  icon: Icons.file_open_rounded,
                  height: 44,
                  fontSize: 12.6,
                  onTap: lab.analysisBusy ? null : _import,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: GestureDetector(
                  onTap: lab.analysisBusy ? null : _pickLibrary,
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(17), border: Border.all(color: AppColors.sky200)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.library_music_rounded, size: 18, color: AppColors.blue700),
                        SizedBox(width: 6),
                        Text('从录音库选择', style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: AppColors.blue800)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (inputs.isNotEmpty) ...[
            const SizedBox(height: 11),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Column(
                children: List<Widget>.generate(inputs.length, (i) {
                  final f = inputs[i];
                  return Padding(
                    padding: EdgeInsets.only(bottom: i == inputs.length - 1 ? 0 : 6),
                    child: Row(
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: labColor(i), shape: BoxShape.circle),
                          child: Text('${i + 1}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.white)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.25)),
                              if (f.sourceTitle != null)
                                Text(f.sourceTitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.8, color: AppColors.muted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text('${f.kindLabel}${f.size > 0 ? ' · ${formatBytes(f.size)}' : ''}', style: TextStyle(fontSize: 9.8, color: AppColors.muted)),
                        if (!lab.analysisBusy)
                          InkWell(
                            onTap: () => lab.removeAnalysisInput(i),
                            borderRadius: BorderRadius.circular(100),
                            child: Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.close_rounded, size: 16, color: AppColors.muted),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ),
            ),
          ],
          const SizedBox(height: 12),
          GradientButton(
            label: lab.analysisBusy
                ? '正在解码并计算指标…'
                : (inputs.isEmpty ? '请先导入音频' : '开始分析 ${inputs.length} 个音频'),
            icon: lab.analysisBusy ? null : Icons.analytics_rounded,
            loading: lab.analysisBusy,
            height: 47,
            fontSize: 13.4,
            onTap: lab.canAnalyze ? lab.runAnalysis : null,
          ),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: AppColors.blue600),
              SizedBox(width: 5),
              Expanded(
                child: Text(
                  '本机离线分析，不上传音频；仅读取音频数据，不修改原始文件。结果属于信号处理估计，非临床诊断。',
                  style: TextStyle(fontSize: 10.4, color: AppColors.muted, height: 1.4),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyIntro() {
    const features = <List<String>>[
      ['电平与录音质量', '采样率 · 峰值 / 真峰值 · RMS · LUFS · 信噪比 · 动态 · 削波 · 直流偏移 · 嗡声'],
      ['音高与韵律', 'F0 中位数 / 均值 / P5 / P95 / 极值 · 音域半音 · 浊音比例 · F0 漂移与起伏 · 停顿'],
      ['声门闭合与稳定性', 'HNR · H1–H2 · H1–A1 · H1–A3 · CPP · Jitter · Shimmer · 气声帧占比'],
      ['频谱形状与亮度', '频谱重心 · 展宽 · 偏度 / 峰度 · 滚降 85/95/99 · 平坦度 · 通量 · 熵 · 频段占比 · Alpha · Hammarberg · 谱斜率 · 歌手共振峰 · 空气感'],
      ['共鸣与声道', 'F1–F4 与带宽 · 声道长度 VTL · F2/F1 · 共振峰离散度 · 鼻音化 · 前后腔平衡'],
      ['声音画像', '性别（人工选填） · 声线类型（音色） · 年龄声感宽段粗估 · 发声腔体 · 发声位置 · 声带厚薄 · 粗细 · 明暗 · 气声 · 六维声音画像图'],
      ['逐帧图表', '波形图 · F0 与 F1–F4 各自随时间变化 · H1–H2 / H1–A1 / H1–A3 各自随时间变化 · LTAS · 语谱图'],
      ['对比与报告', 'LTAS 对比 · 频段占比 · 评分雷达 · 音高区间 · 完整参数表与备注 · 可导出多页 PDF 并分享'],
    ];
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(11)),
                child: Icon(Icons.insights_rounded, size: 19, color: AppColors.orangeDeep),
              ),
              SizedBox(width: 9),
              Expanded(
                child: Text('分析能力总览', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ),
              Pill(text: '81 项指标 + 声音画像', fg: AppColors.blue700, bg: AppColors.sky100, fontSize: 9.4),
            ],
          ),
          const SizedBox(height: 10),
          ...features.map((f) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Icon(Icons.check_circle_rounded, size: 14, color: AppColors.blue600),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f[0], style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3)),
                          const SizedBox(height: 2),
                          Text(f[1], style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.45)),
                        ],
                      ),
                    ),
                  ],
                ),
              )),
          Divider(height: 14, color: AppColors.line),
          Text(
            '每个指标的用途、算法口径与参考范围都会写在结果表格的「备注」中；F0 高于约 230 Hz 时，F2/F3/F4 与声道长度 VTL 仅供参考。',
            style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 结果头部、导出、警告
  // ---------------------------------------------------------------------------
  Widget _buildResultsHeader(List<LabAnalysis> analyses) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('分析对比结果', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
              const SizedBox(height: 3),
              Text('${analyses.length} 个音频 · 相同算法口径 · 可横向比较', style: TextStyle(fontSize: 11.2, color: AppColors.muted)),
            ],
          ),
        ),
        Pill(text: '离线计算', icon: Icons.offline_bolt_rounded, bg: AppColors.sky100, fg: AppColors.blue700, fontSize: 10),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 声音画像（置前）：性别倾向 / 年龄感 / 音色 / 腔体 / 位置 / 声带厚薄 / 粗细 / 明暗 + 六维图
  // ---------------------------------------------------------------------------
  Widget _buildProfileSection(List<LabAnalysis> analyses) {
    final withProfile = <int>[];
    for (var i = 0; i < analyses.length; i++) {
      if (analyses[i].profile != null) withProfile.add(i);
    }
    if (withProfile.isEmpty) return SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: '声音画像',
          subtitle: '性别由人工选填（不做自动推断）；未选择时不估算年龄与音色。声线类型按男/女的 6 类声线划分，与年龄均以声道长度（F1–F4 共振峰）+ F0 为主判定，扰动/气声只作弱辅助；点击卡片查看依据。所有声线类型与年龄结果仅娱乐参考',
          padding: EdgeInsets.fromLTRB(2, 4, 2, 8),
          trailing: Pill(text: '人工选填性别', bg: AppColors.orangeSoft, fg: AppColors.orangeDeep, fontSize: 9.6),
        ),
        ...withProfile.map((i) {
          final sourcePath = analyses[i].source.path;
          final inputIdx = widget.lab.analysisInputs.indexWhere((e) => e.path == sourcePath);
          return Padding(
            padding: EdgeInsets.only(bottom: i == withProfile.last ? 0 : 10),
            child: _VoiceProfileCard(
              analysis: analyses[i],
              color: labColor(i),
              busy: widget.lab.analysisBusy,
              gender: analyses[i].source.gender,
              onGender: inputIdx >= 0 && !widget.lab.analysisBusy ? (g) => widget.lab.setAnalysisGender(inputIdx, g) : null,
              onTrait: (title, label, desc) => _showProfileDetail(title, label, desc),
            ),
          );
        }),
      ],
    );
  }

  Future<void> _showProfileDetail(String title, String label, String desc) async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.ink.withValues(alpha: 0.34),
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + MediaQuery.paddingOf(ctx).bottom),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x262C9DFF), blurRadius: 30, offset: Offset(0, -8))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100)))),
            const SizedBox(height: 15),
            Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
            SizedBox(height: 5),
            Text(label, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.25)),
            SizedBox(height: 10),
            Text(desc, style: TextStyle(fontSize: 13, color: AppColors.inkSoft, height: 1.65)),
            SizedBox(height: 12),
            NoticeBox(
              text: '声音画像、声线类型与年龄感属于声学线索的启发式推断，仅娱乐参考，不是医学诊断、身份判定或真实年龄结论；发声状态、内容、设备、有损编码与背景噪声都会影响结果。',
              tone: 'info',
              dense: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScoreCards(List<LabAnalysis> analyses) {
    return SizedBox(
      height: 152,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: analyses.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final a = analyses[i];
          final color = labColor(i);
          return Container(
            width: 214,
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 11),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.line),
              boxShadow: AppShadows.soft,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(a.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: AppColors.ink))),
                  ],
                ),
                const SizedBox(height: 3),
                Text('${a.format} · ${_fmtDuration(a.durationSec)} · ${formatKhz(a.sampleRate)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.8, color: AppColors.muted)),
                const SizedBox(height: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('F0 ${a.display('f0Median')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color, height: 1.15, fontFeatures: [FontFeature.tabularFigures()])),
                      const SizedBox(height: 4),
                      Text('响度 ${a.display('lufsIntegrated')} · 峰值 ${a.display('peakDbfs')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.inkSoft, height: 1.4, fontFeatures: [FontFeature.tabularFigures()])),
                      Text('信噪比 SNR ${a.display('snrDb')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.inkSoft, height: 1.4, fontFeatures: [FontFeature.tabularFigures()])),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildExportBar() {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
      radius: 20,
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: AppColors.orangeSoft, borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.picture_as_pdf_rounded, size: 21, color: AppColors.orangeDeep),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('导出对比报告 PDF', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                SizedBox(height: 2),
                Text('含概览、图表、参数表与全部指标备注，可分享', style: TextStyle(fontSize: 10.2, color: AppColors.muted, height: 1.3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SoftButton(
            label: '导出 PDF',
            icon: Icons.download_rounded,
            dense: true,
            onTap: _exporting ? null : () => _export(false),
          ),
          const SizedBox(width: 6),
          GradientButton(
            label: _exporting ? '生成中' : '分享',
            icon: _exporting ? null : Icons.share_rounded,
            loading: _exporting,
            height: 36,
            fontSize: 11.8,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            onTap: _exporting ? null : () => _export(true),
          ),
        ],
      ),
    );
  }

  Widget _buildWarnings(List<LabAnalysis> analyses) {
    final lines = <String>[];
    for (final a in analyses) {
      for (final w in a.warnings) {
        lines.add('${a.fileName}：$w');
      }
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NoticeBox(
        text: lines.join('\n'),
        tone: 'info',
        dense: true,
        icon: Icons.lightbulb_outline_rounded,
      ),
    );
  }

  String _eventTime(int ms) {
    final total = ms / 1000.0;
    final m = total ~/ 60;
    final s = total - m * 60;
    return m > 0 ? '$m:${s.toStringAsFixed(1).padLeft(4, '0')}' : '${s.toStringAsFixed(2)} s';
  }

  Color _eventColor(String type) {
    switch (type) {
      case 'clip':
        return AppColors.danger;
      case 'plosive':
      case 'burst':
        return AppColors.orangeDeep;
      case 'hum':
        return AppColors.orange;
      default:
        return AppColors.blue700;
    }
  }

  /// 0.2.3：可定位问题事件（削波、疑似喷麦、齿音、低频嗡声、电平突增），
  /// 显示近似起止时间与说明，便于回听复核；不做自动修音式断言。
  Widget _buildEventsSection(List<LabAnalysis> analyses) {
    final withEvents = analyses.where((a) => a.events.isNotEmpty).toList();
    final totalCount = analyses.fold<int>(0, (sum, a) => sum + a.events.length);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.location_searching_rounded, size: 17, color: AppColors.blue700),
              const SizedBox(width: 6),
              Expanded(
                child: Text('问题定位（事件时间点）', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ),
              Pill(text: '共 $totalCount 处', bg: AppColors.sky100, border: AppColors.line, fontSize: 10.5, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '按短时电平与频段占比估算的近似位置；齿音、喷麦少量出现属于正常语音现象，请按时间点回听后再决定是否处理。',
            style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.4),
          ),
          const SizedBox(height: 8),
          if (withEvents.isEmpty)
            Text('未发现明显的削波、喷麦、齿音、低频嗡声或突发噪声。', style: TextStyle(fontSize: 12.5, color: AppColors.muted))
          else
            ...withEvents.expand((a) {
              final rows = <Widget>[];
              if (analyses.length > 1) {
                rows.add(Padding(
                  padding: const EdgeInsets.only(bottom: 4, top: 2),
                  child: Text(a.fileName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.blue700)),
                ));
              }
              for (final e in a.events.take(24)) {
                final type = e['type']?.toString() ?? '';
                final label = e['label']?.toString() ?? '事件';
                final start = (e['startMs'] as num?)?.toInt() ?? 0;
                final end = (e['endMs'] as num?)?.toInt() ?? start;
                final detail = e['detail']?.toString() ?? '';
                final color = _eventColor(type);
                rows.add(Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                        child: Text('${_eventTime(start)} – ${_eventTime(end)}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                            if (detail.isNotEmpty) Text(detail, style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.35)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ));
              }
              if (a.events.length > 24) {
                rows.add(Text('其余 ${a.events.length - 24} 处未展开显示。', style: TextStyle(fontSize: 11.2, color: AppColors.muted)));
              }
              return rows;
            }),
        ],
      ),
    );
  }

  String _fmtDuration(double sec) {
    if (sec <= 0) return '—';
    final m = sec ~/ 60;
    final s = sec - m * 60;
    return m > 0 ? '$m分${s.toStringAsFixed(1)}秒' : '${s.toStringAsFixed(2)}秒';
  }

  // ---------------------------------------------------------------------------
  // 图表卡片
  // ---------------------------------------------------------------------------
  Widget _chartCard({
    required String title,
    required String subtitle,
    required Widget child,
    Widget? trailing,
    List<Widget>? legend,
  }) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(fontSize: 10.3, color: AppColors.muted, height: 1.4)),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing],
            ],
          ),
          const SizedBox(height: 10),
          RepaintBoundary(child: child),
          if (legend != null && legend.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 6, children: legend),
          ],
        ],
      ),
    );
  }

  List<Widget> _legendChips(List<LabAnalysis> analyses) {
    return List<Widget>.generate(analyses.length, (i) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 14, height: 4, decoration: BoxDecoration(color: labColor(i), borderRadius: BorderRadius.circular(4))),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(analyses[i].fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.2, color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
          ),
        ],
      );
    });
  }

  Widget _buildLtasSection(List<LabAnalysis> analyses) {
    return _chartCard(
      title: '长期平均频谱 LTAS 对比',
      subtitle: '横轴为对数频率 40 Hz–16 kHz，纵轴为相对声级（每个文件按峰值归一化到 0 dB）；曲线越靠上代表该频段能量越强。',
      legend: _legendChips(analyses),
      child: SizedBox(
        height: 206,
        width: double.infinity,
        child: CustomPaint(painter: _LtasPainter(analyses)),
      ),
    );
  }

  Widget _buildBandsSection(List<LabAnalysis> analyses) {
    return _chartCard(
      title: '频段能量占比对比',
      subtitle: '各频段能量占 20 Hz–24 kHz（受采样率上限约束）总能量的百分比；2–4 kHz 临场感、4–8 kHz 明亮度、8–16 kHz 空气感受采样率影响。',
      legend: _legendChips(analyses),
      child: SizedBox(
        height: 198,
        width: double.infinity,
        child: CustomPaint(painter: _BandsPainter(analyses)),
      ),
    );
  }

  Widget _buildRadarSection(List<LabAnalysis> analyses) {
    final axes = <List<String>>[
      ['稳定性', 'stability'],
      ['闭合度', 'closure'],
      ['亮度', 'brightness'],
      ['共鸣', 'resonance'],
      ['录音质量', 'recording'],
    ];
    return _chartCard(
      title: '五维评分对比',
      subtitle: '稳定性 / 闭合度 / 亮度 / 共鸣 / 录音质量，均为 0–100 的启发式分数，仅用于同一批素材横向比较，不是声线音色评分，也不是临床或审美定论。',
      trailing: Pill(text: '启发式', bg: AppColors.sky50, fg: AppColors.muted, fontSize: 9.5),
      child: Column(
        children: [
          SizedBox(
            height: 236,
            width: double.infinity,
            child: CustomPaint(painter: _RadarPainter(analyses, axes)),
          ),
          const SizedBox(height: 6),
          ...List<Widget>.generate(analyses.length, (i) {
            final a = analyses[i];
            String v(double? x) => x == null ? '—' : x.toStringAsFixed(0);
            return Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: labColor(i), shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      Expanded(child: Text(a.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Text(
                      '稳定 ${v(a.scores.stability)} · 闭合 ${v(a.scores.closure)} · 亮度 ${v(a.scores.brightness)} · 共鸣 ${v(a.scores.resonance)} · 录音 ${v(a.scores.recording)}',
                      softWrap: true,
                      style: TextStyle(fontSize: 9.6, color: AppColors.muted, height: 1.4, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildF0Section(List<LabAnalysis> analyses) {
    final h = 46.0 + analyses.length * 30.0;
    return _chartCard(
      title: '音高分布对比（F0）',
      subtitle: '横轴基频 Hz（对数刻度 50–600 Hz）；横条为 P5–P95，细线为最低–最高，白芯圆点为中位数。浊音帧不足时显示 —。',
      child: SizedBox(
        height: h,
        width: double.infinity,
        child: CustomPaint(painter: _F0Painter(analyses)),
      ),
    );
  }

  Widget _detailFileChips(List<LabAnalysis> analyses, int idx) {
    if (analyses.length <= 1) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: analyses.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (_, i) {
            final sel = i == idx;
            return GestureDetector(
              onTap: () => setState(() => _detailIndex = i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: sel ? AppColors.sky100 : AppColors.sky50,
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: sel ? AppColors.blue600 : AppColors.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 7, height: 7, decoration: BoxDecoration(color: labColor(i), shape: BoxShape.circle)),
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 132),
                      child: Text(analyses[i].fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, fontWeight: sel ? FontWeight.w700 : FontWeight.w600, color: sel ? AppColors.blue800 : AppColors.inkSoft)),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildWaveformSection(List<LabAnalysis> analyses) {
    final idx = _detailIndex.clamp(0, analyses.length - 1);
    final a = analyses[idx];
    return _chartCard(
      title: '波形图（Waveform）',
      subtitle: '整段音频的归一化峰值包络（0–1，每根竖线取该时间桶内最大绝对值），与时长对应；可切换文件查看。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _detailFileChips(analyses, idx),
          if (a.waveform.isEmpty)
            Container(
              height: 132,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Text('该音频未能生成波形数据', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
            )
          else
            SizedBox(
              height: 146,
              width: double.infinity,
              child: RepaintBoundary(child: CustomPaint(painter: _WaveformPainter(a, labColor(idx)))),
            ),
        ],
      ),
    );
  }

  Widget _buildFormantSeriesSection(List<LabAnalysis> analyses) {
    final idx = _detailIndex.clamp(0, analyses.length - 1);
    final a = analyses[idx];
    final specs = <_SeriesSpec>[
      _SeriesSpec('F0 基频', 'Hz', a.f0T, a.f0Hz, labColor(idx), '浊音帧基频，反映音高走势', skipZero: true),
      _SeriesSpec('F1 第一共振峰', 'Hz', a.f1T, a.f1Hz, const Color(0xFF168DFF), '与开口度/舌位高低相关'),
      _SeriesSpec('F2 第二共振峰', 'Hz', a.f2T, a.f2Hz, const Color(0xFF12B5A5), '与舌位前后/前腔共鸣相关'),
      _SeriesSpec('F3 第三共振峰', 'Hz', a.f3T, a.f3Hz, const Color(0xFF7A6FF0), '与声道长度/上声道共鸣相关'),
      _SeriesSpec('F4 第四共振峰', 'Hz', a.f4T, a.f4Hz, const Color(0xFFEFA51E), '辅助验证声道长度；高 F0 时仅供参考'),
    ];
    return _chartCard(
      title: '基频 F0 与共振峰 F1–F4 随时间变化',
      subtitle: '每个指标独立成图，横轴为时间；仅连接有效检出帧（空白表示该帧未检出浊音或共振峰）。LPC 共振峰在高 F0 时可靠性下降。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _detailFileChips(analyses, idx),
          ...List<Widget>.generate(specs.length, (i) => Padding(
                padding: EdgeInsets.only(bottom: i == specs.length - 1 ? 0 : 8),
                child: _SeriesChart(spec: specs[i]),
              )),
        ],
      ),
    );
  }

  Widget _buildH1SeriesSection(List<LabAnalysis> analyses) {
    final idx = _detailIndex.clamp(0, analyses.length - 1);
    final a = analyses[idx];
    final specs = <_SeriesSpec>[
      _SeriesSpec('H1–H2 谐波差', 'dB', a.h1h2T, a.h1h2Series, const Color(0xFF168DFF), '第一与第二谐波差；越高越偏气声'),
      _SeriesSpec('H1–A1 谐波-共振峰差', 'dB', a.h1a1T, a.h1a1Series, const Color(0xFFFF7A1A), 'H1 与最接近 F1 的谐波峰值差；越大谱倾斜越陡'),
      _SeriesSpec('H1–A3 谐波-共振峰差', 'dB', a.h1a3T, a.h1a3Series, const Color(0xFF12B5A5), 'H1 与最接近 F3 的谐波峰值差；对声门闭合与高频衰减敏感'),
    ];
    return _chartCard(
      title: 'H1 系列指标随时间变化',
      subtitle: '分别显示 H1–H2、H1–A1、H1–A3 三条逐帧轨迹（仅连接有效检出帧）；H1–A1 / H1–A3 依赖 F1 / F3 估计，适合同一元音或同批素材横向比较。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _detailFileChips(analyses, idx),
          ...List<Widget>.generate(specs.length, (i) => Padding(
                padding: EdgeInsets.only(bottom: i == specs.length - 1 ? 0 : 8),
                child: _SeriesChart(spec: specs[i]),
              )),
        ],
      ),
    );
  }

  Widget _buildSpectrogramSection(List<LabAnalysis> analyses) {
    final idx = _detailIndex.clamp(0, analyses.length - 1);
    final a = analyses[idx];
    return _chartCard(
      title: '语谱图（Spectrogram）',
      subtitle: '64 个对数频段 × 时间列；颜色越深/越暖代表该频段能量越强（相对 -60 dB 归一化）。可切换文件单独查看。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (analyses.length > 1)
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: analyses.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final sel = i == idx;
                  return GestureDetector(
                    onTap: () => setState(() => _detailIndex = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        color: sel ? AppColors.sky100 : AppColors.sky50,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: sel ? AppColors.blue600 : AppColors.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 7, height: 7, decoration: BoxDecoration(color: labColor(i), shape: BoxShape.circle)),
                          const SizedBox(width: 5),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 132),
                            child: Text(analyses[i].fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, fontWeight: sel ? FontWeight.w700 : FontWeight.w600, color: sel ? AppColors.blue800 : AppColors.inkSoft)),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          if (analyses.length > 1) const SizedBox(height: 8),
          if (a.spectrogramCols.isEmpty)
            Container(
              height: 150,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
              child: Text('该音频未能生成语谱图数据', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
            )
          else
            SizedBox(
              height: 210,
              width: double.infinity,
              child: RepaintBoundary(child: CustomPaint(painter: _SpectrogramPainter(a, analyses.length > 1 ? idx : 0))),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('弱', style: TextStyle(fontSize: 9.5, color: AppColors.muted)),
              const SizedBox(width: 5),
              Expanded(
                child: Container(
                  height: 7,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(100),
                    gradient: const LinearGradient(colors: [Color(0xFFF2FAFF), Color(0xFFB4E1FF), Color(0xFF5FC0FF), Color(0xFF168DFF), Color(0xFF075DC0), Color(0xFFFF7A1A)]),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text('强', style: TextStyle(fontSize: 9.5, color: AppColors.muted)),
              const SizedBox(width: 10),
              Text('-72 dB → 峰值', style: TextStyle(fontSize: 9.5, color: AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 参数对比表
  // ---------------------------------------------------------------------------
  Widget _buildMetricsTable(List<LabAnalysis> analyses) {
    final first = analyses.first;
    final groups = first.groups;
    final visibleGroups = _showAllGroups ? groups : groups.take(4).toList();
    final colW = analyses.length <= 2 ? 104.0 : 92.0;
    const labelW = 152.0;
    final tableWidth = labelW + colW * analyses.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: '参数对比表',
          subtitle: '共 ${first.metrics.length} 项参数；点击任意一行查看用途、算法口径与参考范围',
          padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
          trailing: Pill(text: '${analyses.length} 文件', fontSize: 10),
        ),
        AppCard(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: SizedBox(
                  width: math.max(tableWidth, 320),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 表头
                      Container(
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.blue700,
                          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: labelW,
                              child: Padding(
                                padding: EdgeInsets.only(left: 14),
                                child: Text('参数（单位）', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.white)),
                              ),
                            ),
                            ...List<Widget>.generate(analyses.length, (i) {
                              return SizedBox(
                                width: colW,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(width: 8, height: 8, decoration: BoxDecoration(color: AppColors.white, shape: BoxShape.circle)),
                                      const SizedBox(height: 2),
                                      Text(analyses[i].fileName, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 9.2, fontWeight: FontWeight.w600, color: AppColors.white)),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      ...visibleGroups.expand((g) {
                        final metrics = first.metrics.where((m) => m.group == g).toList();
                        return <Widget>[
                          Container(
                            height: 32,
                            color: AppColors.sky100,
                            padding: const EdgeInsets.only(left: 14),
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                Icon(Icons.folder_copy_rounded, size: 13, color: AppColors.blue700),
                                const SizedBox(width: 6),
                                Text(g, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: AppColors.blue800)),
                                const SizedBox(width: 6),
                                Text('${metrics.length} 项', style: TextStyle(fontSize: 9.6, color: AppColors.muted)),
                              ],
                            ),
                          ),
                          ...metrics.map((m) => _metricRow(m, analyses, labelW, colW)),
                        ];
                      }),
                    ],
                  ),
                ),
              ),
              if (groups.length > 4)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: GestureDetector(
                    onTap: () => setState(() => _showAllGroups = !_showAllGroups),
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(_showAllGroups ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: AppColors.blue700),
                          const SizedBox(width: 5),
                          Text(
                            _showAllGroups ? '收起部分模块' : '展开全部 ${groups.length} 个模块（${first.metrics.length} 项参数）',
                            style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: AppColors.blue800),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.touch_app_rounded, size: 13, color: AppColors.blue600),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '横向滑动可查看更多文件列；点击参数行弹出备注（用途 / 口径 / 参考范围）。表格中单位已从数值中省略以免重复。',
                        style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _metricRow(LabMetric m, List<LabAnalysis> analyses, double labelW, double colW) {
    final unit = m.unit.trim().isEmpty ? '' : ' (${m.unit})';
    return InkWell(
      onTap: () => _showMetricDetail(m, analyses),
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.line, width: 0.7)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: labelW,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${m.label}$unit', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                    if (m.range.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(m.range, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 8.8, color: AppColors.muted, height: 1.3)),
                    ],
                  ],
                ),
              ),
            ),
            ...List<Widget>.generate(analyses.length, (i) {
              var val = analyses[i].display(m.key);
              if (m.unit.isNotEmpty && val.endsWith(' ${m.unit}')) {
                val = val.substring(0, val.length - m.unit.length - 1);
              }
              return SizedBox(
                width: colW,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        val,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w700,
                          color: i == 0 ? AppColors.ink : labColor(i),
                          height: 1.25,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Icon(Icons.info_outline_rounded, size: 11, color: AppColors.mutedLight),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _showMetricDetail(LabMetric m, List<LabAnalysis> analyses) {
    final unit = m.unit.trim().isEmpty ? '' : '（${m.unit}）';
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.ink.withValues(alpha: 0.34),
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + MediaQuery.paddingOf(ctx).bottom),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x262C9DFF), blurRadius: 30, offset: Offset(0, -8))],
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.78),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100)))),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.group, style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: AppColors.blue700, letterSpacing: 0.2)),
                          const SizedBox(height: 4),
                          Text('${m.label}$unit', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                        ],
                      ),
                    ),
                    IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: Icon(Icons.close_rounded, color: AppColors.muted), tooltip: '关闭'),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
                  child: Column(
                    children: List<Widget>.generate(analyses.length, (i) {
                      final a = analyses[i];
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(border: i == analyses.length - 1 ? null : Border(bottom: BorderSide(color: AppColors.line, width: 0.7))),
                        child: Row(
                          children: [
                            Container(width: 8, height: 8, decoration: BoxDecoration(color: labColor(i), shape: BoxShape.circle)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(a.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: AppColors.ink))),
                            Text(a.display(m.key), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: labColor(i), fontFeatures: const [FontFeature.tabularFigures()])),
                          ],
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 14),
                _detailBlock('它是用来做什么的 / 算法口径', m.note, icon: Icons.help_outline_rounded, bg: AppColors.white, border: AppColors.line),
                const SizedBox(height: 10),
                _detailBlock('标准值 / 参考范围', m.range.isEmpty ? '暂无通用参考范围，建议同一批素材内部横向比较。' : m.range, icon: Icons.straighten_rounded, bg: AppColors.sky50, border: AppColors.sky150),
                const SizedBox(height: 10),
                Text(
                  '提示：参考范围因语言、内容、设备、录音距离和表演方式差异很大；F0 中位高于约 230 Hz 时 F2/F3/F4 与 VTL 的可靠性下降。所有数值为信号处理近似估计，不能替代临床嗓音评估或认证声学计量。',
                  style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailBlock(String title, String body, {required IconData icon, required Color bg, required Color border}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16), border: Border.all(color: border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: AppColors.blue700),
              const SizedBox(width: 6),
              Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ],
          ),
          const SizedBox(height: 6),
          Text(body, style: TextStyle(fontSize: 11.6, color: AppColors.inkSoft, height: 1.55)),
        ],
      ),
    );
  }

  Widget _buildFooterNote() {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_rounded, size: 15, color: AppColors.blue700),
              SizedBox(width: 6),
              Text('口径与边界', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ],
          ),
          SizedBox(height: 6),
          Text(
            '· 分析统一以 10 ms 帧移短时处理，重采样/下混为单声道分析流；不改变原始文件。\n'
            '· 有损格式（MP3 / AAC / OGG）会带入编码器影响，高频与噪声类指标请只做同格式对比。\n'
            '· 评分是启发式打分，用于同一批录音相对比较；亮度评分不是“越高越好”。\n'
            '· F0 中位数高于约 230 Hz 时，F2/F3/F4 与声道长度 VTL 仅供参考；共振峰为 LPC 包络估计。\n'
            '· 本工具不是医疗器械或认证声学计量软件，不用于临床诊断。',
            style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.65),
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 图表绘制
// ===========================================================================
class _LtasPainter extends CustomPainter {
  final List<LabAnalysis> analyses;
  _LtasPainter(this.analyses);

  @override
  void paint(Canvas canvas, Size size) {
    final left = 30.0;
    final right = size.width - 6.0;
    final top = 6.0;
    final bottom = size.height - 20.0;
    final grid = Paint()..color = AppColors.line..strokeWidth = 0.7;
    final axis = Paint()
      ..color = AppColors.lineStrong
      ..strokeWidth = 0.9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(left, top, right, bottom), const Radius.circular(6)),
      Paint()..color = AppColors.white,
    );

    double fx(double f) {
      final logMin = math.log(40.0) / math.ln10;
      final logRange = (math.log(16000.0) - math.log(40.0)) / math.ln10;
      final v = (math.log(f.clamp(40.0, 16000.0)) / math.ln10 - logMin) / logRange;
      return left + v * (right - left);
    }

    double fy(double db) {
      final v = ((db.clamp(-60.0, 5.0) + 60.0) / 65.0);
      return bottom - v * (bottom - top);
    }

    for (final db in const [-60, -45, -30, -15, 0]) {
      final y = fy(db.toDouble());
      canvas.drawLine(Offset(left, y), Offset(right, y), grid);
      _paintText(canvas, '$db', Offset(left - 4, y), size: 7.5, color: AppColors.muted, align: TextAlign.right, centerY: true);
    }
    for (final f in const [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0, 16000.0]) {
      final x = fx(f);
      canvas.drawLine(Offset(x, top), Offset(x, bottom), grid);
      final label = f >= 1000 ? '${(f / 1000).round()}k' : f.round().toString();
      _paintText(canvas, label, Offset(x, bottom + 3), size: 7.2, color: AppColors.muted, align: TextAlign.center);
    }
    canvas.drawLine(Offset(left, top), Offset(left, bottom), axis);
    canvas.drawLine(Offset(left, bottom), Offset(right, bottom), axis);
    _paintText(canvas, 'dB', Offset(2, top), size: 7.2, color: AppColors.muted);
    _paintText(canvas, 'Hz', Offset(right - 14, bottom + 3), size: 7.2, color: AppColors.muted);

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(left, top, right, bottom));
    for (var idx = 0; idx < analyses.length; idx++) {
      final a = analyses[idx];
      if (a.ltasHz.length < 2 || a.ltasDb.length < 2) continue;
      final n = math.min(a.ltasHz.length, a.ltasDb.length);
      final path = Path();
      var started = false;
      for (var k = 0; k < n; k++) {
        final hz = a.ltasHz[k];
        final db = a.ltasDb[k];
        if (hz <= 0) continue;
        final p = Offset(fx(hz), fy(db));
        if (!started) {
          path.moveTo(p.dx, p.dy);
          started = true;
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      final paint = Paint()
        ..color = labColor(idx)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LtasPainter oldDelegate) => oldDelegate.analyses != analyses;
}

class _BandsPainter extends CustomPainter {
  final List<LabAnalysis> analyses;
  _BandsPainter(this.analyses);

  static const _keys = <String>['100_300', '300_1k', '1_2k', '2_4k', '4_8k', '8_16k'];
  static const _labels = <String>['100–300', '300–1k', '1–2k', '2–4k', '4–8k', '8–16k'];

  @override
  void paint(Canvas canvas, Size size) {
    final left = 34.0;
    final right = size.width - 6.0;
    final top = 12.0;
    final bottom = size.height - 22.0;
    final grid = Paint()..color = AppColors.line..strokeWidth = 0.7;
    final axis = Paint()
      ..color = AppColors.lineStrong
      ..strokeWidth = 0.9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(left, top, right, bottom), const Radius.circular(6)),
      Paint()..color = AppColors.white,
    );

    var maxVal = 5.0;
    for (final a in analyses) {
      for (final k in _keys) {
        final v = a.bands[k] ?? 0;
        if (v > maxVal) maxVal = v;
      }
    }
    maxVal = (maxVal / 5.0).ceil() * 5.0;
    const steps = 4;
    for (var s = 0; s <= steps; s++) {
      final v = maxVal * s / steps;
      final y = bottom - (v / maxVal) * (bottom - top);
      canvas.drawLine(Offset(left, y), Offset(right, y), grid);
      final label = v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);
      _paintText(canvas, '$label%', Offset(left - 4, y), size: 7.5, color: AppColors.muted, align: TextAlign.right, centerY: true);
    }
    final bandW = (right - left) / _keys.length;
    final n = math.max(1, analyses.length);
    final barW = math.min(14.0, bandW * 0.74 / n);
    for (var bi = 0; bi < _keys.length; bi++) {
      final cx = left + bandW * (bi + 0.5);
      final totalW = barW * n;
      for (var fi = 0; fi < analyses.length; fi++) {
        final v = analyses[fi].bands[_keys[bi]] ?? 0;
        final h = (v / maxVal * (bottom - top)).clamp(0.0, bottom - top);
        final bx = cx - totalW / 2 + fi * barW + 0.6;
        final rect = RRect.fromRectAndRadius(Rect.fromLTRB(bx, bottom - h, bx + barW - 1.2, bottom), const Radius.circular(1.8));
        canvas.drawRRect(rect, Paint()..color = labColor(fi));
        if (v >= maxVal * 0.05 || analyses.length <= 3) {
          _paintText(canvas, v.toStringAsFixed(1), Offset(bx + (barW - 1.2) / 2, bottom - h - 2), size: 6.6, color: AppColors.inkSoft, align: TextAlign.center, baselineAbove: true);
        }
      }
      _paintText(canvas, _labels[bi], Offset(cx, bottom + 4), size: 7.4, color: AppColors.inkSoft, align: TextAlign.center);
    }
    canvas.drawLine(Offset(left, top), Offset(left, bottom), axis);
    canvas.drawLine(Offset(left, bottom), Offset(right, bottom), axis);
  }

  @override
  bool shouldRepaint(covariant _BandsPainter oldDelegate) => oldDelegate.analyses != analyses;
}

class _RadarPainter extends CustomPainter {
  final List<LabAnalysis> analyses;
  final List<List<String>> axes;
  _RadarPainter(this.analyses, this.axes);

  double? _score(LabScores s, String key) {
    switch (key) {
      case 'stability':
        return s.stability;
      case 'closure':
        return s.closure;
      case 'brightness':
        return s.brightness;
      case 'resonance':
        return s.resonance;
      case 'recording':
        return s.recording;
      case 'overall':
        return s.overall;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 2;
    final radius = math.min(size.width, size.height) / 2 - 34;
    final n = axes.length;
    Offset point(int i, double ratio) {
      final ang = -math.pi / 2 + 2 * math.pi * i / n;
      return Offset(cx + radius * ratio * math.cos(ang), cy + radius * ratio * math.sin(ang));
    }

    final grid = Paint()
      ..color = AppColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final axis = Paint()
      ..color = AppColors.lineStrong
      ..strokeWidth = 0.8;
    for (var ring = 1; ring <= 5; ring++) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final p = point(i, ring / 5);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(path, grid);
    }
    for (var i = 0; i < n; i++) {
      final p = point(i, 1);
      canvas.drawLine(Offset(cx, cy), p, axis);
      final lp = point(i, 1.22);
      final align = lp.dx > cx + 4
          ? TextAlign.left
          : lp.dx < cx - 4
              ? TextAlign.right
              : TextAlign.center;
      _paintText(canvas, axes[i][0], Offset(lp.dx, lp.dy), size: 8.8, color: AppColors.inkSoft, align: align, centerY: true, bold: true);
    }
    _paintText(canvas, '100', Offset(cx + 4, cy - radius), size: 7.2, color: AppColors.muted, centerY: true);
    _paintText(canvas, '50', Offset(cx + 4, cy - radius / 2), size: 7.2, color: AppColors.muted, centerY: true);

    for (var fi = 0; fi < analyses.length; fi++) {
      final s = analyses[fi].scores;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final v = (_score(s, axes[i][1]) ?? 0.0).clamp(0.0, 100.0) / 100.0;
        final p = point(i, v);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      final color = labColor(fi);
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.12));
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeJoin = StrokeJoin.round,
      );
      for (var i = 0; i < n; i++) {
        final v = (_score(s, axes[i][1]) ?? 0.0).clamp(0.0, 100.0) / 100.0;
        canvas.drawCircle(point(i, v), 2.6, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter oldDelegate) => oldDelegate.analyses != analyses;
}

class _F0Painter extends CustomPainter {
  final List<LabAnalysis> analyses;
  _F0Painter(this.analyses);

  @override
  void paint(Canvas canvas, Size size) {
    const labelW = 108.0;
    final left = labelW;
    final right = size.width - 8.0;
    final top = 22.0;
    final rowH = 30.0;
    final bottom = top + analyses.length * rowH;
    final grid = Paint()..color = AppColors.line..strokeWidth = 0.7;
    final axis = Paint()
      ..color = AppColors.lineStrong
      ..strokeWidth = 0.9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(left, 12, right, bottom + 4), const Radius.circular(6)),
      Paint()..color = AppColors.white,
    );

    double fx(double f) {
      final logMin = math.log(50.0) / math.ln10;
      final logRange = (math.log(600.0) - math.log(50.0)) / math.ln10;
      final v = (math.log(f.clamp(50.0, 600.0)) / math.ln10 - logMin) / logRange;
      return left + v * (right - left);
    }

    for (final f in const [50.0, 75.0, 100.0, 150.0, 200.0, 300.0, 400.0, 500.0, 600.0]) {
      final x = fx(f);
      canvas.drawLine(Offset(x, 12), Offset(x, bottom + 4), grid);
      _paintText(canvas, f.round().toString(), Offset(x, 4), size: 7.2, color: AppColors.muted, align: TextAlign.center);
    }
    _paintText(canvas, 'Hz', Offset(right - 12, bottom + 7), size: 7.2, color: AppColors.muted);
    canvas.drawLine(Offset(left, 12), Offset(left, bottom + 4), axis);
    canvas.drawLine(Offset(left, bottom + 4), Offset(right, bottom + 4), axis);

    for (var i = 0; i < analyses.length; i++) {
      final a = analyses[i];
      final midY = top + i * rowH + rowH / 2;
      _paintText(canvas, a.fileName, Offset(0, midY), size: 8.9, color: AppColors.inkSoft, centerY: true, maxWidth: labelW - 10, bold: true);
      final p5 = a.value('f0P5');
      final p95 = a.value('f0P95');
      final median = a.value('f0Median');
      final fMin = a.value('f0Min');
      final fMax = a.value('f0Max');
      if (p5 == null || p95 == null || median == null) {
        _paintText(canvas, '浊音帧不足，未检测到稳定音高', Offset(left + 8, midY), size: 8.6, color: AppColors.muted, centerY: true);
        continue;
      }
      if (fMin != null && fMax != null) {
        canvas.drawLine(
          Offset(fx(fMin), midY),
          Offset(fx(fMax), midY),
          Paint()
            ..color = const Color(0xFFA5BED4)
            ..strokeWidth = 1.2,
        );
      }
      canvas.drawLine(
        Offset(fx(p5), midY),
        Offset(fx(p95), midY),
        Paint()
          ..color = labColor(i)
          ..strokeWidth = 7
          ..strokeCap = StrokeCap.round,
      );
      final mx = fx(median);
      canvas.drawCircle(Offset(mx, midY), 4.2, Paint()..color = AppColors.white);
      canvas.drawCircle(
        Offset(mx, midY),
        4.2,
        Paint()
          ..color = labColor(i)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      final label = '${median.toStringAsFixed(0)} Hz';
      final putLeft = mx > right - 38;
      _paintText(
        canvas,
        label,
        Offset(putLeft ? mx - 7 : mx + 7, midY - 8),
        size: 7.6,
        color: labColor(i),
        align: putLeft ? TextAlign.right : TextAlign.left,
        bold: true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _F0Painter oldDelegate) => oldDelegate.analyses != analyses;
}

class _SpectrogramPainter extends CustomPainter {
  final LabAnalysis analysis;
  final int colorIndex;
  _SpectrogramPainter(this.analysis, this.colorIndex);

  Color _heat(double v) {
    final t = v.clamp(0.0, 1.0);
    const stops = <double>[0.0, 0.28, 0.52, 0.74, 0.9, 1.0];
    const colors = <Color>[
      Color(0xFFF2FAFF),
      Color(0xFFB4E1FF),
      Color(0xFF5FC0FF),
      Color(0xFF168DFF),
      Color(0xFF075DC0),
      Color(0xFFFF7A1A),
    ];
    for (var i = 0; i < stops.length - 1; i++) {
      if (t <= stops[i + 1]) {
        final f = ((t - stops[i]) / (stops[i + 1] - stops[i])).clamp(0.0, 1.0);
        return Color.lerp(colors[i], colors[i + 1], f)!;
      }
    }
    return colors.last;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const left = 38.0;
    const rightPad = 6.0;
    const top = 4.0;
    const bottomPad = 20.0;
    final w = size.width - left - rightPad;
    final h = size.height - top - bottomPad;
    final cols = analysis.spectrogramCols;
    final rows = analysis.spectrogramRows;
    if (cols.isEmpty || rows <= 0) return;
    final cellW = w / cols.length;
    final cellH = h / rows;
    for (var c = 0; c < cols.length; c++) {
      final col = cols[c];
      for (var r = 0; r < rows && r < col.length; r++) {
        final v = col[r];
        final x = left + c * cellW;
        // r=0 为低频，画在底部
        final y = top + h - (r + 1) * cellH;
        canvas.drawRect(
          Rect.fromLTWH(x, y, cellW + 0.4, cellH + 0.4),
          Paint()..color = _heat(v),
        );
      }
    }
    // 坐标轴
    final frame = Paint()
      ..color = AppColors.lineStrong
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRect(Rect.fromLTWH(left, top, w, h), frame);
    final fHigh = math.min(16000.0, analysis.sampleRate / 2 * 0.98);
    double fy(double f) {
      final logMin = math.log(40.0) / math.ln10;
      final logMax = math.log(math.max(80.0, fHigh)) / math.ln10;
      final v = (math.log(f.clamp(40.0, math.max(80.0, fHigh))) / math.ln10 - logMin) / (logMax - logMin);
      return top + h - v * h;
    }

    for (final f in const [100.0, 300.0, 1000.0, 3000.0, 8000.0, 16000.0]) {
      if (f > fHigh * 1.01) continue;
      final y = fy(f);
      final gridLinePaint = Paint()
        ..color = AppColors.white.withValues(alpha: 0.25)
        ..strokeWidth = 0.6;
      canvas.drawLine(Offset(left, y), Offset(left + w, y), gridLinePaint);
      final label = f >= 1000 ? '${(f / 1000).round()}k' : f.round().toString();
      _paintText(canvas, label, Offset(left - 5, y), size: 7.2, color: AppColors.muted, align: TextAlign.right, centerY: true);
    }
    final dur = analysis.durationSec;
    const ticks = 4;
    for (var i = 0; i <= ticks; i++) {
      final t = dur * i / ticks;
      final x = left + w * i / ticks;
      final tickPaint = Paint()
        ..color = AppColors.white.withValues(alpha: 0.2)
        ..strokeWidth = 0.6;
      canvas.drawLine(Offset(x, top), Offset(x, top + h), tickPaint);
      final label = dur >= 60 ? '${(t / 60).toStringAsFixed(t == 0 ? 0 : 1)}m' : '${t.toStringAsFixed(t == 0 ? 0 : 1)}s';
      _paintText(canvas, label, Offset(x, top + h + 4), size: 7.2, color: AppColors.muted, align: TextAlign.center);
    }
    _paintText(canvas, 'Hz', Offset(2, top), size: 7.2, color: AppColors.muted);
  }

  @override
  bool shouldRepaint(covariant _SpectrogramPainter oldDelegate) =>
      oldDelegate.analysis != analysis || oldDelegate.colorIndex != colorIndex;
}

class _SeriesSpec {
  final String title;
  final String unit;
  final List<double> t;
  final List<double> v;
  final Color color;
  final String desc;
  final bool skipZero;
  const _SeriesSpec(this.title, this.unit, this.t, this.v, this.color, this.desc, {this.skipZero = false});

  // 数据序列直接引用 LabAnalysis 内的同一 List，用 identical 比较避免每次 build 新建 spec 导致全图重绘。
  @override
  bool operator ==(Object other) =>
      other is _SeriesSpec &&
      other.title == title &&
      other.unit == unit &&
      other.color == color &&
      other.desc == desc &&
      other.skipZero == skipZero &&
      identical(other.t, t) &&
      identical(other.v, v);

  @override
  int get hashCode => Object.hash(title, unit, color, desc, skipZero, identityHashCode(t), identityHashCode(v));
}

class _SeriesChart extends StatefulWidget {
  final _SeriesSpec spec;
  const _SeriesChart({required this.spec});

  @override
  State<_SeriesChart> createState() => _SeriesChartState();
}

class _SeriesChartState extends State<_SeriesChart> {
  late String _stat;
  late _TimeSeriesPainter _painter;

  @override
  void initState() {
    super.initState();
    _painter = _TimeSeriesPainter(widget.spec);
    _stat = _computeStat(widget.spec);
  }

  @override
  void didUpdateWidget(covariant _SeriesChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _painter = _TimeSeriesPainter(widget.spec);
      _stat = _computeStat(widget.spec);
    }
  }

  static String _computeStat(_SeriesSpec spec) {
    final valid = <double>[];
    for (final x in spec.v) {
      if (!x.isFinite) continue;
      if (spec.skipZero && x <= 0) continue;
      valid.add(x);
    }
    if (valid.isEmpty) return '未检出有效数据';
    valid.sort();
    final med = valid[valid.length ~/ 2];
    String fmt(double x) => spec.unit == 'Hz' ? x.round().toString() : x.toStringAsFixed(1);
    return '中位 ${fmt(med)} ${spec.unit} · 范围 ${fmt(valid.first)}–${fmt(valid.last)}';
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 4, height: 14, decoration: BoxDecoration(color: spec.color, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 6),
              Expanded(child: Text(spec.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink))),
              const SizedBox(width: 6),
              Text(_stat, style: TextStyle(fontSize: 9.4, color: AppColors.muted, fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text(spec.desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.3, color: AppColors.muted)),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 96,
            width: double.infinity,
            child: RepaintBoundary(child: CustomPaint(painter: _painter)),
          ),
        ],
      ),
    );
  }
}

class _TimeSeriesPainter extends CustomPainter {
  final _SeriesSpec spec;
  _TimeSeriesPainter(this.spec);

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = AppColors.white;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)), bg);
    const left = 36.0, right = 8.0, top = 8.0, bottom = 16.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    if (w <= 10 || h <= 10) return;

    final pts = <int>[];
    var mn = double.infinity;
    var mx = -double.infinity;
    for (var i = 0; i < spec.v.length; i++) {
      final y = spec.v[i];
      if (!y.isFinite) continue;
      if (spec.skipZero && y <= 0) continue;
      pts.add(i);
      if (y < mn) mn = y;
      if (y > mx) mx = y;
    }
    final grid = Paint()
      ..color = AppColors.line
      ..strokeWidth = 0.7;
    for (var g = 0; g <= 3; g++) {
      final y = top + h * g / 3;
      canvas.drawLine(Offset(left, y), Offset(left + w, y), grid);
    }
    if (pts.isEmpty) {
      _paintText(canvas, '未检出有效数据', Offset(left + w / 2, top + h / 2), size: 9.6, color: AppColors.muted, align: TextAlign.center, centerY: true);
      return;
    }
    if (mx - mn < 1e-6) { mx += 1; mn -= 1; }
    final pad = (mx - mn) * 0.08;
    mn -= pad;
    mx += pad;
    final maxT = spec.t.isNotEmpty ? spec.t.last : 1.0;
    final safeMaxT = maxT > 0 ? maxT : 1.0;

    String yLabel(double v) {
      if (spec.unit == 'Hz') return v.round().toString();
      return v.toStringAsFixed(v.abs() >= 100 ? 0 : 1);
    }

    for (var g = 0; g <= 3; g++) {
      final val = mx - (mx - mn) * g / 3;
      final y = top + h * g / 3;
      _paintText(canvas, yLabel(val), Offset(left - 4, y), size: 7.6, color: AppColors.muted, align: TextAlign.right, centerY: true);
    }
    _paintText(canvas, spec.unit, Offset(2, top - 1), size: 7.2, color: AppColors.muted);
    if (mn < 0 && mx > 0) {
      final zy = top + h * (mx / (mx - mn));
      final zero = Paint()
        ..color = AppColors.mutedLight.withValues(alpha: 0.6)
        ..strokeWidth = 0.8;
      canvas.drawLine(Offset(left, zy), Offset(left + w, zy), zero);
    }
    for (var g = 0; g <= 2; g++) {
      final t = safeMaxT * g / 2;
      final x = left + w * g / 2;
      final label = safeMaxT >= 60 ? '${(t / 60).toStringAsFixed(g == 0 ? 0 : 1)}m' : '${t.toStringAsFixed(g == 0 ? 0 : 1)}s';
      _paintText(canvas, label, Offset(x, top + h + 3), size: 7.4, color: AppColors.muted, align: g == 0 ? TextAlign.left : (g == 2 ? TextAlign.right : TextAlign.center));
    }

    Offset point(int i) {
      final y = spec.v[i];
      final t = i < spec.t.length ? spec.t[i] : i.toDouble();
      final x = left + w * (t / safeMaxT).clamp(0.0, 1.0);
      final yy = top + h * (1 - ((y - mn) / (mx - mn)).clamp(0.0, 1.0));
      return Offset(x, yy);
    }

    final line = Paint()
      ..color = spec.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    var prevIdx = -2;
    final path = Path();
    final runs = <List<Offset>>[];
    var current = <Offset>[];
    for (final idx in pts) {
      if (prevIdx < 0 || idx - prevIdx > 2) {
        if (current.isNotEmpty) runs.add(current);
        current = <Offset>[];
      }
      final o = point(idx);
      current.add(o);
      prevIdx = idx;
    }
    if (current.isNotEmpty) runs.add(current);
    final dot = Paint()..color = spec.color;
    for (final run in runs) {
      if (run.length == 1) {
        canvas.drawCircle(run.first, 2.0, dot);
        continue;
      }
      path.reset();
      path.moveTo(run.first.dx, run.first.dy);
      for (var i = 1; i < run.length; i++) {
        path.lineTo(run[i].dx, run[i].dy);
      }
      canvas.drawPath(path, line);
      if (run.length <= 36) {
        for (final o in run) {
          canvas.drawCircle(o, 1.8, dot);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TimeSeriesPainter oldDelegate) => oldDelegate.spec != spec;
}

class _WaveformPainter extends CustomPainter {
  final LabAnalysis analysis;
  final Color color;
  _WaveformPainter(this.analysis, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = AppColors.sky50;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)), bg);
    const left = 10.0, right = 8.0, top = 20.0, bottom = 20.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    if (w <= 4 || h <= 4) return;
    final mid = top + h / 2;
    final midPaint = Paint()
      ..color = AppColors.line
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(left, mid), Offset(left + w, mid), midPaint);
    final data = analysis.waveform;
    final n = data.length;
    if (n == 0) return;
    var peak = 0.0;
    for (final v in data) {
      if (v > peak) peak = v;
    }
    final norm = peak > 1e-9 ? peak : 1.0;
    final bar = Paint()
      ..color = color
      ..strokeWidth = math.max(1.0, w / n * 0.55)
      ..strokeCap = StrokeCap.round;
    final soft = Paint()..color = color.withValues(alpha: 0.24);
    for (var i = 0; i < n; i++) {
      final v = (data[i] / norm).clamp(0.0, 1.0);
      final x = left + w * (i + 0.5) / n;
      final half = v * h / 2;
      if (half >= 0.5) {
        canvas.drawLine(Offset(x, mid - half), Offset(x, mid + half), bar);
        canvas.drawLine(Offset(x, mid - half * 0.45), Offset(x, mid + half * 0.45), soft);
      } else {
        canvas.drawLine(Offset(x, mid), Offset(x, mid + 0.8), soft);
      }
    }
    final dur = analysis.durationSec;
    String fmt(double s) => s >= 60 ? '${(s / 60).toStringAsFixed(1)}m' : '${s.toStringAsFixed(s < 10 ? 2 : 1)}s';
    _paintText(canvas, '0s', Offset(left, top + h + 5), size: 8, color: AppColors.muted);
    _paintText(canvas, fmt(dur / 2), Offset(left + w / 2, top + h + 5), size: 8, color: AppColors.muted, align: TextAlign.center);
    _paintText(canvas, fmt(dur), Offset(left + w, top + h + 5), size: 8, color: AppColors.muted, align: TextAlign.right);
    _paintText(canvas, '归一化峰值 0–1 · ${data.length} 个时间桶', Offset(left + 2, 5), size: 8.2, color: AppColors.muted);
    _paintText(canvas, '峰值 ${peak.toStringAsFixed(2)}', Offset(left + w - 2, 5), size: 8.2, color: color, align: TextAlign.right, bold: true);
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) => oldDelegate.analysis != analysis || oldDelegate.color != color;
}

class _VoiceTraitTile extends StatelessWidget {
  final String title;
  final String value;
  final String desc;
  final VoidCallback onTap;
  final bool emphasize;
  const _VoiceTraitTile({required this.title, required this.value, required this.desc, required this.onTap, this.emphasize = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: emphasize ? AppColors.sky100 : AppColors.sky50,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: emphasize ? AppColors.sky200 : AppColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text(title, style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w600, color: AppColors.muted, height: 1.2))),
                  Icon(Icons.info_outline_rounded, size: 11, color: AppColors.mutedLight),
                ],
              ),
              const SizedBox(height: 3),
              Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: emphasize ? 14 : 12.2, fontWeight: FontWeight.w800, color: emphasize ? AppColors.blue800 : AppColors.ink, height: 1.25)),
              if (desc.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.2, color: AppColors.muted, height: 1.35)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VoiceProfileCard extends StatelessWidget {
  final LabAnalysis analysis;
  final Color color;
  final bool busy;
  final String gender;
  final ValueChanged<String>? onGender;
  final void Function(String title, String label, String desc) onTrait;
  const _VoiceProfileCard({required this.analysis, required this.color, this.busy = false, this.gender = '', this.onGender, required this.onTrait});

  @override
  Widget build(BuildContext context) {
    final p = analysis.profile!;
    final genderLabel = gender == 'male' ? '男' : gender == 'female' ? '女' : '未选择';
    final tiles = <List<String>>[
      ['性别（人工选填）', genderLabel, p.genderBasis, '性别'],
      ['年龄感粗估', p.ageConfidence == null ? p.ageLabel : '${p.ageRange} · ${p.ageLabel}', p.ageBasis, '年龄感粗估'],
      ['声线类型（音色）', '${p.timbre.label}（仅娱乐参考）', p.timbre.desc, '音色'],
      ['发声腔体', p.cavity.label, p.cavity.desc, '发声腔体'],
      ['发声位置', p.placement.label, p.placement.desc, '发声位置'],
      ['声带厚薄', p.foldThickness.label, p.foldThickness.desc, '声带厚薄'],
      ['粗细（线条感）', p.coarseness.label, p.coarseness.desc, '粗细'],
      ['暗亮', p.brightness.label, p.brightness.desc, '暗亮'],
      ['气声 / 闭合质感', p.breathiness.label, p.breathiness.desc, '气声与闭合质感'],
    ];
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              SizedBox(width: 6),
              Expanded(child: Text(analysis.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink))),
              Pill(text: '仅娱乐参考', fg: AppColors.orangeDeep, bg: AppColors.orangeSoft, fontSize: 9.4),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('性别（人工选填）', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _genderChip('男', 'male', selected: gender == 'male', busy: busy, onTap: onGender),
                    _genderChip('女', 'female', selected: gender == 'female', busy: busy, onTap: onGender),
                    _genderChip('未选', '', selected: gender.isEmpty, busy: busy, onTap: onGender),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            gender.isEmpty ? '未选择性别：暂不估算年龄感与声线类型（其余声学项照常显示）' : '已按人工选填「$genderLabel」作为画像基线；声线类型与年龄以 F0 + 声道长度为主，可随时切换或改回未选',
            style: TextStyle(fontSize: 9.6, color: AppColors.muted, height: 1.4),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.sky50, AppColors.sky100]),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('性别（人工选填）', style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.muted)),
                          const SizedBox(height: 2),
                          Text(genderLabel, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.15)),
                          const SizedBox(height: 2),
                          Text(gender.isEmpty ? '未选择 · 不估算年龄与音色' : '手填 · 仅作为画像估算基线，不做自动性别判断', style: TextStyle(fontSize: 9.1, color: AppColors.muted, height: 1.3)),
                        ],
                      ),
                    ),
                    Container(width: 1, height: 46, margin: const EdgeInsets.symmetric(horizontal: 9), color: AppColors.sky200),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('声学年龄感（粗估·仅娱乐参考）', style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.muted)),
                          const SizedBox(height: 2),
                          Text(p.ageConfidence == null ? '未估算' : p.ageRange, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.2)),
                          const SizedBox(height: 2),
                          Text(p.ageConfidence == null ? '未选择性别 · 不估算' : '${p.ageLabel} · 低参考度（宽年龄段粗估，仅娱乐参考）', style: TextStyle(fontSize: 9.1, color: AppColors.muted, height: 1.3)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(p.summary, style: TextStyle(fontSize: 11.2, color: AppColors.inkSoft, height: 1.55)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (p.radarLabels.length >= 3 && p.radarLabels.length == p.radarValues.length) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Text('六维声音画像（0–100 启发式指数，仅娱乐参考）', style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: AppColors.ink)),
            ),
            const SizedBox(height: 2),
            SizedBox(
              height: 236,
              width: double.infinity,
              child: CustomPaint(painter: _VoiceRadarPainter(labels: p.radarLabels, values: p.radarValues, color: color)),
            ),
            const SizedBox(height: 4),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final tileW = (constraints.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List<Widget>.generate(tiles.length, (i) {
                  final t = tiles[i];
                  final emphasize = i < 2;
                  return SizedBox(
                    width: tileW,
                    child: _VoiceTraitTile(
                      title: t[0],
                      value: t[1],
                      desc: t[2],
                      emphasize: emphasize,
                      onTap: () => onTrait(t[3], t[1], '${t[2]}\n\n${p.disclaimer}'),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 12, color: AppColors.mutedLight),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  p.disclaimer,
                  style: TextStyle(fontSize: 9.3, color: AppColors.muted, height: 1.45),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Widget _genderChip(String label, String value, {required bool selected, required bool busy, required ValueChanged<String>? onTap}) {
  final active = selected;
  final enabled = !busy && onTap != null && !selected;
  return GestureDetector(
    onTap: enabled ? () => onTap(value) : null,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: active ? AppColors.blue600 : AppColors.white,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: active ? AppColors.blue600 : AppColors.line),
        boxShadow: active ? [BoxShadow(color: AppColors.blue600.withValues(alpha: 0.22), blurRadius: 8, offset: const Offset(0, 2))] : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active) Padding(padding: EdgeInsets.only(right: 3), child: Icon(Icons.check_rounded, size: 12, color: AppColors.white)),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? AppColors.white : AppColors.inkSoft)),
        ],
      ),
    ),
  );
}

class _VoiceRadarPainter extends CustomPainter {
  final List<String> labels;
  final List<double> values;
  final Color color;
  _VoiceRadarPainter({required this.labels, required this.values, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.min(labels.length, values.length);
    if (n < 3) return;
    final cx = size.width / 2;
    final cy = size.height / 2 + 2;
    final radius = math.min(size.width / 2 - 52, size.height / 2 - 46);
    Offset axisPoint(int i, double f) {
      final a = -math.pi / 2 + 2 * math.pi * i / n;
      return Offset(cx + math.cos(a) * radius * f, cy + math.sin(a) * radius * f);
    }

    final grid = Paint()
      ..color = AppColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (var ring = 1; ring <= 4; ring++) {
      final f = ring / 4;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final o = axisPoint(i, f);
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      path.close();
      canvas.drawPath(path, grid);
    }
    for (var i = 0; i < n; i++) {
      final o = axisPoint(i, 1);
      canvas.drawLine(Offset(cx, cy), o, grid);
    }

    final poly = <Offset>[];
    for (var i = 0; i < n; i++) {
      final v = (values[i].isFinite ? values[i] : 0.0).clamp(0.0, 100.0) / 100.0;
      poly.add(axisPoint(i, v));
    }
    final fill = Paint()..color = color.withValues(alpha: 0.18);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < n; i++) {
      if (i == 0) {
        path.moveTo(poly[i].dx, poly[i].dy);
      } else {
        path.lineTo(poly[i].dx, poly[i].dy);
      }
    }
    path.close();
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
    final dot = Paint()..color = color;
    for (final o in poly) {
      canvas.drawCircle(o, 3.0, dot);
      canvas.drawCircle(o, 1.2, Paint()..color = AppColors.white);
    }

    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / n;
      final lx = cx + math.cos(a) * (radius + 19);
      final ly = cy + math.sin(a) * (radius + 20);
      _paintText(canvas, labels[i], Offset(lx, ly), size: 10.2, color: AppColors.inkSoft, align: TextAlign.center, centerY: true, bold: true);
      final vx = cx + math.cos(a) * (radius + 33);
      final vy = cy + math.sin(a) * (radius + 32);
      _paintText(canvas, values[i].isFinite ? values[i].toStringAsFixed(0) : '—', Offset(vx, vy), size: 9.2, color: color, align: TextAlign.center, centerY: true, bold: true);
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceRadarPainter oldDelegate) => oldDelegate.labels != labels || oldDelegate.values != values || oldDelegate.color != color;
}

void _paintText(
  Canvas canvas,
  String text,
  Offset anchor, {
  required double size,
  required Color color,
  TextAlign align = TextAlign.left,
  bool centerY = false,
  bool baselineAbove = false,
  bool bold = false,
  double? maxWidth,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        height: 1.15,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
    maxLines: 1,
    ellipsis: '…',
  );
  tp.layout(maxWidth: maxWidth ?? 200);
  var dx = anchor.dx;
  if (align == TextAlign.center) {
    dx = anchor.dx - tp.width / 2;
  } else if (align == TextAlign.right) {
    dx = anchor.dx - tp.width;
  }
  var dy = anchor.dy;
  if (centerY) {
    dy = anchor.dy - tp.height / 2;
  } else if (baselineAbove) {
    dy = anchor.dy - tp.height;
  }
  tp.paint(canvas, Offset(dx, dy));
}

