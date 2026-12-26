# Vayro — what's new

Each version has a short list in simple English and one line in Gujarati.
The Android build (`.github/workflows/flutter-android.yml`) copies the section of the
current app version (from `app_flutter/pubspec.yaml`) into the GitHub release `latest`,
and the app shows it under "What's new" when it offers the update.
Keep the heading format `## X.Y.Z` (the date after it is optional).
After editing, run `node scripts/gen-whats-new.mjs`: it writes the app's "What's new"
sheet (`app_flutter/assets/whats_new.json`) and the "What's new" section of README.md
(CI fails when they are out of date).

## 1.0.20 — 2026-12-26

- The website now uses the same soft design as the app: warm grey pages, raised cards and buttons, pressed-in fields, and a coral accent.
- The website's bottom bar is clear glass, with tabs in the same order as the app: Chats, Updates, Calls, You.
- Light and dark mode both have the new look.

ગુજરાતી: વેબસાઇટ હવે એપ જેવી જ સૉફ્ટ ડિઝાઇનમાં છે: ગરમ ગ્રે પાનાં, ઉપસેલાં કાર્ડ અને બટન, કોરલ રંગ અને પારદર્શક ગ્લાસ નૅવ બાર, લાઇટ અને ડાર્ક બંનેમાં.

## 1.0.19 — 2026-12-25

- Hidden chats open fast: the right PIN or password no longer takes seconds to check, and it opens instantly again while the app stays open. The lock is as strong as before.
- New chat requests show up at once, without leaving the app and coming back.
- Private accounts get a notification when someone sends them a request. Tap it to open Requests.
- New chat search: a private account shows a "Send request" button, then "Requested" until they answer. Public accounts show a chat button.
- The tab bar is clear liquid glass now: no blur, a curved glass edge and highlight, and your chats stay visible behind it.
- Updates: if you skipped versions, the update goes straight to the newest one, and What's new lists every version since yours.

ગુજરાતી: છુપી ચેટ હવે ઝડપથી ખૂલે છે, નવી વિનંતીઓ તરત દેખાય છે અને તેની સૂચના આવે છે, ખાનગી એકાઉન્ટ માટે "વિનંતી મોકલો" બટન, નવો પારદર્શક ટૅબ બાર, અને અપડેટ સીધું નવી આવૃત્તિ પર જાય છે.

## 1.0.18 — 2026-12-25

- New look: the whole app now uses a soft design. Warm grey pages, raised cards and buttons, pressed-in search and message fields, and a coral accent. Light and dark mode both have it.
- Chats, the chat screen (bubbles, header, message bar), Updates, Calls, You, settings pages, sheets, dialogs, the sign-in screen and the call screen were all redone in this style.
- The tab bar is now Chats, Updates, Calls, You, with a glass bar and a coral active tab. New chat, Add status and New call are round buttons at the top.
- Calls: new All / Missed switch.
- Requests (private accounts) now look like the website: photo, name and @username with Decline and Accept on one line.
- New app icon and website icons in the same colours.

ગુજરાતી: ઍપનો નવો નરમ (soft) દેખાવ, નવું આઇકન, અને Requests હવે વેબસાઇટ જેવી દેખાય છે.

## 1.0.17 — 2026-12-24

- New: after an update, Vayro shows "What's new" once with the list of changes. You can open it again any time from You → Help and feedback → What's new.
- The same list is on the update card before you download, in the GitHub release and in the README.

ગુજરાતી: અપડેટ પછી ઍપમાં "નવું શું છે" ની યાદી દેખાશે.

## 1.0.16 — 2026-12-24

- Fix: in a group, "Add members" showed its title one letter per line. The sheet now has the title and an Add button with the number of people you picked.
- Fix: the "Requests" row in Chats had the same squeezed text problem.
- Requests: the Accept button no longer stretches across the row.

ગુજરાતી: ગ્રુપમાં "સભ્યો ઉમેરો" લખાણ ઊભું (એક એક અક્ષર) દેખાતું હતું તે સુધાર્યું.

## 1.0.15 — 2026-12-24

- Fix: switching your account to Private (or back to Public) showed an error. It works now, in the app and on the website.
- Private accounts are now really private: a new person can only message you after you accept their request, and your photo and About stay hidden from them until then (also in search).
- Requests now show the name and username of who sent them.
- Tapping "Message" on a private account sends a request and shows "Request sent" instead of an error.

