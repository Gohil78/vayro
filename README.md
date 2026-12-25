# Vayro — private chat app (free to run)

Vayro is a chat app you can install on your phone, like WhatsApp, with its own look.
It is plain HTML, CSS and JavaScript, with **no build step**.

- **Website (GitHub Pages):** <https://gohil78.github.io/vayro/>
- **Backend:** free Supabase project `hush-chat` (Mumbai), ref `etgfticjyybdmqpduwif`. Database, login, file storage, realtime and two small server functions.
- **Push notifications (optional):** free Firebase "Spark" plan (no card). Vayro works fine without it.

> The internal names (database tables, the Supabase project name, `hush.*` keys in the browser) still say "hush". That is on purpose and invisible to users.

---

<!-- WHATS-NEW:START (generated from CHANGELOG.md by scripts/gen-whats-new.mjs) -->
## What's new

### 1.0.19 — 2026-12-25

- Hidden chats open fast: the right PIN or password no longer takes seconds to check, and it opens instantly again while the app stays open. The lock is as strong as before.
- New chat requests show up at once, without leaving the app and coming back.
- Private accounts get a notification when someone sends them a request. Tap it to open Requests.
- New chat search: a private account shows a "Send request" button, then "Requested" until they answer. Public accounts show a chat button.
- The tab bar is clear liquid glass now: no blur, a curved glass edge and highlight, and your chats stay visible behind it.
- Updates: if you skipped versions, the update goes straight to the newest one, and What's new lists every version since yours.

ગુજરાતી: છુપી ચેટ હવે ઝડપથી ખૂલે છે, નવી વિનંતીઓ તરત દેખાય છે અને તેની સૂચના આવે છે, ખાનગી એકાઉન્ટ માટે "વિનંતી મોકલો" બટન, નવો પારદર્શક ટૅબ બાર, અને અપડેટ સીધું નવી આવૃત્તિ પર જાય છે.

### 1.0.18 — 2026-12-25

- New look: the whole app now uses a soft design. Warm grey pages, raised cards and buttons, pressed-in search and message fields, and a coral accent. Light and dark mode both have it.
- Chats, the chat screen (bubbles, header, message bar), Updates, Calls, You, settings pages, sheets, dialogs, the sign-in screen and the call screen were all redone in this style.
- The tab bar is now Chats, Updates, Calls, You, with a glass bar and a coral active tab. New chat, Add status and New call are round buttons at the top.
- Calls: new All / Missed switch.
- Requests (private accounts) now look like the website: photo, name and @username with Decline and Accept on one line.
- New app icon and website icons in the same colours.

ગુજરાતી: ઍપનો નવો નરમ (soft) દેખાવ, નવું આઇકન, અને Requests હવે વેબસાઇટ જેવી દેખાય છે.

### 1.0.17 — 2026-12-24

- New: after an update, Vayro shows "What's new" once with the list of changes. You can open it again any time from You → Help and feedback → What's new.
- The same list is on the update card before you download, in the GitHub release and in the README.

ગુજરાતી: અપડેટ પછી ઍપમાં "નવું શું છે" ની યાદી દેખાશે.

### 1.0.16 — 2026-12-24

- Fix: in a group, "Add members" showed its title one letter per line. The sheet now has the title and an Add button with the number of people you picked.
- Fix: the "Requests" row in Chats had the same squeezed text problem.
- Requests: the Accept button no longer stretches across the row.

ગુજરાતી: ગ્રુપમાં "સભ્યો ઉમેરો" લખાણ ઊભું (એક એક અક્ષર) દેખાતું હતું તે સુધાર્યું.

### 1.0.15 — 2026-12-24

- Fix: switching your account to Private (or back to Public) showed an error. It works now, in the app and on the website.
- Private accounts are now really private: a new person can only message you after you accept their request, and your photo and About stay hidden from them until then (also in search).
- Requests now show the name and username of who sent them.
- Tapping "Message" on a private account sends a request and shows "Request sent" instead of an error.

ગુજરાતી: પબ્લિક / પ્રાઇવેટ એકાઉન્ટ બદલતાં આવતી ભૂલ સુધારી. હવે પ્રાઇવેટ એકાઉન્ટમાં વિનંતી સ્વીકારો પછી જ નવા લોકો મેસેજ કરી શકે છે.

