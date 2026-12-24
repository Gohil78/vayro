#!/usr/bin/env bash
# Checks an APK the way a phone would before installing it (1.0.14).
#   verify-apk.sh <file.apk> [expected-sha256]
# Fails when: the file is not a complete zip, it is too small / too big, the
# signature does not verify for Android 7.0+ (minSdk 24), the v1 (JAR) or v2
# signature is missing, or aapt2 cannot read the manifest. Prints the
# package / version / ABIs so the log shows what was published.
set -euo pipefail
APK="$1"; WANT_SHA="${2:-}"
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
size=$(stat -c %s "$APK")
sha=$(sha256sum "$APK" | cut -d' ' -f1)
echo "APK: $APK  size=$size bytes  sha256=$sha"
if [ -n "$WANT_SHA" ] && [ "$sha" != "$WANT_SHA" ]; then echo "::error::sha256 differs from the built APK ($WANT_SHA)"; exit 1; fi
# 1. Size: a truncated download or an HTML error page is tiny; the limit keeps
#    the APK small enough for slow mobile downloads.
if [ "$size" -lt 20000000 ]; then echo "::error::APK is only $size bytes (truncated or not an APK)"; exit 1; fi
if [ "$size" -gt 100000000 ]; then echo "::error::APK is $size bytes (> 100 MB)"; exit 1; fi
# 2. Complete zip with every entry readable (CRC check).
unzip -tq "$APK" > /dev/null || { echo "::error::zip test failed (corrupt APK)"; exit 1; }
"$BT/zipalign" -c 4 "$APK" > /dev/null || { echo "::error::not zipaligned"; exit 1; }
# 3. Signatures, checked for every Android version the app supports.
OUT=$("$BT/apksigner" verify --verbose --print-certs --min-sdk-version 24 "$APK")
echo "$OUT" | grep -E "^Verif|Signer #1 certificate (DN|SHA-256)"
# apksigner only checks v1 for Android < 7.0, so check the JAR signature that way.
V1=$("$BT/apksigner" verify --verbose --min-sdk-version 18 "$APK")
echo "$V1" | grep -q "Verified using v1 scheme (JAR signing): true" || { echo "::error::no valid v1 (JAR) signature"; exit 1; }
echo "v1 (JAR) signature: valid"
echo "$OUT" | grep -q "Verified using v2 scheme (APK Signature Scheme v2): true" || { echo "::error::no v2 signature"; exit 1; }
# 4. The manifest parses (what the phone's installer reads first).
B=$("$BT/aapt2" dump badging "$APK")
echo "$B" | grep -E "^(package|sdkVersion|targetSdkVersion|native-code|application-label):"
echo "$B" | grep -q "^package: name='com.gohil78.vayro'" || { echo "::error::wrong package name"; exit 1; }
if echo "$B" | grep -q "testOnly"; then echo "::error::testOnly APK cannot be installed from a file"; exit 1; fi
if unzip -l "$APK" | grep -q " lib/x86_64/"; then echo "::warning::APK still contains x86_64 libraries"; fi
echo "APK OK"
