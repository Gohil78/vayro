// 1.0.14: a fresh install from download.html must work ("App not installed as
// package appears to be invalid"). These checks keep the build settings, the
// CI verification and the download page from drifting back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/config.dart';
import 'package:vayro/data/update_checker.dart';

void main() {
  const pk = [0x50, 0x4B, 0x03, 0x04];

  test('downloaded APK must be a complete zip', () {
    expect(apkLooksComplete(head: pk, got: 100, contentLength: 100), isTrue);
    expect(apkLooksComplete(head: pk, got: 99, contentLength: 100), isFalse, reason: 'cut off');
    expect(apkLooksComplete(head: '<!DO'.codeUnits, got: 100, contentLength: 100), isFalse, reason: 'HTML error page');
    expect(apkLooksComplete(head: const [0x50], got: 1), isFalse);
    // No Content-Length: the release size decides.
    expect(apkLooksComplete(head: pk, got: 100, releaseSize: 100), isTrue);
    expect(apkLooksComplete(head: pk, got: 50, releaseSize: 100), isFalse);
    // The server's length wins over an older cached release size (same URL, newer APK).
    expect(apkLooksComplete(head: pk, got: 120, contentLength: 120, releaseSize: 100), isTrue);
    expect(apkLooksComplete(head: pk, got: 0), isFalse);
  });

  test('release size is read from the vayro.apk asset and cached', () {
    final u = updateFromRelease({
      'name': 'Vayro Android 1.0.14',
      'body': '- fix\n---\ninstall',
      'assets': [
        {'name': 'other.zip', 'size': 1, 'browser_download_url': 'https://x/other.zip'},
        {'name': 'vayro.apk', 'size': 61234567, 'browser_download_url': 'https://x/vayro.apk'},
      ],
    })!;
    expect(u.size, 61234567);
    expect(UpdateInfo.fromJson(u.toJson())!.size, 61234567);
    expect(UpdateInfo.fromJson({'version': '1.0.1', 'apk': 'https://x'})!.size, isNull, reason: 'old cache files still load');
  });

  test('fallback download link points at the tag "latest" asset', () {
    expect(VayroConfig.updateApkUrl, 'https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk');
  });

  test('build: v1+v2+v3 signing, compressed native libs, phone ABIs only', () {
    final g = File('android/app/build.gradle.kts').readAsStringSync();
    expect(RegExp(r'enableV1Signing = true').allMatches(g).length, 2, reason: 'both signing configs (secrets + ci-signing)');
    expect(RegExp(r'enableV2Signing = true').allMatches(g).length, 2);
    expect(g, contains('useLegacyPackaging = true'));
    expect(g, contains('"armeabi-v7a", "arm64-v8a"'));
    expect(g, isNot(contains('x86_64')));
    expect(g, contains('applicationId = "com.gohil78.vayro"'), reason: 'same id, or existing phones cannot update');
  });

  test('CI verifies the APK before and after publishing', () {
    final w = File('../.github/workflows/flutter-android.yml').readAsStringSync();
    final s = File('../.github/scripts/verify-apk.sh').readAsStringSync();
    expect(w, contains('-Ptarget-platform=android-arm,android-arm64'));
    expect(w, contains('Verify the published APK'));
    expect(w, contains('--v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true'), reason: 'Gradle drops v1 for minSdk 24; apksigner re-signs with the same key');
    expect(RegExp(r'verify-apk\.sh').allMatches(w).length, greaterThanOrEqualTo(2));
    expect(w, contains('vayro-next.apk'), reason: 'upload first, then swap (no window without vayro.apk)');
    for (final needle in ['apksigner', '--min-sdk-version 24', '--min-sdk-version 18', 'v1 scheme (JAR signing): true', 'aapt2', 'dump badging', 'unzip -tq', 'zipalign']) {
      expect(s, contains(needle));
    }
  });

  test('download.html links the tag "latest" asset and says Android 7.0', () {
    final h = File('../download.html').readAsStringSync();
    expect(h, contains('href="https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk"'));
    expect(h, contains('Android 7.0 or newer'));
    expect(h, isNot(contains('Android 8.0')));
    expect(h, contains('package appears to be invalid'));
  });
}