ગુજરાતી: પબ્લિક / પ્રાઇવેટ એકાઉન્ટ બદલતાં આવતી ભૂલ સુધારી. હવે પ્રાઇવેટ એકાઉન્ટમાં વિનંતી સ્વીકારો પછી જ નવા લોકો મેસેજ કરી શકે છે.

## 1.0.14 — 2026-12-24

- Fix: installing Vayro for the first time from the download page could fail with "App not installed as package appears to be invalid". The APK is now signed with every Android signature scheme (v1, v2 and v3, same key as before, so updates keep working) and uses the classic compressed layout every installer accepts.
- The download is much smaller (phones only: no emulator build inside).
- The app checks that an update download is complete before opening the installer.
- Download page: shows the version and size, links straight to the file, and explains what to do if Android refuses an old or half-finished download.
- Website: opening the download page no longer replaces the offline copy of the app.

ગુજરાતી: વેબસાઇટ પરથી પહેલી વાર ઇન્સ્ટોલ કરતાં "package appears to be invalid" આવતું હતું તે સુધાર્યું, અને APK હવે ઘણી નાની છે.

## 1.0.13 — 2026-12-24

- Admin panel: cleaner spacing in the Announce and "Also from YG" forms, stats tiles and dialogs; dialogs scroll when the keyboard is open.
- Admins can delete an announcement (app and website); it disappears from everyone's Vayro Official chat.
- Profile setup: fixed a tight gap between the fields.
- Fix: a chat closed while it was still loading no longer keeps checking for messages in the background.

ગુજરાતી: એડમિન પેનલમાં સારી જગ્યા, અને જાહેરાત (announcement) હવે ડિલીટ કરી શકાય છે.

## 1.0.12 — 2026-12-23

- New WhatsApp look in dark and light: WhatsApp greens, chat wallpaper colour, green and white message bubbles, grey-blue fields.
- Chats: "Vayro" title with camera and ⋮ menu (New group, Starred, Requests, Read all), green New chat button, round search bar.
- Filter chips: All, Unread, Favourites, Groups. Long-press a chat → Add to Favourites.
- Unread chats show the time and count in green.
- Website: the same colours and the Favourites chip.

ગુજરાતી: નવો WhatsApp જેવો દેખાવ (ડાર્ક અને લાઇટ), લીલા બટન અને બબલ, અને "મનપસંદ" ફિલ્ટર.

## 1.0.11 — 2026-12-23

- Private account: You → Account → Account privacy → Private. New people then send a request first; your photo, About and status stay hidden until you accept.
- Messaging a private account shows "Request sent". Requests you get show at the top of Chats with Accept and Decline.
- People you already chat with are not affected.
- Works after the next server update; until then everyone stays public, as before.
- Website: the same Account privacy setting, Requests and "Request sent".

ગુજરાતી: હવે એકાઉન્ટ ખાનગી કરી શકો છો — નવા લોકો પહેલા વિનંતી મોકલશે, તમે સ્વીકારો પછી જ ફોટો, About અને સ્ટેટસ દેખાશે.

## 1.0.10 — 2026-12-23

- Sign in with an email code: tap "Email code", type the code from your email, done — no password needed (same as the website).
- Status videos play inside the status viewer; hold to pause, swipe left or right for the next or previous status.
- Photo and video statuses post in the background with a progress ring on My status; if it fails, tap Retry.
- Website: status uploads in the background with Retry, swipe in the status viewer.
- Ready for private accounts (comes in the next version once the server update runs).

ગુજરાતી: ઇમેઇલ કોડથી સાઇન ઇન; સ્ટેટસ વિડિયો વ્યૂઅરમાં ચાલે છે; ફોટો/વિડિયો સ્ટેટસ પાછળથી અપલોડ થાય છે અને નિષ્ફળ જાય તો ફરી પ્રયાસ કરો.

## 1.0.9 — 2026-12-23

- You stay signed in until you tap Sign out, even after days offline; the app refreshes your session by itself.
- Swipe a message to the right to reply to it, like WhatsApp.
- Hidden chats ask for your fingerprint (or PIN) every time you open one — from the list, a notification, search, starred messages or calls.
- Very big files (up to 1.5 GB) send phone-to-phone without filling the phone's memory, keep going in the background, and resume after a network drop.
- Admins: the admin panel (stats, users, block/unblock, announcements, YG apps) is now in the app under You.
- Website: stays signed in, hidden chats ask the PIN every time, big transfers resume after a stall.

