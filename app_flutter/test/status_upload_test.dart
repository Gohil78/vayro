import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vayro/data/status_uploads.dart';
import 'package:vayro/ui/status_screens.dart';
import 'package:vayro/ui/theme.dart';

StatusUpload _u(String id) => StatusUpload(id: id, kind: 'image', path: '/x/$id.jpg', name: '$id.jpg');

void main() {
  test('add returns at once; progress, success removes, failure stays for retry', () async {
    final gates = <String, Completer<String?>>{};
    final progress = <String, void Function(double)>{};
    final q = StatusUploadQueue((u, p) {
      progress[u.id] = p;
      return (gates[u.id] = Completer<String?>()).future;
    });
    var notes = 0;
    q.addListener(() => notes++);
    final a = q.add(_u('a'));
    final b = q.add(_u('b'));
    expect(q.items, [a, b]);
    expect(uploadSummary(q.items).running, 2);
    progress['a']!(1.0);
    progress['b']!(0.5);
    expect(uploadSummary(q.items).progress, closeTo(.75, 1e-9));
    expect(percentText(.756), '75%');
    gates['a']!.complete(null);
    gates['b']!.complete('No connection');
    await Future<void>.delayed(Duration.zero);
    expect(q.items, [b]);
    expect(b.state, UploadState.failed);
    expect(b.error, 'No connection');
    final s = uploadSummary(q.items);
    expect((s.running, s.failed), (0, 1));
    // retry runs it again from 0
    q.retry(b);
    expect(b.state, UploadState.running);
    expect(b.progress, 0);
    gates['b']!.complete(null);
    await Future<void>.delayed(Duration.zero);
    expect(q.items, isEmpty);
    expect(notes, greaterThan(3));
  });

  test('a thrown error fails the upload; discard drops it even while running', () async {
    final gate = Completer<String?>();
    final q = StatusUploadQueue((u, p) async {
      if (u.id == 'x') throw StateError('boom');
      return gate.future;
    });
    final x = q.add(_u('x'));
    await Future<void>.delayed(Duration.zero);
    expect(x.state, UploadState.failed);
    expect(x.error, contains('boom'));
    q.discard(x);
    final y = q.add(_u('y'));
    q.discard(y);
    gate.complete('late error');
    await Future<void>.delayed(Duration.zero);
    expect(q.items, isEmpty);
  });

  test('percent text clamps', () {
    expect(percentText(-1), '0%');
    expect(percentText(2), '100%');
    expect(uploadSummary(const []).progress, 0);
  });

  for (final theme in [vayroLight, vayroDark]) {
    testWidgets('upload ring draws running and failed (${theme.brightness.name})', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Row(children: [
            UploadRing(progress: .4, failed: false, child: CircleAvatar()),
            UploadRing(progress: null, failed: true, child: CircleAvatar()),
          ]),
        ),
      ));
      final rings = tester.widgetList<CircularProgressIndicator>(find.byKey(const ValueKey('upload-ring'))).toList();
      expect(rings.map((r) => r.value), [.4, 1]);
      expect(find.byIcon(Icons.priority_high_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
