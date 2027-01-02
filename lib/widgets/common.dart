import 'dart:math' as math;

import 'package:flutter/services.dart';
import '../i18n_text.dart';

import '../i18n.dart';
import '../theme.dart';
import 'jelly.dart';

/// Brand mark: a bright azure tile with a five-bar waveform.
/// and a small orange accent (echoing the orange record key).
class BrandMark extends StatelessWidget {
  final double size;
  BrandMark({super.key, this.size = 42});

  @override
  Widget build(BuildContext context) {
    final theme = AppThemeController.instance;
    return AnimatedBuilder(
      animation: theme,
      builder: (context, _) {
        final s = theme.iconStyle;
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.30),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [s.top, s.bottom],
            ),
            boxShadow: [
              BoxShadow(color: s.bottom.withValues(alpha: 0.24), blurRadius: size * 0.3, offset: Offset(0, size * 0.12)),
            ],
          ),
          child: CustomPaint(painter: _BrandPainter(glyph: s.glyph, accent: s.accent)),
        );
      },
    );
  }
}

class _BrandPainter extends CustomPainter {
  final Color glyph;
  final Color accent;
  const _BrandPainter({required this.glyph, required this.accent});
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 镜片圆环：呼应「声镜」——把声波收进一枚圆镜里
    final ring = Paint()
      ..color = glyph.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.035;
    canvas.drawCircle(Offset(w * 0.5, h * 0.5), w * 0.36, ring);
    final barPaint = Paint()
      ..color = glyph
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w * 0.075;
    final heights = <double>[0.22, 0.40, 0.56, 0.38, 0.20];
    for (var i = 0; i < heights.length; i++) {
      final x = w * (0.31 + i * 0.095);
      final half = h * heights[i] / 2;
      canvas.drawLine(Offset(x, h / 2 - half), Offset(x, h / 2 + half), barPaint);
    }
    final dotPaint = Paint()..color = accent;
    canvas.drawCircle(Offset(w * 0.77, h * 0.24), w * 0.06, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _BrandPainter old) => old.glyph != glyph || old.accent != accent;
}

class BrandLockup extends StatelessWidget {
  final bool compact;
  BrandLockup({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandMark(size: compact ? 34 : 42),
        SizedBox(width: compact ? 9 : 11),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('声镜'),
              style: TextStyle(
                fontSize: compact ? 19 : 23,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
                height: 1.1,
                letterSpacing: compact ? 0.8 : 1.2,
              ),
            ),
            if (!compact)
              Padding(
                padding: EdgeInsets.only(top: 3),
                child: Text(
                  tr('VOICEMIRROR · 专业音频工作台', en: 'VOICEMIRROR · PROFESSIONAL AUDIO WORKSTATION'),
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 1.15),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final bool shadow;
  final Gradient? gradient;

  AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.margin,
    this.onTap,
    this.onLongPress,
    this.color,
    this.borderColor,
    this.radius = 24,
    this.shadow = true,
    this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null || onLongPress != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          customBorder: RoundedRectangleBorder(borderRadius: shape),
          child: content,
        ),
      );
    }
    return JellyPress(
      enabled: onTap != null,
      pressScale: 0.97,
      releaseDamping: 15,
      child: Container(
      margin: margin,
      decoration: BoxDecoration(
        color: gradient == null ? (color ?? AppColors.white) : null,
        gradient: gradient,
        borderRadius: shape,
        border: Border.all(color: borderColor ?? AppColors.line, width: borderColor == null ? 1 : 1.2),
        boxShadow: shadow ? AppShadows.card : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
      ),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color? fg;
  final Color? bg;
  final Color? border;
  final IconData? icon;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  Pill({
    super.key,
    required this.text,
    this.fg,
    this.bg,
    this.border,
    this.icon,
    this.fontSize = 11,
    this.padding = const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = fg ?? AppColors.blue700;
    final bgColor = bg ?? AppColors.sky100;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(100),
        border: border == null ? null : Border.all(color: border!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 2, color: fgColor),
            SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: fgColor, height: 1.15, letterSpacing: 0.1),
          ),
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  /// 可选分组强调色：在标题左侧画一条圆角色条，让分组在视觉上随主题色区分。
  final Color? accent;

  SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.accent,
    this.padding = const EdgeInsets.fromLTRB(2, 18, 2, 10),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (accent != null) ...[
                      Container(
                        width: 4,
                        height: 16,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(accent!, Colors.white, 0.35)!, accent!]),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 16.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (subtitle != null)
                  Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text(subtitle!, style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.35)),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: 10), trailing!],
        ],
      ),
    );
  }
}

