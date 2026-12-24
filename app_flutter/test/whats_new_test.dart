// 1.0.17: "What's new" after an update, from one source (CHANGELOG.md →
// scripts/gen-whats-new.mjs → assets/whats_new.json + README.md section).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/data/whats_new.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/whats_new_sheet.dart';

bool get _hasNode {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  final pubVersion = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;
  final all = WhatsNew.parse(File('assets/whats_new.json').readAsStringSync());

  test('generated files match CHANGELOG.md (node scripts/gen-whats-new.mjs --check)', () {
    final r = Process.runSync('node', ['../scripts/gen-whats-new.mjs', '--check']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
  }, skip: _hasNode ? false : 'node is not installed');

  test('the app version has a What\'s new entry, in the app and the README', () {
    final e = WhatsNew.entryFor(all, pubVersion);
    expect(e, isNotNull, reason: 'CHANGELOG.md needs "## $pubVersion" with "- " items');
    expect(e!.items, isNotEmpty);
    expect(File('../README.md').readAsStringSync(), contains('### $pubVersion'));
    expect(File('pubspec.yaml').readAsStringSync(), contains('assets/whats_new.json'));
  });

  test('entry lookup and show-once rules', () {
    final list = [
      const WhatsNewEntry(version: '1.0.17', items: ['a']),
      const WhatsNewEntry(version: '1.0.16'),
    ];
    expect(WhatsNew.entryFor(list, '1.0.17+100014')?.version, '1.0.17');
    expect(WhatsNew.entryFor(list, '1.0.16'), isNull, reason: 'no items: nothing to show');
    expect(WhatsNew.entryFor(list, null), isNull);
    final e = list.first;
    expect(WhatsNew.shouldShow(installed: '1.0.17', lastSeen: '1.0.16', signedIn: true, entry: e), isTrue);
    expect(WhatsNew.shouldShow(installed: '1.0.17', lastSeen: null, signedIn: true, entry: e), isTrue, reason: 'updating from an app before 1.0.17');
    expect(WhatsNew.shouldShow(installed: '1.0.17+100014', lastSeen: '1.0.17', signedIn: true, entry: e), isFalse, reason: 'once per version');
    expect(WhatsNew.shouldShow(installed: '1.0.17', lastSeen: null, signedIn: false, entry: e), isFalse, reason: 'not on the login screen');
    expect(WhatsNew.shouldShow(installed: '1.0.17', lastSeen: null, signedIn: true, entry: null), isFalse);
    expect(WhatsNew.parse('not json'), isEmpty);
  });

  for (final theme in [vayroLight, vayroDark]) {
    testWidgets('What\'s new sheet draws (${theme.brightness.name})', (tester) async {
      tester.view.physicalSize = const Size(360, 740) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final e = WhatsNew.entryFor(all, pubVersion)!;
      await tester.pumpWidget(MaterialApp(theme: theme, home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: WhatsNewSheet(entry: e)))));
      expect(tester.takeException(), isNull);
      expect(find.text("What's new"), findsOneWidget);
      expect(find.text(e.items.first), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);
    });
  }
}
