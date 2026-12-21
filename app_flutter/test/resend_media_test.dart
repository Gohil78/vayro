import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/widgets/common.dart';
import 'package:vayro/ui/widgets/message_bubble.dart';

void main() {
  ChatMessage msg({bool failed = false, bool pending = false}) => ChatMessage(
        {'id': 'm1', 'sender_id': 'me', 'created_at': DateTime(2026, 12, 22, 22, 12).toUtc().toIso8601String()},
        payload: {'t': 'hi'},
        pending: pending,
      )..failed = failed;

  Future<void> pump(WidgetTester tester, ChatMessage m, {VoidCallback? onFailedTap}) => tester.pumpWidget(MaterialApp(
        theme: vayroDark,
        home: Scaffold(
          body: MessageBubble(m: m, mine: true, groupStart: true, showSender: false, memberCount: 2, onLongPress: () {}, onFailedTap: onFailedTap),
        ),
      ));

  testWidgets('a failed message shows the red ⓘ and "Tap to resend"; tap opens the options', (tester) async {
    var tapped = 0;
    await pump(tester, msg(failed: true), onFailedTap: () => tapped++);
    expect(find.byIcon(Icons.error_outline_rounded), findsWidgets);
    expect(find.text('Not sent. Tap to resend.'), findsOneWidget);
    await tester.tap(find.text('Not sent. Tap to resend.'));
    expect(tapped, 1);
  });

  testWidgets('sent / pending messages have no resend option', (tester) async {
    var tapped = 0;
    await pump(tester, msg(), onFailedTap: () => tapped++);
    expect(find.textContaining('resend'), findsNothing);
    await tester.tap(find.byType(Ticks).last, warnIfMissed: false);
    expect(tapped, 0);
    await pump(tester, msg(pending: true), onFailedTap: () => tapped++);
    expect(find.byIcon(Icons.schedule_rounded), findsWidgets);
    expect(find.textContaining('resend'), findsNothing);
  });

  test('ticks: failed wins over pending', () {
    expect(const Ticks(Tick.failed), isA<Ticks>());
  });

  group('photo size in a chat (WhatsApp / website: ~66 % wide, capped height)', () {
    const phone = Size(400, 800);
    test('landscape keeps its shape', () {
      final s = imageBubbleSize(phone, 1600, 900);
      expect(s.width, closeTo(264, .01));
      expect(s.height, closeTo(264 * 900 / 1600, .01));
    });
    test('tall portrait is capped (cropped), never huge', () {
      final s = imageBubbleSize(phone, 900, 1600);
      expect(s.width, closeTo(264, .01));
      expect(s.height, 360);
      expect(s.height, lessThanOrEqualTo(phone.height * .45));
    });
    test('very wide panorama keeps a minimum height', () {
      expect(imageBubbleSize(phone, 4000, 500).height, 120);
    });
    test('tablet width is capped at 330', () {
      expect(imageBubbleSize(const Size(1000, 1200), 1000, 1000).width, 330);
    });
    test('unknown size uses 4:3', () {
      final s = imageBubbleSize(phone, 0, 0);
      expect(s.height, closeTo(264 * 3 / 4, .01));
    });
  });
}
