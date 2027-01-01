import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../recording_processing.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 打开录音台实时处理链（全局设置）。
Future<void> openProcessingChain(BuildContext context, RecorderController c) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => ProcessingChainScreen(controller: c),
  ));
}

class ProcessingChainScreen extends StatelessWidget {
  final RecorderController controller;
  final String? slotKey;
  final String trackTitle;

  const ProcessingChainScreen({
    super.key,
    required this.controller,
    this.slotKey,
    this.trackTitle = '',
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final c = controller;
        final cfg = c.processingFor(slotKey);
        final isTrack = slotKey != null;
        return Scaffold(
          backgroundColor: AppColors.canvasMid,
          appBar: AppBar(
            backgroundColor: AppColors.canvasMid,
            elevation: 0,
            scrolledUnderElevation: 0,
            foregroundColor: AppColors.ink,
            title: Text(
              isTrack ? '处理链 · $trackTitle' : '实时处理链',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
            actions: [
              if (isTrack)
                TextButton(
                  onPressed: () {
                    c.clearTrackProcessing(slotKey!);
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('已恢复跟随全局处理链')));
                  },
                  child: const Text('跟随全局'),
                ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
              children: [
                _chainCard(c, cfg),
                const SizedBox(height: 12),
                _masterCard(context, c, cfg),
                const SizedBox(height: 12),
                _envCard(context, c, cfg),
                const SizedBox(height: 14),
                _sectionTitle('模块独立调节', '每个模块可单独旁通；关闭只跳过该模块并保留参数'),
                const SizedBox(height: 8),
                _gainCard(c, cfg),
                const SizedBox(height: 10),
                _denoiseCard(c, cfg),
                const SizedBox(height: 10),
                _eqCard(c, cfg),
                const SizedBox(height: 10),
                _reverbCard(c, cfg),
                const SizedBox(height: 14),
                if (!isTrack) ..._trackSection(context, c),
                const SizedBox(height: 8),
                Text(
                  '说明：处理链按「输入 → 增益 → 降噪 → EQ → 混响 → 监听/输出」固定顺序运行；原声始终完整保存，开启“保存处理版”后才会额外另存最终处理版。蓝牙耳麦监听可能仍听到系统原声，处理版会在录音结束后另存。环境检测只在本机内存中估算，不保存检测音频，结果仅作参考。',
                  style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.5),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _update(RecorderController c, RecordingProcessingConfig cfg) {
    if (slotKey == null) {
      c.setProcessing(cfg);
    } else {
      c.setTrackProcessing(slotKey!, cfg);
    }
  }

  Widget _sectionTitle(String title, String sub) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 2),
        Text(sub, style: TextStyle(fontSize: 11.2, color: AppColors.muted, height: 1.35)),
      ],
    );
  }

  Widget _chainCard(RecorderController c, RecordingProcessingConfig cfg) {
    Widget chip(String label, bool on) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: on ? AppColors.blue600 : AppColors.sky100,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: on ? Colors.white : AppColors.blue700)),
        );
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.account_tree_rounded, size: 17, color: AppColors.blue700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  cfg.effective ? cfg.summaryLine : (cfg.totalEnabled ? '处理链已开启，但所有模块均旁通' : '总开关已关闭：全链旁通'),
                  style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.35),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.start,
            children: [
              chip('输入', true),
              chip('增益', cfg.totalEnabled && cfg.gainEnabled),
              chip('降噪', cfg.totalEnabled && cfg.denoiseEnabled),
              chip('EQ', cfg.totalEnabled && cfg.eqEnabled),
              chip('混响', cfg.totalEnabled && cfg.reverbEnabled),
              chip('监听/输出', true),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Icon(Icons.headphones_rounded, size: 14, color: AppColors.blue600),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${cfg.monitorLabel(c.monitorEnabled)}${c.monitorEnabled ? '' : '（可在录音台“耳返监听”开关中开启）'}',
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _masterCard(BuildContext context, RecorderController c, RecordingProcessingConfig cfg) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      radius: 20,
      shadow: true,
      child: Column(
        children: [
          _switchRow(
            icon: Icons.power_settings_new_rounded,
            title: '处理链总开关',
            subtitle: cfg.totalEnabled ? '已开启：按下方已启用的模块处理，处理顺序固定不可调换' : '已关闭：全链旁通，录音只保存原声（各模块参数仍保留）',
            value: cfg.totalEnabled,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              _update(c, cfg.copyWith(totalEnabled: v));
            },
          ),
          Container(height: 1, color: AppColors.line),
          _switchRow(
            icon: Icons.save_alt_rounded,
            title: '保存处理版',
            subtitle: cfg.saveProcessed
                ? '结束录音后保存两份：原始分轨 + 最终处理版（*_处理版）'
                : '只保存原始分轨；开启后额外另存一份最终处理版',
            value: cfg.saveProcessed,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              _update(c, cfg.copyWith(saveProcessed: v));
            },
          ),
        ],
      ),
    );
  }

  Widget _envCard(BuildContext context, RecorderController c, RecordingProcessingConfig cfg) {
    final devices = c.selectedDevices;
    final hasDevice = devices.isNotEmpty;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
                child: Icon(Icons.earbuds_rounded, size: 17, color: AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('环境检测', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                      hasDevice
                          ? '先测当前选中的「${devices.first.name}」${devices.length > 1 ? ' 等 ${devices.length} 台中的首台' : ''}，再决定是否采用建议值'
                          : '请先在录音台选择要检测的输入设备',
                      style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SoftButton(
                  label: '开始环境检测',
                  icon: Icons.graphic_eq_rounded,
                  dense: true,
                  onTap: hasDevice
                      ? () {
                          HapticFeedback.selectionClick();
                          _openProbe(context, c);
                        }
                      : null,
                ),
              ),
            ],
          ),
          if (c.processing.gainEnabled && c.processing.gainDb.abs() > 0.05)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '当前增益设定：${c.processing.gainDb >= 0 ? '+' : ''}${c.processing.gainDb.toStringAsFixed(1)} dB（检测后可重新评估）',
                style: TextStyle(fontSize: 10.8, color: AppColors.muted),
              ),
            ),
        ],
      ),
    );
  }

  void _openProbe(BuildContext context, RecorderController c) {
    final autoTrack = c.selectedDevices.isNotEmpty && c.selectedDevices.first.isBluetooth ? c.selectedDevices.first.name : '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EnvProbeSheet(
        controller: c,
        applyTo: (rec) {
          final base = c.processingFor(slotKey);
          final next = c.applyAllEnvSuggestions(rec, base);
          _update(c, next);
        },
        applyOne: (rec, key) {
          final s = rec.suggestions[key];
          if (s == null) return;
          final base = c.processingFor(slotKey);
          _update(c, c.applyEnvSuggestion(s, base));
        },
        deviceLabel: autoTrack.isNotEmpty ? autoTrack : (c.selectedDevices.isNotEmpty ? c.selectedDevices.first.name : ''),
      ),
    );
  }

  List<Widget> _trackSection(BuildContext context, RecorderController c) {
    final planned = c.plannedTracks;
    if (planned.isEmpty) return const <Widget>[];
    return [
      _sectionTitle('按音轨单独设置（可选）', '默认跟随上面的全局处理链；仅为某一轨单独指定时点开该轨'),
      const SizedBox(height: 8),
      ...planned.map((t) {
        final overridden = c.trackProcessing.containsKey(t.slotKey);
        final cfg = c.processingFor(t.slotKey);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ProcessingChainScreen(controller: c, slotKey: t.slotKey, trackTitle: t.name),
                ));
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.layers_rounded, size: 18, color: AppColors.blue700),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          const SizedBox(height: 2),
                          Text(overridden ? '独立设置：${cfg.summaryLine}' : '跟随全局：${cfg.summaryLine}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.8, color: overridden ? AppColors.blue700 : AppColors.muted)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: AppColors.mutedLight),
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    ];
  }

  Widget _gainCard(RecorderController c, RecordingProcessingConfig cfg) {
    final active = cfg.totalEnabled && cfg.gainEnabled;
    return _moduleCard(
      icon: Icons.trending_up_rounded,
      title: '增益',
      subtitle: '进入降噪之前先调整输入电平',
      enabled: cfg.gainEnabled,
      active: active,
      onToggle: (v) => _update(c, cfg.copyWith(gainEnabled: v)),
      children: [
        _sliderRow(
          label: '增益量',
          valueText: '${cfg.gainDb >= 0 ? '+' : ''}${cfg.gainDb.toStringAsFixed(1)} dB',
          value: cfg.gainDb,
          min: -24,
          max: 36,
          divisions: 120,
          onChanged: (v) => _update(c, cfg.copyWith(gainDb: v)),
        ),
        Text('输入过分安静时适当提高；若环境检测提示输入已削波，建议保持 0 dB 或降低录音音量。', style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
      ],
    );
  }

  Widget _denoiseCard(RecorderController c, RecordingProcessingConfig cfg) {
    final active = cfg.totalEnabled && cfg.denoiseEnabled;
    Widget levelChip(String label, int lv, String desc) {
      final sel = cfg.denoiseLevel == lv;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _update(c, cfg.copyWith(denoiseLevel: lv)),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              decoration: BoxDecoration(
                color: sel ? AppColors.blue600 : AppColors.sky50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: sel ? AppColors.blue600 : AppColors.sky150),
              ),
              child: Column(
                children: [
                  Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: sel ? Colors.white : AppColors.blue800)),
                  const SizedBox(height: 1),
                  Text(desc, style: TextStyle(fontSize: 9.6, color: sel ? Colors.white : AppColors.muted)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _moduleCard(
      icon: Icons.cleaning_services_rounded,
      title: '降噪',
      subtitle: '低延迟环境噪声抑制；档位越高噪声更少但人声细节可能变薄',
      enabled: cfg.denoiseEnabled,
      active: active,
      onToggle: (v) => _update(c, cfg.copyWith(denoiseEnabled: v)),
      children: [
        Row(children: [
          levelChip('轻', 1, '轻度底噪'),
          levelChip('中', 2, '日常环境'),
          levelChip('强', 3, '嘈杂环境'),
        ]),
        if (cfg.noiseFloorDb != null) ...[
          const SizedBox(height: 8),
          Text('已采用环境检测估算的本底噪声：${cfg.noiseFloorDb!.toStringAsFixed(1)} dBFS，作为降噪门限参考。', style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
        ] else ...[
          const SizedBox(height: 8),
          Text('未做环境检测时按所选档位的保守门限处理；可先做一次环境检测获得更贴合当前房间的底噪估算。', style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
        ],
      ],
    );
  }

  Widget _eqCard(RecorderController c, RecordingProcessingConfig cfg) {
    final active = cfg.totalEnabled && cfg.eqEnabled;
    return _moduleCard(
      icon: Icons.equalizer_rounded,
      title: 'EQ',
      subtitle: '高通去隆隆声 + 低架/高架两段搁架均衡',
      enabled: cfg.eqEnabled,
      active: active,
      onToggle: (v) => _update(c, cfg.copyWith(eqEnabled: v)),
      children: [
        _sliderRow(
          label: '高通滤波',
          valueText: '${cfg.eqHighpassHz.round()} Hz',
          value: cfg.eqHighpassHz,
          min: 20,
          max: 300,
          divisions: 56,
          onChanged: (v) => _update(c, cfg.copyWith(eqHighpassHz: v)),
        ),
        _sliderRow(
          label: '低频搁架（200 Hz）',
          valueText: '${cfg.eqLowShelfDb >= 0 ? '+' : ''}${cfg.eqLowShelfDb.toStringAsFixed(1)} dB',
          value: cfg.eqLowShelfDb,
          min: -12,
          max: 12,
          divisions: 48,
          onChanged: (v) => _update(c, cfg.copyWith(eqLowShelfDb: v)),
        ),
        _sliderRow(
          label: '高频搁架（6 kHz）',
          valueText: '${cfg.eqHighShelfDb >= 0 ? '+' : ''}${cfg.eqHighShelfDb.toStringAsFixed(1)} dB',
          value: cfg.eqHighShelfDb,
          min: -12,
          max: 12,
          divisions: 48,
          onChanged: (v) => _update(c, cfg.copyWith(eqHighShelfDb: v)),
        ),
        Text('高通可去掉空调/桌面震动等低频隆隆声；说话发闷时可小幅提升高频搁架，喷麦/齿音重时适当降低。', style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
      ],
    );
  }

  Widget _reverbCard(RecorderController c, RecordingProcessingConfig cfg) {
    final active = cfg.totalEnabled && cfg.reverbEnabled;
    return _moduleCard(
      icon: Icons.blur_on_rounded,
      title: '混响',
      subtitle: '低延迟房间混响，可调干湿比例、衰减与预延迟',
      enabled: cfg.reverbEnabled,
      active: active,
      onToggle: (v) => _update(c, cfg.copyWith(reverbEnabled: v)),
      children: [
        _sliderRow(
          label: '干湿比（湿声）',
          valueText: '${(cfg.reverbMix * 100).round()}%',
          value: cfg.reverbMix,
          min: 0,
          max: 0.6,
          divisions: 60,
          onChanged: (v) => _update(c, cfg.copyWith(reverbMix: v)),
        ),
        _sliderRow(
          label: '衰减时间',
          valueText: '${cfg.reverbDecayMs.round()} ms',
          value: cfg.reverbDecayMs,
          min: 200,
          max: 3000,
          divisions: 56,
          onChanged: (v) => _update(c, cfg.copyWith(reverbDecayMs: v)),
        ),
        _sliderRow(
          label: '预延迟',
          valueText: '${cfg.reverbPredelayMs.round()} ms',
          value: cfg.reverbPredelayMs,
          min: 0,
          max: 60,
          divisions: 30,
          onChanged: (v) => _update(c, cfg.copyWith(reverbPredelayMs: v)),
        ),
        _sliderRow(
          label: '空间大小',
          valueText: '${(cfg.reverbSize * 100).round()}%',
          value: cfg.reverbSize,
          min: 0.1,
          max: 1.0,
          divisions: 18,
          onChanged: (v) => _update(c, cfg.copyWith(reverbSize: v)),
        ),
      ],
    );
  }

  Widget _moduleCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool enabled,
    required bool active,
    required ValueChanged<bool> onToggle,
    required List<Widget> children,
  }) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: active ? AppColors.blue600 : AppColors.sky100, shape: BoxShape.circle),
                child: Icon(icon, size: 16, color: active ? Colors.white : AppColors.blue700),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    Text(subtitle, style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.3)),
                  ],
                ),
              ),
              Switch(value: enabled, activeThumbColor: Colors.white, activeTrackColor: AppColors.blue600, inactiveTrackColor: AppColors.sky150, onChanged: onToggle),
            ],
          ),
          const SizedBox(height: 6),
          Opacity(opacity: enabled ? 1 : 0.55, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        ],
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: AppColors.ink))),
            Text(valueText, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.blue700)),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 3,
            activeTrackColor: AppColors.blue600,
            inactiveTrackColor: AppColors.sky150,
            thumbColor: AppColors.blue600,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          ),
          child: Slider(value: value.clamp(min, max), min: min, max: max, divisions: divisions, onChanged: onChanged),
        ),
      ],
    );
  }

  Widget _switchRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
          child: Icon(icon, size: 17, color: AppColors.blue700),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.35)),
              ],
            ),
          ),
        ),
        Switch(value: value, activeThumbColor: Colors.white, activeTrackColor: AppColors.blue600, inactiveTrackColor: AppColors.sky150, onChanged: onChanged),
      ],
    );
  }
}

