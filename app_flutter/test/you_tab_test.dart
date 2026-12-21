import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/config.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/you_tab.dart';

void main() {
  test('"Also from YG" list is valid (https links, short names)', () {
    for (final a in VayroConfig.alsoFromYg) {
      expect(a.name.trim(), isNotEmpty);
      expect(Uri.parse(a.url).scheme, 'https', reason: a.url);
      if (a.logoUrl != null) expect(Uri.parse(a.logoUrl!).scheme, 'https');
    }
  });

  for (final theme in [vayroDark, vayroLight]) {
    testWidgets('You tab cards, bubble, pill and "Also from YG" draw (${theme.brightness.name})', (tester) async {
      String? opened;
      var tapped = 0;
      const apps = [
        YgApp(name: 'One', url: 'https://example.com/1', icon: Icons.apps_rounded),
        YgApp(name: 'Two', url: 'https://example.com/2', icon: Icons.public_rounded),
      ];
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: ListView(children: [
            Row(children: [
              GlassCircleButton(icon: Icons.search_rounded, onTap: () {}),
              const Spacer(),
              GlassPill(children: [IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () {})]),
            ]),
            const ThoughtBubble(text: 'Chat me only here'),
            YouCard(items: [
              YouItem(icon: Icons.key_outlined, label: 'Account', onTap: (_) => tapped++),
              YouItem(icon: Icons.chat_bubble_outline_rounded, label: 'Chats', badge: 3, onTap: (_) {}),
              YouItem(icon: Icons.archive_outlined, label: 'Archived', value: '12', onTap: (_) {}),
            ]),
            AlsoFromYgCard(apps: apps, onOpen: (u) => opened = u),
            AlsoFromYgCard(apps: const [], onOpen: (_) {}),
          ]),
        ),
      ));
      expect(find.text('Chat me only here'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Also from YG'), findsOneWidget); // the empty list draws nothing
      await tester.tap(find.text('Account'));
      expect(tapped, 1);
      await tester.tap(find.text('Two'));
      expect(opened, 'https://example.com/2');
      expect(tester.takeException(), isNull);
    });
  }
}
