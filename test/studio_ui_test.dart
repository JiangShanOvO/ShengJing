import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chenglu_recorder/screens/audio_process_screen.dart';
import 'package:chenglu_recorder/screens/multitrack_screen.dart';
import 'package:chenglu_recorder/studio_models.dart';
import 'package:chenglu_recorder/theme.dart';
import 'package:chenglu_recorder/widgets/studio_kit.dart';
import 'package:chenglu_recorder/widgets/studio_overview.dart';

Map<String, dynamic> _singleProject() => <String, dynamic>{
      'ok': true,
      'id': 'p1',
      'name': '测试人声',
      'kind': 'single',
      'sampleRate': 48000,
      'channels': 1,
      'folder': '工程/单轨/测试人声-20260101_120000',
      'createdAt': '2026-01-01 12:00:00',
      'updatedAt': '2026-01-01 12:00:05',
      'revision': 2,
      'durationSec': 4.0,
      'markers': <double>[1.2],
      'undoCount': 1,
      'redoCount': 0,
      'originMultiId': null,
      'tracks': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 't1',
          'name': '测试人声',
          'channels': 1,
          'durationSec': 4.0,
          'offsetSec': 0.0,
          'gainDb': 0.0,
          'pan': 0.0,
          'mute': false,
          'solo': false,
          'peakDb': -3.0,
          'peaks': List<double>.generate(200, (i) => 0.2 + 0.6 * ((i * 7) % 13) / 13.0),
        },
      ],
    };

