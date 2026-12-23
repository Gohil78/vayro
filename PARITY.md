# Vayro — web vs Android app parity audit

Audit date: 2026-12-21. Web = `index.html` + `js/*.js` (GitHub Pages). App = `app_flutter/` (native Flutter, Android).
Both talk to the same Supabase project (`etgfticjyybdmqpduwif`), same tables, same RPCs, same end-to-end encryption (`js/crypto.js` ⇄ `lib/crypto/e2e.dart`).

Legend: ✅ has it · ⚠️ partly · ❌ missing · **Action** = what this branch (`feature/parity-calls`) does. "Done" = shipped in this branch.

## Calls

| Feature | Web | App | Action |
|---|---|---|---|
| 1:1 voice call (WebRTC, signalling on `inbox:<uid>` broadcast, event `call`) | ✅ `js/calls.js` | ❌ ("calls work on the website") | **Done**: `lib/calls/call_manager.dart` (flutter_webrtc), same message shapes `{t:'offer'\|'answer'\|'ice'\|'cancel'\|'busy'\|'decline'\|'end', callId, sdp, video, name, c, re, from}` |
| 1:1 video call | ✅ | ❌ | **Done** (same) |
| Same ICE servers (Google STUN, optional TURN) | ✅ `config.js` | ❌ | **Done**: `VayroConfig.iceServers` / `VayroConfig.turn` mirror `config.js` |
| Call buttons in the chat header (video + phone, WhatsApp order) | ✅ | ❌ | **Done** (1:1 chats, hidden when blocked); web order changed to video, phone to match |
| Voice / Video buttons on the contact profile | ✅ | ❌ | **Done** |
| Incoming call screen (accept / decline), ringtone, vibration | ✅ synthesized tone | ❌ | **Done** (generated ring / ringback WAV in `assets/sounds/`, vibration) |
| In-call: mute, speaker, camera on/off, switch camera, hang up, timer | ✅ | ❌ | **Done** (speaker uses `Helper.setSpeakerphoneOn`, real earpiece ⇄ loudspeaker) |
| Re-offer every 4 s while ringing (callee opening from push joins late) | ✅ | ❌ | **Done** (both directions: app re-offers too, app accepts re-offers) |
| 45 s no-answer timeout → `cancel`, busy → `busy`, missed | ✅ | ❌ | **Done** |
| Ring the other phone by push (`call_pings` insert → `push` Edge Function, FCM data `type:'call'`) | ✅ inserts `call_pings` | ⚠️ received the push but said "calls are not in this app version" | **Done**: app inserts `call_pings` when calling; the push now shows a full-screen, insistent ringing "Incoming call" notification (call category, 45 s timeout); tapping opens Vayro and the call screen appears from the caller's re-offer |
| Call log in the Calls tab (per device, never on the server) | ✅ `localStorage hush.calls.<uid>` (100 entries) | ❌ empty placeholder | **Done**: same entry shape `{id, peer, video, out, result, at, dur}` in secure storage `vayro.calls.<uid>`; missed-call badge on the tab; tap to call back |
| Calls in groups | ❌ | ❌ | Not in either (out of scope) |
| Keep a call running with the screen off / app in background | ⚠️ browser dependent | ⚠️ works while the app process is alive; Android may stop the microphone of a backgrounded app without a foreground service | Recorded: a microphone/camera foreground service is not added yet (see "Still different") |

## Chat list

| Feature | Web | App | Action |
|---|---|---|---|
| Search chats (name, username, last text) | ✅ | ✅ | — |
| Filter chips All / Unread / Groups | ✅ | ✅ | — |
| Pinned (max 3), muted icon, unread badge, marked-unread dot, read ticks | ✅ | ✅ | — |
| Long-press actions: pin, mute (8 h / 1 week / always), mark (un)read, archive, hide, view profile / group info, block, clear, delete | ✅ | ✅ | — |
| Archived row + archived list | ✅ | ✅ | — |
| Hidden chats: pull down + hold "Chats" title, PIN/password lock shared via `profile_private` | ✅ | ✅ | — |
| "Vayro Official" announcements row inside the chat list + unread banner | ✅ | ⚠️ only in the Updates tab | Kept in Updates (WhatsApp keeps channels there); recorded |
| Camera shortcut (take photo → pick chat → send) | ✅ camera pill | ❌ | **Done**: camera button in the Chats header |
| New chat (username / exact email), new group | ✅ | ✅ | — |
| "Active on another device" / "new device, new keys" notices | ✅ | ✅ | — |
| Offline mode + "Waiting for network…" line (cached chats, messages, statuses, avatars) | ✅ (1.0.8, `js/offline.js`, IndexedDB AES-GCM) | ✅ (1.0.8, `offline_cache.dart`) | **Done (1.0.8)** |

## Chat screen

