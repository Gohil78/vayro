// Public / private accounts and contact requests (1.0.11), same rules as
// app_flutter/lib/data/privacy.dart. Server: supabase/migrations/2026-12-23-private-accounts.sql.
// Until that SQL runs, everyone stays public and nothing changes.

export const supported = (myProfile) => !!myProfile && Object.prototype.hasOwnProperty.call(myProfile, 'account_type');
export const isPrivate = (p) => p?.account_type === 'private';
export const otherOf = (r, me) => (r.from_user === me ? r.to_user : r.from_user);

export function detailsHidden({ me, p, isSupported, directChat, requests }) {
  if (!isSupported || !p || !me || p.id === me) return false;
  if (!isPrivate(p)) return false;
  if (directChat) return false;
  return !requests.some((r) => r.status === 'accepted' && (r.from_user === me || r.to_user === me) && otherOf(r, me) === p.id);
}

/** vayro_request_contact → 'accepted' | 'pending' | 'blocked' (declined is sent again → pending). */
export function parseReach(r) {
  const s = r && typeof r === 'object' ? r.status : r;
  return s === 'accepted' ? 'accepted' : s === 'blocked' ? 'blocked' : 'pending';
}

export function serverMissing(err) {
  const s = String(err?.message || err?.code || err || '') + ' ' + String(err?.code || '');
  return /PGRST202|PGRST205|42883|42P01|42703|Could not find the (function|table)/.test(s) || (/does not exist/.test(s) && /function|relation|column/.test(s));
}

export const incoming = (me, all) => all.filter((r) => r.to_user === me && r.status === 'pending').sort((a, b) => new Date(b.created_at) - new Date(a.created_at));
export const sent = (me, all) => all.filter((r) => r.from_user === me && r.status === 'pending');
export const requestSentTo = (me, other, all) => all.some((r) => r.from_user === me && r.to_user === other && r.status === 'pending');

/** Loads / watches contact_requests for the signed-in user. */
export class Contacts {
  constructor(app) { this.app = app; this.list = []; this.ch = null; }
  get me() { return this.app.me?.id; }
  get ready() { return supported(this.app.profile); }
  get incoming() { return this.me ? incoming(this.me, this.list) : []; }
  get sent() { return this.me ? sent(this.me, this.list) : []; }
  sentTo(uid) { return !!this.me && requestSentTo(this.me, uid, this.list); }
  hidden(p) {
    const directChat = !!p && [...this.app.chats.values()].some((c) => !c.is_group && c.peer_id === p.id);
    return detailsHidden({ me: this.me, p, isSupported: this.ready, directChat, requests: this.list });
  }

  async load() {
    if (!this.me || !this.ready) return;
    const { data, error } = await this.app.sb.from('contact_requests').select('*').order('created_at', { ascending: false }).limit(200);
    if (error) return;
    this.list = data || [];
    const need = [...new Set(this.list.map((r) => otherOf(r, this.me)))].filter((id) => !this.app.profiles.has(id));
    if (need.length) {
      const { data: ps } = await this.app.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', need);
      for (const p of ps || []) this.app.profiles.set(p.id, { ...this.app.profiles.get(p.id), ...p });
    }
    await this.loadTypes([...this.app.profiles.keys()]);
    if (!this.ch) {
      this.ch = this.app.sb.channel('requests:' + this.me)
        .on('postgres_changes', { event: '*', schema: 'public', table: 'contact_requests' }, () => this.load())
        .subscribe();
    }
    this.app.renderChatList?.();
  }

  /** account_type of people we know (its own query: the column is new). */
  async loadTypes(ids) {
    if (!this.ready || !ids.length) return;
    for (let i = 0; i < ids.length; i += 100) {
      const { data, error } = await this.app.sb.from('profiles').select('id,account_type').in('id', ids.slice(i, i + 100));
      if (error) return;
      for (const p of data || []) this.app.profiles.set(p.id, { ...this.app.profiles.get(p.id), ...p });
    }
  }

  async request(uid) {
    if (!this.ready) return 'accepted';
    const { data, error } = await this.app.sb.rpc('vayro_request_contact', { p_to: uid });
    if (error) { if (serverMissing(error)) return 'accepted'; throw error; }
    const r = parseReach(data);
    if (r !== 'accepted') this.load();
    return r;
  }

  async answer(r, accept) {
    const { error } = await this.app.sb.rpc('vayro_answer_request', { p_id: r.id, p_accept: accept });
    if (error) throw error;
    this.list = this.list.map((x) => (x.id === r.id ? { ...x, status: accept ? 'accepted' : 'declined' } : x));
    if (!accept) return null;
    const { data: cid, error: e2 } = await this.app.sb.rpc('start_direct_chat', { other: r.from_user });
    if (e2) throw e2;
    return cid;
  }

  async setPrivate(on) {
    const { data, error } = await this.app.sb.from('profiles').update({ account_type: on ? 'private' : 'public' }).eq('id', this.me).select().single();
    if (error) throw error;
    this.app.profile = data;
    this.app.profiles.set(this.me, data);
  }

  reset() { if (this.ch) this.app.sb.removeChannel(this.ch); this.ch = null; this.list = []; }
}
