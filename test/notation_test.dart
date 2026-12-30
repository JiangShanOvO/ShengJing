import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chenglu_recorder/notation_painter.dart';
import 'package:chenglu_recorder/score_pdf.dart';
import 'package:chenglu_recorder/screens/transcriber_screen.dart';
import 'package:chenglu_recorder/theme.dart';

void main() {
  group('notation helpers', () {
    test('jianpu maps C major scale and octave dots', () {
      expect(jianpuOf(60, 0).degree, '1');
      expect(jianpuOf(60, 0).octave, 0);
      expect(jianpuOf(62, 0).degree, '2');
      expect(jianpuOf(64, 0).degree, '3');
      expect(jianpuOf(65, 0).degree, '4');
      expect(jianpuOf(67, 0).degree, '5');
      expect(jianpuOf(69, 0).degree, '6');
      expect(jianpuOf(71, 0).degree, '7');
      expect(jianpuOf(61, 0).degree, '#1');
      expect(jianpuOf(70, 0).degree, 'b7');
      expect(jianpuOf(72, 0).degree, '1');
      expect(jianpuOf(72, 0).octave, 1);
      expect(jianpuOf(48, 0).degree, '1');
      expect(jianpuOf(48, 0).octave, -1);
    });

    test('jianpu follows selected key (1=G / 1=F)', () {
      expect(jianpuOf(67, 7).degree, '1');
      expect(jianpuOf(67, 7).octave, 0);
      expect(jianpuOf(62, 7).degree, '5');
      expect(jianpuOf(62, 7).octave, -1);
      expect(jianpuOf(74, 7).degree, '5');
      expect(jianpuOf(74, 7).octave, 0);
      expect(jianpuOf(65, 5).degree, '1');
      expect(jianpuOf(70, 5).degree, '4');
    });

    test('staff spelling and steps', () {
      expect(spellPitch(61, 0).alter, 1); // C major: C#
      expect(spellPitch(70, 0).alter, 1); // C major: A#
      expect(spellPitch(70, 10).letter, 6); // Bb major: Bb
      expect(spellPitch(70, 10).alter, -1);
      expect(spellPitch(61, 10).letter, 1); // Bb major: Db
      expect(spellPitch(61, 10).alter, -1);
      expect(staffStepsOf(64, 0), 0); // E4 bottom line
      expect(staffStepsOf(67, 0), 2); // G4 second line
      expect(staffStepsOf(72, 0), 5); // C5 third space
      expect(staffStepsOf(77, 0), 8); // F5 top line
      expect(staffStepsOf(60, 0), -2); // C4 ledger line below
      expect(staffStepsOf(69, 0), 3); // A4
    });

    test('key signature counts and left padding', () {
      expect(keySigCount(0), 0);
      expect(keySigCount(7), 1);
      expect(keySigCount(2), 2);
      expect(keySigCount(5), -1);
      expect(keySigCount(10), -2);
      expect(keySigCount(3), -3);
      expect(ScoreNotationPainter.leftPadFor(10), greaterThan(ScoreNotationPainter.leftPadFor(0)));
      expect(ScoreNotationPainter.heightFor(NotationView.both),
          ScoreNotationPainter.heightFor(NotationView.staff) + ScoreNotationPainter.heightFor(NotationView.jianpu));
    });

    test('clef origin sits on its SMuFL reference line (not the middle line)', () {
      const yBottom = 120.0; // 底线
      const gap = 11.0;
      // 高音谱号：G4 线 = 底线之上 1 个线距（下数第 2 线）
      expect(ScoreNotationPainter.clefOriginY(yBottom, bass: false), yBottom - gap);
      // 低音谱号：F3 线 = 底线之上 3 个线距（下数第 4 线，两点分居该线两侧）
      expect(ScoreNotationPainter.clefOriginY(yBottom, bass: true), yBottom - 3 * gap);
    });

    testWidgets('bass clef selection, steps and low-register render', (tester) async {
      expect(bassClefFor(<ScoreNote>[]), isFalse);
      expect(bassClefFor([ScoreNote(0, 1, 60, 0.8), ScoreNote(1, 1, 67, 0.8)]), isFalse);
      expect(bassClefFor([ScoreNote(0, 1, 45, 0.8), ScoreNote(1, 1, 47, 0.8)]), isTrue);
      expect(staffStepsOf(43, 0, bass: true), 0); // G2 低音谱表底线
      expect(staffStepsOf(48, 0, bass: true), 3); // C3 第二间
      expect(staffStepsOf(36, 0, bass: true), -4); // C2 下加二线
      final low = <ScoreNote>[
        ScoreNote(0, 1, 43, 0.8),
        ScoreNote(1, 1, 45, 0.8),
        ScoreNote(2, 1, 50, 0.8),
      ];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CustomPaint(
            size: const Size(600, 300),
            painter: ScoreNotationPainter(
              notes: low,
              sel: null,
              beatW: 40,
              totalBeats: 16,
              keyPc: 10,
              mode: NotationView.both,
              dark: false,
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });

    testWidgets('staff / jianpu / both painters draw samples without error', (tester) async {
      final notes = <ScoreNote>[
        ScoreNote(0, 1, 60, 0.8),
        ScoreNote(1, 0.5, 62, 0.8),
        ScoreNote(1.5, 0.5, 64, 0.8),
        ScoreNote(2, 2, 67, 0.8),
        ScoreNote(4, 0.25, 72, 0.8),
        ScoreNote(4.25, 0.25, 76, 0.8),
        ScoreNote(5, 4, 48, 0.8),
      ];
      for (final mode in [NotationView.staff, NotationView.jianpu, NotationView.both]) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CustomPaint(
                size: Size(600, ScoreNotationPainter.heightFor(mode)),
                painter: ScoreNotationPainter(
                  notes: notes,
                  sel: 2,
                  beatW: 40,
                  totalBeats: 16,
                  keyPc: 0,
                  mode: mode,
                  dark: false,
                ),
              ),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
      }
      // 暗色 + 降号调号
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CustomPaint(
            size: const Size(600, 300),
            painter: ScoreNotationPainter(
              notes: notes,
              sel: null,
              beatW: 40,
              totalBeats: 16,
              keyPc: 10,
              mode: NotationView.both,
              dark: true,
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });

    testWidgets('transcriber source sheet offers mic and screen live input', (tester) async {
      const ch = MethodChannel('chenglu/studio');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        return <String, dynamic>{'ok': true, 'projects': <dynamic>[]};
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const Scaffold(body: TranscriberScreen())));
      await tester.pump();
      expect(find.text('扒谱器'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('transcriber_pick')));
      await tester.pumpAndSettle();
      expect(find.text('选择扒谱来源'), findsOneWidget);
      expect(find.byKey(const ValueKey('transcriber_live_mic')), findsOneWidget);
      expect(find.byKey(const ValueKey('transcriber_live_screen')), findsOneWidget);
      expect(find.text('麦克风实时输入'), findsOneWidget);
      expect(find.text('录屏实时内录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('score pdf page slicing keeps notes inside system range', () {
      final notes = [ScoreNote(0, 1, 64, 0.8), ScoreNote(3.5, 2, 67, 0.8), ScoreNote(8, 1, 72, 0.8)];
      final s0 = ScorePdfExporter.sliceForSystem(notes, 0, 4);
      expect(s0.length, 2);
      expect(s0[1].start, 3.5);
      expect(s0[1].dur, closeTo(0.5, 1e-9)); // 长音跨系统时在边界截断
      final s1 = ScorePdfExporter.sliceForSystem(notes, 4, 8);
      expect(s1.length, 1);
      expect(s1[0].start, 0);
      expect(s1[0].dur, closeTo(1.5, 1e-9));
    });

    test('image pdf builder writes valid multi-page pdf structure', () {
      final pages = <List<int>>[
        List<int>.filled(4 * 3 * 3, 255),
        List<int>.filled(4 * 3 * 3, 128),
      ].map((e) => Uint8List.fromList(e)).toList();
      final bytes = ScorePdfExporter.buildImagePdf(pages, 4, 3);
      final text = String.fromCharCodes(bytes);
      expect(text.startsWith('%PDF-1.4'), isTrue);
      expect(text.contains('/Type /Catalog'), isTrue);
      expect(text.contains('/Count 2'), isTrue);
      expect(text.contains('/Width 4 /Height 3'), isTrue);
      expect(text.contains('/Filter /FlateDecode'), isTrue);
      expect(text.contains('xref'), isTrue);
      expect(text.trimRight().endsWith('%%EOF'), isTrue);
      // 页面对象 / 内容流 / 图像对象各 2 个 + 目录与 Pages = 8 个对象，trailer /Size 应为 9
      expect(text.contains('/Size 9'), isTrue);
      expect(() => ScorePdfExporter.buildImagePdf(pages, 2, 2), throwsArgumentError);
    });

    testWidgets('score pdf exporter renders real pages to valid pdf bytes', (tester) async {
      final notes = <ScoreNote>[
        ScoreNote(0, 0.5, 64, 0.8),
        ScoreNote(0.5, 0.5, 64, 0.8),
        ScoreNote(1, 0.5, 65, 0.8),
        ScoreNote(1.5, 0.5, 67, 0.8),
      ];
      final bytes = await tester.runAsync(() => ScorePdfExporter.build(
            notes: notes,
            keyPc: 0,
            view: NotationView.both,
            bpm: 100,
            durationSec: 2.0,
            title: '欢乐颂测试',
          ));
      expect(bytes, isNotNull);
      expect(bytes!.length, greaterThan(1000));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(String.fromCharCodes(bytes), contains('/Count 1'));
    });

    testWidgets('transcriber opens a listed project via folder and analyzes it', (tester) async {
    const ch = MethodChannel('chenglu/studio');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      calls.add(call);
      final args = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : <String, dynamic>{};
      if (call.method == 'studioListProjects') {
        if (args['kind'] == 'single') {
          return <String, dynamic>{
            'ok': true,
            'projects': <dynamic>[
              <String, dynamic>{
                'id': 'proj-id-1',
                'name': '我的录音工程',
                'kind': 'single',
                'folder': 'single/abc',
                'durationSec': 2.5,
                'trackCount': 1,
              }
            ]
          };
        }
        return <String, dynamic>{'ok': true, 'projects': <dynamic>[]};
      }
      if (call.method == 'studioOpenProject') {
        return <String, dynamic>{
          'ok': true,
          'id': 'proj-id-1',
          'name': '我的录音工程',
          'kind': 'single',
          'folder': args['folder'],
          'tracks': <dynamic>[
            <String, dynamic>{'id': 'track-1', 'empty': false}
          ]
        };
      }
      if (call.method == 'studioPitchNotes') {
        return <String, dynamic>{
          'ok': true,
          'durationSec': 2.5,
          'notes': <dynamic>[
            <String, dynamic>{'startSec': 0.0, 'endSec': 0.4, 'midi': 64, 'levelDb': -18.0}
          ],
          'contour': <dynamic>[
            <String, dynamic>{'t': 0.1, 'midi': 64.0}
          ]
        };
      }
      return <String, dynamic>{'ok': true};
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const Scaffold(body: TranscriberScreen())));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('transcriber_pick')));
    await tester.pumpAndSettle();
    expect(find.text('我的录音工程'), findsOneWidget);
    await tester.tap(find.text('我的录音工程'));
    await tester.pumpAndSettle();
    final openCall = calls.firstWhere((c) => c.method == 'studioOpenProject');
    expect((openCall.arguments as Map)['folder'], 'single/abc');
    final pitchCall = calls.firstWhere((c) => c.method == 'studioPitchNotes');
    expect((pitchCall.arguments as Map)['id'], 'proj-id-1');
    expect((pitchCall.arguments as Map)['trackId'], 'track-1');
    expect(find.textContaining('打开工程失败'), findsNothing);
    expect(find.textContaining('识别失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('transcriber auto tempo re-quantizes from raw note seconds', (tester) async {
    const ch = MethodChannel('chenglu/studio');
    final raw = <Map<String, dynamic>>[
      for (var i = 0; i < 5; i++)
        <String, dynamic>{
          'startSec': 0.137 + 0.5 * i,
          'endSec': 0.137 + 0.5 * i + 0.5,
          'midi': 60 + i * 2,
          'levelDb': -18.0,
        }
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      final args = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : <String, dynamic>{};
      if (call.method == 'studioListProjects') {
        if (args['kind'] == 'single') {
          return <String, dynamic>{
            'ok': true,
            'projects': <dynamic>[
              <String, dynamic>{'id': 'p1', 'name': '120拍测试', 'kind': 'single', 'folder': 'single/t1', 'durationSec': 2.6, 'trackCount': 1}
            ]
          };
        }
        return <String, dynamic>{'ok': true, 'projects': <dynamic>[]};
      }
      if (call.method == 'studioOpenProject') {
        return <String, dynamic>{
          'ok': true,
          'id': 'p1',
          'name': '120拍测试',
          'folder': args['folder'],
          'tracks': <dynamic>[
            <String, dynamic>{'id': 't1', 'empty': false}
          ]
        };
      }
      if (call.method == 'studioPitchNotes') {
        return <String, dynamic>{'ok': true, 'durationSec': 2.6, 'notes': raw, 'contour': <dynamic>[]};
      }
      return <String, dynamic>{'ok': true};
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const Scaffold(body: TranscriberScreen())));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('transcriber_pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('120拍测试'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('transcriber_auto_bpm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('transcriber_auto_bpm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('BPM · 自动'), findsOneWidget);
    expect(find.textContaining('已按音符起音估算速度'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}