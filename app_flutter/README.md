# Vayro — native app (Flutter)

Native Android app for Vayro (iOS-ready code; iPhone users keep using the website for now).
It talks to the **same Supabase backend** and uses the **same end-to-end encryption format**
as the website (`../js/crypto.js`, ported in `lib/crypto/e2e.dart`), so app users and website
users chat with each other.

- `lib/crypto/e2e.dart` — ECDH P-256 + HKDF-SHA256 + AES-256-GCM, byte for byte like crypto.js
- `lib/data/` — session, device key, chats, sending, encrypted media upload/download
- `lib/push/` — FCM data pushes, decrypted on the phone, WhatsApp-style notifications
- `lib/ui/` — screens (Material 3, black and off-white themes)
- `test/crypto_interop_test.dart` — runs the website's real crypto.js in Node and checks both directions

Build: see `../README-FLUTTER.md` and `../.github/workflows/flutter-android.yml`.

```bash
flutter pub get
flutter analyze
flutter test          # needs node 20+ for the crypto check
flutter run           # debug on a phone
```
