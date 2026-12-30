/// 把内部异常翻译成用户能看懂的一句话，原始异常只写日志。
/// 使用方式：`_msg = friendlyError(e, fallback: '编配失败');`
String friendlyError(Object error, {String? fallback}) {
  final s = error.toString();
  final lower = s.toLowerCase();

  if (s.contains('Null check') || s.contains('Null check operator') || s.contains('null')) {
    return '程序内部状态异常，请返回重试';
  }
  if (s.contains('MissingPluginException')) {
    return '原生音频模块未就绪，请重启应用';
  }
  if (s.contains('PlatformException')) {
    if (lower.contains('permission') || lower.contains('denied')) {
      return '未获得所需权限，请在系统设置中开启';
    }
    if (lower.contains('space') || lower.contains('enospc') || lower.contains('full')) {
      return '存储空间不足，请清理后重试';
    }
    if (lower.contains('busy') || lower.contains('in use') || lower.contains('occupied')) {
      return '设备正被占用，请关闭占用它的应用后重试';
    }
    return '设备功能调用失败，请重试';
  }
  if (lower.contains('onnx') || lower.contains('ort ') || lower.contains('ortsession')) {
    return '模型权重加载失败，请重试';
  }
  if (lower.contains('socket') || lower.contains('timeout') || lower.contains('connection')) {
    return '网络不可用，请稍后重试';
  }
  if (s.contains('FormatException')) {
    return '文件格式不支持';
  }
  if (lower.contains('no such file') || lower.contains('filenotfound')) {
    return '文件不存在或已被移动';
  }
  return fallback ?? '操作失败，请重试';
}
