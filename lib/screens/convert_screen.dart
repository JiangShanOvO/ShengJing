import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../lab_controller.dart';
import '../lab_models.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/convert_spec_sheet.dart';
import '../widgets/library_picker.dart';
import '../widgets/studio_kit.dart';

class ConvertScreen extends StatelessWidget {
  final LabController lab;
  final RecorderController recorder;
  ConvertScreen({super.key, required this.lab, required this.recorder});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: lab,
      builder: (context, _) {
        final mode = lab.convertMode;
        final videoMode = mode == 'video';
        final queue = lab.convertQueue;
        final spec = lab.convertSpec;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 28),
          physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('文件转换', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.15, letterSpacing: 0.2)),
              SizedBox(height: 4),
              Text('视频转音频 · 音频格式转换，支持自定义规格与有损 / 无损 / RAW 格式', style: TextStyle(fontSize: 11.8, color: AppColors.muted, height: 1.35)),
              SizedBox(height: 14),
              _ModeSwitch(
                mode: mode,
                onChanged: (m) {
                  if (lab.convertBusy) return;
                  lab.setConvertMode(m);
                },
              ),
              SizedBox(height: 12),
              _ImportCard(
                videoMode: videoMode,
                busy: lab.convertBusy,
                onImportFiles: () async {
                  final n = await lab.importConvertFiles();
                  if (n > 0 && context.mounted) {
                    _toast(context, '已添加 $n 个${videoMode ? '视频' : '音频'}文件');
                  }
                },
                onImportLibrary: () async {
                  final picked = await showLibraryAudioPicker(
                    context,
                    recorder,
                    title: '从录音库选择要转换的音频',
                    confirmLabel: '添加到转换列表',
                  );
                  if (picked == null || picked.isEmpty) return;
                  final n = lab.addConvertFiles(picked);
                  if (context.mounted) _toast(context, '已从录音库添加 $n 条音轨');
                },
              ),
              if (lab.convertError != null) ...[
                SizedBox(height: 10),
                NoticeBox(
                  text: lab.convertError!,
                  tone: 'danger',
                  actionText: '关闭',
                  onAction: lab.clearConvertError,
                ),
              ],
              if (lab.lastConvertResult != null && lab.lastConvertResult!.errors.isNotEmpty && !lab.convertBusy) ...[
                SizedBox(height: 10),
                NoticeBox(text: '部分文件未能转换：${lab.lastConvertResult!.errors.join('；')}', tone: 'warn', dense: true),
              ],
              SectionHeader(
                title: '待转换列表',
                subtitle: queue.isEmpty ? '还没有添加文件' : '共 ${queue.length} 个文件，按添加顺序转换；可单独重命名输出文件的名称前缀',
                padding: EdgeInsets.fromLTRB(2, 18, 2, 10),
                trailing: queue.isEmpty || lab.convertBusy ? null : SoftButton(label: '清空', icon: Icons.delete_sweep_rounded, dense: true, onTap: lab.clearConvertQueue),
              ),
              if (queue.isEmpty)
                AppCard(
                  padding: EdgeInsets.all(18),
                  child: Column(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(18)),
                        child: Icon(videoMode ? Icons.video_library_outlined : Icons.audio_file_outlined, size: 27, color: AppColors.blue600),
                      ),
                      SizedBox(height: 10),
                      Text(videoMode ? '导入一段或多段视频' : '导入音频文件，或从录音库选择', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      SizedBox(height: 4),
                      Text(
                        videoMode ? '自动提取视频中的第一条音轨并转换为所选音频格式；源视频保持不变。' : '支持 WAV / FLAC / MP3 / M4A / AAC / OGG / OPUS 等常见格式；原始文件保持不变。',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.3, color: AppColors.muted, height: 1.45),
                      ),
                    ],
                  ),
                )
              else
                ...List<Widget>.generate(queue.length, (i) {
                  final f = queue[i];
                  return _QueueTile(
                    file: f,
                    index: i,
                    onRemove: lab.convertBusy ? null : () => lab.removeConvertItem(i),
                    onRename: lab.convertBusy
                        ? null
                        : () async {
                            final base = f.name.contains('.') ? f.name.substring(0, f.name.lastIndexOf('.')) : f.name;
                            final newName = await showRenameDialog(context, base, title: '重命名待转换文件');
                            if (newName == null || newName.trim().isEmpty) return;
                            lab.renameConvertItem(i, newName);
                            if (context.mounted) _toast(context, '已重命名为「${newName.trim()}」');
                          },
                  );
                }),
              SectionHeader(
                title: '输出规格',
                subtitle: '转换目标格式与参数，可自定义',
                padding: EdgeInsets.fromLTRB(2, 14, 2, 10),
                trailing: SoftButton(
                  label: '自定义',
                  icon: Icons.tune_rounded,
                  dense: true,
                  onTap: lab.convertBusy
                      ? null
                      : () async {
                          final res = await showConvertSpecSheet(context, spec);
                          if (res != null) lab.updateConvertSpec(res);
                        },
                ),
              ),
              AppCard(
                padding: EdgeInsets.fromLTRB(14, 13, 14, 13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(15)),
                          child: Icon(Icons.graphic_eq_rounded, size: 23, color: AppColors.blue700),
                        ),
                        SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(spec.isLossy ? '${spec.containerText} · ${spec.bitrateKbps} kbps' : spec.containerText,
                                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                              SizedBox(height: 3),
                              Text(spec.fullFormat, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3)),
                            ],
                          ),
                        ),
                        Pill(
                          text: spec.isLossy ? '有损压缩' : (spec.container == 'wav' || spec.container == 'flac' ? '无损' : 'RAW 裸流'),
                          bg: spec.isLossy ? AppColors.orangeSoft : AppColors.sky50,
                          fg: spec.isLossy ? AppColors.orangeDeep : AppColors.blue700,
                          border: spec.isLossy ? null : AppColors.sky150,
                        ),
                      ],
                    ),
                    SizedBox(height: 11),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: <_QuickSpec>[
                        _QuickSpec('MP3 320k', 'mp3', 48000, 16, 320, 2),
                        _QuickSpec('AAC 192k', 'm4a', 48000, 16, 192, 2),
                        _QuickSpec('WAV 24-bit', 'wav', 48000, 24, 0, 2),
                        _QuickSpec('FLAC 16-bit', 'flac', 48000, 16, 0, 2),
                        _QuickSpec('手机语音 MP3', 'mp3', 44100, 16, 128, 1),
                      ].map((q) {
                        final active = q.matches(spec);
                        return GestureDetector(
                          onTap: lab.convertBusy
                              ? null
                              : () => lab.updateConvertSpec(RecorderSpec(
                                    id: 'convert_target',
                                    name: q.label,
                                    desc: '',
                                    tag: '',
                                    sampleRate: q.rate,
                                    bitDepth: q.bits,
                                    channels: q.channels,
                                    container: q.container,
                                    bitrateKbps: q.bitrate,
                                    isCustom: true,
                                  )),
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                            decoration: BoxDecoration(
                              color: active ? AppColors.sky100 : AppColors.sky50,
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(color: active ? AppColors.blue600 : AppColors.line),
                            ),
                            child: Text(
                              q.label,
                              style: TextStyle(fontSize: 10.8, fontWeight: active ? FontWeight.w700 : FontWeight.w600, color: active ? AppColors.blue800 : AppColors.inkSoft),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 14, color: AppColors.muted),
                        SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '转换结果保存到：手机「下载」/ 声镜 / 转换 / 新建子文件夹（不覆盖原文件，不重复保存）',
                            style: TextStyle(fontSize: 10.4, color: AppColors.muted, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(height: 14),
              GradientButton(
                label: lab.convertBusy
                    ? '正在转换，请稍候…'
                    : (queue.isEmpty ? '请先添加文件' : '开始转换 ${queue.length} 个文件'),
                icon: lab.convertBusy ? null : Icons.playlist_play_rounded,
                loading: lab.convertBusy,
                onTap: lab.canConvert ? () => _runConvert(context) : null,
              ),
              if (lab.convertBusy) ...[
                SizedBox(height: 10),
                NoticeBox(
                  text: '正在本机解码并重新编码为所选格式。视频越长耗时越久，期间可以切回其他页面，转换会在后台继续完成。',
                  tone: 'info',
                  dense: true,
                ),
              ],
              if (lab.lastConvertResult != null) ...[
                const SizedBox(height: 16),
                _ResultCard(result: lab.lastConvertResult!),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _runConvert(BuildContext context) async {
    await lab.runConvert();
    if (!context.mounted) return;
    final r = lab.lastConvertResult;
    if (r != null && lab.convertError == null) {
      _toast(context, '转换完成：${r.count} 个文件已保存到手机下载目录');
    }
  }
}

void _toast(BuildContext context, String msg) {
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

class _ModeSwitch extends StatelessWidget {
  final String mode;
  final ValueChanged<String> onChanged;
  const _ModeSwitch({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line), boxShadow: AppShadows.soft),
      child: Row(
        children: [
          Expanded(child: _tab('video', '视频转音频', Icons.movie_filter_rounded, '2.1')),
          const SizedBox(width: 4),
          Expanded(child: _tab('audio', '音频格式转换', Icons.sync_alt_rounded, '2.2')),
        ],
      ),
    );
  }

  Widget _tab(String key, String label, IconData icon, String tag) {
    final selected = mode == key;
    return GestureDetector(
      onTap: () => onChanged(key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        height: 43,
        decoration: BoxDecoration(
          color: selected ? AppColors.sky100 : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: selected ? Border.all(color: AppColors.sky200) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: selected ? AppColors.blue700 : AppColors.muted),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12.6, fontWeight: selected ? FontWeight.w700 : FontWeight.w600, color: selected ? AppColors.blue800 : AppColors.muted)),
            const SizedBox(width: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(color: selected ? AppColors.white : AppColors.sky50, borderRadius: BorderRadius.circular(6)),
              child: Text(tag, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: selected ? AppColors.blue700 : AppColors.mutedLight)),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportCard extends StatelessWidget {
  final bool videoMode;
  final bool busy;
  final VoidCallback onImportFiles;
  final VoidCallback onImportLibrary;
  const _ImportCard({required this.videoMode, required this.busy, required this.onImportFiles, required this.onImportLibrary});

  @override
  Widget build(BuildContext context) {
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
                decoration: BoxDecoration(color: videoMode ? AppColors.orangeSoft : AppColors.sky100, borderRadius: BorderRadius.circular(14)),
                child: Icon(videoMode ? Icons.video_file_rounded : Icons.audio_file_rounded, size: 22, color: videoMode ? AppColors.orangeDeep : AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(videoMode ? '2.1 视频转音频' : '2.2 音频格式转换', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                    const SizedBox(height: 3),
                    Text(
                      videoMode ? '导入 MP4 / MOV / MKV / WebM 等视频，提取音轨导出为音频' : '导入 WAV / FLAC / MP3 / M4A / AAC / OGG 等，或从录音库选一条分轨',
                      style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (videoMode)
            GradientButton(
              label: '导入视频文件',
              icon: Icons.video_library_rounded,
              height: 45,
              fontSize: 13,
              onTap: busy ? null : onImportFiles,
            )
          else
            Row(
              children: [
                Expanded(
                  child: GradientButton(
                    label: '导入音频文件',
                    icon: Icons.file_open_rounded,
                    height: 45,
                    fontSize: 12.6,
                    onTap: busy ? null : onImportFiles,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: GestureDetector(
                    onTap: busy ? null : onImportLibrary,
                    child: Container(
                      height: 45,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(17), border: Border.all(color: AppColors.sky200)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.library_music_rounded, size: 18, color: AppColors.blue700),
                          SizedBox(width: 6),
                          Text('从录音库选择', style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: AppColors.blue800)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_user_rounded, size: 14, color: AppColors.blue600),
              SizedBox(width: 5),
              Expanded(
                child: Text(
                  '全部在本机离线转换，不上传云端；原始视频与录音文件不会被修改或删除。',
                  style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.4),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QueueTile extends StatelessWidget {
  final LabFile file;
  final int index;
  final VoidCallback? onRemove;
  final VoidCallback? onRename;
  const _QueueTile({required this.file, required this.index, this.onRemove, this.onRename});

  @override
  Widget build(BuildContext context) {
    final isVideo = file.isVideo;
    return AppCard(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      radius: 18,
      shadow: false,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: isVideo ? AppColors.orangeSoft : AppColors.sky100, borderRadius: BorderRadius.circular(13)),
            child: isVideo ? Icon(Icons.movie_rounded, size: 20, color: AppColors.orangeDeep) : Text('${index + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.blue700)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                const SizedBox(height: 3),
                Text(
                  '${isVideo ? '视频 → 提取音轨' : file.kindLabel} · ${file.sourceTitle ?? (file.size > 0 ? formatBytes(file.size) : '本地文件')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.4, color: AppColors.muted, height: 1.3),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onRename,
            icon: Icon(Icons.drive_file_rename_outline_rounded, size: 18, color: AppColors.blue700),
            tooltip: '重命名',
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: onRemove,
            icon: Icon(Icons.close_rounded, size: 18, color: AppColors.muted),
            tooltip: '移除',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _QuickSpec {
  final String label;
  final String container;
  final int rate;
  final int bits;
  final int bitrate;
  final int channels;
  const _QuickSpec(this.label, this.container, this.rate, this.bits, this.bitrate, this.channels);

  bool matches(RecorderSpec s) =>
      s.container == container &&
      s.sampleRate == rate &&
      s.bitDepth == bits &&
      s.channels == channels &&
      (!isLossyContainer(container) || s.bitrateKbps == bitrate);
}

class _ResultCard extends StatelessWidget {
  final ConvertResult result;
  const _ResultCard({required this.result});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.sky150),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: AppColors.blue600, shape: BoxShape.circle),
                child: const Icon(Icons.check_rounded, size: 22, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('转换完成 · ${result.count} 个文件', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                    const SizedBox(height: 3),
                    Text('已自动保存到手机「下载」文件夹', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line)),
            child: Text(result.folder, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.blue800, height: 1.35)),
          ),
          const SizedBox(height: 9),
          ...result.files.map((f) => Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    Icon(Icons.audiotrack_rounded, size: 15, color: AppColors.blue600),
                    const SizedBox(width: 6),
                    Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.ink))),
                    Text(formatBytes(f.bytes), style: TextStyle(fontSize: 10, color: AppColors.muted)),
                  ],
                ),
              )),
          if (result.errors.isNotEmpty) ...[
            const SizedBox(height: 4),
            ...result.errors.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('· $e', style: TextStyle(fontSize: 10.5, color: AppColors.warn, height: 1.35)),
                )),
          ],
        ],
      ),
    );
  }
}