### 1.0.14 — 2026-12-24

- Fix: installing Vayro for the first time from the download page could fail with "App not installed as package appears to be invalid". The APK is now signed with every Android signature scheme (v1, v2 and v3, same key as before, so updates keep working) and uses the classic compressed layout every installer accepts.
- The download is much smaller (phones only: no emulator build inside).
- The app checks that an update download is complete before opening the installer.
- Download page: shows the version and size, links straight to the file, and explains what to do if Android refuses an old or half-finished download.
- Website: opening the download page no longer replaces the offline copy of the app.

ગુજરાતી: વેબસાઇટ પરથી પહેલી વાર ઇન્સ્ટોલ કરતાં "package appears to be invalid" આવતું હતું તે સુધાર્યું, અને APK હવે ઘણી નાની છે.

### 1.0.13 — 2026-12-24

- Admin panel: cleaner spacing in the Announce and "Also from YG" forms, stats tiles and dialogs; dialogs scroll when the keyboard is open.
- Admins can delete an announcement (app and website); it disappears from everyone's Vayro Official chat.
- Profile setup: fixed a tight gap between the fields.
- Fix: a chat closed while it was still loading no longer keeps checking for messages in the background.

ગુજરાતી: એડમિન પેનલમાં સારી જગ્યા, અને જાહેરાત (announcement) હવે ડિલીટ કરી શકાય છે.

### 1.0.12 — 2026-12-23

- New WhatsApp look in dark and light: WhatsApp greens, chat wallpaper colour, green and white message bubbles, grey-blue fields.
- Chats: "Vayro" title with camera and ⋮ menu (New group, Starred, Requests, Read all), green New chat button, round search bar.
- Filter chips: All, Unread, Favourites, Groups. Long-press a chat → Add to Favourites.
- Unread chats show the time and count in green.
- Website: the same colours and the Favourites chip.

ગુજરાતી: નવો WhatsApp જેવો દેખાવ (ડાર્ક અને લાઇટ), લીલા બટન અને બબલ, અને "મનપસંદ" ફિલ્ટર.

Older versions: [CHANGELOG.md](CHANGELOG.md).
<!-- WHATS-NEW:END -->

## What is already done (17 Dec 2026)

| Part | Status |
|---|---|
| Database (`schema.sql`): tables, security rules, storage buckets, realtime, admin tools, push triggers | ✅ Live on the Supabase project |
| Edge Function `push` (sends notifications, never message text) | ✅ Deployed. Waits for Firebase (see "Push notifications") |
| Edge Function `admin-users` (admin delete account) | ✅ Deployed. Only accepts calls from `https://gohil78.github.io` |
| Login settings | ✅ Email + password on, **no confirmation email needed**, password at least 8 characters |
| Site URL | ✅ `https://gohil78.github.io/vayro/` (old `/hush/` is still allowed as a redirect, plus `http://localhost`) |
| `config.js` | ✅ Has the real Supabase URL and publishable key. Firebase values are empty (push hidden) |
| Admin | ❌ Nobody is admin yet. You do this once (below) |

---

## What's new — 19 Dec 2026 (WhatsApp-style update)

> **Do these two things once:** (1) run the SQL in Supabase, (2) optionally set up Firebase for Android push. Everything else is already in the app.

### 1. Database update (required for sync, blocking, hidden-chat PIN)
Supabase → **SQL Editor** → **New query** → paste the whole file
[`supabase/migrations/2026-12-19-features.sql`](supabase/migrations/2026-12-19-features.sql) → **Run**. Safe to run again. It only adds:

| Added | What for |
|---|---|
| table `chat_prefs` | pin, mute, archive, hide, mark unread, clear chat, delete chat — synced across devices |
| table `blocks` + `vayro_is_blocked()` / `vayro_blocked_in_chat()` | Block contact |
| trigger + restrictive RLS policy on `messages` | a blocked pair can't message each other in a 1:1 chat (both ways) |
| trigger on `call_pings` | no push "ring" between a blocked pair |
| table `profile_private` | the hidden-chats PIN/password hash (owner-only, not readable by contacts) |
| table `reports` | "Report contact" (admins can read) |
| realtime on `chat_prefs`, `blocks` | changes show up live on your other device |

