import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/ui/widgets/swipe_reply.dart';

void main() {
  test('offset: no left swipe, damped after the threshold, capped', () {
    expect(SwipeToReply.offsetFor(-30, 64), 0);
    expect(SwipeToReply.offsetFor(40, 64), 40);
    expect(SwipeToReply.offsetFor(64, 64), 64);
    expect(SwipeToReply.offsetFor(100, 64), closeTo(64 + 36 * .35, .001));
    expect(SwipeToReply.offsetFor(1000, 64), closeTo(64 * 1.4, .001));
  });

  Future<int> swipe(WidgetTester tester, double dx, {bool enabled = true}) async {
    var replies = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          SwipeToReply(enabled: enabled, onReply: () => replies++, child: const SizedBox(height: 60, child: Text('hello'))),
        ]),
      ),
    ));
    await tester.timedDrag(find.text('hello'), Offset(dx, 0), const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    return replies;
  }

  testWidgets('swipe right past the threshold replies', (tester) async {
    expect(await swipe(tester, 120), 1);
  });

  testWidgets('short swipe, left swipe or disabled does not reply', (tester) async {
    expect(await swipe(tester, 30), 0);
    expect(await swipe(tester, -150), 0);
    expect(await swipe(tester, 150, enabled: false), 0);
  });

  testWidgets('bubble springs back after the swipe', (tester) async {
    await swipe(tester, 120);
    final tr = tester.widget<Transform>(find.ancestor(of: find.text('hello'), matching: find.byType(Transform)).first);
    expect(tr.transform.getTranslation().x, closeTo(0, 0.5));
  });
}
