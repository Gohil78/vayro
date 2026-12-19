# Vayro Android shell (Capacitor)

Wraps the Vayro web app (the repo root) into an Android APK. Nothing here is served
to web users; GitHub Pages keeps serving the root as before.

- `capacitor.config.json` — app id `com.gohil78.vayro`, name Vayro, origin `https://localhost`.
- `scripts/prepare-www.sh` — copies the root web files into `www/` (skips android-shell, tests, screens, supabase, docs, zips).
- `scripts/make-icons.sh` — launcher icons + splash from `icons/android/ic_launcher_foreground.png` on black (falls back to `icons/icon-512.png`).
- `VayroNativePlugin.java` — `window.Capacitor.Plugins.VayroNative`: notifications, status-bar colours per theme, `keepAlive` (TransferService foreground service + wake/wifi locks during big transfers), and `fileOpen/fileWrite/fileClose` that stream big received files into Downloads/Vayro (resumable).
- `VayroMessagingService.java` — FCM service (replaces the push plugin's) that shows data-only pushes when the app is closed; muted chats skipped, hidden chats generic.
- `@capacitor/push-notifications` — native push token; needs `android/app/google-services.json` (repo file or `GOOGLE_SERVICES_JSON` secret, see main README).
- `android/app/src/main/java/com/gohil78/vayro/MainActivity.java` — black system bars, back = web history then leave, blob/data downloads saved to Downloads/Vayro, http downloads via DownloadManager. Camera/mic permission prompts, file pickers and external links are handled by Capacitor.

## Build
`.github/workflows/android.yml` runs on every push to `main` that touches app files (and on manual dispatch):
npm ci → prepare-www → `cap sync` → icons → `gradlew assembleRelease` → sign → release `latest` asset `vayro.apk`.

Download URL: https://github.com/Gohil78/vayro/releases/latest/download/vayro.apk

### Signing secrets (repo → Settings → Secrets and variables → Actions)
`ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`.
Without them the workflow only produces an unsigned, zip-aligned artifact and does not touch the release;
`publish-staged-apk.yml` can then publish an APK signed offline (pushed to the temporary branch `apk-staging`).
Always sign with the same keystore, or installed apps cannot update.
