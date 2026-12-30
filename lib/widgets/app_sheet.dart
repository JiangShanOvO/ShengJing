import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 统一底部弹层入口，收敛全应用零散的 `showModalBottomSheet`：
/// 顶部 20 圆角、白底、防裁剪、可拖动关闭。
///
/// 用法与 `showModalBottomSheet` 一致：
/// ```dart
/// final r = await showAppSheet<RecorderSpec>(context, builder: (_) => _sheetBody());
/// ```
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool enableDrag = true,
  bool useRootNavigator = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    enableDrag: enableDrag,
    useRootNavigator: useRootNavigator,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: builder,
  );
}
