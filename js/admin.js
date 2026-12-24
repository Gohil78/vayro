// Vayro admin panel (admin.html). Only people listed in public.admins can use it;
// every action is checked again on the server (admin RPCs + 'admin-users' Edge Function)
// and written to the append-only audit log.
//
// What admins CAN do: see accounts (email, username, join date, last seen), counts,
// block / unblock, delete an account, send announcements ("Vayro Official").
// What admins CANNOT do: read messages, photos, voice notes, files or calls.
// They are end-to-end encrypted on users' phones and the server only has ciphertext.
import { CONFIG } from '../config.js';
import { getClient, configured } from './supa.js';
import { h, icon, toast, confirmDialog, fmtFull, fmtLastSeen, avatar, debounce } from './util.js';
import { broadcastDeleteError } from './announce.js';

const root = document.getElementById('admin');
// Icon names the Android app knows for "Also from YG" (used when there is no logo).
const YG_ICONS = [['apps', 'Apps'], ['pdf', 'PDF'], ['print', 'Printer'], ['scan', 'Scanner'], ['web', 'Website'], ['tools', 'Tools'], ['chat', 'Chat'], ['photo', 'Photo'], ['video', 'Video'], ['music', 'Music'], ['shop', 'Shop'], ['money', 'Money']];
const PAGE = 25;
const THEME_KEY = 'hush.theme';
function applyTheme(t) {
  const mode = t || localStorage.getItem(THEME_KEY) || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
  document.documentElement.dataset.theme = mode;
  return mode;
}
applyTheme();

const NO_READ_NOTE = `Admins can't read anyone's chats. Messages, photos, voice notes, files and calls are end-to-end encrypted on people's phones — the server only stores locked (encrypted) data, so this panel shows accounts, counts and times, never content.`;
const NO_READ_NOTE_GU = 'એડમિન કોઈના મેસેજ વાંચી શકતા નથી. બધું ફોનમાં જ એન્ક્રિપ્ટ થાય છે.';

const ACTIONS = {
  block: 'Blocked', unblock: 'Unblocked', delete_user: 'Deleted account', broadcast: 'Sent announcement', delete_broadcast: 'Deleted announcement',
  auth_ban: 'Banned login', auth_unban: 'Unbanned login',
};

class Admin {
  constructor(sb) {
    this.sb = sb;
    this.q = ''; this.offset = 0; this.total = 0;
    this.users = []; this.selected = new Map();   // id → label
  }

  async boot() {
    const { data: { session } } = await this.sb.auth.getSession();
    if (!session) return this.renderSignIn();
    this.me = session.user;
    const { data, error } = await this.sb.rpc('my_account_status');
    if (error) return this.renderError(error.message);
    const st = Array.isArray(data) ? data[0] : data;
    if (!st?.is_admin || st.blocked) return this.renderNotAdmin();
    this.renderShell();
    await Promise.all([this.loadStats(), this.loadUsers(), this.loadAudit(), this.loadBroadcasts(), this.loadYg()]);
  }

