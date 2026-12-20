# Vayro native Android app (Flutter) (phase 2)

This is the new **native** Android app for Vayro. It replaces the old app (the website inside a
Capacitor shell). It uses the **same Supabase backend** and the **same end-to-end encryption**
as the website, so people on the app and people on the website chat with each other normally.
iPhone users keep using the website for now. The code is ready for iOS later.

---

## Read this first (important)

1. **Same signing key.** The new app has the same package name (`com.gohil78.vayro`), so it
   installs as an **update** of the old app, but only if it is signed with the **same keystore**
   (the `ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD` secrets).
   With a different keystore, phones must uninstall the old app first.
2. **Version number.** The new app's version code is `100000 + run number`, which is always
   higher than the old app's, so Android accepts it as an update.
3. **Sign in again, new keys.** The old app kept its login and encryption key inside its web view.
   The new app cannot read them. After updating, each person signs in again and the app makes a
   **new encryption key** for the phone (the same as "new device" on the website). Messages sent
   **before** the update can't be read on the phone (they show a lock). New messages work normally.
4. **One device at a time** (same as before). If someone opens the website after the app, the
   app shows "Your account is active on another device" with a **Use this device** button.

---

## 1. Upload to GitHub

Unzip `vayro-flutter-phase1.zip`. It has the same folders as your repo.

**Easiest: GitHub Desktop** (or `git`): copy the unzipped folders into your local copy of the
repo (say yes to replace), then **Commit** and **Push** to `main`.

**Or in the browser:** GitHub → repo **Gohil78/vayro** → **Add file → Upload files** → drag
these folders and files from the unzipped zip into the box → **Commit changes**:

| What | Why |
|---|---|
| `app_flutter/` (whole folder) | the new app |
| `.github/workflows/flutter-android.yml` | new: builds the new APK |
| `.github/workflows/android.yml` | small change: the old app's build ignores `app_flutter/` |
| `android-shell/scripts/prepare-www.sh` | small change: `app_flutter/` is not copied into the old app |
| `supabase/migrations/2026-12-20-flutter-file-push.sql` | the "Open the app" push (step 3) |
| `supabase/functions/push-file/index.ts` | the "Open the app" push (step 3) |
| `README-FLUTTER.md` | this file |

Tip: folders whose names start with a dot (`.github`) are hidden on some computers. Dragging the
folder works; the file picker may hide it.

The website is **not changed**. Nothing in `js/`, `css/`, `index.html` or `config.js` was touched.

---

## 2. Firebase (push notifications)

If you already did "Push notifications on Android" in the main README for the old app, **you
have nothing new to do**: the same `google-services.json` and the same `FCM_SERVICE_ACCOUNT`
work, because the package name is the same.

If not:
1. <https://console.firebase.google.com> → your project (or **Add project**, free Spark plan).
2. **Project settings → General → Add app → Android**. Package name: **`com.gohil78.vayro`** →
   Register → **Download `google-services.json`**.
3. GitHub → repo **Settings → Secrets and variables → Actions → New repository secret**:
   name **`GOOGLE_SERVICES_JSON`**, value = the whole content of that file.
4. Firebase **Project settings → Service accounts → Generate new private key** (a JSON file).
   Supabase → **Edge Functions → Secrets** → add **`FCM_SERVICE_ACCOUNT`** = the whole JSON.
   Keep this file secret. Never upload it to GitHub.

Without `GOOGLE_SERVICES_JSON` the app still builds and works, but notifications only show
while the app is running.

---

## 3. Supabase: the "Open the app" push for files (recommended)

**What it does:** when someone sends a file (photo, video, audio, document, or a big
phone-to-phone file from the website) and the receiver is offline, the receiver gets a push:
**"Open the app" — "Ravi is trying to send you a file (movie.mkv, 700 MB)"**.

The file name is end-to-end encrypted, so the server never sees it. The server's push says
"Ravi is trying to send you a file (700 MB)" and the **Android app decrypts the message on the
phone** and adds the name. (On the website the push shows without the name.)