class ProcessingEntryCard extends StatelessWidget {
  final RecorderController controller;
  const ProcessingEntryCard({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final cfg = c.processing;
    final overrides = c.trackProcessing.length;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(13, 10, 10, 10),
      radius: 20,
      shadow: true,
      onTap: () {
        HapticFeedback.selectionClick();
        openProcessingChain(context, c);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: cfg.effective ? AppColors.blue600 : AppColors.sky100, shape: BoxShape.circle),
                child: Icon(Icons.tune_rounded, size: 17, color: cfg.effective ? Colors.white : AppColors.blue700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('实时处理链', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                      cfg.effective
                          ? '${cfg.summaryLine} · ${cfg.shouldSaveProcessed ? '另存处理版' : '仅保存原声'}${overrides > 0 ? ' · $overrides 轨独立' : ''}'
                          : '增益 / 降噪 / EQ / 混响 + 录音前环境检测（当前未启用）',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.9, color: AppColors.muted, height: 1.35),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.mutedLight),
            ],
          ),
        ),
      );
  }
}

class _EnvProbeSheet extends StatefulWidget {
  final RecorderController controller;
  final String deviceLabel;
  final void Function(EnvProbeResult) applyTo;
  final void Function(EnvProbeResult, String key) applyOne;

  const _EnvProbeSheet({
    required this.controller,
    required this.deviceLabel,
    required this.applyTo,
    required this.applyOne,
  });