| Feature | Web | App | Action |
|---|---|---|---|
| Header: avatar, name, online / last seen / typing | ✅ | ✅ | — |
| Live typing preview (encrypted draft bubble, 1:1) | ✅ | ✅ | — |
| Text, reply (quote), edit (2 min), forward, copy, star, info (delivered/read), delete for me, delete for everyone, retry | ✅ | ✅ | — |
| Reactions (quick bar + full picker, who reacted) | ✅ | ✅ | — |
| Photos / videos / audio / documents (≤ 50 MB, encrypted upload, auto-download ≤ 5 MB) | ✅ | ✅ | — |
| Voice notes (record, waveform, play) | ✅ | ✅ | — |
| Emoji button in the composer | ✅ | ❌ | **Done** (emoji sheet inserts at the cursor) |
| Big files > 50 MB phone-to-phone (WebRTC data channel, `ft` events) | ✅ `js/p2p.js` | ✅ (1.0.7) `lib/data/p2p.dart` + `p2p_protocol.dart`, same protocol | **Done (1.0.7)**; not yet tested between two real phones |
| Search messages in a chat (decrypted on device, newest ~1500) | ✅ | ❌ | **Done**: chat menu → Search |
| Chat menu: View contact / Group info, Search, Mute, Starred (this chat), Encryption & safety number, Hide chat, Block, Clear | ✅ | ⚠️ info, mute, clear, block only | **Done**: added Search, Starred messages (this chat), Hide / Unhide chat, Encryption & safety number |
| E2E pill at the top of the conversation | ✅ | ❌ | **Done** |
| Notice when the contact's security code changed / has no key yet | ✅ | ❌ | **Done** (remembers the last key id per contact on the phone, like `hush.kid.<uid>`) |
| Jump-to-latest button | ✅ | ❌ | **Done** |
| Tap a quoted reply → scroll to the original | ✅ | ❌ | **Done** (when the original is loaded) |
| Blocked bar (tap to unblock) | ✅ | ✅ | — |
| Tappable links in messages | ✅ linkify | ❌ plain text | **Done** |
| Paste / drag & drop files | ✅ desktop | n/a | — |

## Profile / groups

| Feature | Web | App | Action |
|---|---|---|---|
| Contact profile: photo (zoom), name, username, last seen, about, shared media, safety number, mute, clear, block, report | ✅ | ✅ | — |
| Message / Voice / Video buttons on the profile | ✅ | ⚠️ Message only | **Done** |
| Group info: members, admin badge | ✅ | ✅ | — |
| Group info, WhatsApp style: add members, remove, make / dismiss admin, exit group, mute, clear chat; creator can't be removed | ✅ (1.0.7, `showMembers` in `js/chatview.js`) | ✅ (1.0.7, `GroupInfoScreen`) | **Done (1.0.7)**: same RPCs `vayro_group_*`; admin actions + Exit hidden until the 2026-12-22 SQL is run |
| Group notices ("X added Y", "X left", admin changes) as a centred line, in the chat and the chat list | ✅ (1.0.7) | ✅ (1.0.7) | **Done**: encrypted `text` message `{t: fallback, sys: {a, u}}`; older clients show the fallback text |

## You / Settings

