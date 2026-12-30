import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:chenglu_recorder/composer_projects.dart';
import 'package:chenglu_recorder/screens/composer_screen.dart';
import 'package:chenglu_recorder/theme.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('composer hub lists projects; workbench labels rows, selects/resizes notes, blocks duplicates, scroll-chooses drums, fits landscape', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tmp = Directory.systemTemp.createTempSync('sj_composer_ui_');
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
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async {
      if (call.method == 'studioExportProject') {
        return {'ok': true, 'path': 'Download/声镜/工程导出/测试编曲-20261230_120000.zip'};
      }
      return {'ok': false, 'error': 'unmocked'};
    });

    final dir = await tester.runAsync(() => createComposerProject('测试编曲'));
    expect(dir, isNotNull);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ComposerScreen())));
    await _settle(tester);
    expect(find.text('编曲工程'), findsOneWidget);
    expect(find.text('测试编曲'), findsOneWidget);

    // 编曲工程菜单：导出整个工程为 ZIP（走 studioExportProject）
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await _settle(tester);
    expect(find.text('导出工程文件（ZIP）'), findsOneWidget);
    await tester.tap(find.text('导出工程文件（ZIP）'));
    await _settle(tester);
    expect(find.text('已导出工程文件'), findsOneWidget);
    expect(find.textContaining('测试编曲-20261230_120000.zip'), findsOneWidget);
    await tester.tap(find.text('好'));
    await _settle(tester);

    await tester.tap(find.text('测试编曲'));
    await _settle(tester);
    expect(find.textContaining('钢琴卷帘 ·'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_roll_grid')), findsOneWidget);
    expect(find.textContaining('6 个音符'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);

    // 点第一个音符（C4，start=0 beat, dur=2 beat；row=11 → y≈242）→ 选中
    final grid = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    await tester.tapAt(grid + const Offset(14, 242));
    await _settle(tester);
    expect(find.textContaining('已选 C4'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_dur_plus')), findsOneWidget);

    // +½ 拍：2.0 → 2.5 拍
    await tester.ensureVisible(find.byKey(const ValueKey('composer_dur_plus')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_dur_plus')));
    await _settle(tester);
    expect(find.textContaining('时长 2.5 拍'), findsOneWidget);
    expect(find.textContaining('6 个音符'), findsOneWidget);

    // 选 4 拍时值后点 E4 行（row 7）的空白起点，与后面同音高音符重叠 → 不允许重复，数量仍 6
    await tester.ensureVisible(find.text('4拍'));
    await _settle(tester);
    await tester.tap(find.text('4拍'));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);
    final grid2 = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    await tester.tapAt(grid2 + const Offset(1 * 26.0 + 13, 7 * 21.0 + 10.5));
    await _settle(tester);
    expect(find.textContaining('不能重复/重叠放置'), findsOneWidget);
    expect(find.textContaining('6 个音符'), findsOneWidget);

    // 添加音轨弹层可滚动到鼓组并选中
    await tester.ensureVisible(find.text('添加音轨'));
    await _settle(tester);
    await tester.tap(find.text('添加音轨'));
    await _settle(tester);
    expect(find.text('添加音轨 · 选择内置乐器'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('composer_inst_drums')), 140, scrollable: find.byType(Scrollable).last);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_inst_drums')));
    await _settle(tester);
    expect(find.textContaining('选中音轨：鼓组 2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 横屏工作台：两栏布局（左控制/音轨 + 右钢琴卷帘自适应铺满高度）
    await tester.binding.setSurfaceSize(const Size(915, 412));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: ComposerWorkbenchScreen(projectDir: dir!)),
    ));
    await _settle(tester);
    expect(find.byKey(const ValueKey('composer_roll_grid')), findsOneWidget);
    final gridSize = tester.getSize(find.byKey(const ValueKey('composer_roll_grid')));
    expect(gridSize.height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  Future<String> setupProject(WidgetTester tester, String name) async {
    final tmp = Directory.systemTemp.createTempSync('sj_composer_ui_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('chenglu/composer'), null));
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/composer'), (call) async {
      if (call.method == 'composerRoot') return {'ok': true, 'dir': tmp.path};
      return {'ok': true, 'playing': false};
    });
    final dir = await tester.runAsync(() => createComposerProject(name));
    return dir!;
  }

  testWidgets('composer workbench supports 1/16..1/4 notes, beat width slider, copy/paste and move', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = await setupProject(tester, '细粒度编辑');
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ComposerWorkbenchScreen(projectDir: dir))));
    await _settle(tester);

    // 1/16、1/8、1/4 拍时值按钮齐全
    expect(find.byKey(const ValueKey('composer_len_1_16')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_len_1_8')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_len_1_4')), findsOneWidget);

    // 选 1/16 拍后，在空白的 D4 行写入一个 1/16 拍音符
    await tester.ensureVisible(find.byKey(const ValueKey('composer_len_1_16')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_len_1_16')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);
    final g0 = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    await tester.tapAt(g0 + const Offset(14, 9 * 21.0 + 10.5)); // D4 row = 9
    await _settle(tester);
    expect(find.textContaining('7 个音符'), findsOneWidget);
    expect(find.textContaining('已选 D4'), findsOneWidget);
    expect(find.textContaining('时长 1/16 拍'), findsOneWidget);

    // 删除该 1/16 音符，回到 6 个
    await tester.ensureVisible(find.byKey(const ValueKey('composer_note_delete')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_note_delete')));
    await _settle(tester);
    expect(find.textContaining('6 个音符'), findsOneWidget);

    // 拍宽滑块：拖动后 beatWidth 增大
    await tester.ensureVisible(find.byKey(const ValueKey('composer_beat_width_slider')));
    await _settle(tester);
    final before = tester.widget<Slider>(find.byKey(const ValueKey('composer_beat_width_slider'))).value;
    await tester.drag(find.byKey(const ValueKey('composer_beat_width_slider')), const Offset(12, 0));
    await _settle(tester);
    final after = tester.widget<Slider>(find.byKey(const ValueKey('composer_beat_width_slider'))).value;
    expect(after, greaterThan(before));

    // 选中 C4，复制 → 粘贴到 2.0 拍处，音符 6 → 7
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);
    final g1 = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    await tester.tapAt(g1 + const Offset(14, 11 * 21.0 + 10.5)); // C4 row = 11
    await _settle(tester);
    expect(find.textContaining('已选 C4'), findsOneWidget);
    // 选中后可调强弱 / 颤音深度 / 颤音速率 / 滑音，并真实改变音符参数
    expect(find.byKey(const ValueKey('composer_vel_slider')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_vib_slider')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_vib_rate_slider')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_glide_slider')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_vib_slider')));
    await _settle(tester);
    final vibBefore = tester.widget<Slider>(find.byKey(const ValueKey('composer_vib_slider'))).value;
    await tester.drag(find.byKey(const ValueKey('composer_vib_slider')), const Offset(36, 0));
    await _settle(tester);
    final vibAfter = tester.widget<Slider>(find.byKey(const ValueKey('composer_vib_slider'))).value;
    expect(vibAfter, greaterThan(vibBefore));
    await tester.ensureVisible(find.byKey(const ValueKey('composer_copy')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_copy')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_paste')));
    await _settle(tester);
    expect(find.textContaining('7 个音符'), findsOneWidget);

    // 切移动工具：把粘贴出的 C4 向右拖 2 拍、上移 1 行（→ C#4）
    await tester.ensureVisible(find.byKey(const ValueKey('composer_tool_move')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_tool_move')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);
    final g2 = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    final bw = tester.widget<Slider>(find.byKey(const ValueKey('composer_beat_width_slider'))).value;
    final gMove = await tester.startGesture(g2 + Offset(2 * bw + 22, 11 * 21.0 + 10.5));
    await tester.pump(const Duration(milliseconds: 20));
    await gMove.moveBy(const Offset(24, -4));
    await tester.pump(const Duration(milliseconds: 20));
    await gMove.moveBy(Offset(2 * bw - 24, -26));
    await tester.pump(const Duration(milliseconds: 20));
    await gMove.up();
    await _settle(tester);
    expect(find.textContaining('已选 C#4'), findsOneWidget);
    expect(find.textContaining('起点 2 拍'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('composer instrument picker has search, category filter, empty state and many instruments', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = await setupProject(tester, '乐器搜索');
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ComposerWorkbenchScreen(projectDir: dir))));
    await _settle(tester);

    await tester.ensureVisible(find.text('添加音轨'));
    await _settle(tester);
    await tester.tap(find.text('添加音轨'));
    await _settle(tester);
    expect(find.text('添加音轨 · 选择内置乐器'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_search')), findsOneWidget);
    expect(find.textContaining('共 77 种内置音色'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_cat_键盘')), findsOneWidget);

    // 搜索英文关键词 sax → 中音/次中音萨克斯
    await tester.enterText(find.byKey(const ValueKey('composer_inst_search')), 'sax');
    await _settle(tester);
    expect(find.byKey(const ValueKey('composer_inst_sax_alt')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_sax_tenor')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_piano')), findsNothing);
    expect(find.textContaining('已匹配 2 种'), findsOneWidget);

    // 选中中音萨克斯添加新音轨
    await tester.tap(find.byKey(const ValueKey('composer_inst_sax_alt')));
    await _settle(tester);
    expect(find.textContaining('选中音轨：中音萨克斯 2'), findsOneWidget);

    // 再开弹层：类别筛选 + 无结果空状态 + 清除
    await tester.ensureVisible(find.text('添加音轨'));
    await _settle(tester);
    await tester.tap(find.text('添加音轨'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_inst_cat_键盘')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('composer_inst_piano_bright')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_guitar_nylon')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('composer_inst_search')), '不存在的乐器xyz');
    await _settle(tester);
    expect(find.text('没有找到匹配的乐器'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('composer_inst_clear')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('composer_inst_cat_全部')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_inst_piano')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('composer_inst_close')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('composer marquee selection copies and pastes multiple notes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = await setupProject(tester, '框选复制');
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ComposerWorkbenchScreen(projectDir: dir))));
    await _settle(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('composer_tool_marquee')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer_tool_marquee')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('composer_roll_grid')));
    await _settle(tester);
    final g = tester.getTopLeft(find.byKey(const ValueKey('composer_roll_grid')));
    // 框住前 1–5 拍内的 C4 / E4 / G4 / F4 四个音符
    final gMar = await tester.startGesture(g + const Offset(4, 3 * 21.0 + 10));
    await tester.pump(const Duration(milliseconds: 20));
    await gMar.moveBy(const Offset(24, 20));
    await tester.pump(const Duration(milliseconds: 20));
    await gMar.moveBy(const Offset(4.6 * 52 - 24, 9.5 * 21.0 - 20));
    await tester.pump(const Duration(milliseconds: 20));
    await gMar.up();
    await _settle(tester);
    expect(find.textContaining('已选 4 个音符'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('composer_copy')));
    await _settle(tester);
    expect(find.text('已复制 4 个音符，点「粘贴」插入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('composer_paste')));
    await _settle(tester);
    expect(find.textContaining('10 个音符'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}