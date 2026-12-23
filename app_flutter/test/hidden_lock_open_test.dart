import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/biometric.dart';

void main() {
  tearDown(() {
    Biometric.availableOverride = null;
    Biometric.authenticateOverride = null;
  });

  test('biometric overrides are used (tests / no plugin)', () async {
    Biometric.availableOverride = () async => true;
    var asked = 0;
    Biometric.authenticateOverride = (r) async {
      asked++;
      return r.isNotEmpty;
    };
    expect(await Biometric.available(), isTrue);
    expect(await Biometric.authenticate('Unlock hidden chats'), isTrue);
    expect(await Biometric.authenticate('Unlock hidden chats'), isTrue);
    expect(asked, 2, reason: 'asks every time, nothing is remembered');
  });

  test('no plugin in unit tests: not available, authenticate is false', () async {
    expect(await Biometric.available(), isFalse);
    expect(await Biometric.authenticate('x'), isFalse);
  });
}