**a) Run the SQL.** Supabase → **SQL Editor → New query** → paste the whole file
`supabase/migrations/2026-12-20-flutter-file-push.sql` → **Run**. Safe to run again. It adds:
- a secret in Supabase Vault (made automatically, nothing to copy),
- a view `vayro_push_targets` that points at your existing push-token table (found
  automatically from `register_push_token`; if it can't find it, the Run shows a warning),
- a trigger on `messages` that calls the new function for file messages only. It never blocks a message.

**b) Deploy the function.** Supabase → **Edge Functions → Deploy a new function → Via Editor**:
- Name: **`push-file`**
- Paste the whole file `supabase/functions/push-file/index.ts`
- **Turn OFF "Verify JWT"** (the database calls it with its own secret instead)
- Deploy.

Or with the CLI:
`npx supabase@2.122.1 functions deploy push-file --project-ref etgfticjyybdmqpduwif --no-verify-jwt`

It uses the same `FCM_SERVICE_ACCOUNT` secret as the existing `push` function.

**If you skip step 3:** the app still works. When the existing push arrives for a file, the app
decrypts it and shows "Open the app — … is trying to send you a file (name, size)" itself.
Step 3 adds a dedicated push for offline receivers that carries the exact message id.

To turn it off: run `drop trigger if exists vayro_file_push on public.messages;`

---

## 4. Build and install the APK

1. After the push to `main`, open GitHub → **Actions → Flutter Android APK**. It runs the
   tests (including the encryption check against the website's `js/crypto.js`), then builds.
2. When it is green, open the run → **Artifacts** → download **`vayro-flutter-apk`** (signed)
   or **`vayro-flutter-unsigned-apk`** (when the signing secrets are missing; it must be
   signed before it can be installed).
3. Install it on a phone that has the old app: it updates in place (same keystore).

**When you are happy and want everyone to get it:**
1. Actions → **Flutter Android APK** → **Run workflow** → tick **publish** → Run. This replaces
   `releases/latest/download/vayro.apk` with the new app.
2. Actions → **Android APK** (the old Capacitor build) → **⋯ → Disable workflow**, so the next
   website change doesn't publish the old app over the new one.

Until you do this, the public download stays the old app. Nothing changes for users.

---

## 5. What works

**Phase 1**

- Email + password **sign in** and **create account** (at least 8 characters, privacy consent),
  profile setup (username, name, about, photo), blocked-account screen.
- **Chat list**: 1:1 and groups, last message (decrypted), time, unread badge, ticks
  (sent / delivered / blue read), pinned and muted icons, Archived row, All / Unread / Groups
  filters, search, live updates.
- **Chat screen**: send and receive end-to-end encrypted text, replies, read ticks, typing
  indicator, **online / last seen**, day separators, older messages on scroll.
- **Photos and files up to 50 MB**: encrypted on the phone, uploaded to the same Supabase
  storage with a progress ring/bar; received files download with progress, decrypt and open.
  Files are removed from the server after download, like on the website.
- **Push notifications, WhatsApp style** (decrypted "Sender: message", muted / hidden / blocked
  rules, tap opens the chat, delivered ticks), and the "Open the app" push for files.

**Phase 2** (same tables and RPCs as the website, so both stay in sync)

- **Liquid-glass tab bar**: a floating, frosted, rounded bar with **Updates, Calls, Chats, You**
  (unread badges, your photo on "You"). Pure black and off-white themes only (System / Dark / Light).
  - Updates: "Vayro Official" announcements (`my_announcements`), marked read when opened.
  - Calls: placeholder that says calls are on the website for now.
  - You: settings.
- **Long-press a chat**: Pin / Unpin (max 3), Mute (8 hours / 1 week / Always) / Unmute,
  Mark as read / unread, Archive / Unarchive, Hide / Unhide, View profile / Group info,
  Block / Unblock, Clear chat, Delete chat. Saved to `chat_prefs` and `blocks` exactly like
  `js/prefs.js`, so the website shows the same state (and the other way round).
  **Needs `supabase/migrations/2026-12-19-features.sql` to be run once** (tables `chat_prefs`,
  `blocks`, `profile_private`, `reports`). Until then the app keeps these settings on the phone
  only (like the website does) and uploads the hidden-chats lock once the table exists.
- **Hidden chats**: the first "Hide chat" asks for a **PIN (4–8 digits) or password (6+)**.
  To open them: **pull the chat list down, then press and hold the "Chats" title within 8 seconds**
  (same as the website). The lock is the website's format (PBKDF2-SHA256, 210 000 rounds, random
  salt) stored in `profile_private.hidden_lock`, so one PIN works on the app and the website.
  Change it in You → Hidden chats. 5 wrong tries → 30 s wait. Hidden chats lock again when the
  app goes to the background (an open hidden chat closes).
