import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chenglu_recorder/composer_projects.dart';
import 'package:chenglu_recorder/screens/composer_screen.dart';
import 'package:chenglu_recorder/studio_models.dart';
import 'package:chenglu_recorder/theme.dart';
import 'package:chenglu_recorder/widgets/studio_kit.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppThemeController.instance.setMode('light');
  });
  tearDown(() {
    AppThemeController.instance.setMode('light');
  });

  testWidgets('studio project library aligns with library style, swipes for rename/delete and imports ZIP', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var openedFolder = '';
    var listCalls = 0;
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), null));
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async {
      if (call.method == 'studioListProjects') {
        listCalls++;
        return {
          'ok': true,
          'projects': [
            {
              'id': 'p1',
              'kind': 'single',
              'name': '混音测试',
              'folder': '工程/单轨/混音测试',
              'updatedAt': '2026-12-30 12:30:05',
              'trackCount': 2,
              'durationSec': 12.5,
              'sampleRate': 48000,
            }
          ],
        };
      }
      if (call.method == 'studioImportProject') {
        return {'ok': true, 'kind': 'single', 'name': '导入工程', 'folder': '工程/单轨/导入工程'};
      }
      if (call.method == 'studioOpenProject') {
        openedFolder = call.arguments['folder']?.toString() ?? '';
        return {'ok': true, 'id': 'p1', 'kind': 'single', 'name': '混音测试', 'tracks': []};
      }
      if (call.method == 'studioRenameProject') return {'ok': true};
      if (call.method == 'studioDeleteProject') return {'ok': true};
      return {'ok': false, 'error': 'unmocked ${call.method}'};
    });

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.current(),
      home: Scaffold(
        body: StudioProjectLibrary(
          bridge: StudioBridge(),
          kind: 'single',
          title: '单轨精修',
          subtitle: '导入音频新建工程 · 波形 / 频谱 / 音高 / 效果机架',
          icon: Icons.graphic_eq_rounded,
          onCreateFiles: (_) async {},
          onOpenProject: (p, fromEntry) {},
        ),
      ),
    ));
    await _settle(tester);
    expect(find.text('单轨精修'), findsOneWidget);
    expect(find.text('共 1 个工程 · 2 条音轨'), findsOneWidget);
    expect(find.text('导入音频新建工程'), findsOneWidget);
    expect(find.byKey(const ValueKey('studio_import_project')), findsOneWidget);
    expect(find.text('混音测试'), findsOneWidget);
    expect(find.text('全部工程'), findsOneWidget);

    // 左滑工程卡片，露出与录音库相同的重命名 / 删除按钮
    await tester.drag(find.text('混音测试'), const Offset(-170, 0));
    await _settle(tester);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await _settle(tester);
    expect(find.text('重命名工程'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _settle(tester);

    // 导入工程 ZIP 入口：自动识别为同类型工程后刷新并直接打开
    final before = listCalls;
    await tester.tap(find.byKey(const ValueKey('studio_import_project')));
    await _settle(tester);
    expect(listCalls, greaterThan(before));
    expect(openedFolder, '工程/单轨/导入工程');
  });

  testWidgets('composer project card swipes left for rename/delete', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tmp = Directory.systemTemp.createTempSync('sj_composer_swipe_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(const MethodChannel('chenglu/composer'), null);
      messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), null);
    });
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/composer'), (call) async {
      if (call.method == 'composerRoot') return {'ok': true, 'dir': tmp.path};
      return {'ok': true, 'playing': false};
    });
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async => {'ok': false, 'error': 'unmocked'});
    final dir = await tester.runAsync(() => createComposerProject('滑动编曲'));
    expect(dir, isNotNull);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ComposerScreen())));
    await _settle(tester);
    expect(find.text('滑动编曲'), findsOneWidget);
    await tester.drag(find.text('滑动编曲'), const Offset(-170, 0));
    await _settle(tester);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await _settle(tester);
    expect(find.text('删除编曲工程'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _settle(tester);
  });

  testWidgets('project library follows theme/night mode rebuild', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), null));
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async {
      if (call.method == 'studioListProjects') return {'ok': true, 'projects': []};
      return {'ok': true};
    });
    await tester.pumpWidget(AnimatedBuilder(
      animation: AppThemeController.instance,
      builder: (context, _) => MaterialApp(
        theme: AppTheme.current(),
        darkTheme: AppTheme.current(),
        themeMode: AppThemeController.instance.isDark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: StudioProjectLibrary(
            bridge: StudioBridge(),
            kind: 'single',
            title: '单轨精修',
            subtitle: '主题联动测试',
            icon: Icons.graphic_eq_rounded,
            onCreateFiles: (_) async {},
            onOpenProject: (p, fromEntry) {},
          ),
        ),
      ),
    ));
    await _settle(tester);
    final lightInk = tester.widget<Text>(find.text('单轨精修')).style?.color;
    expect(lightInk, AppColors.ink);
    AppThemeController.instance.setMode('dark');
    await tester.pumpAndSettle();
    final darkInk = tester.widget<Text>(find.text('单轨精修')).style?.color;
    expect(darkInk, AppColors.ink);
    expect(darkInk, isNot(lightInk));
    expect(AppThemeController.instance.isDark, isTrue);
  });
}