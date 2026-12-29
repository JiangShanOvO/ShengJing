import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;

import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../theme.dart';
import 'common.dart';

/// Opens the teleprompter setup sheet: pre-enter text, adjust font size and
/// scroll speed, then save/enable or preview directly on the studio page.
Future<void> showPrompterSheet(BuildContext context, RecorderController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.ink.withValues(alpha: 0.34),
    builder: (_) => _PrompterSetupSheet(controller: controller),
  );
}

class _PrompterSetupSheet extends StatefulWidget {
  final RecorderController controller;
  const _PrompterSetupSheet({required this.controller});

  @override
  State<_PrompterSetupSheet> createState() => _PrompterSetupSheetState();
}

class _PrompterSetupSheetState extends State<_PrompterSetupSheet> {
  late final TextEditingController _text;
  late double _fontSize;
  late double _speed;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.controller.prompterText);
    _fontSize = widget.controller.prompterFontSize;
    _speed = widget.controller.prompterSpeed;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save({required bool enable, required bool preview}) {
    final c = widget.controller;
    c.setPrompterFontSize(_fontSize);
    c.setPrompterSpeed(_speed);
    c.setPrompterText(_text.text.trim().isEmpty ? '' : _text.text);
    c.setPrompterEnabled(enable);
    c.setPrompterPreviewing(preview);
    if (preview) c.setPrompterRunning(true);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final insets = media.viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.9 - insets),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(width: 42, height: 4, decoration: BoxDecoration(color: AppColors.sky200, borderRadius: BorderRadius.circular(100))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 14, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('提词器', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                          SizedBox(height: 3),
                          Text('录音时在应用内滚动显示，也可先预览效果', style: TextStyle(fontSize: 11.8, color: AppColors.muted)),
                        ],
                      ),
                    ),
                    CircleIconButton(
                      icon: Icons.close_rounded,
                      size: 34,
                      iconSize: 18,
                      background: AppColors.sky50,
                      borderColor: AppColors.sky100,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  children: [
                    _label('提词内容'),
                    TextField(
                      controller: _text,
                      minLines: 5,
                      maxLines: 9,
                      style: TextStyle(fontSize: 14.5, height: 1.5, color: AppColors.ink),
                      decoration: const InputDecoration(
                        hintText: '在这里提前输入要念的稿子、台词或提示词…',
                      ),
                    ),
                    const SizedBox(height: 16),
                    _label('字体大小 · ${_fontSize.round()} pt'),
                    Slider(
                      value: _fontSize.clamp(16.0, 72.0).toDouble(),
                      min: 16,
                      max: 72,
                      divisions: 56,
                      activeColor: AppColors.blue600,
                      inactiveColor: AppColors.sky150,
                      onChanged: (v) => setState(() => _fontSize = v),
                    ),
                    _label('滚动速度 · ${_speed.toStringAsFixed(1)}×'),
                    Slider(
                      value: _speed.clamp(0.2, 5.0).toDouble(),
                      min: 0.2,
                      max: 5.0,
                      divisions: 48,
                      activeColor: AppColors.blue600,
                      inactiveColor: AppColors.sky150,
                      onChanged: (v) => setState(() => _speed = v),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppColors.sky50, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.sky150)),
                      child: Row(
                        children: [
                          Icon(Icons.chrome_reader_mode_rounded, size: 18, color: AppColors.blue700),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              '预览会按 ${_fontSize.round()} pt 字号与 ${_speed.toStringAsFixed(1)}× 速度在首页提词区自动滚动，可随时暂停/重置。录制开始后也可继续滚动。',
                              style: TextStyle(fontSize: 11.3, color: AppColors.inkSoft, height: 1.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: SoftButton(
                            label: '仅保存',
                            icon: Icons.save_outlined,
                            bg: AppColors.sky50,
                            fg: AppColors.blue700,
                            onTap: () {
                              widget.controller.setPrompterEnabled(false);
                              _save(enable: false, preview: false);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SoftButton(
                            label: '预览',
                            icon: Icons.play_circle_outline_rounded,
                            bg: AppColors.sky100,
                            fg: AppColors.blue700,
                            onTap: () => _save(enable: true, preview: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    GradientButton(
                      label: '保存并开启提词器',
                      icon: Icons.check_rounded,
                      onTap: () => _save(enable: true, preview: false),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
      );
}

/// Inline scrolling teleprompter card. Scrolls smoothly while
/// [RecorderController.prompterRunning] is true; speed and font size are live.
class PrompterPanel extends StatefulWidget {
  final RecorderController controller;
  final bool recording;
  final VoidCallback? onClose;

  const PrompterPanel({super.key, required this.controller, this.recording = false, this.onClose});

  @override
  State<PrompterPanel> createState() => _PrompterPanelState();
}

class _PrompterPanelState extends State<PrompterPanel> with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.controller.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(covariant PrompterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
    _sync();
  }

  void _sync() {
    final run = widget.controller.prompterRunning;
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
    if (mounted) setState(() {});
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1000000.0;
    _last = elapsed;
    if (dt <= 0 || !_scroll.hasClients) return;
    final c = widget.controller;
    // Speed 1.0x ≈ 28 logical px per second; scaled by user speed factor.
    final next = _offset + dt * 28.0 * c.prompterSpeed;
    final max = _scroll.position.maxScrollExtent;
    if (next >= max) {
      _offset = max;
      _scroll.jumpTo(max);
      c.setPrompterRunning(false);
    } else {
      _offset = next;
      _scroll.jumpTo(next);
    }
  }

  void _reset() {
    _offset = 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    widget.controller.setPrompterRunning(true);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final text = c.prompterText.trim();
    final fontSize = c.prompterFontSize.clamp(16.0, 72.0).toDouble();
    final lineH = math.max(1.32, 1.9 - fontSize / 120.0);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      radius: 20,
      shadow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.chrome_reader_mode_rounded, size: 16, color: AppColors.blue700),
              const SizedBox(width: 6),
              Text('提词器', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: AppColors.blue800)),
              const SizedBox(width: 7),
              Pill(
                text: c.prompterRunning ? '滚动中 ${c.prompterSpeed.toStringAsFixed(1)}×' : '已暂停',
                fontSize: 9.6,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                fg: c.prompterRunning ? AppColors.blue700 : AppColors.muted,
                bg: c.prompterRunning ? AppColors.sky100 : AppColors.sky50,
              ),
              const Spacer(),
              CircleIconButton(
                icon: c.prompterRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 30,
                iconSize: 18,
                background: AppColors.sky50,
                borderColor: AppColors.sky150,
                foreground: AppColors.blue700,
                onTap: () => c.setPrompterRunning(!c.prompterRunning),
              ),
              const SizedBox(width: 6),
              CircleIconButton(
                icon: Icons.replay_rounded,
                size: 30,
                iconSize: 17,
                background: AppColors.sky50,
                borderColor: AppColors.sky150,
                foreground: AppColors.blue700,
                onTap: _reset,
              ),
              const SizedBox(width: 6),
              CircleIconButton(
                icon: Icons.tune_rounded,
                size: 30,
                iconSize: 16,
                background: AppColors.sky50,
                borderColor: AppColors.sky150,
                foreground: AppColors.blue700,
                onTap: () => showPrompterSheet(context, c),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: math.min(190, math.max(110, fontSize * 4.6)),
            decoration: BoxDecoration(
              color: AppColors.sky50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.sky150),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                if (text.isEmpty)
                  Center(
                    child: Text('尚未输入提词内容，点右上角调节按钮填写', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  )
                else
                  SingleChildScrollView(
                    controller: _scroll,
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: math.min(190, math.max(110, fontSize * 4.6)) * 0.28),
                    child: Text(
                      text,
                      style: TextStyle(fontSize: fontSize, height: lineH, fontWeight: FontWeight.w600, color: AppColors.ink, letterSpacing: 0.2),
                    ),
                  ),
                // center reading guide
                IgnorePointer(
                  child: Align(
                    alignment: Alignment.center,
                    child: Container(height: 1.2, color: AppColors.orange.withValues(alpha: 0.45)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}