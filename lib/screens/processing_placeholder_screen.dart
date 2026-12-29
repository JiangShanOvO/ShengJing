import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets/common.dart';

class ProcessingPlaceholderScreen extends StatelessWidget {
  final bool multi;
  ProcessingPlaceholderScreen({super.key, this.multi = false});

  @override
  Widget build(BuildContext context) {
    final title = multi ? '多轨音频处理' : '音频处理';
    final subtitle = multi ? '在单轨处理能力之上，构建多轨时间线剪辑与混音工作台' : '面向专业创作的单音频剪辑、变调、效果器与导出工作台';
    final items = multi
        ? <_RoadItem>[
            _RoadItem(Icons.view_timeline_rounded, '多轨时间线剪辑', '多轨导入与对齐、选区裁剪 / 切割 / 拼接、轨道拖拽、静音与独奏、整体混音总线'),
            _RoadItem(Icons.touch_app_rounded, '长按单轨单独处理', '长按任意音轨进入该轨的独立处理视图，不改动其他轨道；返回后自动回到多轨工程'),
            _RoadItem(Icons.zoom_in_map_rounded, '轨道栏缩放', '时间线横向缩放与轨道高度调整，精细对齐片段与自动化包络'),
            _RoadItem(Icons.tune_rounded, '效果链与混音', '每轨独立 EQ、压缩、降噪、混响、增益与声像；普通模式预设 + 专业模式参数'),
            _RoadItem(Icons.save_rounded, '工程自动保存', '每次编辑自动保存工程文件，可中断恢复；不覆盖原始音轨'),
            _RoadItem(Icons.multitrack_audio_rounded, '多声道导出', '导出为多声道 WAV / FLAC，或自定义规格与有损格式；同时支持分轨导出'),
          ]
        : <_RoadItem>[
            _RoadItem(Icons.content_cut_rounded, '裁剪、分割与拼接', '精确选区裁剪、分割、删除、复制与拼接；支持淡入淡出与交叉淡化，自动保存工程'),
            _RoadItem(Icons.music_note_rounded, '音高与片段调整', '对音频片段或所选区域做升降调、微调音分与保持时长的变调；支持按半音与音分精细控制'),
            _RoadItem(Icons.open_in_full_rounded, '区域加宽 / 减窄', '对选区做立体声宽度扩展或收窄，也可做时间维度的拉伸与压缩；实时预览'),
            _RoadItem(Icons.graphic_eq_rounded, 'AU 风格波形 + 频谱', '同屏显示波形与频谱图、选区与播放头同步、横向缩放与时间刻度，接近 Audition / Melodyne 的编辑方式'),
            _RoadItem(Icons.tune_rounded, '专业 / 普通模式效果器', 'EQ、压缩、混响、降噪、混声、除背景音；普通模式内置预设，专业模式开放参数并支持保存自定义预设'),
            _RoadItem(Icons.save_rounded, '工程自动保存与自定义导出', '编辑过程自动保存工程文件；导出支持 WAV / FLAC / MP3 / AAC / OGG / RAW 及自定义采样率、位深、码率'),
          ];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 30),
      physics: BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.15, letterSpacing: 0.2)),
          SizedBox(height: 4),
          Text(subtitle, style: TextStyle(fontSize: 11.8, color: AppColors.muted, height: 1.4)),
          SizedBox(height: 14),
          Container(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.white, AppColors.sky50],
              ),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), boxShadow: AppShadows.soft),
                  child: Icon(multi ? Icons.graphic_eq_rounded : Icons.tune_rounded, size: 24, color: AppColors.blue700),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('下一阶段开放', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                          SizedBox(width: 7),
                          Pill(text: '路线预览', bg: AppColors.white, fg: AppColors.blue700, border: AppColors.sky150, fontSize: 9.6),
                        ],
                      ),
                      SizedBox(height: 5),
                      Text(
                        '本版本先交付录音库、首页抽屉导航、音频分析与文件转换；下面列出已纳入计划的专业处理能力，界面与模块结构已按此预留。',
                        style: TextStyle(fontSize: 11.3, color: AppColors.inkSoft, height: 1.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SectionHeader(title: '计划能力', subtitle: '按专业软件工作流拆解，兼顾易上手与深度参数', padding: EdgeInsets.fromLTRB(2, 18, 2, 10)),
          ...List<Widget>.generate(items.length, (i) {
            final it = items[i];
            return AppCard(
              margin: EdgeInsets.only(bottom: 10),
              padding: EdgeInsets.fromLTRB(14, 13, 14, 13),
              radius: 20,
              shadow: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(13)),
                        child: Icon(it.icon, size: 21, color: AppColors.blue700),
                      ),
                      Positioned(
                        right: -4,
                        top: -5,
                        child: Container(
                          width: 17,
                          height: 17,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: AppColors.orange, shape: BoxShape.circle),
                          child: Text('${i + 1}', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(it.title, style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25)),
                        SizedBox(height: 4),
                        Text(it.desc, style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.5)),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          SizedBox(height: 4),
          NoticeBox(
            text: '当前版本号仍为非正式版 0.0.x；待音频处理与多轨处理完成后，会继续发布新的 0.0.x 构建。',
            tone: 'info',
            dense: true,
            icon: Icons.info_outline_rounded,
          ),
        ],
      ),
    );
  }
}

class _RoadItem {
  final IconData icon;
  final String title;
  final String desc;
  const _RoadItem(this.icon, this.title, this.desc);
}