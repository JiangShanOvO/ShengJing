import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'common.dart';

/// 项目库页（单轨 / 多轨 / 编曲）的共用视觉组件，布局与配色和「录音库」保持一致，
/// 所有颜色均读取 AppColors，因此夜间模式与主题色切换会同步生效。

class ProjectLibraryHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onRefresh;
  const ProjectLibraryHeader({super.key, required this.title, required this.subtitle, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.15, letterSpacing: 0.2)),
              const SizedBox(height: 4),
              Text(subtitle, style: TextStyle(fontSize: 11.8, color: AppColors.muted, height: 1.3)),
            ],
          ),
        ),
        SoftButton(
          label: '刷新',
          icon: Icons.refresh_rounded,
          dense: true,
          bg: AppColors.white,
          fg: AppColors.blue700,
          onTap: onRefresh,
        ),
      ],
    );
  }
}

class ProjectSummaryBanner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  const ProjectSummaryBanner({super.key, required this.icon, required this.title, required this.subtitle, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.white, AppColors.sky50]),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.sky150),
        boxShadow: AppShadows.soft,
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppColors.blue600, borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, size: 22, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3)),
                const SizedBox(height: 4),
                Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.6, color: AppColors.muted, height: 1.3)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class ProjectSectionBar extends StatelessWidget {
  final String title;
  final String countText;
  final String hint;
  const ProjectSectionBar({super.key, required this.title, required this.countText, this.hint = '点击打开 · 左滑重命名或删除'});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
      child: Row(
        children: [
          Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(width: 8),
          Pill(
            text: countText,
            bg: AppColors.white,
            border: AppColors.line,
            fontSize: 10.5,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hint,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class ProjectEmptyCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final List<Widget> actions;
  const ProjectEmptyCard({super.key, required this.icon, required this.title, required this.description, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      radius: 24,
      child: Column(
        children: [
          Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(color: AppColors.sky100, shape: BoxShape.circle),
            child: Icon(icon, size: 31, color: AppColors.blue700),
          ),
          const SizedBox(height: 14),
          Text(title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(description, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.55)),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 18),
            Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}

class ProjectErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ProjectErrorCard({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
      radius: 24,
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 30, color: AppColors.mutedLight),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.45)),
          const SizedBox(height: 12),
          SoftButton(label: '重试', icon: Icons.refresh_rounded, bg: AppColors.sky100, fg: AppColors.blue700, onTap: onRetry),
        ],
      ),
    );
  }
}

/// 列表卡片左滑（手指向左滑）露出右侧「重命名 / 删除」按钮。
/// 与录音库的交互完全一致：只处理水平拖动，不影响列表上下滚动和卡片点击。
class SwipeRevealCard extends StatefulWidget {
  final Widget child;
  final bool opened;
  final bool busy;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onTap;

  const SwipeRevealCard({
    super.key,
    required this.child,
    required this.opened,
    this.busy = false,
    required this.onOpenChanged,
    required this.onRename,
    required this.onDelete,
    required this.onTap,
  });

  @override
  State<SwipeRevealCard> createState() => _SwipeRevealCardState();
}

class _SwipeRevealCardState extends State<SwipeRevealCard> with SingleTickerProviderStateMixin {
  static const double _actionWidth = 148;
  late final AnimationController _slide;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 190), value: widget.opened ? 1.0 : 0.0);
  }

  @override
  void didUpdateWidget(covariant SwipeRevealCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.opened != widget.opened) {
      final target = widget.opened ? 1.0 : 0.0;
      final alreadyHeadingThere = _slide.isAnimating &&
          ((_slide.status == AnimationStatus.forward && target == 1.0) || (_slide.status == AnimationStatus.reverse && target == 0.0));
      if (!alreadyHeadingThere) _animateTo(widget.opened);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _animateTo(bool open) {
    _slide.animateTo(open ? 1.0 : 0.0, duration: const Duration(milliseconds: 190), curve: Curves.easeOutCubic);
  }

  void _onDragStart(DragStartDetails details) {
    _slide.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (widget.busy) return;
    final next = (_slide.value - details.delta.dx / _actionWidth).clamp(0.0, 1.0).toDouble();
    if ((next - _slide.value).abs() > 0.0001) _slide.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    if (widget.busy) {
      _animateTo(false);
      if (widget.opened) widget.onOpenChanged(false);
      return;
    }
    final v = details.primaryVelocity ?? 0;
    final bool open;
    if (v < -320) {
      open = true;
    } else if (v > 320) {
      open = false;
    } else {
      open = _slide.value >= 0.42;
    }
    _animateTo(open);
    if (open != widget.opened) {
      if (open) HapticFeedback.selectionClick();
      widget.onOpenChanged(open);
    }
  }

  void _onDragCancel() {
    _animateTo(widget.opened);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: AnimatedBuilder(
        animation: _slide,
        builder: (context, _) {
          final offset = _slide.value * _actionWidth;
          final showActions = _slide.value > 0.005;
          return Stack(
            children: [
              if (showActions)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: _actionWidth,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 8, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SwipeActionButton(
                            icon: Icons.edit_rounded,
                            label: '重命名',
                            fg: AppColors.blue700,
                            bg: AppColors.sky100,
                            onTap: widget.busy ? null : () {
                              widget.onOpenChanged(false);
                              widget.onRename();
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _SwipeActionButton(
                            icon: Icons.delete_outline_rounded,
                            label: '删除',
                            fg: AppColors.danger,
                            bg: AppColors.dangerSoft,
                            onTap: widget.busy ? null : () {
                              widget.onOpenChanged(false);
                              widget.onDelete();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(-offset, 0),
                child: GestureDetector(
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  onHorizontalDragCancel: _onDragCancel,
                  child: widget.child,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SwipeActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;
  final VoidCallback? onTap;

  const _SwipeActionButton({required this.icon, required this.label, required this.fg, required this.bg, this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: fg.withValues(alpha: 0.12), width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          splashColor: fg.withValues(alpha: 0.12),
          highlightColor: fg.withValues(alpha: 0.06),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: fg.withValues(alpha: 0.14), blurRadius: 8, offset: const Offset(0, 2))],
                  ),
                  child: Icon(icon, size: 17, color: fg),
                ),
                const SizedBox(height: 7),
                Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg, height: 1.2, letterSpacing: 0.2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}