/// Small pale-blue button used for "更改 / 管理 / 刷新" actions.
class SoftButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color? fg;
  final Color? bg;
  final bool dense;

  SoftButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.fg,
    this.bg,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = fg ?? AppColors.blue700;
    final bgColor = bg ?? AppColors.sky100;
    return JellyPress(
      enabled: onTap != null,
      pressScale: 0.9,
      child: Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(100),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: dense ? EdgeInsets.symmetric(horizontal: 8, vertical: 5) : EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: dense ? 13 : 15, color: fgColor), SizedBox(width: 4)],
              Text(label, style: TextStyle(fontSize: dense ? 11 : 12, fontWeight: FontWeight.w600, color: fgColor, height: 1.1)),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool loading;
  final Gradient? gradient;
  final double height;
  final EdgeInsetsGeometry padding;
  final double fontSize;
  final Color textColor;

  GradientButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.loading = false,
    this.gradient,
    this.height = 52,
    this.padding = const EdgeInsets.symmetric(horizontal: 18),
    this.fontSize = 14.5,
    this.textColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !loading;
    final shape = BorderRadius.circular(17);
    return JellyPress(
      enabled: enabled,
      pressScale: 0.95,
      child: AnimatedOpacity(
      duration: Duration(milliseconds: 180),
      opacity: enabled ? 1 : 0.55,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          borderRadius: shape,
          gradient: gradient ?? AppColors.skyButtonGradient,
          boxShadow: enabled
              ? [BoxShadow(color: AppColors.blue700.withValues(alpha: 0.22), blurRadius: 18, offset: Offset(0, 8))]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: shape,
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading)
                    SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2.2, valueColor: AlwaysStoppedAnimation<Color>(textColor), backgroundColor: textColor.withValues(alpha: 0.25)),
                    )
                  else if (icon != null)
                    Icon(icon, size: 19, color: textColor),
                  if (loading || icon != null) SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: textColor, letterSpacing: 0.2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class NoticeBox extends StatelessWidget {
  final String text;
  final String tone; // info | warn | danger | ok
  final IconData? icon;
  final String? actionText;
  final VoidCallback? onAction;
  final bool dense;

  NoticeBox({
    super.key,
    required this.text,
    this.tone = 'info',
    this.icon,
    this.actionText,
    this.onAction,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    IconData defaultIcon;
    switch (tone) {
      case 'warn':
        bg = AppColors.warnSoft;
        fg = AppColors.warn;
        defaultIcon = Icons.warning_amber_rounded;
        break;
      case 'danger':
        bg = AppColors.dangerSoft;
        fg = AppColors.danger;
        defaultIcon = Icons.error_outline_rounded;
        break;
      case 'ok':
        bg = AppColors.okSoft;
        fg = AppColors.ok;
        defaultIcon = Icons.check_circle_rounded;
        break;
      default:
        bg = AppColors.sky50;
        fg = AppColors.blue700;
        defaultIcon = Icons.info_outline_rounded;
    }
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 12, vertical: dense ? 8 : 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: fg.withValues(alpha: 0.16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: 1.5),
            child: Icon(icon ?? defaultIcon, size: dense ? 15 : 17, color: fg),
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: dense ? 11.5 : 12.3, height: 1.42, color: tone == 'info' ? AppColors.inkSoft : fg, fontWeight: FontWeight.w500),
            ),
          ),
          if (actionText != null && onAction != null) ...[
            SizedBox(width: 6),
            GestureDetector(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(actionText!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Round icon button placed on a white circular surface (back / refresh / more).
class CircleIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? foreground;
  final Color? background;
  final Color? borderColor;
  final String? tooltip;

  CircleIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 40,
    this.iconSize = 20,
    this.foreground,
    this.background,
    this.borderColor,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = foreground ?? AppColors.ink;
    final bgColor = background ?? AppColors.white;
    final btn = Material(
      color: bgColor,
      shape: CircleBorder(side: BorderSide(color: borderColor ?? AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(width: size, height: size, child: Icon(icon, size: iconSize, color: fgColor)),
      ),
    );
    final wrapped = tooltip == null
        ? JellyPress(enabled: onTap != null, pressScale: 0.86, child: btn)
        : Tooltip(message: tr(tooltip!), child: JellyPress(enabled: onTap != null, pressScale: 0.86, child: btn));
    return Semantics(button: true, enabled: onTap != null, label: tooltip, child: wrapped);
  }
}

class CategoryIcon extends StatelessWidget {
  final String category;
  final double size;
  final bool selected;

  CategoryIcon({super.key, required this.category, this.size = 38, this.selected = false});

  IconData get _icon {
    switch (category) {
      case 'builtin':
        return Icons.mic_rounded;
      case 'bluetooth':
        return Icons.bluetooth_rounded;
      case 'usb':
        return Icons.usb_rounded;
      case 'wired':
        return Icons.headset_mic_rounded;
      default:
        return Icons.graphic_eq_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: selected ? AppColors.blue600 : AppColors.sky100,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(_icon, size: size * 0.52, color: selected ? AppColors.white : AppColors.blue700),
    );
  }
}

/// Thin decorative waveform line used in headers / empty states.
class WaveLine extends StatelessWidget {
  final double height;
  final Color? color;
  final double width;
  WaveLine({super.key, this.height = 26, this.color, this.width = 120});

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: width, height: height, child: CustomPaint(painter: _WaveLinePainter(color ?? AppColors.sky200)));
  }
}