| Feature | Web | App | Action |
|---|---|---|---|
| Edit profile (photo, name, username, about) | ✅ | ✅ | — |
| Starred messages, archived, new group | ✅ | ✅ | — |
| Hidden chats lock (PIN / password, change needs the current one) | ✅ | ✅ | — |
| Blocked contacts | ✅ | ✅ | — |
| Notifications / push on-off | ✅ | ✅ (status) | — |
| Theme | ⚠️ light / dark | ✅ system / light / dark | **Done** (web): "Automatic" follows the phone like the app |
| Language (English, ગુજરાતી, हिन्दी) | ✅ | ✅ | — |
| This device's key fingerprint, use this device | ✅ | ✅ | — |
| Clear media cache | ✅ | ✅ | — |
| Change password | ❌ | ✅ | **Done** (web): checks the current password with a throw-away client, then `updateUser` |
| Invite a friend (share link) | ❌ | ✅ | **Done** (web): Web Share API, else copy |
| "Also from YG" apps (`yg_apps` table, admin.html) | ❌ | ✅ | **Done** (web): same table, same order, opens in a new tab |
| Download my data (JSON) | ✅ | ❌ | **Done** (app): same JSON as the web, shared with the system share sheet |
| Delete account and all data (type DELETE) | ✅ | ❌ | **Done** (app): same RPCs `my_media_paths` + storage remove + `delete_my_account` |
| Sign out (keep key) / sign out & wipe | ✅ | ⚠️ keep only | Not changed (app's key lives in secure storage; wipe recorded) |
| Admin panel link (admins only) | ✅ | ❌ | Not needed in the app (admin.html is a web tool) |
| Privacy policy & grievance | ✅ | ✅ | — |
| Help and feedback | ❌ | ✅ | Minor, not added to the web |
| Get the Android app (download page) | ❌ | n/a | **Done** (web settings) |
| New version available (update prompt) | ❌ | ❌ | **Done (1.0.6)**: app: "Update available — vX.Y.Z" (You tab badge, banner, card with What's new, Update → installer; Help → Check for updates) from GitHub release `latest`; web: "New version available — Reload" bar when a new `sw.js` takes over |

## Look and feel

| Item | Web | App | Action |
|---|---|---|---|
| Message bubbles | as wide as the text, time on the last line | ⚠️ 1.0.5: time always on its own line (Wrap intrinsic width ignores spacing) | **Fixed (1.0.6)**: `InlineMeta` in `message_bubble.dart` (invisible copy of the time at the end of the text, visible time drawn over it); `test/bubble_test.dart` |
| Colours | pure black / off-white, grey "me" bubbles, blue read ticks (`css/app.css`) | same palette (`lib/ui/theme.dart`) | Kept identical on both |
| Tab bar | floating liquid-glass bar (Updates · Calls · Chats · You) | same (glass_nav) | — |
| Call screen | black, soft aurora, big avatar with rings, round glass buttons, red end / green accept | **Done**: same layout and colours | — |

## Still different after this branch (and why)

1. ~~Big files over 50 MB~~: in both since 1.0.7 (needs a real two-phone test).
2. **Calls in the background with the screen locked for a long time**: no Android foreground service yet, so on some phones the mic can stop when Vayro is backgrounded mid-call. Ringing from push works without it.
3. **Accept / Decline buttons on the ringing notification itself**: tapping the notification opens the call screen; the buttons on the notification are not added (needs a native call-style notification).
4. **"Vayro Official" row inside the chat list**: app keeps it in the Updates tab.
5. **Sign out & wipe**, **admin link**: web only. **Help and feedback**: app only.
6. ~~Offline bar~~: done in 1.0.8 (both).
7. **Call log** is per device on both (web: per browser, app: per phone), by design (never stored on the server).

## Notes found during the audit (not changed)
- Every new message fires two push triggers on the server (`messages_push` → old `push` function, and `vayro_message_push` → `push-message`). Both use the chat id as the notification tag and the app de-duplicates by message id, so people see one notification, but it doubles FCM traffic. Dropping `messages_push` is safe once every client is on the `push-message` format; left alone here (no server changes without the owner).
- TURN is empty in both `config.js` and `lib/config.dart`. On strict mobile networks (CGNAT) a call can connect but stay silent; add the same TURN server to both files when that happens.


## 1.0.7 screen-by-screen check (2026-12-22, branch `feature/whatsapp-parity-2`)

Checked by reading both code bases side by side (no real phone in this session). ✅ same · ⚠️ small difference (kept, reason given).

| Screen | Result |
|---|---|
| Chat list | ✅ search, chips, pinned / muted / unread, long-press actions, archived, hidden, camera shortcut, group notices as the preview line (both since 1.0.7). ⚠️ "Vayro Official" row only on the web (app keeps it in Updates); offline bar only on the web. |
| Chat | ✅ WhatsApp composer (+, pill with emoji, camera, mic/send), inline time, failed message → tap → Resend / Delete, group notice lines, search, starred, encryption, hide, block, clear, calls in the header. |
| Contact profile | ✅ photo, name, username, last seen, about, Message / Voice / Video, shared media, encryption, mute, clear, block, report. |
| Group info | ✅ (new on the web) big group avatar, "Group · n members", Add members (admins), members sorted me → admins → others with "Group admin", tap a member → Message / View / Make admin / Dismiss / Remove, Mute, Clear chat, Exit group. Web also lists Starred messages and Encryption & safety number there (the app has them in the chat menu). |
| You / Account | ✅ edit profile, change password, starred, new group (added to the web list in 1.0.7), archived, hidden chats lock, blocked, theme (Automatic / Light / Dark), language, this device's key, clear cache, download my data, delete account, sign out, invite, "Also from YG". ⚠️ the app groups them into WhatsApp-style sub-pages (Account, Privacy, Chats, …), the web shows one list with section titles. ⚠️ Sign out & wipe + admin link web only; Help and feedback (Check for updates) app only. |
| Updates | ✅ Status first (My status with + or ring, Recent / Viewed updates with green / grey rings, viewer with bars, tap left / right, hold to pause, caption, Seen by, Delete), then Announcements. Same tables, same encryption (`js/status.js` ⇄ `status_store.dart`, checked by `test/status_interop_test.dart`). Before the SQL: "Status will appear here after the next server update." On a computer (no tab bar) Status opens from the ⋯ menu. ⚠️ web plays status videos inline; the app opens them in the system player. |
| Calls | ✅ log per device (missed in red, call back), missed badge; voice / video from chat header and profile. |
