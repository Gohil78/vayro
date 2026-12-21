# HANDOFF — continue the Vayro web/app parity work

Paste this whole file to the next engineer / AI.

## Context
- Repo: https://github.com/Gohil78/vayro (public). Commit as `Gohil78 <355988507+Gohil78@users.noreply.github.com>`.
- Working branch: `feature/parity-calls` (from `main` @ 1c6763e). Merge to `main` with a PR once CI is green.
- Web app at the repo root (`index.html`, `css/app.css`, `js/*.js`), served by GitHub Pages: https://gohil78.github.io/vayro/
- Android app: `app_flutter/` (Flutter 3.50.3, `material_ui` package instead of flutter/material). UI in `lib/ui/`, state in `lib/data/vayro_app.dart`, calls in `lib/calls/`.
- Supabase project ref `etgfticjyybdmqpduwif`. SQL must be idempotent and also appended to `supabase/vayro-setup.sql`.
- Push: FCM project `vayro-8d5b2`. Two edge functions: `push` (older; handles `message`, `call` (from `call_pings` inserts) and `broadcast`; data-only FCM) and `push-message` (new messages, notification+data). Call pushes come from `push` with data `{type:'call', title, body, chat, tag:'call'}`.
- The user's goal (Gujarati speaker): app and web must have the same features and the same WhatsApp-like look (light + dark), no mistakes. Full audit: `PARITY.md`.

## Build / test
- No local Flutter needed: `.github/workflows/flutter-android.yml` runs `flutter analyze`, `flutter test`, builds the signed APK on pushes to `feature/**`; on `main` it publishes release `latest` (asset `vayro.apk`). Release title comes from `pubspec.yaml` version.
- Web has no build step; GitHub Pages deploys `main`.

## Status
See the "Progress log" below (newest last). Anything not marked done there is still open; the "Still different" list in PARITY.md is the known remainder.

## Progress log
- 2026-12-21: audit written (PARITY.md).
