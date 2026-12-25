import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/widgets/glass_nav.dart';

void main() {
  for (final theme in [vayroDark, vayroLight]) {
    testWidgets('glass tab bar draws 4 tabs, badges, and switches (${theme.brightness.name})', (tester) async {
      var index = 2;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            extendBody: true,
            body: const SizedBox.expand(),
            bottomNavigationBar: GlassNavBar(
              index: index,
              onTap: (i) => setState(() => index = i),
              tabs: const [
                GlassTab(icon: Icons.donut_large_rounded, activeIcon: Icons.donut_large_rounded, label: 'Updates', badge: 2),
                GlassTab(icon: Icons.call_outlined, activeIcon: Icons.call_rounded, label: 'Calls'),
                GlassTab(icon: Icons.chat_bubble_outline_rounded, activeIcon: Icons.chat_bubble_rounded, label: 'Chats', badge: 120),
                GlassTab(icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: 'You'),
              ],
            ),
          ),
        ),
      ));
      expect(find.text('Updates'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('99+'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      // 1.0.19: fully clear liquid glass, no blur.
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(CustomPaint), findsWidgets);
      await tester.tap(find.text('Calls'));
      await tester.pumpAndSettle();
      expect(index, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
