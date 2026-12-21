import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:vayro/data/update_checker.dart';
import 'package:vayro/ui/theme.dart';
import 'package:vayro/ui/update_card.dart';

void main() {
  test('versions: parse and compare', () {
    expect(parseVersion('Vayro Android 1.0.6'), [1, 0, 6]);
    expect(parseVersion('v1.2'), [1, 2, 0]);
    expect(parseVersion('1.0.5+100002'), [1, 0, 5]);
    expect(parseVersion('latest'), isNull);
    expect(isNewerVersion('1.0.6', '1.0.5'), isTrue);
    expect(isNewerVersion('1.1.0', '1.0.9'), isTrue);
    expect(isNewerVersion('1.0.10', '1.0.9'), isTrue);
    expect(isNewerVersion('1.0.5', '1.0.5'), isFalse);
    expect(isNewerVersion('1.0.4', '1.0.5'), isFalse);
    expect(isNewerVersion('1.0.6', null), isFalse, reason: 'unknown installed version: never nag');
    expect(isNewerVersion(null, '1.0.5'), isFalse);
  });

  test('GitHub release JSON → update (title, notes before ---, vayro.apk asset)', () {
    final u = updateFromRelease({
      'tag_name': 'latest',
      'name': 'Vayro Android 1.0.6',
      'html_url': 'https://github.com/Gohil78/vayro/releases/tag/latest',
      'body': "## What's new in 1.0.6\n- **Update** button in You\n* Short messages: smaller bubbles\n\n---\nBuild 100123 from abc1234.",
      'assets': [
        {'name': 'other.zip', 'browser_download_url': 'https://example.com/other.zip'},
        {'name': 'vayro.apk', 'browser_download_url': 'https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk'},
      ],
    });
    expect(u, isNotNull);
    expect(u!.version, '1.0.6');
    expect(u.apkUrl, endsWith('/vayro.apk'));
    expect(u.notes, '• Update button in You\n• Short messages: smaller bubbles');
    expect(releaseNotes('## Fixes\n- one'), 'Fixes\n• one', reason: 'other headings stay');
    expect(releaseNotes('Plain text only'), 'Plain text only');
    expect(releaseNotes(null), '');
    expect(updateFromRelease({'name': 'Vayro Android 1.0.6', 'assets': []}), isNull, reason: 'no apk');
    expect(updateFromRelease({'name': 'nightly', 'tag_name': 'latest', 'assets': []}), isNull);
    // round trip of the 6-hour cache
    final back = UpdateInfo.fromJson(u.toJson())!;
    expect(back.version, u.version);
    expect(back.notes, u.notes);
  });

  for (final theme in [vayroDark, vayroLight]) {
    testWidgets('You tab update banner + card (${theme.brightness.name})', (tester) async {
      final c = UpdateChecker.instance;
      Future<void> pump() => tester.pumpWidget(ChangeNotifierProvider.value(
            value: c,
            child: MaterialApp(theme: theme, home: Scaffold(body: ListView(children: const [UpdateBanner(), UpdateCard()]))),
          ));

      c.debugSet(installedVersion: '1.0.6');
      await pump();
      expect(find.textContaining('Update available'), findsNothing);
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.textContaining('1.0.6'), findsOneWidget);

      c.debugSet(installedVersion: '1.0.5', update: const UpdateInfo(version: '1.0.6', notes: '• In-app updates', apkUrl: 'https://example.com/vayro.apk'));
      await pump();
      expect(find.text('Update available — v1.0.6'), findsNWidgets(2)); // banner + card
      expect(find.text('• In-app updates'), findsOneWidget);
      expect(find.text('Update'), findsNWidgets(2));
      expect(find.text('You have v1.0.5'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // An old cached update that is not newer than the installed app shows nothing.
      c.debugSet(installedVersion: '1.0.6', update: const UpdateInfo(version: '1.0.6', notes: '', apkUrl: 'https://example.com/vayro.apk'));
      await pump();
      expect(find.textContaining('Update available'), findsNothing);
    });
  }
}
