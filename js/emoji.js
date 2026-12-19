// Lightweight emoji picker (no external data). Recent emoji kept in localStorage.
import { t } from './i18n.js';
import { h } from './util.js';

export const QUICK = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

const SETS = {
  Smileys: '😀 😃 😄 😁 😆 🥹 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🫣 🤭 🫢 🤫 🤥 😶 😐 😑 😬 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👻 💀 🤖 👽 🎃 😺 😸 😹 😻',
  Gestures: '👋 🤚 🖐️ ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 🫶 👐 🤲 🤝 🙏 ✍️ 💪 🦾 🧠 👀 👁️ 👄 🫦 💋',
  Hearts: '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❤️‍🔥 ❤️‍🩹 💕 💞 💓 💗 💖 💘 💝 💟 ♥️ 💯 💢 💥 💫 💦 💨 🕊️',
  Nature: '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🦆 🦉 🦋 🐝 🐞 🐢 🐍 🐙 🐬 🐳 🦚 🦜 🌸 🌼 🌻 🌺 🌹 🌷 🌱 🌿 🍀 🌴 🌵 🍁 🌈 ☀️ 🌤️ ⛅ 🌧️ ⛈️ ❄️ 🔥 🌊 🌙 ⭐ ✨',
  Food: '🍎 🍊 🍋 🍌 🍉 🍇 🍓 🫐 🍒 🥭 🍍 🥥 🥝 🍅 🥑 🌶️ 🌽 🥕 🧄 🧅 🥔 🍞 🧀 🍳 🥞 🍕 🍔 🍟 🌭 🥪 🌮 🌯 🥗 🍝 🍜 🍛 🍣 🍱 🥟 🍤 🍚 🍙 🍘 🥮 🍦 🍩 🍪 🎂 🍰 🧁 🍫 🍬 🍭 ☕ 🍵 🧋 🥤 🍹 🍺 🥂',
  Activity: '⚽ 🏀 🏈 ⚾ 🎾 🏐 🏏 🏸 🏓 🥊 🏆 🥇 🎯 🎮 🎲 🧩 🎨 🎬 🎤 🎧 🎸 🥁 🎹 🎺 🎻 💃 🕺 🧘 🏃 🚴 🏊 🧗 🎉 🎊 🎈 🎁 🪔 🪅 🎆 🎇',
  Travel: '🚗 🚕 🛺 🚌 🚎 🏎️ 🚓 🚑 🚲 🛵 🏍️ 🚂 🚆 🚇 ✈️ 🛫 🚀 🛸 🚢 ⛵ 🏠 🏡 🏢 🏬 🏥 🏫 🛕 🕌 ⛪ 🏰 🗼 🗽 ⛰️ 🏔️ 🏖️ 🏝️ 🌋 🗺️ 🧭 ⏰',
  Objects: '📱 💻 ⌨️ 🖥️ 🖨️ 📷 📸 📹 🎥 📞 ☎️ 📺 📻 ⏳ 💡 🔦 🕯️ 💸 💵 💰 💳 💎 🔧 🔨 🛠️ 🔑 🗝️ 🔒 🔓 🧲 🧪 💊 🩺 📦 📫 ✉️ 📝 📌 📎 ✂️ 📚 📖 🔖 🗓️ 📈 🛒 👓 🕶️ 👕 👗 👟 👑 💍',
  Symbols: '✅ ☑️ ✔️ ❌ ❎ ➕ ➖ ➗ ✖️ ❓ ❗ ‼️ ⁉️ 💤 🔔 🔕 🎵 🎶 ⚠️ 🚫 ⛔ ♻️ 🔁 🔄 ▶️ ⏸️ ⏹️ ⏺️ 🆗 🆕 🆒 🆓 🔝 🔜 🔴 🟠 🟡 🟢 🔵 🟣 ⚫ ⚪ 🟥 🟩 🟦 ♾️ ✳️ #️⃣ 🇮🇳',
};

const RECENT_KEY = 'hush.recentEmoji';
export function recentEmoji() { try { return JSON.parse(localStorage.getItem(RECENT_KEY)) || []; } catch { return []; } }
export function pushRecent(e) {
  const r = [e, ...recentEmoji().filter((x) => x !== e)].slice(0, 24);
  localStorage.setItem(RECENT_KEY, JSON.stringify(r));
}

/** Build a picker element. onPick(emoji) is called for every tap. */
export function emojiPicker(onPick) {
  const tabs = h('div', { class: 'emoji-tabs', role: 'tablist' });
  const grid = h('div', { class: 'emoji-grid', role: 'listbox', 'aria-label': t('Emoji') });
  const cats = { Recent: recentEmoji().join(' '), ...SETS };
  const icons = { Recent: '🕘', Smileys: '😀', Gestures: '👋', Hearts: '❤️', Nature: '🌸', Food: '🍕', Activity: '⚽', Travel: '✈️', Objects: '💡', Symbols: '✅' };
  const show = (cat) => {
    grid.replaceChildren(...(cats[cat] || '').split(' ').filter(Boolean).map((e) =>
      h('button', { type: 'button', class: 'emoji', 'aria-label': e, onclick: () => { pushRecent(e); onPick(e); } }, e)));
    if (!grid.children.length) grid.append(h('p', { class: 'muted small pad' }, t('Your recent emoji appear here.')));
    tabs.querySelectorAll('button').forEach((b) => b.setAttribute('aria-selected', b.dataset.cat === cat));
    grid.scrollTop = 0;
  };
  for (const c of Object.keys(cats)) tabs.append(h('button', { type: 'button', role: 'tab', dataset: { cat: c }, 'aria-label': t(c), title: t(c), onclick: () => show(c) }, icons[c]));
  show(recentEmoji().length ? 'Recent' : 'Smileys');
  return h('div', { class: 'emoji-picker' }, tabs, grid);
}
