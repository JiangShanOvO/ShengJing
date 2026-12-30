import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';
import 'common.dart';
import 'jelly.dart';

class SelectionDot extends StatelessWidget {
  final bool selected;
  final double size;
  const SelectionDot({super.key, required this.selected, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? AppColors.blue600 : Colors.white,
        border: Border.all(color: selected ? AppColors.blue600 : AppColors.lineStrong, width: 1.5),
      ),
      child: selected ? Icon(Icons.check_rounded, size: size * 0.64, color: Colors.white) : null,
    );
  }
}

String quickSubtitle(InputDevice d) {
  if (d.isBuiltin) {
    final a = d.address.toLowerCase();
    if (a == 'bottom' || a.contains('bottom') || a.contains('main')) return '底部主麦 · 双麦阵列';
    if (a == 'back' || a.contains('back') || a.contains('rear')) return '背部副麦 · 双麦阵列';
    return '系统内置麦克风';
  }
  if (d.isBluetooth) {
    if (d.productName.isNotEmpty && d.productName != 'unknown') return d.productName;
    return '连接后可用';
  }
  if (d.isUsb) {
    if (d.productName.isNotEmpty && d.productName != 'unknown') return d.productName;
    return 'USB-C 即插即用';
  }
  if (d.isWired) return '3.5 mm / Type-C 适配';
  return d.detail;
}

String quickCapability(InputDevice d) {
  if (d.isBluetooth) return 'SCO · 16-bit · 单声道';
  if (d.maxRate <= 0) return '采样率动态';
  return '${formatKhz(d.maxRate)} · ${bitDepthLabel(d.maxDepth)}';
}

/// Compact tile used in the recording studio's 2-column grid.
class DeviceQuickTile extends StatelessWidget {
  final InputDevice device;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  const DeviceQuickTile({
    super.key,
    required this.device,
    required this.selected,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(20);
    return JellyPress(
      enabled: enabled && onTap != null,
      pressScale: 0.955,
      releaseDamping: 14,
      child: AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : 0.72,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? AppColors.sky50 : Colors.white,
          borderRadius: shape,
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.5 : 1),
          boxShadow: selected ? AppShadows.soft : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onTap?.call();
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CategoryIcon(category: device.category, size: 34, selected: selected),
                      const Spacer(),
                      SelectionDot(selected: selected, size: 21),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    device.shortName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    quickSubtitle(device),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.25),
                  ),
                  const Spacer(),
                  Text(
                    quickCapability(device),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.2,
                      fontWeight: FontWeight.w600,
                      color: selected ? AppColors.blue700 : AppColors.blue600,
                      height: 1.2,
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

/// Full-width device tile used on the Devices tab with complete capability info.
class DeviceListTile extends StatelessWidget {
  final InputDevice device;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  const DeviceListTile({
    super.key,
    required this.device,
    required this.selected,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(21);
    final rates = device.sampleRates.isEmpty ? '由系统决定' : device.sampleRates.map(formatKhz).join(' / ');
    final bits = device.bitDepths.map((e) => '$e-bit').join(' / ');
    final chans = device.channelCounts.isEmpty ? '未知' : device.channelCounts.join(' / ');
    return JellyPress(
      enabled: enabled && onTap != null,
      pressScale: 0.97,
      releaseDamping: 15,
      child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: selected ? AppColors.sky50 : Colors.white,
        borderRadius: shape,
        border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.4 : 1),
        boxShadow: selected ? AppShadows.soft : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  onTap?.call();
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: CategoryIcon(category: device.category, size: 42, selected: selected),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              device.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.3),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Pill(text: device.badge, fontSize: 9.8, padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(device.detail, style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.35)),
                      const SizedBox(height: 7),
                      Text(
                        device.capabilityLine,
                        style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w600, color: AppColors.blue700, height: 1.3),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '采样率 $rates\n位深 $bits · 声道 $chans',
                        style: TextStyle(fontSize: 10.7, color: AppColors.muted, height: 1.45),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: SelectionDot(selected: selected, size: 23),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Hint tile for a device category that is not currently present.
class DeviceHintTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;

  const DeviceHintTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(20);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.sky50.withValues(alpha: 0.72),
        borderRadius: shape,
        border: Border.all(color: AppColors.sky200, width: 1.1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(11), border: Border.all(color: AppColors.sky150)),
                      child: Icon(icon, size: 18, color: AppColors.blue600),
                    ),
                    const Spacer(),
                    Icon(Icons.add_circle_outline_rounded, size: 19, color: AppColors.sky500),
                  ],
                ),
                const SizedBox(height: 8),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.inkSoft, height: 1.2)),
                const SizedBox(height: 2),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.25)),
                const Spacer(),
                Text('点此刷新设备', maxLines: 1, style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w600, color: AppColors.blue600, height: 1.2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
/// "Screen sound" input tile. Appears in the same device grid as microphones;
/// selecting it asks for screen-capture consent and records system/app audio
/// as its own independent 48 kHz stereo track.
class ScreenAudioQuickTile extends StatelessWidget {
  final bool selected;
  final bool enabled;
  final String? statusHint;
  final VoidCallback? onTap;

  const ScreenAudioQuickTile({
    super.key,
    required this.selected,
    this.enabled = true,
    this.statusHint,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(20);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : 0.55,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? AppColors.sky50 : Colors.white,
          borderRadius: shape,
          border: Border.all(color: selected ? AppColors.blue600 : AppColors.line, width: selected ? 1.5 : 1),
          boxShadow: selected ? AppShadows.soft : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onTap?.call();
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: selected ? AppColors.blue600 : AppColors.sky100,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(Icons.cast_connected_rounded, size: 18, color: selected ? AppColors.white : AppColors.blue700),
                      ),
                      const Spacer(),
                      SelectionDot(selected: selected, size: 21),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('屏幕声', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.2)),
                  const SizedBox(height: 2),
                  Text(
                    selected ? '已授权 · 系统/应用播放声' : (statusHint ?? '系统/应用内播放音频'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.25),
                  ),
                  const Spacer(),
                  Text(
                    statusHint ?? '48 kHz · 立体声 · 独立分轨',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w600, color: selected ? AppColors.blue700 : AppColors.blue600, height: 1.2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