Map<String, dynamic> _multiProject() => <String, dynamic>{
      'ok': true,
      'id': 'm1',
      'name': '多轨测试',
      'kind': 'multi',
      'sampleRate': 48000,
      'channels': 2,
      'folder': '工程/多轨/多轨测试-20260101_120000',
      'createdAt': '2026-01-01 12:00:00',
      'updatedAt': '2026-01-01 12:00:05',
      'revision': 1,
      'durationSec': 5.0,
      'markers': <double>[],
      'undoCount': 0,
      'redoCount': 0,
      'tracks': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'a',
          'name': '主唱',
          'channels': 2,
          'durationSec': 4.0,
          'offsetSec': 0.0,
          'gainDb': 0.0,
          'pan': 0.0,
          'mute': false,
          'solo': false,
          'sourceName': '主唱.wav',
          'peaks': List<double>.generate(160, (i) => 0.2 + 0.5 * ((i * 5) % 11) / 11.0),
          'clips': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'ca', 'timelineStartSec': 0.0, 'startSec': 0.0, 'endSec': 4.0,
              'srcStartSec': 0.0, 'srcEndSec': 4.0, 'durationSec': 4.0,
              'gainDb': 0.0, 'fadeInSec': 0.1, 'fadeOutSec': 0.1,
              'peaks': List<double>.generate(64, (i) => 0.2 + 0.5 * ((i * 3) % 9) / 9.0),
            },
          ],
        },
        <String, dynamic>{
          'id': 'b',
          'name': '伴奏',
          'channels': 2,
          'durationSec': 5.0,
          'offsetSec': 0.5,
          'gainDb': -3.0,
          'pan': 0.3,
          'mute': false,
          'solo': false,
          'sourceName': '伴奏.wav',
          'peaks': List<double>.generate(160, (i) => 0.15 + 0.45 * ((i * 3) % 9) / 9.0),
          'clips': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'cb', 'timelineStartSec': 0.5, 'startSec': 0.5, 'endSec': 5.0,
              'srcStartSec': 0.0, 'srcEndSec': 4.5, 'durationSec': 4.5,
              'gainDb': -3.0, 'fadeInSec': 0.0, 'fadeOutSec': 0.2,
              'peaks': List<double>.generate(64, (i) => 0.15 + 0.45 * ((i * 5) % 11) / 11.0),
            },
          ],
        },
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, dynamic> single;
  late Map<String, dynamic> multi;
  late List<Map<String, dynamic>> waveCalls;
  late List<Map<String, dynamic>> previewCalls;
  Completer<void>? waveGate;

  setUp(() {
    single = _singleProject();
    multi = _multiProject();
    waveCalls = <Map<String, dynamic>>[];
    previewCalls = <Map<String, dynamic>>[];
    waveGate = null;
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async {
      final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      switch (call.method) {
        case 'studioWaveform':
          waveCalls.add(Map<String, dynamic>.from(args));
          final gate = waveGate;
          if (gate != null && !gate.isCompleted) await gate.future;
          final cols = ((args['columns'] as num?)?.toInt() ?? 64).clamp(8, 2600).toInt();
          final mix = args['mix'] == true;
          final chans = mix ? 1 : 2;
          final data = List<List<double>>.generate(chans, (ch) {
            return List<double>.generate(cols * 2, (i) {
              final col = i ~/ 2;
              final amp = (((col + ch * 3) % 9) + 1) / 10.0;
              return i.isEven ? amp : -amp * 0.7;
            });
          });
          return <String, dynamic>{
            'ok': true,
            'id': args['id'],
            'trackId': args['trackId'],
            'clipId': args['clipId'],
            'mode': 'peaks',
            'channelCount': chans,
            'columns': cols,
            'startSec': args['startSec'],
            'endSec': args['endSec'],
            'sampleRate': 48000,
            'mix': mix,
            'data': data,
          };
        case 'studioListProjects':
          return <String, dynamic>{'ok': true, 'projects': <Map<String, dynamic>>[]};
        case 'studioSpectrogram':
          return <String, dynamic>{
            'ok': true,
            'rows': 8,
            'cols': List<List<double>>.generate(16, (c) => List<double>.generate(8, (r) => ((c + r) % 8) / 7.0)),
          };
        case 'studioPitchNotes':
          return <String, dynamic>{
            'ok': true,
            'notes': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'n1', 'startSec': 0.2, 'endSec': 0.7, 'midi': 60, 'medianMidi': 60.1,
                'note': 'C4', 'medianF0': 262.0, 'cents': 10.0, 'levelDb': -12.0, 'voicedFrames': 20,
              },
            ],
            'contour': <Map<String, dynamic>>[
              <String, dynamic>{'t': 0.2, 'f0': 262.0, 'midi': 60.0},
              <String, dynamic>{'t': 0.45, 'f0': 263.0, 'midi': 60.1},
              <String, dynamic>{'t': 0.7, 'f0': 261.0, 'midi': 59.9},
            ],
          };
        case 'studioGetPresets':
          return <String, dynamic>{
            'ok': true,
            'defaults': defaultEffectChain(),
            'builtin': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'b1', 'name': '人声清晰', 'desc': '口播/讲解', 'chain': defaultEffectChain()},
              <String, dynamic>{'id': 'b2', 'name': '降噪干净人声', 'desc': '谱门限降噪', 'chain': defaultEffectChain()},
            ],
            'custom': <Map<String, dynamic>>[],
          };
        case 'studioEdit':
          final op = args['op']?.toString();
          single['revision'] = (single['revision'] as int) + 1;
          if (op == 'addMarker') {
            single['markers'] = <double>[...(single['markers'] as List).cast<double>(), 2.0]..sort();
          }
          if (op == 'trim') {
            single['durationSec'] = 1.0;
            (single['tracks'] as List).first['durationSec'] = 1.0;
          }
          return single;
        case 'studioUndo':
        case 'studioRedo':
          return single;
        case 'studioUpdateTrack':
          return multi;
        case 'studioRemoveTrack':
          return multi;
        case 'studioAddTracks':
          return multi;
        case 'studioGetProject':
          return multi;
        case 'studioPreview':
          previewCalls.add(Map<String, dynamic>.from(args));
          return <String, dynamic>{'ok': true, 'active': true, 'playing': true, 'positionSec': 0.2, 'segmentStartSec': 0.2, 'segmentEndSec': 4.0};
        case 'studioPreviewPause':
        case 'studioPreviewResume':
          return <String, dynamic>{'ok': true, 'active': true, 'playing': false};
        case 'studioPreviewSeek':
          return <String, dynamic>{'ok': true, 'active': true, 'playing': false, 'positionSec': args['positionSec'] ?? 0};
        case 'studioPreviewStatus':
          return <String, dynamic>{'ok': true, 'active': false, 'playing': false};
        case 'studioPreviewStop':
          return <String, dynamic>{'ok': true, 'active': false, 'playing': false};
        case 'studioExport':
          return <String, dynamic>{
            'ok': true,
            'folder': 'Download/声屿/导出/测试人声-处理-20260101_120000',
            'files': <Map<String, dynamic>>[
              <String, dynamic>{'name': '测试人声_混音_WAV_48kHz_24bit.wav', 'bytes': 1024, 'channels': 2},
            ],
            'channels': 2,
            'sampleRate': 48000,
          };
        case 'studioCloseProject':
          return <String, dynamic>{'ok': true};
        default:
          return <String, dynamic>{'ok': false, 'error': '未模拟：${call.method}'};
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), null);
  });

  testWidgets('single editor renders waveform, spectrum, selection editing, effects and export sheets', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));
    final bridge = StudioBridge();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: StudioEditorScreen(bridge: bridge, initialProject: single)));
    await tester.pumpAndSettle();
    expect(find.text('测试人声'), findsWidgets);
    expect(find.textContaining('单轨 · 测试人声 · 48 kHz · 单声道'), findsOneWidget);
    expect(find.textContaining('自动保存 r2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 波形视图：拖动建立时间选区
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString().contains('WavePainter'));
    expect(canvas, findsOneWidget);
    final rect = tester.getRect(canvas);
    await tester.timedDragFrom(Offset(rect.left + 50, rect.top + 90), const Offset(150, 0), const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.textContaining('选区 '), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after selection');

    // 剪辑面板：裁剪到选区（mock 把时长改成 1 秒）
    await tester.ensureVisible(find.text('剪辑'));
    await tester.tap(find.text('剪辑'));
    await tester.pumpAndSettle();
    expect(find.text('剪辑 · 波形工具'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after clip sheet open');
    await tester.ensureVisible(find.text('裁剪到选区'));
    await tester.tap(find.text('裁剪到选区'));
    await tester.pumpAndSettle();
    expect((single['revision'] as int), greaterThan(2));

    // 撤销
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();

    // 效果机架
    await tester.ensureVisible(find.text('效果机架'));
    await tester.tap(find.text('效果机架'));
    await tester.pumpAndSettle();
    expect(find.text('效果机架 · 离线渲染'), findsOneWidget);
    expect(find.text('参数均衡器 EQ'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after rack open');
    // 预设：载入内置预设后回到机架
    await tester.tap(find.text('预设'));
    await tester.pumpAndSettle();
    expect(find.text('效果机架预设'), findsOneWidget);
    await tester.tap(find.text('人声清晰'));
    await tester.pumpAndSettle();
    expect(find.text('效果机架 · 离线渲染'), findsOneWidget);
    expect(find.textContaining('机架已改动'), findsWidgets);
    expect(tester.takeException(), isNull, reason: 'after preset applied');
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'after rack close');

    // EQ 编辑器
    await tester.ensureVisible(find.text('EQ'));
    await tester.tap(find.text('EQ'));
    await tester.pumpAndSettle();
    expect(find.text('参数均衡器 · 10 段 + HP/LP'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after eq open');
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // 频谱视图与音高视图
    await tester.tap(find.text('频谱'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'after spectrum view');
    await tester.tap(find.text('音高').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'after pitch view');
    await tester.tap(find.text('波形'));
    await tester.pumpAndSettle();

    // 导出面板
    await tester.ensureVisible(find.text('导出'));
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(find.text('导出音频'), findsOneWidget);
    expect(find.text('开始导出'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after export open');
    await tester.ensureVisible(find.text('开始导出'));
    await tester.tap(find.text('开始导出'));
    await tester.pumpAndSettle();
    expect(find.textContaining('导出成功'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'after export done');
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('single editor loads AU-style stereo waveform and vertical pinch stretches height only', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));
    final bridge = StudioBridge();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: StudioEditorScreen(bridge: bridge, initialProject: single)));
    await tester.pumpAndSettle();
    expect(waveCalls, isNotEmpty);
    expect(waveCalls.last['mix'], isFalse);
    expect(waveCalls.last['clipId'], isNull);
    expect(find.textContaining('波高 '), findsOneWidget);
    expect(tester.takeException(), isNull);

    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString().contains('WavePainter'));
    final rect = tester.getRect(canvas);
    final c = Offset(rect.center.dx, rect.center.dy + 40);
    final callsBefore = waveCalls.length;
    final g1 = await tester.startGesture(c + const Offset(-30, -20), pointer: 11);
    final g2 = await tester.startGesture(c + const Offset(30, 10), pointer: 12);
    await tester.pump(const Duration(milliseconds: 16));
    await g1.moveTo(c + const Offset(-30, -110));
    await tester.pump(const Duration(milliseconds: 16));
    await g2.moveTo(c + const Offset(30, 100));
    await tester.pump(const Duration(milliseconds: 16));
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();

    // 只改显示波高：不改工程 revision，也不重新取波形或写入音频
    expect(single['revision'], 2);
    final chip = find.textContaining('波高 ');
    expect(chip, findsOneWidget);
    final label = tester.widget<Text>(chip).data ?? '';
    expect(label.contains('1.0×'), isFalse, reason: 'vertical pinch should change displayed wave height, got $label');
    expect(waveCalls.length, callsBefore);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('multitrack editor renders timeline, track properties and export modes', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));
    final bridge = StudioBridge();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: MultiTrackEditorScreen(bridge: bridge, initialProject: multi)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('多轨测试'), findsOneWidget);
    expect(find.textContaining('多轨 · 2 轨 · 48 kHz'), findsOneWidget);
    expect(
      waveCalls.any((c) => c['clipId'] == 'ca' && c['mix'] == true),
      isTrue,
      reason: 'each visible clip should request real PCM waveform detail',
    );
    expect(waveCalls.any((c) => c['clipId'] == 'cb' && c['mix'] == true), isTrue);
    expect(tester.takeException(), isNull);

    // 长按音轨打开单独处理面板
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString().contains('MultiPainter'));
    expect(canvas, findsOneWidget);
    final rect = tester.getRect(canvas);
    await tester.longPressAt(rect.topLeft + const Offset(40, 80));
    await tester.pumpAndSettle();
    expect(find.textContaining('音轨 · 主唱'), findsOneWidget);
    expect(find.text('单独精修此轨'), findsOneWidget);
    expect(find.text('应用电平/声像'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // 导出面板：多声道 / 分轨选项
    await tester.ensureVisible(find.text('导出'));
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(find.text('多轨导出'), findsOneWidget);
    expect(find.text('分轨（每轨一个文件）'), findsOneWidget);
    expect(find.text('多声道 WAV（每轨一通道）'), findsOneWidget);
    await tester.ensureVisible(find.text('多声道 WAV（每轨一通道）'));
    await tester.tap(find.text('多声道 WAV（每轨一通道）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('多声道（每轨一通道）'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('v0.0.9 single editor: loading placeholder, overview navigator, wave amp slider, loop and markers', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));

    // 延迟真实波形响应：加载期间只显示占位与加载提示，不再闪旧粗波
    waveGate = Completer<void>();
    final bridge = StudioBridge();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: StudioEditorScreen(bridge: bridge, initialProject: single)));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(find.text('正在加载真实波形…'), findsOneWidget);
    expect(waveCalls, isNotEmpty);
    waveGate!.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('正在加载真实波形…'), findsNothing);
    expect(tester.takeException(), isNull);

    // AU 式全览导航条 + 常驻波高滑块
    expect(find.byType(StudioOverviewStrip), findsOneWidget);
    final amp = find.byType(StudioWaveAmpBar);
    expect(amp, findsOneWidget);
    expect(find.descendant(of: amp, matching: find.byType(Slider)), findsOneWidget);
    expect(find.textContaining('波高 '), findsOneWidget);
    final callsBeforeAmp = waveCalls.length;
    await tester.drag(find.descendant(of: amp, matching: find.byType(Slider)), const Offset(70, 0));
    await tester.pump(const Duration(milliseconds: 200));
    final ampLabel = tester.widget<Text>(find.textContaining('波高 ')).data ?? '';
    expect(ampLabel.contains('1.0×'), isFalse, reason: '拖动波高滑块只改显示高度，当前 $ampLabel');
    expect(single['revision'], 2, reason: '波高显示不应改动工程 revision');
    expect(waveCalls.length, callsBeforeAmp, reason: '波高显示不应重新请求波形');
    await tester.tap(find.descendant(of: amp, matching: find.text('复位')));
    await tester.pump();
    expect(find.text('波高 1.0×'), findsOneWidget);

    // 放大后全览条可点击移动视口（语义标签中带当前视口区间）
    await tester.tap(find.byTooltip('放大'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('放大'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    String ovLabel() {
      final sem = tester.widget<Semantics>(find.descendant(
        of: find.byType(StudioOverviewStrip),
        matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').startsWith('全览导航条')),
      ));
      return sem.properties.label ?? '';
    }
    final ovBefore = ovLabel();
    expect(ovBefore, contains('全览导航条'));
    final ovRect = tester.getRect(find.byType(StudioOverviewStrip));
    await tester.tapAt(Offset(ovRect.left + ovRect.width * 0.82, ovRect.center.dy));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    final ovAfter = ovLabel();
    expect(ovAfter, isNot(ovBefore), reason: '点击全览条应移动视口并刷新视口时间');
    expect(tester.takeException(), isNull);

    // 循环试听开关：开始播放时把 loop=true 传给原生预览
    await tester.tap(find.byTooltip('循环试听：关'));
    await tester.pump();
    await tester.tap(find.byTooltip('播放（含机架效果）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(previewCalls, isNotEmpty, reason: '点击播放应调用原生 preview');
    expect(previewCalls.last['loop'], isTrue);
    await tester.tap(find.byTooltip('停止'));
    await tester.pump(const Duration(milliseconds: 120));

    // 标记列表：显示已有标记并可跳转
    await tester.ensureVisible(find.text('标记'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标记'));
    await tester.pumpAndSettle();
    expect(find.text('标记 1'), findsOneWidget);
    await tester.tap(find.text('标记 1'));
    await tester.pumpAndSettle();
    expect(find.text('标记 1'), findsNothing);
    expect(tester.takeException(), isNull);

    // 横屏：改为上下堆叠的紧凑布局，舞台占满宽度（不再有 286 宽的右侧栏）
    tester.view.physicalSize = const Size(915, 412);
    await tester.binding.setSurfaceSize(const Size(915, 412));
    await tester.pumpAndSettle();
    final waveCanvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString().contains('WavePainter'));
    expect(waveCanvas, findsOneWidget);
    expect(tester.getRect(waveCanvas).width, greaterThan(850), reason: '横屏舞台应占满屏幕宽度');
    expect(find.byType(StudioOverviewStrip), findsOneWidget);
    expect(find.byType(StudioWaveAmpBar), findsOneWidget);
    expect(find.byTooltip('循环试听（选区/整段）'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('v0.0.9 multitrack: overview navigator, wave amp bar, row height cycle and full-width landscape timeline', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));
    final bridge = StudioBridge();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: MultiTrackEditorScreen(bridge: bridge, initialProject: multi)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.byType(StudioOverviewStrip), findsOneWidget);
    final amp = find.byType(StudioWaveAmpBar);
    expect(amp, findsOneWidget);
    expect(find.textContaining('轨高 84'), findsOneWidget);
    await tester.tap(find.textContaining('轨高 84'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(find.textContaining('轨高 112'), findsOneWidget);
    await tester.tap(find.textContaining('轨高 112'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(find.textContaining('轨高 64'), findsOneWidget);
    await tester.tap(find.textContaining('轨高 64'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(find.textContaining('轨高 84'), findsOneWidget);

    // 波高滑块只改显示高度，不改多轨工程
    final callsBeforeAmp = waveCalls.length;
    await tester.drag(find.descendant(of: amp, matching: find.byType(Slider)), const Offset(-60, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(multi['revision'], 1);
    expect(waveCalls.length, callsBeforeAmp);
    expect(tester.takeException(), isNull);

    // 横屏：时间线占满宽度，工具栏与全览条保留
    tester.view.physicalSize = const Size(915, 412);
    await tester.binding.setSurfaceSize(const Size(915, 412));
    await tester.pumpAndSettle();
    final multiCanvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString().contains('MultiPainter'));
    expect(multiCanvas, findsOneWidget);
    expect(tester.getRect(multiCanvas).width, greaterThan(820), reason: '横屏时间线应占满宽度');
    expect(find.byType(StudioOverviewStrip), findsOneWidget);
    expect(find.byType(StudioWaveAmpBar), findsOneWidget);
    expect(find.byTooltip('循环试听整段混音'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}





