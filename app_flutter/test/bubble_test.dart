import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/widgets/message_bubble.dart';
import 'package:vayro/util/format.dart';

/// WhatsApp-style bubbles: a short message is only as wide as its text, with
/// the time on the same line; long text wraps and never goes under the time.
void main() {
  final at = DateTime(2026, 12, 21, 21, 5);

  ChatMessage msg(String text, {bool edited = false, bool deleted = false}) => ChatMessage(
        {
          'id': 'm1',
          'sender_id': 'u1',
          'created_at': at.toUtc().toIso8601String(),
          if (edited) 'edited_at': at.toUtc().toIso8601String(),
        },
        payload: {'t': text},
        deleted: deleted,
      );

  Future<void> pump(WidgetTester tester, ThemeData theme, ChatMessage m, {required bool mine, bool starred = false, double width = 400}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: ListView(children: [
          MessageBubble(m: m, mine: mine, groupStart: true, showSender: false, memberCount: 2, starred: starred, onLongPress: () {}),
        ]),
      ),
    ));
  }

  Rect bubbleRect(WidgetTester tester) => tester.getRect(find.descendant(of: find.byType(MessageBubble), matching: find.byType(Container)).first);

  /// The visible time (the last one; the first is the invisible spacer copy).
  Rect timeRect(WidgetTester tester) => tester.getRect(find.text(fmtTime(at)).last);

  for (final theme in [vayroDark, vayroLight]) {
    for (final mine in [true, false]) {
      final who = '${mine ? 'sent' : 'received'}, ${theme.brightness.name}';

      for (final word in ['hi', 'bhai', 'કેમ છો', 'नमस्ते', '😀 ok']) {
        testWidgets('short "$word" is one line, time inline ($who)', (tester) async {
          await pump(tester, theme, msg(word), mine: mine);
          final b = bubbleRect(tester);
          final txt = tester.getRect(find.textContaining(word));
          final time = timeRect(tester);
          expect(b.height, lessThan(44), reason: 'one line, not two');
          // (Tests draw every letter as a 16 px square, so widths are larger than on a phone.)
          // text + gap + time (+ ticks) + padding, nothing more
          expect(b.width, lessThanOrEqualTo(txt.width + 8 + time.width + (mine ? 18 : 0) + 20 + 2), reason: 'as wide as the text, not the screen');
          expect(b.width, lessThan(400 * .8 - 20));
          expect(time.left, greaterThan(txt.left + 8), reason: 'time to the right of the text');
          expect((time.bottom - txt.bottom).abs(), lessThan(6), reason: 'time on the same line');
          expect(time.right, lessThanOrEqualTo(b.right - 9));
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('edited + starred markers stay inline ($who)', (tester) async {
        await pump(tester, theme, msg('hi', edited: true), mine: mine, starred: true);
        final b = bubbleRect(tester);
        expect(b.height, lessThan(44));
        expect(find.byIcon(Icons.star_rounded), findsWidgets);
        expect(find.textContaining('edited'), findsWidgets);
        expect(tester.takeException(), isNull);
      });

      testWidgets('long text wraps inside 80% and the time stays at the bottom right ($who)', (tester) async {
        final long = List.filled(30, 'hello').join(' ');
        await pump(tester, theme, msg(long), mine: mine);
        final b = bubbleRect(tester);
        final time = timeRect(tester);
        expect(b.width, lessThanOrEqualTo(400 * .8 + .5));
        expect(b.height, greaterThan(60));
        expect(time.right, lessThanOrEqualTo(b.right - 9));
        expect(time.bottom, lessThanOrEqualTo(b.bottom));
        expect(tester.takeException(), isNull);
      });

      testWidgets('deleted message keeps the time inline ($who)', (tester) async {
        await pump(tester, theme, msg('hi', deleted: true), mine: mine, width: 800);
        expect(bubbleRect(tester).height, lessThan(44));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('RTL text does not overflow', (tester) async {
    await pump(tester, vayroLight, msg('مرحبا بك'), mine: false);
    expect(bubbleRect(tester).height, lessThan(44));
    expect(tester.takeException(), isNull);
  });

  testWidgets('received bubble sits on the left, sent on the right', (tester) async {
    await pump(tester, vayroLight, msg('hi'), mine: false);
    expect(bubbleRect(tester).left, lessThan(50));
    await pump(tester, vayroLight, msg('hi'), mine: true);
    expect(bubbleRect(tester).right, greaterThan(350));
  });
}
