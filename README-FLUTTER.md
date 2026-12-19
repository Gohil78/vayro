# Vayro native Android app (Flutter), phase 1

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

## 5. What works in phase 1

- Email + password **sign in** and **create account** (at least 8 characters, privacy consent),
  profile setup (username, name, about, photo), blocked-account screen.
- **Chat list**: 1:1 and groups, last message (decrypted), time, unread badge, ticks
  (sent / delivered / blue read), pinned and muted icons, Archived row, All / Unread / Groups
  filters, search, live updates. Hidden and deleted chats are not shown.
- **Chat screen**: send and receive end-to-end encrypted text, replies, read ticks, typing
  indicator, **online / last seen**, day separators, older messages on scroll.
- **Photos and files up to 50 MB**: encrypted on the phone, uploaded to the same Supabase
  storage with a progress ring/bar; received files download with progress, decrypt and open.
  Photos get the same blurred preview as on the website. Files are removed from the server after
  download, like on the website.
- **Push notifications, WhatsApp style**: the phone fetches the new message, **decrypts it** and
  shows "Sender: message" (stacked per chat; group messages show the group name). It falls back
  to "New message" if it can't decrypt. Muted chats stay silent, hidden chats show only
  "Vayro: New message", blocked people are skipped. Tapping opens the chat. Delivered ticks
  are sent when the push arrives.
- **Files to an offline person**: "Open the app" push (see step 3).
- Big phone-to-phone files sent from the website show in the app as a card:
  **"Open on the website to receive"**.
- Black and off-white themes (System / Dark / Light in Settings).

---

## 6. Not done yet (phase 2)

- **Voice and video calls** (an incoming call shows a notification that says to answer on the website).
- **Big files over 50 MB (phone-to-phone, WebRTC)**: the app can't send or receive them yet.
  Receiving on the website only works if the website is the account's active device (one device at a time).
- **Hidden chats** PIN / unlock screen (hidden chats are simply not listed in the app).
- Changing chat settings in the app: pin, mute, archive, hide, mark unread, clear, delete, block,
  report (the app follows what you set on the website).
- Creating groups (make them on the website; they appear in the app).
- Edit, delete for everyone, forward, star, reactions, message info, search in a chat.
- Recording voice notes and playing them inside the chat (received ones open in the phone's player).
- Live typing preview text (the app shows only "typing…").
- "Vayro Official" announcements chat, profile pages, safety number screen, shared media.
- Messages waiting offline are not saved after the app is closed (a failed message has Retry).
- Email-code login, password reset, download my data, delete account, Gujarati / Hindi.
- iPhone build (needs an Apple developer account, APNs key and `GoogleService-Info.plist`).

---

## 7. What was checked

- `flutter analyze`: no issues (Flutter 3.50.3).
- `flutter test`: 7 tests pass. The encryption test runs the website's real `js/crypto.js` in
  Node and checks both directions: a message, a file and a typing draft encrypted by the
  website are decrypted by the app (as the receiver and as the sender's own copy), and the
  website decrypts what the app encrypted. Safety number and key fingerprint match too.
- `push-file/index.ts` type-checks with Deno. The SQL parses with the Postgres parser.

**Not checked** (no Android SDK, phone or test account in the build sandbox): building the APK
itself, running on a phone, real sign-in/chats/realtime against your Supabase project, real
push delivery through Firebase, and running the SQL on the live database. The GitHub Actions
build is the first real APK build. Please test with two accounts (one on the app, one on the
website) before publishing.
