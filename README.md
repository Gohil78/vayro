# Vayro — private chat app (free to run)

Vayro is a chat app you can install on your phone, like WhatsApp, with its own look.
It is plain HTML, CSS and JavaScript, with **no build step**.

- **Website (GitHub Pages):** <https://gohil78.github.io/vayro/>
- **Backend:** free Supabase project `hush-chat` (Mumbai), ref `etgfticjyybdmqpduwif`. Database, login, file storage, realtime and two small server functions.
- **Push notifications (optional):** free Firebase "Spark" plan (no card). Vayro works fine without it.

> The internal names (database tables, the Supabase project name, `hush.*` keys in the browser) still say "hush". That is on purpose and invisible to users.

---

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
- Announcements are not end-to-end encrypted (they come from the team).
- Message times, chat membership, read ticks and reactions are visible to the server as metadata; message text and media are not.

## Files

| File | What it is |
|---|---|
| `index.html`, `admin.html`, `privacy.html`, `404.html`, `.nojekyll` | Pages (CSP inside) |
| `config.js` | **Settings**: Supabase URL + publishable key, Firebase (optional), TURN, grievance contact |
| `css/app.css` | Theme (dark + light) |
| `js/app.js` | Login, consent, profile, chat list, settings, blocked screen, sending, realtime |
| `js/chatview.js`, `js/calls.js` | Conversation screen; voice/video calls |
| `js/official.js` | "Vayro Official" chat and banner |
| `js/push.js` | Optional Firebase push (hidden when not configured) |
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