Until the SQL runs, the app still works: pins/mutes/hidden chats are kept on the device only and blocking is device-only.

### 2. Features
- **Language:** Settings → Language → English (default), ગુજરાતી, हिन्दी. Strings live in `js/i18n-dict.js` (`t('English text')` in code). The admin panel stays English.
- **Theme:** pure black dark theme and off-white light theme. New monochrome logo (`icons/logo.svg`, `icons/logo-mark.svg`).
- **Phones (≤ 768 px):** WhatsApp-style header (⋯ menu, camera pill, + new chat, big title, rounded search) and a floating liquid-glass tab bar: **Updates** (announcements), **Calls** (call history on this device), **Chats**, **You** (settings). Desktop keeps the two-pane layout.
- **Chat list:** press and hold (right-click on desktop) a chat → Pin, Mute (8 h / 1 week / always), Mark unread, Archive, Hide chat, View profile, Block, Clear chat, Delete chat. Filters: All / Unread / Groups. Archived chats row. Read ticks on your last message.
- **Messages:** press and hold (right-click) → Reply, Copy, Edit, Forward, Star, Info, Delete for me, Delete for everyone. In a chat: ⋮ → **Search** (search runs on the phone, because messages are end-to-end encrypted).
- **Live typing preview:** in 1:1 chats the other person sees what you type as a faded bubble. It is sent over Realtime broadcast only (nothing saved) and **encrypted** with a key only the two phones share. It disappears when you send or leave the text box.
- **Profiles:** tap a name/avatar → photo, name, about, last seen, Message / Voice / Video, shared media & docs, Mute, Clear chat, Block, Report.
- **Big files:** files up to 50 MB upload (encrypted) to Supabase as before. **Bigger files (5 GB+) go directly phone-to-phone** over WebRTC — no upload, no size limit, 1:1 chats only. The receiver writes straight to disk (Android: `Downloads/Vayro`; web: browser storage, then **Download** saves it), with progress, speed, pause/resume, and it resumes from where it stopped after a network drop. Tap send once; you can leave the chat. If the other person is offline, it starts by itself when you are both online (the sender's app must be running — it can be in the background; on Android a "Transferring" notification keeps it alive). If the sender's app was closed, the sender is asked to **Select file** again. Slow/strict networks may need the TURN server in `config.js`.
- **Bug fixed — "my messages disappear after some time":** (a) each device has its own key; when the same account was used on the Android app *and* the website, a message was encrypted only for the account's *active* key, so the sending device could no longer read its own messages once its cache was gone. Now the sending device always keeps its own copy. (b) When the login token had expired (phone asleep/app in background) the send failed and the bubble was deleted. Now the app refreshes the session and retries; a message is never removed — failed ones show a red mark with **Retry/Delete**. (c) Realtime updates are merged instead of replacing the row.

### 3. Hidden chats — the secret way in
1. Press and hold a chat → **Hide chat**. The first time, you set a **PIN (4–8 digits) or password**.
2. To open hidden chats: on the Chats screen **pull the chat list down from the top** (like refreshing), then within 8 seconds **press and hold the big "Chats" title**. Enter the PIN.
   On desktop: at the top of the list **scroll up with the mouse wheel**, then **press and hold the Vayro logo/name** at the top left.
3. Change the PIN: Settings → Privacy → Hidden chats. The PIN is stored only as a salted PBKDF2 hash (210 000 rounds) in your own `profile_private` row, so it works on any device. Hidden chats lock again whenever the app goes to the background; their notifications say only "New message".

### 4. Push notifications on Android (one-time Firebase steps)
The Android app uses `@capacitor/push-notifications`; notifications arrive even when the app is closed (they show who wrote, never the text). While the app is open in the background it shows its own notifications without Firebase.
1. <https://console.firebase.google.com> → your project (or **Add project**, free Spark plan).
2. **Project settings → General → Add app → Android**. Package name: **`com.gohil78.vayro`** → Register → **Download `google-services.json`**.
3. Give the file to the build — either:
   - upload it to the repo as **`android-shell/android/app/google-services.json`**, or
   - GitHub → repo **Settings → Secrets and variables → Actions → New repository secret** named **`GOOGLE_SERVICES_JSON`**, value = the whole file content.
4. **Project settings → Service accounts → Generate new private key** → in Supabase → **Edge Functions → Secrets** add **`FCM_SERVICE_ACCOUNT`** = the whole JSON (same as section 3, step 5 below). Without it the `push` function only answers "skipped".
5. (Website push, optional) fill `FIREBASE` and `VAPID_KEY` in `config.js` as in section 3 below. The Android app does **not** need `config.js` keys — it uses `google-services.json`.
6. Push to `main` → the APK is rebuilt. Install it; the app asks for notification permission on start and registers the phone (Settings → Notifications shows "On").

### 5. Android APK signing (needed to publish `vayro.apk` again)
The workflow only publishes `https://github.com/Gohil78/vayro/releases/latest/download/vayro.apk` when these repo secrets exist: `ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`. Without them each build makes an **unsigned** APK as a workflow artifact (Actions → run → *vayro-unsigned-apk*), which must be signed before it can be installed. Use the **same keystore** that signed the current release, or phones must uninstall the old app first.

---

## 1. Put the website online (GitHub Pages)

1. Open the repository **Gohil78/vayro** on GitHub.
2. Upload **everything inside the `vayro-deploy` folder** (or unzip `vayro-deploy.zip`) to the **root** of the `main` branch. Keep the folders (`css/`, `js/`, `icons/`).
   The files `.nojekyll` and `404.html` must be there too.
3. GitHub → **Settings** → **Pages** → *Source*: **Deploy from a branch**, branch **main**, folder **/ (root)** → Save.
4. Wait 1–2 minutes, then open <https://gohil78.github.io/vayro/>.

Every link in the app is relative, so it works inside the `/vayro/` folder. If you ever rename the repo again, also update the Site URL (step "Change the website address" below).

**After every update:** open `sw.js`, change `VERSION` (for example `hush-v2.0.1`), and upload again. Phones then load the new version.

## 2. Make yourself admin (one time)

Admins can open `admin.html`. First create your normal account in the app, then:

1. Open Supabase → your project → **SQL Editor** → **New query**.
2. Paste this, **with your own email**, and click **Run**:

```sql
insert into public.admins (user_id, note)
select id, 'owner' from auth.users
where email = 'creativehsay@gmail.com'   -- ← your email here
on conflict do nothing;
```

3. Open <https://gohil78.github.io/vayro/admin.html> (or Settings → **Admin panel** in the app).

Remove an admin: `delete from public.admins where user_id = '<user id>';`

**What admins can do:** see the user list (email, username, join date, last seen), search users, see counts (users, new this week, active today, messages, push devices), block / unblock (with a reason the user sees), delete an account, send an announcement to everyone or to selected users, and read the audit log.

**What admins cannot do:** read any chat. Messages, photos, voice notes, files and calls are end-to-end encrypted on the phones. The server only stores locked data. The admin panel says this clearly at the top.

Announcements appear in the app as a verified, read-only chat called **"Vayro Official"**, with a banner on top of the chat list. They are plain text (not encrypted) and nobody can reply.

## 3. Push notifications (optional, free)

Without push, Vayro still shows notifications while the app is open or in the background. With push, phones also ring when the app is closed (messages, calls, announcements). The notification only says who wrote, **never the message**.

1. Go to <https://console.firebase.google.com> → **Add project** (free Spark plan, no card, Analytics off).
2. **Project settings → General → Your apps → Web (`</>`)**. Register an app called Vayro. Copy the values into `config.js`:
   ```js
   FIREBASE: { apiKey: '…', authDomain: '…', projectId: '…', messagingSenderId: '…', appId: '…' },
   ```
3. **Project settings → Cloud Messaging → Web Push certificates → Generate key pair.** Copy the key into `VAPID_KEY: '…'`.
4. **Project settings → Service accounts → Generate new private key.** This downloads a JSON file. **Keep it secret, never upload it to GitHub.**
5. Give that file to the server function: run `deploy.sh` with `FCM_SERVICE_ACCOUNT_FILE=/path/to/file.json` (see section 5), or paste the whole JSON as a secret named `FCM_SERVICE_ACCOUNT` in Supabase → **Edge Functions → Secrets**.
6. Bump `VERSION` in `sw.js`, upload the files again. In the app: Settings → **Push notifications** → turn on.

iPhone: push works only after "Add to Home Screen", on iOS 16.4 or newer.

## 4. Change the website address (only if needed)

Supabase → **Authentication → URL Configuration**: set **Site URL** to the new address and add `https://new-address/**` to **Redirect URLs**. Or run `SITE_URL=https://… ./deploy.sh` (section 5). If the address is not on `github.io`, also set `ALLOWED_ORIGINS` so the admin delete button keeps working.

## 5. `deploy.sh` (for later)

`deploy.sh` re-applies the whole backend: database, the two functions (with the Supabase CLI pinned to `supabase@2.122.1`), function secrets, the push settings inside the database, and the login settings. It is safe to run again.

```bash
# .env next to deploy.sh (never upload this file):
SUPABASE_ACCESS_TOKEN=sbp_xxx                # supabase.com → Account → Access Tokens
# optional:
SITE_URL=https://gohil78.github.io/vayro/
EXTRA_REDIRECTS=https://gohil78.github.io/hush/**
FCM_SERVICE_ACCOUNT_FILE=./firebase-service-account.json

./deploy.sh
```

`firebase.json` is only needed if you ever move hosting to Firebase Hosting. GitHub Pages does not use it.

---

## ગુજરાતીમાં: એકાઉન્ટ કેવી રીતે બનાવવું / ચેટ કેવી રીતે કરવી

**એકાઉન્ટ બનાવો**
1. ફોનમાં **Chrome** (Android) અથવા **Safari** (iPhone) ખોલો અને <https://gohil78.github.io/vayro/> પર જાઓ.
2. **Create account** દબાવો. તમારું ઈમેલ અને પાસવર્ડ (ઓછામાં ઓછા 8 અક્ષર) લખો.
3. ગોપનીયતા સૂચના વાંચો અને **"I agree / હું સંમત છું"** પર ટિક કરો. પછી **Create account** દબાવો. ઈમેલ ખોલવાની જરૂર નથી.
4. તમારું **યુઝરનેમ** (જેમ કે `ravi_patel`), નામ અને ઇચ્છો તો ફોટો મૂકો. **Continue** દબાવો.

**ફોનમાં એપ તરીકે મૂકો**
- Android: ⋮ મેનુ → **Install app** (અથવા "Add to Home screen").
- iPhone: Share બટન → **Add to Home Screen**.

**ચેટ શરૂ કરો**
1. નીચે જમણી બાજુ **+** બટન દબાવો.
2. મિત્રનું યુઝરનેમ (ઓછામાં ઓછા 3 અક્ષર) અથવા પૂરું ઈમેલ લખો. નામ પર ટૅપ કરો.
3. મેસેજ લખો અને મોકલો. 📎 થી ફોટો/ફાઇલ, 🎤 દબાવીને વૉઇસ નોટ, 📞 / 🎥 થી કૉલ.
4. મેસેજ પર લાંબું દબાવો: Reply, Edit (2 મિનિટ સુધી), Forward, Star, Delete for everyone.

**જાણવા જેવું**
- તમારા મેસેજ ફક્ત તમે અને સામેવાળા જ વાંચી શકે છે. Vayro ટીમ પણ નહીં.
- "Vayro Official" ચેટમાં ટીમની જાહેરાતો આવે છે. તેમાં જવાબ આપી શકાતો નથી.
- નવો ફોન લો તો જૂના મેસેજ નવા ફોનમાં વંચાશે નહીં (WhatsApp બેકઅપ વગર જેવું).
- Settings → **Download my data** / **Delete my account and all data**.

---

## How it works (short)

- **Encryption:** each device makes an ECDH P-256 key (private key can't be exported). Each message gets a new AES-256-GCM key, wrapped for every chat member. Photos and files are encrypted on the phone before upload. Tap a name in a chat to see the safety number.
- **One device at a time.** Signing in on a new phone makes new keys; old messages can't be read there.
- **Calls:** WebRTC, phone to phone, encrypted (DTLS-SRTP). If push is on, the caller also adds a "ring" record so the other phone rings even when Vayro is closed, and the call offer is re-sent every 4 seconds while ringing so a phone that opens late still connects.
- **Media cleanup:** files are deleted from the server once every recipient has them, or after 30 days.
- **Blocked accounts** see a "This account is blocked" screen with the reason and the grievance email.
- **Push:** the database calls the `push` function (only ids are sent). The function looks up names and device tokens and sends a data-only message through Firebase. `sw.js` shows it. While Firebase is not set up, the function just answers "skipped".

## Free-plan limits

| Supabase free | How Vayro handles it |
|---|---|
| 500 MB database | Only small encrypted text rows |
| 1 GB storage, 50 MB per file | Images compressed, files deleted after download / 30 days |
| 5 GB egress / month | Media cached on the phone after the first download |
| 200 realtime connections | 1 connection per open app |
| Built-in email is limited to a few per hour | Sign-up does **not** send a confirmation email. "Email code" login and password reset still send email; add free SMTP (Brevo, Resend) under Authentication → Emails if you need them a lot |
| Project pauses after 7 days with no use | Open the app or dashboard weekly, or press **Restore** |

## Known limits

- Push needs the Firebase setup above. Until then, a closed app does not ring.
- One active device per account. Group calls are not supported.
- Big files (> 50 MB) go phone-to-phone only in 1:1 chats, and only while the sender's app is running.
- Call history (Calls tab) and starred messages are kept on each device only.
- Announcements are not end-to-end encrypted (they come from the team).
- Message times, chat membership, read ticks and reactions are visible to the server as metadata; message text and media are not.

## Files

| File | What it is |
|---|---|
| `index.html`, `admin.html`, `privacy.html`, `404.html`, `.nojekyll` | Pages (CSP inside) |
| `config.js` | **Settings**: Supabase URL + publishable key, Firebase (optional), TURN, grievance contact |
| `css/app.css` | Theme (pure black + off-white), mobile tab bar |
| `js/app.js` | Login, consent, profile, chat list, settings, blocked screen, sending, realtime |
| `js/chatview.js`, `js/calls.js` | Conversation screen; voice/video calls |
| `js/official.js` | "Vayro Official" chat and banner |
| `js/push.js` | Optional Firebase push (web) + native Android push |
| `js/i18n.js`, `js/i18n-dict.js` | Languages (English, Gujarati, Hindi) |
| `js/prefs.js` | Pin / mute / archive / hide / clear / delete chat, blocks, hidden-chats PIN |
| `js/p2p.js`, `js/opfs-worker.js` | Big files phone-to-phone (WebRTC), streamed to disk |
| `js/native.js` | Bridge to the Android app (notifications, keep-alive, Downloads) |
| `supabase/migrations/` | SQL updates to paste into the Supabase SQL editor |
| `js/admin.js` | Admin panel |
| `js/crypto.js`, `js/store.js`, `js/media.js`, `js/emoji.js`, `js/util.js`, `js/supa.js` | Encryption, local storage, media, helpers |
| `sw.js`, `manifest.webmanifest`, `icons/` | Installable app, offline, push display |
| `schema.sql` | Whole database (safe to run again) |
| `supabase/functions/` | Edge Functions `push` and `admin-users` |
| `deploy.sh`, `firebase.json` | Backend deploy script; optional Firebase Hosting config |
| `tests/`, `screens/` | Developer tests and screenshots (not uploaded) |

## Troubleshooting

- **"Almost there" screen** → `config.js` still has placeholder values.
- **Sign-up says "Check your inbox"** → email confirmation was switched back on in Supabase (Authentication → Sign In / Providers → Email → Confirm email). Turn it off, or add SMTP.
- **"Invalid login credentials"** → wrong password, or the account was deleted.
- **Admin panel says "Admins only"** → run the SQL in section 2 with the exact email you signed up with.
- **Admin "Delete" fails with a network/CORS error** → you opened admin.html from an address other than `https://gohil78.github.io`. Change `ALLOWED_ORIGINS` (section 5).
- **Calls connect but no sound** → add a TURN server in `config.js` (`TURN: { urls, username, credential }`, e.g. metered.ca Open Relay).
- **Push setting missing** → Firebase values in `config.js` are empty (that is the default).
- **Push turned on but nothing arrives** → check the `FCM_SERVICE_ACCOUNT` secret, and that the browser allows notifications for the site.
