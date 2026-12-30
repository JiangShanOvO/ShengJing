import 'package:flutter/foundation.dart';

/// 统一日志入口。走 debugPrint（在 logcat / flutter run 控制台可见，用户界面不显示），
/// 用于替换散落的 `catch (_) {}` 静默吞异常，让失败可被追踪。
class AppLog {
  AppLog._();

  static void w(String scene, Object error, [StackTrace? stack]) {
    debugPrint('[声镜][WARN] $scene: $error');
    if (stack != null) debugPrint('$stack');
  }

  static void i(String scene, String message) {
    debugPrint('[声镜][INFO] $scene: $message');
  }
}
