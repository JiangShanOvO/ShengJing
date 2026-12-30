import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'about_info.dart';
import 'controller.dart';
import 'home_counts.dart';
import 'screens/home_shell.dart';
import 'theme.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // 允许横屏：手机横过来时切换为横版工作台
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await AppThemeController.instance.init();
  // 预读首页工程数量缓存（本地小文件，毫秒级），首帧直接显示上次数字，不再闪「—」。
  await HomeCounts.preload();
  runApp(ChengluApp());
}

class ChengluApp extends StatefulWidget {
  ChengluApp({super.key});

  @override
  State<ChengluApp> createState() => _ChengluAppState();
}

class _ChengluAppState extends State<ChengluApp> with WidgetsBindingObserver {
  late final RecorderController _controller;
  final AppThemeController _theme = AppThemeController.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _theme.syncPlatformBrightness(WidgetsBinding.instance.platformDispatcher.platformBrightness);
    _controller = RecorderController();
    _controller.init();
  }

  @override
  void didChangePlatformBrightness() {
    _theme.syncPlatformBrightness(WidgetsBinding.instance.platformDispatcher.platformBrightness);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _theme,
      builder: (context, _) {
        return MaterialApp(
          title: '声镜',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.current(),
          darkTheme: AppTheme.current(),
          themeMode: _theme.isDark ? ThemeMode.dark : ThemeMode.light,
          home: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              if (!_controller.initialized) return _SplashScreen();
              return HomeShell(controller: _controller);
            },
          ),
        );
      },
    );
  }
}

class _SplashScreen extends StatelessWidget {
  _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.canvasGradient),
        child: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BrandMark(size: 84),
                const SizedBox(height: 20),
                Text('声镜', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, color: AppColors.ink, letterSpacing: 4, height: 1.1)),
                const SizedBox(height: 7),
                Text(
                  'SHENGJING · 专业音频工作台',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 2.0),
                ),
                const SizedBox(height: 14),
                Text('录音 · 分析 · 转换 · 处理  v${AboutInfo.version}', style: TextStyle(fontSize: 12, color: AppColors.blue700, fontWeight: FontWeight.w500, letterSpacing: 0.4)),
                const SizedBox(height: 42),
                SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.blue600, backgroundColor: AppColors.sky100)),
                const SizedBox(height: 12),
                Text('正在加载声镜与音频硬件能力…', style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.3)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}