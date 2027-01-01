import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chenglu_recorder/screens/about_screen.dart';
import 'package:chenglu_recorder/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('about page switches update source between GitHub and Gitee', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(412, 915));

    var source = 'github';
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/update'), (call) async {
      calls.add(call);
      if (call.method == 'status') {
        return <String, dynamic>{
          'ok': true,
          'state': 'idle',
          'currentVersion': '0.2.3',
          'source': source,
        };
      }
      if (call.method == 'setSource') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        source = args['source']?.toString() ?? source;
        return <String, dynamic>{'ok': true, 'source': source};
      }
      return <String, dynamic>{'ok': true};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('chenglu/update'), null));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: const AboutScreen()));
    await tester.pumpAndSettle();

    expect(find.text('更新源'), findsOneWidget);
    expect(find.textContaining('检查 GitHub 最新版本'), findsOneWidget);
    expect(find.textContaining('检查 Gitee 最新版本'), findsNothing);

    await tester.tap(find.text('Gitee'));
    await tester.pumpAndSettle();

    expect(source, 'gitee');
    expect(calls.any((c) => c.method == 'setSource' && (c.arguments as Map)['source'] == 'gitee'), isTrue);
    expect(find.textContaining('检查 Gitee 最新版本'), findsOneWidget);
    expect(calls.any((c) => c.method == 'check'), isFalse);
    expect(tester.takeException(), isNull);
  });
}
