// 1.0.12 WhatsApp look: colours, contrast, Favourites, and a phone-size
// screenshot of bubbles + chips in dark and light.
//   VAYRO_SHOTS=1 flutter test test/whatsapp_ui_test.dart  → build/shots/*.png
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/data/favourites.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/widgets/message_bubble.dart';

double _lum(Color c) {
  double ch(double v) => v <= .03928 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  return .2126 * ch(c.r) + .7152 * ch(c.g) + .0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (la > lb ? la + .05 : lb + .05) / (la > lb ? lb + .05 : la + .05);
}

void main() {
  test('Favourites: toggle, encode, decode (same format as the website)', () {
    final s = <String>{};
    expect(Favourites.toggle(s, 'b'), isTrue);
    expect(Favourites.toggle(s, 'a'), isTrue);
    expect(Favourites.encode(s), '["a","b"]');
    expect(Favourites.toggle(s, 'b'), isFalse);
    expect(Favourites.decode('["x","y",3]'), {'x', 'y'});
    expect(Favourites.decode('nonsense'), isEmpty);
    expect(Favourites.decode(null), isEmpty);
    expect(Favourites.key('u1'), 'vayro.fav.u1');
  });

  test('WhatsApp colours and readable contrast in both themes', () {
    for (final th in [vayroDark, vayroLight]) {
      final vc = th.extension<VayroColors>()!;
      final dark = th.brightness == Brightness.dark;
      expect(th.floatingActionButtonTheme.backgroundColor, vc.accent);
      expect(th.chipTheme.selectedColor, vc.chipOn);
      expect(vc.me, dark ? const Color(0xFF005C4B) : const Color(0xFFD9FDD3));
      expect(vc.chatBg, dark ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2));
      expect(contrast(vc.meText, vc.me), greaterThan(4.5), reason: 'my bubble text ${th.brightness}');
      expect(contrast(vc.themText, vc.them), greaterThan(4.5), reason: 'their bubble text ${th.brightness}');
      expect(contrast(th.colorScheme.onSurface, th.scaffoldBackgroundColor), greaterThan(7));
      expect(contrast(vc.muted, th.scaffoldBackgroundColor), greaterThan(3), reason: 'muted ${th.brightness}');
      expect(contrast(vc.chipOnText, vc.chipOn), greaterThan(4.5), reason: 'chip ${th.brightness}');
      expect(contrast(vc.accentInk, vc.accent), greaterThan(2.5), reason: 'FAB icon ${th.brightness}');
    }
  });

  for (final th in [vayroDark, vayroLight]) {
    testWidgets('phone-size chat sample draws (${th.brightness.name})', (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final at = DateTime(2026, 12, 23, 18, 5).toUtc().toIso8601String();
      ChatMessage m(String id, String sender, String text) => ChatMessage({'id': id, 'sender_id': sender, 'created_at': at}, payload: {'t': text});
      final key = GlobalKey();
      final vc = th.extension<VayroColors>()!;
      await tester.pumpWidget(MaterialApp(
        theme: th,
        debugShowCheckedModeBanner: false,
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            appBar: AppBar(title: const Text('Vayro'), actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.photo_camera_outlined)), IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert_rounded))]),
            floatingActionButton: FloatingActionButton(onPressed: () {}, child: const Icon(Icons.add_comment_rounded)),
            body: Column(children: [
              const Padding(padding: EdgeInsets.all(12), child: TextField(decoration: InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search_rounded), isDense: true))),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final (i, l) in ['All', 'Unread', 'Favourites', 'Groups'].indexed)
                  Padding(padding: const EdgeInsets.only(left: 8), child: ChoiceChip(label: Text(l), selected: i == 0, showCheckmark: false, onSelected: (_) {})),
              ])),
              Expanded(
                child: Container(
                  color: vc.chatBg,
                  child: ListView(children: [
                    MessageBubble(m: m('1', 'u2', 'Kem cho?'), mine: false, groupStart: true, showSender: false, memberCount: 2, onLongPress: () {}),
                    MessageBubble(m: m('2', 'u1', 'Maja ma! 🙂'), mine: true, groupStart: true, showSender: false, memberCount: 2, onLongPress: () {}),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Favourites'), findsOneWidget);
      expect(find.byType(MessageBubble), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      if (Platform.environment['VAYRO_SHOTS'] == '1') {
        await tester.runAsync(() async {
          final ro = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await ro.toImage(pixelRatio: 1);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          final f = File('build/shots/whatsapp_${th.brightness.name}.png');
          await f.parent.create(recursive: true);
          await f.writeAsBytes(png!.buffer.asUint8List());
        });
      }
    });
  }
}
