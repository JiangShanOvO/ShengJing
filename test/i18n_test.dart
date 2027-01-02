import 'package:chenglu_recorder/i18n.dart';
import 'package:chenglu_recorder/i18n_generated.dart';
import 'package:chenglu_recorder/i18n_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('chenglu/prefs'), (call) async {
    return null;
  });

  tearDown(() async {
    await AppLanguageController.instance.setLanguage(AppLanguage.zh);
  });

  test('auto dictionary contains no untranslated Chinese', () {
    final cjk = RegExp(r'[\u3400-\u9fff]');
    for (final e in kAutoEn.entries) {
      expect(cjk.hasMatch(e.value), isFalse, reason: '${e.key} -> ${e.value}');
    }
    for (final p in kAutoEnPatterns) {
      expect(cjk.hasMatch(p[1]), isFalse, reason: '${p[0]} -> ${p[1]}');
    }
  });

  test('manual, auto and dynamic templates translate in English mode', () async {
    await AppLanguageController.instance.setLanguage(AppLanguage.en);
    expect(tr('设置'), 'Settings');
    expect(tr('声镜'), 'VoiceMirror');
    expect(tr('哼作'), 'HumCompose');
    expect(
      tr('中文界面 · 品牌名：声镜 / 哼作'),
      'Chinese UI · Brand names: VoiceMirror / HumCompose',
    );
    expect(tr(' · 空轨'), '· Empty Track');
    expect(tr('3 秒'), '3 seconds');
    expect(tr('第 2 / 5 页'), 'Page 2 of 5');
    expect(tr('5 声道'), '5 channels');
    final derived = tr('已从单轨「录音」导入 2 条音轨');
    expect(derived.startsWith('Imported 2 tracks'), isTrue);
    expect(derived.contains('单轨'), isFalse);
  });

  test('wrapper helper strings translate', () async {
    await AppLanguageController.instance.setLanguage(AppLanguage.en);
    expect(tr('导出中…'), isNot('导出中…'));
  });

  testWidgets('wrapped Text widget follows language', (tester) async {
    await AppLanguageController.instance.setLanguage(AppLanguage.en);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('设置'))));
    expect(find.text('Settings'), findsOneWidget);
    await AppLanguageController.instance.setLanguage(AppLanguage.zh);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('设置'))));
    expect(find.text('设置'), findsOneWidget);
  });
}