  // ------------------------------------------------------------ gates
  frame(...kids) {
    root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass' },
      h('div', { class: 'brand' }, h('div', { class: 'logo-orb' }), h('div', null, h('h1', null, `${CONFIG.APP_NAME} Admin`), h('p', { class: 'muted' }, 'For the Vayro team only'))),
      ...kids)));
  }
  renderSignIn() {
    const email = h('input', { class: 'field', type: 'email', autocomplete: 'email', placeholder: 'you@example.com', 'aria-label': 'Email', required: true });
    const pass = h('input', { class: 'field', type: 'password', autocomplete: 'current-password', placeholder: 'Password', 'aria-label': 'Password', required: true });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    this.frame(
      h('form', { class: 'auth-form', onsubmit: async (e) => {
        e.preventDefault(); msg.textContent = '';
        const { error } = await this.sb.auth.signInWithPassword({ email: email.value.trim().toLowerCase(), password: pass.value });
        if (error) { msg.textContent = error.message; return; }
        this.boot();
      } }, email, pass, h('button', { class: 'btn primary wide', type: 'submit' }, 'Sign in'), msg),
      h('p', { class: 'small muted center' }, h('a', { href: './' }, '← Back to the app')));
  }
  renderNotAdmin() {
    this.frame(
      h('h2', null, 'Admins only'),
      h('p', { class: 'muted' }, `You are signed in as ${this.me.email}, but this account is not an admin.`),
      h('p', { class: 'small muted' }, 'The owner makes an account admin once, in Supabase → SQL Editor:'),
      h('pre', { class: 'sql' }, `insert into public.admins (user_id, note)\nselect id, 'owner' from auth.users\nwhere email = '${this.me.email}'\non conflict do nothing;`),
      h('div', { class: 'row-end' },
        h('a', { class: 'btn ghost', href: './' }, 'Back to the app'),
        h('button', { class: 'btn primary', onclick: async () => { await this.sb.auth.signOut(); this.renderSignIn(); } }, 'Sign out')));
  }
  renderError(m) { this.frame(h('h2', null, 'Could not load'), h('p', { class: 'muted' }, m), h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Retry')); }

  // ------------------------------------------------------------ shell
  renderShell() {
    this.statsEl = h('div', { class: 'stats' }, h('p', { class: 'muted' }, 'Loading…'));
    this.chartEl = h('div');
    this.searchIn = h('input', { class: 'search', type: 'search', placeholder: 'Search name, username or email', 'aria-label': 'Search users', oninput: debounce(() => { this.q = this.searchIn.value.trim(); this.offset = 0; this.loadUsers(); }, 300) });
    this.usersEl = h('div', { class: 'users' });
    this.pagerEl = h('div', { class: 'pager' });
    this.selInfo = h('span', { class: 'small muted' });
    this.auditEl = h('div', { class: 'audit audit-log' });
    this.bcListEl = h('div', { class: 'audit bc-list' });
    this.ygEl = h('div', { class: 'audit yg-list' });

    const title = h('input', { class: 'field', maxlength: 80, placeholder: 'Title (e.g. New feature)', 'aria-label': 'Announcement title' });
    const body = h('textarea', { class: 'field', maxlength: 1000, placeholder: 'Message to users (plain text, max 1000 characters)', 'aria-label': 'Announcement message' });
    let audience = 'all';
    this.audSeg = h('div', { class: 'seg small', role: 'tablist' },
      ...[['all', 'All users'], ['selected', 'Selected users']].map(([k, l]) => h('button', { type: 'button', dataset: { a: k }, 'aria-selected': String(k === 'all'), onclick: () => {
        audience = k; this.audSeg.querySelectorAll('button').forEach((b) => b.setAttribute('aria-selected', String(b.dataset.a === k))); this.updateSel();
      } }, l)));
    this.audience = () => audience;
    const sendBtn = h('button', { class: 'btn primary', type: 'button', onclick: async () => {
      const t = title.value.trim(), b = body.value.trim();
      if (!t || !b) return toast('Write a title and a message');
      const ids = audience === 'selected' ? [...this.selected.keys()] : null;
      if (audience === 'selected' && !ids.length) return toast('Tick users in the list first');
      const ok = await confirmDialog({ title: 'Send announcement?', text: `“${t}” goes to ${ids ? ids.length + ' selected user(s)' : 'ALL users'} as a message from ${CONFIG.APP_NAME} Official${ids ? '' : ' (and a push notification where it is on)'}. It is not end-to-end encrypted and cannot be unsent.`, ok: 'Send' });
      if (!ok) return;
      sendBtn.disabled = true;
      const { error } = await this.sb.rpc('admin_send_broadcast', { p_title: t, p_body: b, p_users: ids });
      sendBtn.disabled = false;
      if (error) return toast(error.message, 4500);
      title.value = ''; body.value = ''; toast('Announcement sent');
      this.loadAudit(); this.loadStats(); this.loadBroadcasts();
    } }, icon('send', 18), ' Send');

    root.replaceChildren(h('main', { class: 'admin' },
      h('header', { class: 'admin-head glass' }, h('div', { class: 'logo-orb' }),
        h('div', { class: 'grow' }, h('h1', null, `${CONFIG.APP_NAME} Admin`), h('small', { class: 'muted' }, this.me.email)),
        h('a', { class: 'btn ghost sm', href: './' }, 'Open app'),
        h('button', { class: 'icon-btn', type: 'button', 'aria-label': 'Toggle theme', onclick: () => localStorage.setItem(THEME_KEY, applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark')) }, icon('sun')),
        h('button', { class: 'icon-btn', type: 'button', 'aria-label': 'Sign out', onclick: async () => { await this.sb.auth.signOut(); this.renderSignIn(); } }, icon('logout'))),
      h('div', { class: 'admin-note', role: 'note' }, icon('lock', 20), h('div', null, h('b', null, 'Privacy: '), NO_READ_NOTE, h('br'), h('span', { lang: 'gu' }, NO_READ_NOTE_GU))),
      this.statsEl,
      h('div', { class: 'admin-grid' },
        h('section', { class: 'card glass' },
          h('h2', null, icon('users', 20), 'Users'),
          h('div', { class: 'toolbar' }, h('div', { class: 'search-wrap' }, icon('search', 18), this.searchIn), this.selInfo),
          this.usersEl, this.pagerEl),
        h('div', { class: 'admin-grid', style: { gridTemplateColumns: '1fr' } },
          h('section', { class: 'card glass' },
            h('h2', null, icon('chat', 20), `Announce as ${CONFIG.APP_NAME} Official`),
            h('p', { class: 'small muted', style: { margin: 0 } }, 'Shows as a verified, read-only chat for users. Plain text, one-way.'),
            this.audSeg, title, body, h('div', { class: 'row-end', style: { marginTop: 0 } }, sendBtn),
            h('h3', { class: 'small muted', style: { margin: '4px 0 0' } }, 'Recent announcements'), this.bcListEl),
          this.ygSection(),
          h('section', { class: 'card glass' }, h('h2', null, icon('chart', 20), 'Activity (14 days)'), this.chartEl),
          h('section', { class: 'card glass' }, h('h2', null, icon('shield', 20), 'Audit log'),
            h('p', { class: 'small muted', style: { margin: 0 } }, 'Every admin action is recorded here and cannot be edited.'), this.auditEl)))));
    this.updateSel();
  }

  // ------------------------------------------------------------ data
  async loadStats() {
    const tz = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
    const { data: s, error } = await this.sb.rpc('admin_stats', { p_days: 14, p_tz: tz });
    if (error) { this.statsEl.replaceChildren(h('p', { class: 'muted' }, error.message)); return; }
    const card = (n, l) => h('div', { class: 'stat glass' }, h('b', null, Number(n || 0).toLocaleString()), h('span', null, l));
    this.statsEl.replaceChildren(
      card(s.users, 'Users'), card(s.new_7d, 'New this week'), card(s.active_24h, 'Active in 24 h'),
      card(s.messages_total, 'Messages (encrypted)'), card(s.blocked, 'Blocked'), card(s.push_devices, 'Push devices'),
      card(s.broadcasts, 'Announcements'), card(s.admins, 'Admins'));
    const days = s.per_day || [];
    const max = Math.max(1, ...days.map((d) => Math.max(d.messages, d.signups)));
    this.chartEl.replaceChildren(
      h('div', { class: 'bars', role: 'img', 'aria-label': 'Messages and sign-ups per day' }, days.map((d) => h('div', { class: 'bar', title: `${d.day}: ${d.messages} messages, ${d.signups} sign-ups` },
        h('i', { style: { height: (d.messages / max * 100) + '%' } }), h('i', { class: 's', style: { height: (d.signups / max * 100) + '%' } })))),
      h('div', { class: 'legend' }, h('span', null, 'Messages'), h('span', { class: 's' }, 'Sign-ups'), h('span', { style: { marginLeft: 'auto' } }, s.timezone)));
  }

  async loadUsers() {
    const { data, error } = await this.sb.rpc('admin_list_users', { p_q: this.q, p_limit: PAGE, p_offset: this.offset });
    if (error) { this.usersEl.replaceChildren(h('p', { class: 'muted' }, error.message)); return; }
    this.users = data || [];
    this.total = this.users[0]?.total ? Number(this.users[0].total) : 0;
    this.renderUsers();
  }

  renderUsers() {
    if (!this.users.length) { this.usersEl.replaceChildren(h('p', { class: 'muted pad' }, this.q ? 'Nobody matches.' : 'No users yet.')); this.pagerEl.replaceChildren(); return; }
    this.usersEl.replaceChildren(...this.users.map((u) => this.userRow(u)));
    const from = this.offset + 1, to = this.offset + this.users.length;
    this.pagerEl.replaceChildren(
      h('button', { class: 'btn ghost sm', disabled: this.offset === 0, onclick: () => { this.offset = Math.max(0, this.offset - PAGE); this.loadUsers(); } }, '← Prev'),
      h('span', null, `${from}–${to} of ${this.total}`),
      h('button', { class: 'btn ghost sm', disabled: to >= this.total, onclick: () => { this.offset += PAGE; this.loadUsers(); } }, 'Next →'));
  }

  userRow(u) {
    const name = u.display_name || u.username || u.email;
    const label = u.username ? '@' + u.username : u.email;
    const cb = h('input', { type: 'checkbox', 'aria-label': 'Select ' + label, checked: this.selected.has(u.id), onchange: () => { cb.checked ? this.selected.set(u.id, label) : this.selected.delete(u.id); this.updateSel(); } });
    const avUrl = u.avatar_path ? this.sb.storage.from('avatars').getPublicUrl(u.avatar_path).data.publicUrl : null;
    const tags = [
      u.is_admin ? h('span', { class: 'chip is-admin' }, 'Admin') : null,
      u.blocked_at ? h('span', { class: 'chip danger', title: u.block_reason || '' }, 'Blocked' + (u.block_reason ? ': ' + u.block_reason : '')) : null,
      u.devices ? h('span', { class: 'chip ok' }, `🔔 ${u.devices}`) : null,
      h('span', { class: 'chip' }, 'Joined ' + fmtFull(u.created_at)),
    ];
    const seen = u.last_seen ? fmtLastSeen(u.last_seen).replace(/^last seen /, 'Seen ') : 'Never opened';
    const actions = u.is_admin || u.id === this.me.id ? h('div', { class: 'u-actions' }, h('small', { class: 'muted' }, u.id === this.me.id ? 'You' : 'Admin')) :
      h('div', { class: 'u-actions' },
        u.blocked_at
          ? h('button', { class: 'btn ghost sm', type: 'button', onclick: () => this.setBlock(u, false) }, 'Unblock')
          : h('button', { class: 'btn ghost sm', type: 'button', onclick: () => this.setBlock(u, true) }, 'Block'),
        h('button', { class: 'btn danger sm', type: 'button', onclick: () => this.deleteUser(u) }, 'Delete'));
    return h('div', { class: 'urow' + (u.blocked_at ? ' is-blocked' : ''), dataset: { uid: u.id } },
      cb, avatar(name, avUrl, 40),
      h('div', { class: 'u-main' }, h('b', null, name), h('small', { class: 'muted' }, `${label} · ${u.email} · ${seen}`), h('div', { class: 'u-tags' }, tags)),
      actions);
  }

  updateSel() {
    const n = this.selected.size;
    if (this.selInfo) this.selInfo.textContent = n ? `${n} selected` : '';
    const b = this.audSeg?.querySelector('[data-a=selected]');
    if (b) b.textContent = `Selected users (${n})`;
  }

  async setBlock(u, block) {
    let reason = null;
    if (block) {
      reason = await confirmDialog({ title: `Block ${u.username ? '@' + u.username : u.email}?`, text: 'They will see a "blocked" screen and cannot send or receive messages. Their push devices are removed. You can unblock later. Reason (shown to them, optional):', ok: 'Block', danger: true, input: { placeholder: 'e.g. spam', label: 'Reason' } });
      if (reason === false) return;
    } else if (!(await confirmDialog({ title: `Unblock ${u.username ? '@' + u.username : u.email}?`, ok: 'Unblock' }))) return;
    const { error } = await this.sb.rpc('admin_set_block', { p_user: u.id, p_block: block, p_reason: reason || null });
    if (error) return toast(error.message, 4500);
    toast(block ? 'Blocked' : 'Unblocked');
    this.loadUsers(); this.loadStats(); this.loadAudit();
  }

  async deleteUser(u) {
    const ok = await confirmDialog({ title: `Delete ${u.username ? '@' + u.username : u.email}?`,
      text: 'This permanently deletes the account, their profile, every message they sent, their files and empty chats. It cannot be undone. Type DELETE to confirm.',
      ok: 'Delete forever', danger: true, input: { placeholder: 'DELETE', match: 'DELETE', label: 'Type DELETE' } });
    if (!ok) return;
    toast('Deleting…', 8000);
    const { data, error } = await this.sb.functions.invoke('admin-users', { body: { action: 'delete', user_id: u.id } });
    if (error) {
      let m = error.message;
      try { m = (await error.context?.json())?.error || m; } catch {}
      return toast('Delete failed: ' + m, 6000);
    }
    this.selected.delete(u.id); this.updateSel();
    toast(`Account deleted${data?.files_removed ? ` (${data.files_removed} files removed)` : ''}`);
    this.loadUsers(); this.loadStats(); this.loadAudit();
  }

  async loadAudit() {
    const { data, error } = await this.sb.from('admin_audit').select('id,admin_id,action,target_user,details,created_at').order('created_at', { ascending: false }).limit(50);
    if (error) { this.auditEl.replaceChildren(h('p', { class: 'muted' }, error.message)); return; }
    if (!data?.length) { this.auditEl.replaceChildren(h('p', { class: 'muted small' }, 'No admin actions yet.')); return; }
    this.auditEl.replaceChildren(...data.map((r) => {
      const d = r.details || {};
      const who = d.username ? '@' + d.username : r.target_user ? r.target_user.slice(0, 8) : '';
      const extra = r.action === 'broadcast' ? `“${d.title}” → ${d.audience === 'all' ? 'all' : d.recipients + ' user(s)'}` : r.action === 'delete_broadcast' ? `“${d.title}”` : d.reason ? 'Reason: ' + d.reason : d.error ? 'Error: ' + d.error : '';
      return h('div', { class: 'audit-row' }, h('b', null, ACTIONS[r.action] || r.action), h('span', null, who, extra ? h('small', { class: 'muted block' }, extra) : null),
        h('time', null, fmtFull(r.created_at) + (r.admin_id === this.me.id ? ' · by you' : '')));
    }));
  }

  async loadBroadcasts() {
    const { data, error } = await this.sb.from('broadcasts').select('id,title,body,audience,created_at').order('created_at', { ascending: false }).limit(20);
    if (error) { this.bcListEl.replaceChildren(h('p', { class: 'muted small' }, error.message)); return; }
    if (!data?.length) { this.bcListEl.replaceChildren(h('p', { class: 'muted small' }, 'None yet.')); return; }
    this.bcListEl.replaceChildren(...data.map((b) => h('div', { class: 'audit-row bc-row', dataset: { id: b.id } },
      h('b', { class: 'bc-title' }, b.title),
      h('button', { class: 'icon-btn bc-del', type: 'button', title: 'Delete announcement', 'aria-label': 'Delete announcement', onclick: () => this.deleteBroadcast(b) }, icon('trash', 18)),
      h('span', { class: 'bc-body' }, b.body.length > 140 ? b.body.slice(0, 137) + '…' : b.body),
      h('time', null, (b.audience === 'all' ? 'All users' : 'Selected') + ' · ' + fmtFull(b.created_at)))));
  }

  async deleteBroadcast(b) {
    const ok = await confirmDialog({ title: 'Delete announcement?', text: `“${b.title}” is removed from the ${CONFIG.APP_NAME} Official chat of every user it was sent to. Push notifications that already arrived can’t be taken back.`, ok: 'Delete', danger: true });
    if (!ok) return;
    const { data, error } = await this.sb.rpc('admin_delete_broadcast', { p_id: String(b.id) });
    if (error) return toast(broadcastDeleteError(error), 6000);
    this.bcListEl.querySelector(`[data-id="${CSS.escape(String(b.id))}"]`)?.remove();
    toast(data === false ? 'Already deleted' : 'Announcement deleted');
    this.loadBroadcasts(); this.loadStats(); this.loadAudit();
  }
  // ------------------------------------------------------------ "Also from YG"
  // The round app links at the bottom of the You tab in the Android app.
  // Saved in public.yg_apps; the app reads them every time the You tab opens.
  ygSection() {
    const name = h('input', { class: 'field', maxlength: 40, placeholder: 'App name (e.g. PDF Editor)', 'aria-label': 'App name' });
    const url = h('input', { class: 'field', type: 'url', placeholder: 'https://…', 'aria-label': 'App link' });
    const logo = h('input', { class: 'field', type: 'url', placeholder: 'Logo image link (optional, square PNG/JPG)', 'aria-label': 'Logo link' });
    const iconSel = h('select', { class: 'field', 'aria-label': 'Icon' },
      ...YG_ICONS.map(([k, l]) => h('option', { value: k }, l)));
    const add = h('button', { class: 'btn primary', type: 'button', onclick: async () => {
      const n = name.value.trim(), u = url.value.trim(), lg = logo.value.trim();
      if (!n || !/^https?:\/\//i.test(u)) return toast('Write a name and a full https:// link');
      if (lg && !/^https?:\/\//i.test(lg)) return toast('Logo must be a full https:// link');
      const sort = (this.yg?.reduce((m, a) => Math.max(m, a.sort), 0) || 0) + 1;
      add.disabled = true;
      const { error } = await this.sb.from('yg_apps').insert({ name: n, url: u, icon: iconSel.value, logo_url: lg || null, sort });
      add.disabled = false;
      if (error) return toast(error.message, 4500);
      name.value = ''; url.value = ''; logo.value = ''; toast('App added');
      this.loadYg();
    } }, icon('send', 18), ' Add app');
    return h('section', { class: 'card glass' },
      h('h2', null, icon('users', 20), 'Also from YG (app links)'),
      h('p', { class: 'small muted', style: { margin: 0 } }, 'Round app icons at the bottom of the You tab. Changes show in the app the next time the You tab opens.'),
      name, url, iconSel, logo, h('div', { class: 'row-end', style: { marginTop: 0 } }, add), this.ygEl);
  }

  async loadYg() {
    const { data, error } = await this.sb.from('yg_apps').select('id,name,url,icon,logo_url,sort,enabled').order('sort').order('created_at');
    if (error) { this.ygEl.replaceChildren(h('p', { class: 'muted small' }, error.message)); return; }
    this.yg = data || [];
    if (!this.yg.length) { this.ygEl.replaceChildren(h('p', { class: 'muted small' }, 'No apps yet. The section is hidden in the app.')); return; }
    const upd = async (id, patch, msg) => {
      const { error: e } = await this.sb.from('yg_apps').update({ ...patch, updated_at: new Date().toISOString() }).eq('id', id);
      if (e) return toast(e.message, 4500);
      if (msg) toast(msg);
      this.loadYg();
    };
    const move = async (i, d) => {
      const a = this.yg[i], b = this.yg[i + d];
      if (!a || !b) return;
      const sa = a.sort === b.sort ? i + 1 : a.sort, sb = a.sort === b.sort ? i + 1 + d : b.sort;
      await this.sb.from('yg_apps').update({ sort: sb }).eq('id', a.id);
      await this.sb.from('yg_apps').update({ sort: sa }).eq('id', b.id);
      this.loadYg();
    };
    this.ygEl.replaceChildren(...this.yg.map((a, i) => h('div', { class: 'audit-row' },
      h('b', null, a.name + (a.enabled ? '' : ' (hidden)')),
      h('span', null, h('a', { href: a.url, target: '_blank', rel: 'noopener' }, a.url), h('small', { class: 'muted block' }, 'Icon: ' + a.icon + (a.logo_url ? ' · has logo' : ''))),
      h('span', { style: { display: 'flex', gap: '6px', flexWrap: 'wrap' } },
        h('button', { class: 'btn ghost sm', type: 'button', disabled: i === 0, onclick: () => move(i, -1) }, '↑'),
        h('button', { class: 'btn ghost sm', type: 'button', disabled: i === this.yg.length - 1, onclick: () => move(i, 1) }, '↓'),
        h('button', { class: 'btn ghost sm', type: 'button', onclick: () => {
          const n = prompt('App name', a.name); if (n === null) return;
          const u = prompt('Link (https://…)', a.url); if (u === null) return;
          if (!n.trim() || !/^https?:\/\//i.test(u.trim())) return toast('Write a name and a full https:// link');
          upd(a.id, { name: n.trim(), url: u.trim() }, 'Saved');
        } }, 'Edit'),
        h('button', { class: 'btn ghost sm', type: 'button', onclick: () => upd(a.id, { enabled: !a.enabled }, a.enabled ? 'Hidden' : 'Shown') }, a.enabled ? 'Hide' : 'Show'),
        h('button', { class: 'btn ghost sm', type: 'button', onclick: async () => {
          if (!(await confirmDialog({ title: 'Remove app?', text: `“${a.name}” disappears from the You tab.`, ok: 'Remove' }))) return;
          const { error: e } = await this.sb.from('yg_apps').delete().eq('id', a.id);
          if (e) return toast(e.message, 4500);
          toast('Removed'); this.loadYg();
        } }, 'Remove')))));
  }

}

(async () => {
  if (!configured) { root.replaceChildren(h('div', { class: 'center-card glass' }, h('h2', null, 'Almost there'), h('p', null, 'Fill in config.js first (see README).'))); return; }
  try {
    const sb = await getClient();
    const a = window.hushAdmin = new Admin(sb);
    await a.boot();
  } catch (e) {
    console.error(e);
    root.replaceChildren(h('div', { class: 'center-card glass' }, h('h2', null, 'Could not load'), h('p', { class: 'muted' }, String(e.message || e)), h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Retry')));
  }
})();
