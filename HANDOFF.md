# HANDOFF — continue the Vayro web/app parity work

Paste this whole file to the next engineer / AI.

## Context
- Repo: https://github.com/Gohil78/vayro (public). Commit as `Gohil78 <355988507+Gohil78@users.noreply.github.com>`.
- Branches: work on a new `feature/**` branch from `main`. Merge to `main` with a PR once CI is green. 1.0.6 = PR #5; 1.0.7 = PR #6 (branch `feature/whatsapp-parity-2`), merged @ b1f35d7.
- Web app at the repo root (`index.html`, `css/app.css`, `js/*.js`), served by GitHub Pages: https://gohil78.github.io/vayro/
- Android app: `app_flutter/` (Flutter 3.50.3, `material_ui` package instead of flutter/material). UI in `lib/ui/`, state in `lib/data/vayro_app.dart`, calls in `lib/calls/`.
- Supabase project ref `etgfticjyybdmqpduwif`. SQL must be idempotent and also appended to `supabase/vayro-setup.sql`.
- Push: FCM project `vayro-8d5b2`. Two edge functions: `push` (older; handles `message`, `call` (from `call_pings` inserts) and `broadcast`; data-only FCM) and `push-message` (new messages, notification+data). Call pushes come from `push` with data `{type:'call', title, body, chat, tag:'call'}`.
- The user's goal (Gujarati speaker): app and web must have the same features and the same WhatsApp-like look (light + dark), no mistakes. Full audit: `PARITY.md`.

## Build / test
- No local Flutter needed: `.github/workflows/flutter-android.yml` runs `flutter analyze`, `flutter test`, builds the signed APK on pushes to `feature/**`; on `main` it publishes release `latest` (asset `vayro.apk`). Release title "Vayro Android <pubspec version>", body = the `## <version>` section of `CHANGELOG.md` + install notes after a `---` line.
- Local Flutter (optional): the sandbox is aarch64; Flutter 3.50.3 linux tarball + replace `bin/cache/dart-sdk` with the Dart 3.14.3 linux-arm64 SDK works; unset http(s)_proxy and set NO_PROXY=127.0.0.1,localhost for `flutter test`.
- Releasing: bump `version:` in `app_flutter/pubspec.yaml` + add a CHANGELOG.md section, merge to main (README-FLUTTER.md §4a).
- Web has no build step; GitHub Pages deploys `main`.

## Status
See the "Progress log" below (newest last). Anything not marked done there is still open; the "Still different" list in PARITY.md is the known remainder.