- **Languages**: English (default), **ગુજરાતી** and **हिन्दी** in You → Language. Uses the
  website's dictionary (`js/i18n-dict.js` → `app_flutter/assets/i18n/gu.json`, `hi.json`) plus
  the few app-only strings in `app_gu.json` / `app_hi.json`. A test fails if a string is missing.
- **Profile page** (tap the chat header or "View profile"): photo (tap for full size), name,
  @username, last seen, About, **shared media** grid (photos, videos, docs, audio — tap to open),
  safety number, Mute, Clear chat, Block / Unblock, Report. **Group info** shows the members.
  **Edit profile** and **Blocked contacts** (with Unblock) are in the You tab.
- **Live typing preview** in 1:1 chats: the other person's text appears as a faded bubble while
  they type (encrypted draft, same as the website), and the app **sends its own drafts** too.
- **Message actions** (long-press a message): quick reactions 👍 ❤️ 😂 😮 😢 🙏 and a full emoji
  picker, Reply, Copy, **Edit** (own text, 2 minutes), **Forward** (to several chats; media is
  re-encrypted), **Star / Unstar** (starred list in You → Starred messages; stars stay on the
  phone, like the website), **Info** (sent / delivered / read times), **Delete for me** (on this
  phone) and **Delete for everyone**. Reactions show under the bubble; tap them to see who reacted.
- **New group** (New chat → New group): name + people you already chat with (`create_group`).
- **Voice notes**: tap the mic, record (timer + live waveform), send or delete. Sent as AAC
  (`audio/mp4`), which the website plays. Voice notes from the website (webm/opus or mp4) play
  **inside the chat** with a waveform, seek and duration.

---

## 6. Not done yet

- **Big files over 50 MB (phone-to-phone, WebRTC)**: not ported. It needs `flutter_webrtc`, the
  website's signalling over the `inbox:<uid>` broadcast (`ft` events: req / offer / answer /
  ready / pause / resume / cancel), the DataChannel protocol in `js/p2p.js` (256 KB chunks,
  start/ack/done/end, resume from the bytes on disk), writing to Downloads and an Android
  foreground service for background transfers. Big files sent from the website still show as
  "Open on the website to receive".
- **Voice and video calls** (an incoming call shows a notification that says to answer on the website).
- Messages waiting offline are not saved after the app is closed (a failed message has Retry).
- Group admin (rename, add / remove people, leave group), search inside a chat,
  disappearing messages.
- Email-code login, password reset, download my data, delete account.
- iPhone build (needs an Apple developer account, APNs key and `GoogleService-Info.plist`).

---

## 7. What was checked

- `flutter analyze`: no issues (Flutter 3.50.3).
- `flutter test`: 16 tests pass. The encryption test runs the website's real `js/crypto.js` in
  Node and checks both directions: a message, a file and a typing draft encrypted by the
  website are decrypted by the app (as the receiver and as the sender's own copy), and the
  website decrypts what the app encrypted. Safety number and key fingerprint match too.
- Phase 2 tests: a hidden-chats lock made the website's way (WebCrypto PBKDF2 in Node) opens in
  the app and a wrong PIN fails; a lock made by the app has the website's format; `chat_prefs`
  rows carry every field like `js/prefs.js`; every translated string exists in Gujarati and
  Hindi; the voice-note waveform matches `downsample()`; the glass tab bar draws and switches
  in both themes.
- `push-file/index.ts` type-checks with Deno. The SQL parses with the Postgres parser.

**Not checked** (no Android phone or test account in the build sandbox): running on a phone, real sign-in/chats/realtime against your Supabase project, real
push delivery through Firebase, recording / playing voice notes on a real device, and running
the SQL on the live database. The APK itself is built by GitHub Actions ("Flutter Android APK"). Please test with two accounts (one on the app, one on the
website) before publishing.