ગુજરાતી: હવે સાઇન આઉટ ન કરો ત્યાં સુધી સાઇન-ઇન રહેશો; મેસેજ જમણી બાજુ સ્વાઇપ કરી જવાબ આપો; છુપાયેલી ચૅટ દરેક વખતે ફિંગરપ્રિન્ટ/PIN માંગે છે; 1.5 GB સુધીની ફાઇલ મોકલો.

## 1.0.8 — 2026-12-23

- Offline mode: Vayro opens without internet and shows your chats, messages, profile photos, Updates and statuses from last time. A quiet "Waiting for network…" line shows instead of an error, and messages you write go out by themselves when the network is back.
- Status rings: a contact's photo has a green ring while they have a status you haven't seen (grey once seen), in the chat list and the chat header; tap the photo to open it.
- Blue verified seal on the website, and a smoother tab bar.
- Website: same offline mode (chats, messages, statuses and profile photos cached on this browser, encrypted).

ગુજરાતી: હવે ઇન્ટરનેટ વગર પણ Vayro ખૂલે છે અને છેલ્લા ચૅટ, મેસેજ અને સ્ટેટસ બતાવે છે; નેટવર્ક પાછું આવે ત્યારે મેસેજ જાતે જાય છે; સ્ટેટસ હોય ત્યારે ફોટા પર લીલી રિંગ.

## 1.0.7 — 2026-12-22

- Big files (over 50 MB) can now be sent and received in the app too, directly phone-to-phone (works with the website), with progress, pause, resume and cancel.
- Status in the Updates tab: post text (with a colour), photo or video for 24 hours; your contacts see it with green rings; see who viewed your status; delete it.
- Groups: the creator is admin; admins add and remove members and make or dismiss admins; anyone can exit the group ("X left").
- A message that failed to send: tap it (red ⓘ) → Resend or Delete.
- Photos in chats are smaller, like WhatsApp, with the time on the photo.
- New WhatsApp-style message bar: round +, rounded text box with the emoji button, camera, round green mic / send, and the chat shows behind it.
- Website: same message bar, short messages keep the time on the same line, smooth sliding tab bar, Status (Updates tab; "Status" in the ⋯ menu on a computer), WhatsApp-style group info (add / remove members, admins, exit, mute, clear chat) and Resend.
- Group notices ("Ravi added Mira", "Mira left") show as a small centred line in the chat and in the chat list, in the app and on the website.

ગુજરાતી: હવે ઍપમાં 50 MB થી મોટી ફાઇલ મોકલો-મેળવો, સ્ટેટસ (24 કલાક), ગ્રુપ ઍડમિન, ન ગયેલા મેસેજ માટે "ફરી મોકલો", નાના ફોટા અને WhatsApp જેવો મેસેજ બાર.

## 1.0.6 — 2026-12-21

- The app now tells you when a new version is ready: "Update available" in the You tab, with what's new and an Update button that downloads and installs it.
- You → Help and feedback → Check for updates.
- Short messages ("hi", "ok") now have small bubbles with the time on the same line, like WhatsApp. Also for received messages, edited and starred messages, and deleted messages.
- Website: when a new version is online, a "New version available — Reload" bar appears.

ગુજરાતી: નવું વર્ઝન આવે ત્યારે ઍપ જાતે કહેશે (You ટૅબમાં "Update" બટન); નાના મેસેજના બબલ હવે નાના અને સમય એ જ લાઇનમાં.

## 1.0.5 — 2026-12-21

- Voice and video calls in the app (they work with the website too), with ringing when the app is closed and a call log in the Calls tab.
- Call buttons in the chat header and on the contact's profile.
- Search inside a chat, starred messages of a chat, emoji button, jump to the latest message, tap a reply to see the original, tappable links.
- Encryption notice and a warning when a contact's security code changes.
- Camera button in Chats; download my data and delete account in You → Account.
- Website: change password, invite a friend, "Also from YG" apps, automatic theme.

ગુજરાતી: ઍપમાં હવે વૉઇસ અને વીડિયો કૉલ, ચેટમાં શોધ, ઇમોજી બટન અને ઘણું બધું વેબસાઇટ જેવું.
