import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chenglu_recorder/widgets/sliding_waveform.dart';

void main() {
  testWidgets('waveform supports one-finger scrub and two-finger pinch zoom', (tester) async {
    int? sought;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: SlidingWaveform(
                waveform: List<double>.generate(120, (i) => (i % 10) / 10.0),
                durationMs: 60000,
                positionMs: 30000,
                live: false,
                windowSeconds: 12,
                onSeek: (v) => sought = v,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(SlidingWaveform));

    // One-finger drag scrubs the position.
    final drag = await tester.startGesture(Offset(rect.center.dx + 20, rect.center.dy));
    await drag.moveTo(Offset(rect.center.dx - 70, rect.center.dy));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(sought, isNotNull);
    expect(sought!, lessThan(30000));

    // Two-finger spread zooms the time window in.
    final g1 = await tester.startGesture(Offset(rect.center.dx - 20, rect.center.dy), pointer: 1);
    final g2 = await tester.startGesture(Offset(rect.center.dx + 20, rect.center.dy), pointer: 2);
    await tester.pump();
    await g1.moveBy(const Offset(-45, 0));
    await g2.moveBy(const Offset(45, 0));
    await tester.pump();
    expect(find.textContaining('双指缩放'), findsOneWidget);
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('short clip does not show the zoom badge until the user pinches', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: SlidingWaveform(
                waveform: List<double>.generate(30, (i) => (i % 10) / 10.0),
                durationMs: 7300,
                positionMs: 7300,
                windowSeconds: 12,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('双指缩放'), findsNothing);
  });
}