## Progress log
- 2026-12-21: audit written (PARITY.md).
- 2026-12-21: App calls shipped in code: `lib/calls/call_manager.dart` (signalling over `inbox:<uid>` via Realtime REST broadcast, same shapes as js/calls.js, re-offer 4 s, 45 s timeout, `call_pings` insert, call log in secure storage `vayro.calls.<uid>`), `lib/calls/call_screen.dart` (overlay above all routes via MaterialApp.builder). Ringing from push: `Notifier.showIncomingCall` (channel `call_ring`, full-screen intent, insistent). Chat: call buttons, search (`lib/ui/chat_search.dart`), starred per chat, hide, safety number, emoji button, jump-to-latest, e2e pill, key-change notice, tap quote to jump, links. Profile: voice/video. Calls tab: log + missed badge. You → Account: download my data, delete account. Chats header: camera shortcut. Version 1.0.5; CI release title now read from pubspec.
- 2026-12-21: Web: change password, invite a friend, Get the Android app, Also from YG (yg_apps), Automatic theme. sw.js cache bumped to hush-v3.1.0.
- Next: get CI green on feature/parity-calls (analyze/test/build), open PR → merge → confirm release `latest` asset `vayro.apk` updated. Then real-phone tests (see PARITY.md).
- 2026-12-21 (branch `feature/update-check`, version 1.0.6):
  - Bubble fix: 1.0.5 still put the time on its own line for short messages (RenderWrap's max intrinsic width ignores `spacing`, so IntrinsicWidth made the Wrap 8 px too narrow). New `InlineMeta` (invisible copy of the time at the end of the text, visible time at bottom-right) for text, deleted and undecryptable messages, sent and received, edited/starred; `test/bubble_test.dart` (EN, Gujarati, Hindi, emoji, RTL, long text).
  - Verified: call buttons (video + voice) in the 1:1 chat header (hidden when blocked) and Voice/Video on the contact profile are in the code since 1.0.5.
  - In-app update: `lib/data/update_checker.dart` (GitHub API `releases/tags/latest`, version from the release name vs package_info_plus, 6 h throttle cached in app support `update-check.json`, silent offline, download to cache + `OpenFilex` APK installer, browser fallback), `lib/ui/update_card.dart` (banner, card with What's new, Update button, Check for updates), You tab badge, Help → Check for updates, `REQUEST_INSTALL_PACKAGES`. Tests `test/update_test.dart`. Strings in app_gu/app_hi.
  - Web: "New version available — Reload" bar on `controllerchange` (only when a previous SW controlled the page), `reg.update()` on tab focus + every 30 min; sw.js `hush-v3.2.0`, install fetches with `cache: 'reload'`.
  - CI: release body from CHANGELOG.md; warning when the version has no CHANGELOG section; CHANGELOG.md in trigger paths.
  - Done: CI green (analyze, 59 tests, signed APK), PR #5 merged, main run 50843154074 published release `latest` = "Vayro Android 1.0.6" (build 100026) with vayro.apk and the CHANGELOG notes. Pages serves sw.js hush-v3.2.0. The earlier 1.0.5 main run (50825902554, attempt 2) also succeeded.
  - Next: phones on ≤1.0.5 install 1.0.6 by hand once (no update checker before 1.0.6); test on a real phone: bubbles, calls (two accounts, app ⇄ web), Update button (installer prompt). Then the PARITY.md "Still different" list (big files >50 MB p2p, call foreground service, Accept/Decline on the ring notification, Official row in chat list, offline bar, sign out & wipe).

- 2026-12-22 (branch `feature/whatsapp-parity-2`, version 1.0.7):
  - App (commit 0635927): big files phone-to-phone (`lib/data/p2p.dart`, same protocol as js/p2p.js), Status (`lib/data/status_store.dart`, `lib/ui/status_screens.dart`), group admins (`lib/data/group_rules.dart`, `GroupInfoScreen`), resend failed, WhatsApp composer, smaller photos. Chat list now shows group notices as their line (`lastPreview`).
  - Web: glass tab slider, inline time, Resend, WhatsApp composer (3bc7c88); then `groupNoticeText` + group RPC helpers in `js/app.js`; WhatsApp-style group info (`showMembers` in `js/chatview.js`: add / remove / make or dismiss admin / exit / mute / clear; admin actions and Exit hidden when `vayro_group_meta` fails); `js/status.js` (Status in the Updates tab, same tables / bucket / encryption as the app; "Status" in the ⋯ menu on desktop; hidden with "Status will appear here after the next server update." until the SQL runs); `uploadEncrypted(..., bucket)`; 48 new strings in `js/i18n-dict.js`; `sw.js` hush-v3.3.0 (+ status.js precached); "New group" in web settings.
  - Tests: `app_flutter/test/status_interop_test.dart` + `test/js/status.mjs` (web ⇄ app status encryption, both ways). Local: `flutter analyze` clean, `flutter test` 88 passed; `node --check` on all JS; jsdom smoke test of status section / viewer / text editor / group info (scratch, not committed).
  - **Owner must still run** `supabase/migrations/2026-12-22-groups-status.sql` (also in `supabase/vayro-setup.sql`) in the Supabase SQL editor. Until then: no Status (both clients show the note), no group admin actions or Exit group (read-only member list).
  - Next: run the SQL; real-phone tests (status app ⇄ web, group add/remove/admin/exit, big files between two phones, calls); then the PARITY.md "Still different" list.
  - Done: CI green on push (run 51033587320) and PR (51033793302); PR #6 merged (merge commit b1f35d7); main run 51034948363 published release `latest` = "Vayro Android 1.0.7" with `vayro.apk` (https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk); Pages deploy succeeded and serves sw.js `hush-v3.3.0` and js/status.js.

- 2026-12-23 (branch `feature/offline-status-ring`, version 1.0.8):
  - App (c3de9d9): offline mode (`offline_cache.dart`, `outbox.dart`, `avatar_cache.dart`), status rings, "Waiting for network…" line.
  - Web: `js/offline.js` (`addCachedMsg`, encrypted IndexedDB cache), `status.js` loadCached/save/reset, chatview falls back to cached messages offline, outbox uses `app.netState`, sw.js `hush-v3.4.0` (+ offline.js, `hush-avatars` cache for public avatars, wiped on sign out), CSS `.net-line`, `.spinner.tiny`, subtle `.offline-bar`.
  - Tests: flutter analyze clean, flutter test 102 passed; headless harness `/workspace/work/pw/offline.mjs` (offline reload shows cached list + messages, header line, back online after probe) all pass.


## Progress log 2026-12-23 (after 1.0.8)
- Phase A done: PR #7 merged (9abbc4b), release latest = Vayro Android 1.0.8, Pages sw.js hush-v3.4.0.
- Branch feature/stay-signed-in-1.0.9 (7850f26): B1 stay signed in, B2 swipe to reply, B3 fingerprint/PIN every time for hidden chats (FlutterFragmentActivity, AppCompat theme), B4 large-file streaming/resume/TransferService. CI on 7850f26 not yet confirmed.
- B5 admin panel WIP is on branch wip/admin-panel (not CI-triggered): admin_api.dart, admin_screen.dart, admin_test.dart (fails: "A Timer is still pending" from delayed dialog controller dispose), you_tab row gated on is_admin. Merge it into the feature branch after fixing the test.
- Still to do: B6 login with key, B7 status viewer + background upload, B8 Public/Private accounts (+SQL migration file for the user to run; no Supabase token available), B9 WhatsApp-exact UI overhaul. Then 1.0.9 (split 1.0.10 if needed), PR, merge, verify release + new sw.js cache version.
- Tooling: Flutter 3.50.3 tarball in /tmp/flutter with Dart 3.14.3 linux-arm64 sdk swapped in and flutter_tools.snapshot deleted; run flutter test in batches (~115 s per shell call). Playwright Chromium with LD_LIBRARY_PATH to extracted libatk/libatspi/libxcomposite/libxdamage in /tmp/xlibs. Every t() string needs app_gu.json + app_hi.json entries.

## Progress log 2026-12-23 (evening run)
- 1.0.9: PR #8 merged (2e45064), main run 51338921581 green, release latest = "Vayro Android 1.0.9", Pages served hush-v3.5.0.
- 1.0.10: B6 Email-code sign in (app) + B7 status video/background upload (app + web). PR #9 merged (ea6b1d1), release latest = "Vayro Android 1.0.10", Pages hush-v3.6.0.
  - Open question for the owner: what "key login" means. Neither client had one; B6 was built as "Email code" (one-time code from email, no password).
- SQL (owner must run in the Supabase SQL editor): `supabase/migrations/2026-12-23-private-accounts.sql` (also section G at the end of `supabase/vayro-setup.sql`). Needs sections A and F of vayro-setup.sql (vayro_is_blocked, vayro_is_contact). Adds profiles.account_type, contact_requests (+ realtime), vayro_account_type, vayro_can_reach, vayro_request_contact, vayro_answer_request. Existing 1:1 chat partners count as accepted.
  - Not enforced on the server yet: start_direct_chat itself does not check vayro_can_reach (its body is not in the repo), and profiles RLS still lets signed-in users read photo/About; hiding is done by both clients. A follow-up could wrap start_direct_chat with a vayro_can_reach check once its definition is known.
- 1.0.11: B8 private accounts (app `lib/data/privacy.dart`, `lib/ui/requests_screen.dart`; web `js/privacy.js`): You → Account → Account privacy (Public/Private), "Request sent", Requests row in Chats + Accept/Decline, photo/About hidden until accepted, everyone public until the SQL runs. Tests `test/privacy_test.dart`, `test/privacy_interop_test.dart` (+ `test/js/privacy.mjs`). PR #10 merged (6b9ef73), sw.js hush-v3.7.0.
- 1.0.12 (branch `feature/whatsapp-ui-1.0.12`): B9 part 1 — WhatsApp colours dark + light (app `lib/ui/theme.dart` VayroColors gained accent/accentInk/chatBg/chipOn/chipOnText/chipOff/field; web CSS vars --chat-bg/--chip-on/--chip-on-text/--field/--head), Chats top bar "Vayro" + camera + ⋮ menu (New group, Starred, Requests, Read all), green FAB for New chat, chips All/Unread/Favourites/Groups, Favourites (device-local: secure storage / localStorage key `vayro.fav.<uid>`, JSON sorted list) via chat long-press, green unread time, chat wallpaper colour, WhatsApp composer/header colours. Tests `test/whatsapp_ui_test.dart` (colours, contrast, Favourites, phone-size sample; `VAYRO_SHOTS=1` writes build/shots/*.png). Web screenshots via `/workspace/work/pw/shot.py` (Playwright headless shell; LD_LIBRARY_PATH=/tmp/xlibs/root/usr/lib/aarch64-linux-gnu with libatk/libatspi/libXcomposite/libXdamage/libXRes debs from deb.debian.org trixie).
- B9 still open (part 2): bubble tails + exact WhatsApp bubble radii/padding, chat header layout (back, avatar, name/online, video, call, ⋮), composer exact layout (emoji inside pill, attach, camera, mic), WhatsApp-style icons in bottom nav (Chats/Updates/Calls/You), profile screen and settings lists in WhatsApp layout, Favourites sync across devices (needs chat_prefs.favourite column), web top bar/FAB on mobile (mobile CSS hides .fab), golden screenshots committed per screen.
- Tooling this run: Flutter 3.50.3 tarball extracted with python (no xz binary), Dart 3.14.3 arm64 SDK swapped in, flutter_tools.snapshot deleted.

## Progress log 2026-12-24 (releases 1.0.14–1.0.17)
- 1.0.14 (fresh-install APK fix): PR #13 merged (0a1cd5e). CI re-signs with apksigner v1+v2+v3 using the same key (Gradle drops v1 for minSdk 24); "Verify the published APK" passed: vayro.apk 47,650,431 bytes, v1 valid (checked with min-sdk 18), v2+v3 true. Pages sw.js hush-v3.10.0.
- 1.0.15 (private accounts fix): PR #14 merged (29cb2fd), release "Vayro Android 1.0.15", vayro.apk 47,666,815 bytes, same signature checks. Pages sw.js hush-v3.11.0. SQL already live.
- 1.0.16 (Add members sheet header, Requests row, compact Accept): PR #15 merged (bbd0735). App only, no web change, so sw.js stays hush-v3.11.0.
- 1.0.17 (What's new sheet): CHANGELOG.md is the one source. `node scripts/gen-whats-new.mjs` writes app_flutter/assets/whats_new.json + the README "What's new" section; CI runs it with `--check`. Every CHANGELOG version needs a `ગુજરાતી:` line. App shows the sheet once after an update and from You → Help and feedback → What's new. Tests: test/whats_new_test.dart.
- Release check each time: CI log of the main run, step "Verify the published APK" (size, versionName, v1/v2/v3), then `curl https://gohil78.github.io/vayro/sw.js` for the cache version.
- Not started: UI redesign (B9 part 2 leftovers). Open question for the owner: what "key login" means.

## Prompt for the next run
Continue Vayro (repo Gohil78/vayro). Read HANDOFF.md and PARITY.md first. Commit as Gohil78 <355988507+Gohil78@users.noreply.github.com>. Commit and push after every finished item.
1. If 1.0.12 (branch feature/whatsapp-ui-1.0.12) is not merged yet: get CI green, PR to main (draft=false), merge, verify release latest = "Vayro Android 1.0.12" and Pages sw.js hush-v3.8.0.
2. B9 part 2 (list above) as 1.0.13: WhatsApp-exact bubbles/tails, chat header, composer, bottom-nav icons, profile + settings lists, web matching; flutter screenshots (VAYRO_SHOTS=1) and headless Chromium at 412x860, dark + light. Bump version + CHANGELOG + sw.js (hush-v3.9.0), PR, merge, verify release.
3. Ask the owner what "key login" means (B6 shipped as Email code).
Rules: never break existing features or E2E encryption; tests for new logic; node --check on all JS; flutter analyze + flutter test twice; CI green; PR merged; release verified. New SQL = idempotent file in supabase/migrations/ + appended to supabase/vayro-setup.sql; both clients keep working before it runs.

## Progress log 2026-12-25 (1.0.18 soft UI)
- Branch `feature/soft-ui-1.0.18`. Reference: the soft (neumorphic) chat demo HTML the owner sent (colours: light bg #E8E6E3 text #232326 muted #7D7B77 hi #FFFFFF lo #C6C3BF; dark bg #1E1F23 text #F1F1F2 muted #8D8E95 hi #292B30 lo #121316; accent #F04E3E).
- Theme (`lib/ui/theme.dart`): VayroColors now soft (+ `hi`, `lo`, `glass`, `text`, getter `bg`); `SoftRaisedBorder` (outer shadows, used by FilledButton/Card/Dialog/PopupMenu/FAB/Chip), `SoftInsetBorder` (InputBorder, every TextField is pressed in), round raised back/close buttons via `actionIconTheme`. FilledButton = raised pill with coral text; `compactFilledStyle()` still for inline buttons.
- Widgets (`lib/ui/widgets/soft.dart`): SoftBox (up/in), SoftPressable, SoftIconButton, SoftIconWell, SoftRow (list row card), SoftHeading, SoftHeader / softAppBar / SoftBackButton, SoftChip, SoftSegment, SoftBadge, SoftPillButton, SoftOrb, `softDecoration()`. SoftBox has its own transparent Material (ListTile ink assertion).
- Screens: Chats (header Chats + camera/⋮/✏️ new chat, no FAB; inset search; chips; chat rows as cards), chat screen (round back/call/video/⋮, ⋮ menu is an action sheet; mine raised / theirs inset bubbles, inset day pill and quote; composer 😊 · inset field · 📎 · 📷 · round mic/send), Updates (status rows as cards, announcements cards), Calls (All/Missed segment, ➕ New call sheet, call buttons), You (header You + search/share/🌓 theme toggle, profile card, every settings row a card with an inset icon), You sub-pages (`_Page` → softAppBar), Requests (web layout: name/@username + Decline/Accept pills on one line), Auth (soft card, orb, SoftSegment), voice call + call-ended screen (soft; video calls stay dark), action sheets (floating soft card). Tab order is now Chats, Updates, Calls, You (`_order` maps to the old ids 0 Updates, 1 Calls, 2 Chats, 3 You).
- Icons: `scripts/gen-icons.py` (Pillow) draws icons/logo-mark.svg as a coral bubble with the check cut out on #E8E6E3: Android adaptive foreground + legacy (all densities), background colour, web icon-192/512, maskable, apple-touch, favicon. sw.js hush-v3.12.0.
- Tests: whatsapp_ui_test now checks the soft colours (selected chip contrast > 2.8: coral bold on the page colour, as in the reference); login_code_test runs at phone size (the login card is taller). `VAYRO_SHOTS=1` shots: build/shots/soft_*.png, build/shots/audit/*.png.
- Not done: the website (js/, css/) is not restyled to the soft design (only its icons changed); live typing preview / reactions etc. from the reference's developer notes need backend work and were not in scope.
