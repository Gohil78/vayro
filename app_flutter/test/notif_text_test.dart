import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/push/notifier.dart';

void main() {
  test('text message reads like WhatsApp', () {
    final n = notifTextFor(senderName: 'Ravi', kind: 'text', payload: {'t': 'Hi there'});
    expect(n.title, 'Ravi');
    expect(n.body, 'Hi there');
    expect(n.isFile, isFalse);
  });

  test('file → "Open the app" with name and size', () {
    final n = notifTextFor(senderName: 'Ravi', kind: 'doc', payload: {
      't': '',
      'm': {'name': 'movie.mkv', 'size': 734003200, 'p2p': {'id': 'x', 'sec': 'y'}},
    });
    expect(n.title, 'Open the app');
    expect(n.body, 'Ravi is trying to send you a file (movie.mkv, 700 MB)');
    expect(n.isFile, isTrue);
  });

  test('photo upload also counts as a file; voice note does not', () {
    expect(notifTextFor(senderName: 'A', kind: 'image', payload: {'m': {'name': 'IMG_1.jpg', 'size': 2048}}).body,
        'A is trying to send you a file (IMG_1.jpg, 2 KB)');
    final v = notifTextFor(senderName: 'A', kind: 'voice', payload: {'t': '', 'm': {'name': 'voice-note', 'dur': 3}});
    expect(v.body, '🎤 Voice message');
  });
}
