// Fingerprint / face unlock for hidden chats (local_auth). The Vayro PIN or
// password (HiddenLock) is always there as the fallback.
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

class Biometric {
  static final _auth = LocalAuthentication();

  /// Tests replace these.
  @visibleForTesting
  static Future<bool> Function()? availableOverride;
  @visibleForTesting
  static Future<bool> Function(String reason)? authenticateOverride;

  /// The phone has a fingerprint / face enrolled.
  static Future<bool> available() async {
    final o = availableOverride;
    if (o != null) return o();
    try {
      if (!await _auth.isDeviceSupported()) return false;
      if (!await _auth.canCheckBiometrics) return false;
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Shows the system prompt. False when cancelled, failed or unavailable.
  static Future<bool> authenticate(String reason) async {
    final o = authenticateOverride;
    if (o != null) return o(reason);
    try {
      return await _auth.authenticate(localizedReason: reason, biometricOnly: true);
    } catch (_) {
      return false;
    }
  }
}