  @override
  State<_EnvProbeSheet> createState() => _EnvProbeSheetState();
}

class _EnvProbeSheetState extends State<_EnvProbeSheet> {
  String _phase = 'intro'; // intro | running | done | error
  bool _clapTest = true;
  int _elapsedMs = 0;
  Timer? _timer;
  EnvProbeResult? _result;
  String? _error;
  final Set<String> _applied = <String>{};
  bool _appliedAll = false;

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.stopEnvProbe();
    super.dispose();
  }

  String get _runningStep {
    if (_elapsedMs < 3000) return '安静段：请保持安静，测试本底噪声（0–3 秒）';
    if (_elapsedMs < 8000) return '说话段：请用正常音量说一句话（3–8 秒）';
    return _clapTest ? '拍手段：请拍手一次（8–11 秒）' : '收尾中…';
  }

  Future<void> _start() async {
    HapticFeedback.selectionClick();
    setState(() {
      _phase = 'running';
      _elapsedMs = 0;
      _applied.clear();
      _appliedAll = false;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() => _elapsedMs += 100);
    });
    try {
      final res = await widget.controller.runEnvProbe(clapTest: _clapTest);
      _timer?.cancel();
      if (!mounted) return;
      if (res.ok) {
        setState(() {
          _phase = 'done';
          _result = res;
        });
      } else {
        setState(() {
          _phase = 'error';
          _error = res.error ?? '环境检测未完成';
        });
      }
    } catch (e) {
      _timer?.cancel();
      if (!mounted) return;
      setState(() {
        _phase = 'error';
        _error = '环境检测失败：$e';
      });
    }
  }

  Future<void> _stopEarly() async {
    await widget.controller.stopEnvProbe();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.88;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: AppColors.canvasMid,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.sky150, borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.earbuds_rounded, color: AppColors.blue700, size: 20),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('环境检测${widget.deviceLabel.isNotEmpty ? ' · ${widget.deviceLabel}' : ''}',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: '关闭',
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (_phase == 'intro') ..._intro() else if (_phase == 'running') ..._running() else if (_phase == 'done') ..._done() else ..._errorView(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _intro() {
    return [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('检测不会录音、不会保存任何音频文件，只在本机内存中估算当前环境的声学条件，约 11 秒。', style: TextStyle(fontSize: 12, color: AppColors.ink, height: 1.45)),
            const SizedBox(height: 10),
            _stepLine('0–3 秒', '保持安静，不要说话（测本底噪声与低频嗡声）'),
            _stepLine('3–8 秒', '用平时录音的正常音量说一句话（测人声电平与信噪比）'),
            _stepLine('8–11 秒', _clapTest ? '拍手一次（估算房间混响；不拍则不给混响建议）' : '已跳过拍手测试（不会给混响建议）'),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Container(
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: SwitchListTile(
          value: _clapTest,
          activeThumbColor: Colors.white,
          activeTrackColor: AppColors.blue600,
          inactiveTrackColor: AppColors.sky150,
          title: Text('包含拍手测试', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: AppColors.ink)),
          subtitle: Text('想测混响建议时保留；环境不方便拍手可关闭', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
          onChanged: (v) => setState(() => _clapTest = v),
        ),
      ),
      const SizedBox(height: 12),
      SoftButton(
        label: '开始检测',
        icon: Icons.play_arrow_rounded,
        onTap: _start,
      ),
      const SizedBox(height: 8),
      Text('建议佩戴耳机或远离正在外放的扬声器，避免检测时被其他声音干扰。', style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.4)),
    ];
  }

  List<Widget> _running() {
    final total = _clapTest ? 11000 : 8000;
    final progress = (_elapsedMs / total).clamp(0.0, 1.0);
    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue600)),
                const SizedBox(width: 9),
                Expanded(child: Text('正在检测… ${(_elapsedMs / 1000).toStringAsFixed(1)} 秒', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.blue800))),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: progress, minHeight: 6, backgroundColor: AppColors.sky100, color: AppColors.blue600),
            ),
            const SizedBox(height: 10),
            Text(_runningStep, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.4)),
            const SizedBox(height: 4),
            Text('检测中不保存任何音频；提前结束将只分析已经采集到的部分。', style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.35)),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (_elapsedMs >= 2500)
        SoftButton(
          label: '提前结束并查看结果',
          icon: Icons.stop_rounded,
          dense: true,
          onTap: _stopEarly,
        ),
    ];
  }

  List<Widget> _errorView() {
    return [
      NoticeBox(text: _error ?? '环境检测未完成', tone: 'danger'),
      const SizedBox(height: 12),
      SoftButton(label: '重新检测', icon: Icons.refresh_rounded, onTap: () => setState(() => _phase = 'intro')),
    ];
  }

  List<Widget> _done() {
    final r = _result!;
    final pad = (double? v, String unit) => v == null ? '—' : '${v.toStringAsFixed(1)}$unit';
    return [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.fact_check_rounded, size: 18, color: AppColors.blue700),
                const SizedBox(width: 6),
                Expanded(child: Text('检测结果（${r.capturedSec.toStringAsFixed(1)} 秒）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink))),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                Pill(text: '本底噪声 ${pad(r.quietRmsDb, ' dBFS')}'),
                Pill(text: '说话电平 ${pad(r.speechRmsDb, ' dBFS')}'),
                Pill(text: '峰值 ${pad(r.peakDb, ' dBFS')}'),
                Pill(text: '信噪比 ${pad(r.snrDb, ' dB')}'),
                if (r.humDb != null) Pill(text: '${r.humHz ?? 50} Hz 嗡声 ${pad(r.humDb, ' dB')}'),
                Pill(text: r.clapDetected ? '检测到拍手 · RT60 ${r.rt60Ms == null ? '—' : '${r.rt60Ms!.round()} ms'}' : '未检测到拍手'),
              ],
            ),
            if (r.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...r.warnings.map((w) => Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('· $w', style: TextStyle(fontSize: 10.8, color: AppColors.orangeDeep, height: 1.35)),
                  )),
            ],
            if (r.clapNote.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(r.clapNote, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('逐项建议（由你决定是否采用）', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text('检测前已有的其他模块参数不会被改动', style: TextStyle(fontSize: 10.8, color: AppColors.muted)),
              ],
            ),
          ),
          SoftButton(
            label: _appliedAll ? '已全部采用' : '一键采用全部',
            icon: _appliedAll ? Icons.check_rounded : Icons.done_all_rounded,
            dense: true,
            onTap: _appliedAll
                ? null
                : () {
                    widget.applyTo(r);
                    setState(() {
                      _appliedAll = true;
                      _applied.addAll(r.suggestions.keys);
                    });
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('已采用全部可用建议')));
                  },
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...const ['denoise', 'gain', 'eq', 'reverb'].map((key) {
        final s = r.suggestions[key];
        if (s == null) return const SizedBox.shrink();
        final applied = _applied.contains(key) || _appliedAll;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: applied ? AppColors.blue600 : AppColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(s.title, style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: AppColors.ink))),
                    if (!s.available)
                      Pill(text: '暂无建议', bg: AppColors.sky50, border: AppColors.sky150)
                    else
                      SoftButton(
                        label: applied ? '已采用' : '采用',
                        dense: true,
                        icon: applied ? Icons.check_rounded : null,
                        onTap: applied
                            ? null
                            : () {
                                widget.applyOne(r, key);
                                setState(() => _applied.add(key));
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('已采用「${s.title}」建议')));
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('实测：${s.measured}', style: TextStyle(fontSize: 11.2, color: AppColors.blue800, fontWeight: FontWeight.w600, height: 1.35)),
                if (s.reason.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(s.reason, style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.38)),
                ],
              ],
            ),
          ),
        );
      }),
      const SizedBox(height: 4),
      Text(r.disclaimer, style: TextStyle(fontSize: 10.4, color: AppColors.muted, height: 1.4)),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SoftButton(
              label: '重新检测',
              icon: Icons.refresh_rounded,
              dense: true,
              bg: AppColors.white,
              fg: AppColors.blue700,
              onTap: () => setState(() {
                _phase = 'intro';
                _result = null;
                _elapsedMs = 0;
              }),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SoftButton(
              label: '完成',
              icon: Icons.check_rounded,
              dense: true,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _stepLine(String time, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 58, child: Text(time, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.blue700))),
          Expanded(child: Text(desc, style: TextStyle(fontSize: 11.2, color: AppColors.ink, height: 1.35))),
        ],
      ),
    );
  }
}