class _WaveLinePainter extends CustomPainter {
  final Color color;
  _WaveLinePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path();
    final mid = size.height / 2;
    const count = 28;
    for (var i = 0; i <= count; i++) {
      final x = size.width * i / count;
      final phase = i / count * math.pi * 4;
      final amp = math.sin(phase) * (size.height * 0.28) * (0.35 + 0.65 * math.sin(math.pi * i / count).abs());
      final y = mid + amp;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _WaveLinePainter oldDelegate) => oldDelegate.color != color;
}

class PrimaryActionChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool selected;
  const PrimaryActionChip({super.key, required this.label, this.icon, this.onTap, this.selected = false});

  @override
  Widget build(BuildContext context) {
    return JellyPress(
      enabled: onTap != null,
      pressScale: 0.92,
      child: GestureDetector(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.blue600 : Colors.white,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.lineStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: selected ? AppColors.white : AppColors.blue700),
              const SizedBox(width: 5),
            ],
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: selected ? AppColors.white : AppColors.inkSoft)),
          ],
        ),
      ),
      ),
    );
  }
}
/// 统一风格的下拉选择框：圆角白底、统一高度/图标/字号、圆角浮层菜单和选中勾，
/// 替换各页面零散的 Material 默认 DropdownButton，避免样式、高度、弹层参差不齐。
class JellySelect<T> extends StatelessWidget {
  final T? value;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T?>? onChanged;
  final String hint;
  final double height;
  final double fontSize;
  final Key? dropdownKey;

  const JellySelect({
    super.key,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
    this.hint = '请选择',
    this.height = 40,
    this.fontSize = 12,
    this.dropdownKey,
  });

  @override
  Widget build(BuildContext context) {
    final valid = value != null && items.contains(value);
    final enabled = onChanged != null;
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppColors.lineStrong),
        boxShadow: [BoxShadow(color: AppColors.ink.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: dropdownKey,
          value: valid ? value : null,
          isExpanded: true,
          isDense: true,
          itemHeight: 50,
          menuMaxHeight: 340,
          borderRadius: BorderRadius.circular(16),
          dropdownColor: AppColors.white,
          elevation: 8,
          icon: Icon(Icons.keyboard_arrow_down_rounded, size: 21, color: enabled ? AppColors.blue700 : AppColors.mutedLight),
          hint: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: AppColors.muted)),
          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: AppColors.ink),
          selectedItemBuilder: (context) => [
            for (final it in items)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(labelOf(it), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: AppColors.ink)),
              ),
          ],
          items: [
            for (final it in items)
              DropdownMenuItem<T>(
                value: it,
                child: Row(children: [
                  Expanded(child: Text(labelOf(it), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: fontSize + 0.6, fontWeight: it == value ? FontWeight.w800 : FontWeight.w600, color: it == value ? AppColors.blue800 : AppColors.inkSoft))),
                  if (it == value) Icon(Icons.check_rounded, size: 18, color: AppColors.blue700),
                ]),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
