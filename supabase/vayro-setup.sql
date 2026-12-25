-- =====================================================================
-- Vayro — ONE setup / repair file for the Supabase project (2026-12-20).
--
-- Supabase → SQL Editor → New query → paste this WHOLE file → Run.
-- Safe to run again and again: everything is "if not exists",
-- "create or replace" or "drop … if exists" first. It never deletes data.
--
-- It contains:
--   A. The 2026-12-19 tables (chat_prefs, blocks, profile_private, reports)
--      + block rules. Without chat_prefs/blocks the apps' realtime channel
--      was refused, so new messages only showed after a refresh.
--   B. Realtime: makes sure messages, receipts, reactions, chat_members,
--      broadcasts, chat_prefs and blocks are in the supabase_realtime publication.
--   C. File storage: makes sure the private "media" bucket (50 MB per file)
--      and the "avatars" bucket exist, and that chat members can upload,
--      download and delete files of their own chats (media/<chat>/<user>/…).
--   D. Push notifications for every new message (app closed or in the
--      background): device-token view, a Vault secret, and a trigger on
--      messages that calls the Edge Function `push-message`.
--      Also needs: deploy supabase/functions/push-message (Verify JWT OFF)
--      and the Edge Function secret FCM_SERVICE_ACCOUNT. See README-FLUTTER.md.
--
--   E. "Also from YG" apps (2026-12-21).
--   F. Group admins (add / remove / make admin / leave) and Status (24 h,
--      encrypted, contacts only) — 2026-12-22, app 1.0.7.
--   G. Private accounts + contact requests (2026-12-23, app 1.0.10).
--   H. Admins can delete announcements (2026-12-23, app 1.0.13).
--
-- Replaces running supabase/migrations/2026-12-19-features.sql and
-- 2026-12-20-flutter-file-push.sql by hand (its file-only trigger is removed:
-- push-message covers files too).
-- =====================================================================

-- ---------------------------------------------------------------------
-- A. 2026-12-19 features
-- ---------------------------------------------------------------------
-- A1. chat_prefs ---------------------------------------------------------
create table if not exists public.chat_prefs (
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  chat_id       uuid not null,
  pinned_at     timestamptz,
  muted_until   timestamptz,
  archived      boolean not null default false,
  hidden        boolean not null default false,
  marked_unread boolean not null default false,
  cleared_at    timestamptz,
  deleted_at    timestamptz,
  updated_at    timestamptz not null default now(),
  primary key (user_id, chat_id)
);
alter table public.chat_prefs enable row level security;
drop policy if exists "chat_prefs own rows" on public.chat_prefs;
create policy "chat_prefs own rows" on public.chat_prefs
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.chat_prefs to authenticated;

-- A2. blocks ---------------------------------------------------------------
create table if not exists public.blocks (
  blocker    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  blocked    uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  check (blocker <> blocked)
);
alter table public.blocks enable row level security;
drop policy if exists "blocks own rows" on public.blocks;
create policy "blocks own rows" on public.blocks
  for all to authenticated
  using (blocker = (select auth.uid()))
  with check (blocker = (select auth.uid()));
grant select, insert, delete on public.blocks to authenticated;

-- true when a blocked b, or b blocked a
create or replace function public.vayro_is_blocked(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.blocks
                 where (blocker = a and blocked = b) or (blocker = b and blocked = a));
$$;
revoke all on function public.vayro_is_blocked(uuid, uuid) from public, anon;
grant execute on function public.vayro_is_blocked(uuid, uuid) to authenticated;

-- true when `who` may not post in a one-to-one chat because of a block
-- (groups are not affected, like WhatsApp)
create or replace function public.vayro_blocked_in_chat(p_chat uuid, who uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select (select count(*) from public.chat_members where chat_id = p_chat) = 2
     and exists (select 1 from public.chat_members m
                 where m.chat_id = p_chat and m.user_id <> who
                   and public.vayro_is_blocked(who, m.user_id));
$$;
revoke all on function public.vayro_blocked_in_chat(uuid, uuid) from public, anon;
grant execute on function public.vayro_blocked_in_chat(uuid, uuid) to authenticated;

-- A3. enforcement ------------------------------------------------------------
create or replace function public.vayro_messages_block_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.sender_id is not null and public.vayro_blocked_in_chat(new.chat_id, new.sender_id) then
    raise exception 'blocked: you cannot message this contact' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists vayro_messages_block_guard on public.messages;
create trigger vayro_messages_block_guard before insert on public.messages
  for each row execute function public.vayro_messages_block_guard();

drop policy if exists "no messages when blocked" on public.messages;
create policy "no messages when blocked" on public.messages
  as restrictive for insert to authenticated
  with check (not public.vayro_blocked_in_chat(chat_id, (select auth.uid())));

-- calls: drop the push "ring" row when caller and callee have a block
create or replace function public.vayro_call_ping_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and public.vayro_is_blocked(auth.uid(), new.callee) then
    return null;
  end if;
  return new;
end $$;
do $$ begin
  if to_regclass('public.call_pings') is not null then
    execute 'drop trigger if exists vayro_call_ping_guard on public.call_pings';
    execute 'create trigger vayro_call_ping_guard before insert on public.call_pings for each row execute function public.vayro_call_ping_guard()';
  end if;
end $$;

-- A4. profile_private (hidden chats lock) ------------------------------------
-- Profiles are readable by your contacts, so the PIN hash lives in its own
-- owner-only row instead. Value: {"v":1,"kind":"pin|password","salt":b64,"iter":n,"hash":b64}
create table if not exists public.profile_private (
  user_id     uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  hidden_lock jsonb,
  updated_at  timestamptz not null default now()
);
alter table public.profile_private enable row level security;
drop policy if exists "profile_private own row" on public.profile_private;
create policy "profile_private own row" on public.profile_private
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.profile_private to authenticated;

-- A5. reports -----------------------------------------------------------------
create table if not exists public.reports (
  id          bigint generated always as identity primary key,
  reporter    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  reported    uuid not null references auth.users(id) on delete cascade,
  chat_id     uuid,
  reason      text check (char_length(reason) <= 1000),
  created_at  timestamptz not null default now()
);
alter table public.reports enable row level security;
drop policy if exists "reports insert own" on public.reports;
create policy "reports insert own" on public.reports
  for insert to authenticated with check (reporter = (select auth.uid()));
drop policy if exists "reports admins read" on public.reports;
create policy "reports admins read" on public.reports
  for select to authenticated
  using (exists (select 1 from public.admins a where a.user_id = (select auth.uid())));
grant insert, select on public.reports to authenticated;

-- A6. realtime ----------------------------------------------------------------
do $$ begin
  begin execute 'alter publication supabase_realtime add table public.chat_prefs'; exception when others then null; end;
  begin execute 'alter publication supabase_realtime add table public.blocks'; exception when others then null; end;
end $$;


-- ---------------------------------------------------------------------
-- B. Realtime publication (idempotent)
-- ---------------------------------------------------------------------
do $$
declare
  t text;
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'create publication supabase_realtime';
  end if;
  foreach t in array array['messages', 'receipts', 'reactions', 'chat_members', 'broadcasts', 'chat_prefs', 'blocks'] loop
    if to_regclass('public.' || t) is not null
       and not exists (select 1 from pg_publication_tables
                       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
      raise notice 'vayro: realtime turned on for public.%', t;
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- C. Storage buckets + policies for chat files
--    Path format (website and app): media/<chat_id>/<sender_id>/<uuid>.bin
--    These policies only ADD access for members of that chat; existing
--    policies are left as they are.
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('media', 'media', false, 52428800)
on conflict (id) do nothing;

insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true)
on conflict (id) do nothing;

create or replace function public.vayro_is_chat_member(p_chat text, p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.chat_members m
                 where m.chat_id::text = p_chat and m.user_id = p_user);
$$;
revoke all on function public.vayro_is_chat_member(text, uuid) from public, anon;
grant execute on function public.vayro_is_chat_member(text, uuid) to authenticated;

drop policy if exists "vayro media upload own chat" on storage.objects;
create policy "vayro media upload own chat" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'media'
    and (storage.foldername(name))[2] = (select auth.uid())::text
    and public.vayro_is_chat_member((storage.foldername(name))[1], (select auth.uid()))
  );

drop policy if exists "vayro media read own chat" on storage.objects;
create policy "vayro media read own chat" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'media'
    and public.vayro_is_chat_member((storage.foldername(name))[1], (select auth.uid()))
  );

drop policy if exists "vayro media delete own chat" on storage.objects;
create policy "vayro media delete own chat" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'media'
    and public.vayro_is_chat_member((storage.foldername(name))[1], (select auth.uid()))
  );

-- ---------------------------------------------------------------------
-- D. Push notifications for new messages (Edge Function push-message)
-- ---------------------------------------------------------------------
create extension if not exists pg_net with schema extensions;

-- D1. Shared secret between this database and push-message (kept in Vault,
--     made once automatically; nothing to copy by hand).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'vayro_push_secret') then
    perform vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'vayro_push_secret',
                                'Shared secret between the messages push trigger and the push-message Edge Function');
  end if;
end $$;

create or replace function public.vayro_push_secret()
returns text language sql stable security definer set search_path = public as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'vayro_push_secret' limit 1;
$$;
revoke all on function public.vayro_push_secret() from public, anon, authenticated;
grant execute on function public.vayro_push_secret() to service_role;

-- D2. Device tokens. The apps save their FCM token with
--     register_push_token(p_token, p_platform). If that function already
--     exists (from schema.sql) its table is used; otherwise a new table
--     public.device_tokens and the two functions are created here.
create table if not exists public.device_tokens (
  token      text primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  platform   text not null default 'android',
  updated_at timestamptz not null default now()
);
alter table public.device_tokens enable row level security;
drop policy if exists "device_tokens own rows" on public.device_tokens;
create policy "device_tokens own rows" on public.device_tokens
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create index if not exists device_tokens_user on public.device_tokens (user_id);

do $$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'register_push_token') then
    execute $f$
      create function public.register_push_token(p_token text, p_platform text default 'android')
      returns void language sql security definer set search_path = public as $b$
        insert into public.device_tokens (token, user_id, platform, updated_at)
        values (p_token, auth.uid(), coalesce(p_platform, 'android'), now())
        on conflict (token) do update set user_id = excluded.user_id, platform = excluded.platform, updated_at = now();
      $b$ $f$;
    execute 'revoke all on function public.register_push_token(text, text) from public, anon';
    execute 'grant execute on function public.register_push_token(text, text) to authenticated';
    raise notice 'vayro: created register_push_token() on public.device_tokens';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'unregister_push_token') then
    execute $f$
      create function public.unregister_push_token(p_token text)
      returns void language sql security definer set search_path = public as $b$
        delete from public.device_tokens where token = p_token and user_id = auth.uid();
      $b$ $f$;
    execute 'revoke all on function public.unregister_push_token(text) from public, anon';
    execute 'grant execute on function public.unregister_push_token(text) to authenticated';
  end if;
end $$;

-- D3. vayro_push_targets(user_id, token, platform): one view over the token
--     table that register_push_token() writes to, plus a helper that deletes
--     a token FCM says is gone. Both for the Edge Function (service role) only.
do $$
declare
  src text;
  tbl text := 'device_tokens';
  ucol text;
  pcol text;
  m text[];
begin
  select p.prosrc into src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'register_push_token'
   limit 1;
  m := regexp_match(coalesce(src, ''), 'insert\s+into\s+(?:public\.)?"?([A-Za-z0-9_]+)"?', 'i');
  if m is not null and to_regclass('public.' || m[1]) is not null then
    tbl := m[1];
  end if;
  select column_name into ucol from information_schema.columns
   where table_schema = 'public' and table_name = tbl and column_name in ('user_id', 'uid', 'owner', 'user')
   order by array_position(array['user_id', 'uid', 'owner', 'user'], column_name::text) limit 1;
  select column_name into pcol from information_schema.columns
   where table_schema = 'public' and table_name = tbl and column_name = 'platform';
  if ucol is null or not exists (select 1 from information_schema.columns
                                  where table_schema = 'public' and table_name = tbl and column_name = 'token') then
    raise warning 'vayro: table public.% has no (user_id, token) columns; falling back to public.device_tokens', tbl;
    tbl := 'device_tokens'; ucol := 'user_id'; pcol := 'platform';
  end if;
  execute 'drop view if exists public.vayro_push_targets';
  execute format('create view public.vayro_push_targets as select %I as user_id, token, %s as platform from public.%I',
                 ucol, coalesce(quote_ident(pcol), 'null::text'), tbl);
  execute 'revoke all on public.vayro_push_targets from public, anon, authenticated';
  execute 'grant select on public.vayro_push_targets to service_role';
  execute format($f$
    create or replace function public.vayro_drop_push_token(p_token text)
    returns void language sql security definer set search_path = public as $b$
      delete from public.%I where token = p_token;
    $b$ $f$, tbl);
  execute 'revoke all on function public.vayro_drop_push_token(text) from public, anon, authenticated';
  execute 'grant execute on function public.vayro_drop_push_token(text) to service_role';
  raise notice 'vayro: push tokens are read from public.%', tbl;
end $$;

-- D4. The trigger: after any new message, ask push-message to notify the
--     receivers. It never blocks or fails the insert.
create or replace function public.vayro_message_push()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  secret text;
begin
  if new.deleted_at is not null or new.sender_id is null then
    return new;
  end if;
  secret := public.vayro_push_secret();
  if secret is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://etgfticjyybdmqpduwif.supabase.co/functions/v1/push-message',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-vayro-secret', secret),
    body := jsonb_build_object('message_id', new.id),
    timeout_milliseconds := 8000
  );
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists vayro_message_push on public.messages;
create trigger vayro_message_push after insert on public.messages
  for each row execute function public.vayro_message_push();

-- The 2026-12-20 file-only push is covered by push-message now.
drop trigger if exists vayro_file_push on public.messages;

-- D5. Tell about other triggers on messages that also call a push function
--     (for example the first `push` function from schema.sql). They are left
--     alone; the app de-duplicates, but you can drop one with the command shown.
do $$
declare
  r record;
begin
  for r in
    select t.tgname, p.proname
      from pg_trigger t
      join pg_proc p on p.oid = t.tgfoid
     where t.tgrelid = 'public.messages'::regclass and not t.tgisinternal
       and t.tgname not in ('vayro_message_push', 'vayro_messages_block_guard')
       and p.prosrc ilike '%functions/v1/push%'
  loop
    raise notice 'vayro: trigger % (function %) on messages also sends pushes. To keep only push-message: drop trigger if exists % on public.messages;', r.tgname, r.proname, r.tgname;
  end loop;
end $$;

-- Done. To turn message pushes off later:
--   drop trigger if exists vayro_message_push on public.messages;

-- ---------------------------------------------------------------------
-- E. "Also from YG" apps (2026-12-21)
-- ---------------------------------------------------------------------
-- "Also from YG" apps (You tab). Everyone can read enabled rows; admins
-- (public.admins) add / edit / hide / delete them from admin.html.
create table if not exists public.yg_apps (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 1 and 40),
  url        text not null check (url ~* '^https?://'),
  icon       text not null default 'apps',
  logo_url   text check (logo_url is null or logo_url ~* '^https?://'),
  sort       int  not null default 0,
  enabled    boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.yg_apps enable row level security;
drop policy if exists "yg_apps read" on public.yg_apps;
create policy "yg_apps read" on public.yg_apps for select to anon, authenticated
  using (enabled or exists (select 1 from public.admins a where a.user_id = (select auth.uid())));
drop policy if exists "yg_apps admins write" on public.yg_apps;
create policy "yg_apps admins write" on public.yg_apps for all to authenticated
  using (exists (select 1 from public.admins a where a.user_id = (select auth.uid())))
  with check (exists (select 1 from public.admins a where a.user_id = (select auth.uid())));
grant select on public.yg_apps to anon, authenticated;
grant insert, update, delete on public.yg_apps to authenticated;

insert into public.yg_apps (name, url, icon, sort)
select * from (values
  ('PDF Editor', 'https://smarttools.freedev.app', 'pdf', 1),
  ('Easy Print', 'https://easyprint.freedev.app', 'print', 2),
  ('Scan Pro',   'https://scanpro.freedev.app',   'scan', 3)
) v(name, url, icon, sort)
where not exists (select 1 from public.yg_apps);


-- ---------------------------------------------------------------------
-- F. Group admins + Status (2026-12-22, app 1.0.7)
-- ---------------------------------------------------------------------
-- Safe to run again and again (if not exists / create or replace / drop … if exists).
-- Until this is run, both clients keep working: the group admin buttons
-- (add / remove / make admin / leave) and the Status part of the Updates tab
-- stay hidden.
--
-- F1. Groups (WhatsApp rules)
--   * The creator is the only admin of a new group; everyone else is a member.
--   * Admins add members, remove members, make a member admin or dismiss an
--     admin. Nobody can remove or dismiss the group creator.
--   * Any member can leave. When the last admin leaves, the oldest remaining
--     member (or any member) becomes admin.
--   * Enforced in the database: the RPCs check the caller, and a trigger on
--     chat_members refuses role changes / removals by non-admins.
-- F2. Status (Updates tab)
--   * public.statuses: one row per text / photo / video status, encrypted
--     end to end like messages (ciphertext + per-device wrapped keys),
--     visible for 24 hours to the poster's contacts (people with a one-to-one
--     chat with them, not blocked).
--   * public.status_views: who has seen which status (the poster sees "Seen by").
--   * Storage bucket "status" (private): status/<user_id>/<status_id>.bin,
--     encrypted files; contacts can read, only the owner uploads / deletes.
-- ---------------------------------------------------------------------

-- F1a. Creator column (new groups get it from the default; older groups keep null)
do $$
begin
  if to_regclass('public.chats') is not null then
    execute 'alter table public.chats add column if not exists created_by uuid default auth.uid()';
  end if;
end $$;

-- Is this chat a group? Uses chats.is_group when that column exists, else "more than 2 members".
do $$
begin
  if to_regclass('public.chats') is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'chats' and column_name = 'is_group') then
    execute $f$
      create or replace function public.vayro_chat_is_group(p_chat uuid)
      returns boolean language sql stable security definer set search_path = public as $b$
        select coalesce((select c.is_group from public.chats c where c.id = p_chat), false);
      $b$;
    $f$;
  else
    execute $f$
      create or replace function public.vayro_chat_is_group(p_chat uuid)
      returns boolean language sql stable security definer set search_path = public as $b$
        select (select count(*) from public.chat_members where chat_id = p_chat) > 2;
      $b$;
    $f$;
  end if;
end $$;
revoke all on function public.vayro_chat_is_group(uuid) from public, anon;
grant execute on function public.vayro_chat_is_group(uuid) to authenticated;

do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'chats' and column_name = 'created_by') then
    execute $f$
      create or replace function public.vayro_group_creator(p_chat uuid)
      returns uuid language sql stable security definer set search_path = public as $b$
        select c.created_by from public.chats c where c.id = p_chat;
      $b$;
    $f$;
  else
    execute $f$
      create or replace function public.vayro_group_creator(p_chat uuid)
      returns uuid language sql stable security definer set search_path = public as $b$
        select null::uuid;
      $b$;
    $f$;
  end if;
end $$;
revoke all on function public.vayro_group_creator(uuid) from public, anon;
grant execute on function public.vayro_group_creator(uuid) to authenticated;

create or replace function public.vayro_is_group_admin(p_chat uuid, p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.chat_members m
                 where m.chat_id = p_chat and m.user_id = p_user and m.role = 'admin');
$$;
revoke all on function public.vayro_is_group_admin(uuid, uuid) from public, anon;
grant execute on function public.vayro_is_group_admin(uuid, uuid) to authenticated;

-- F1b. Guard on chat_members (direct table writes from a client follow the same rules)
create or replace function public.vayro_chat_members_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  v_chat uuid := coalesce(new.chat_id, old.chat_id);
  v_creator uuid;
begin
  -- service role / SQL editor, or a cascade (whole chat or account deleted): no checks
  if me is null or pg_trigger_depth() > 1 then
    return coalesce(new, old);
  end if;
  if not public.vayro_chat_is_group(v_chat) then
    return coalesce(new, old);
  end if;
  v_creator := public.vayro_group_creator(v_chat);

  if tg_op = 'INSERT' then
    if new.user_id = me then
      if v_creator = me or not exists (select 1 from public.chat_members where chat_id = v_chat) then
        new.role := 'admin';                       -- the creator
      end if;
    else
      if exists (select 1 from public.chat_members where chat_id = v_chat and role = 'admin')
         and not public.vayro_is_group_admin(v_chat, me) and v_creator is distinct from me then
        raise exception 'only group admins can add members' using errcode = '42501';
      end if;
      if v_creator is distinct from new.user_id then
        new.role := 'member';                      -- added people are members
      end if;
    end if;
    return new;
  elsif tg_op = 'UPDATE' then
    if new.role is distinct from old.role then
      -- a group with no admin at all (older groups) may get its first one
      if not public.vayro_is_group_admin(v_chat, me)
         and (exists (select 1 from public.chat_members where chat_id = v_chat and role = 'admin')
              or new.role is distinct from 'admin') then
        raise exception 'only group admins can change admins' using errcode = '42501';
      end if;
      if old.user_id = v_creator and new.role is distinct from 'admin' then
        raise exception 'the group creator stays admin' using errcode = '42501';
      end if;
    end if;
    return new;
  else -- DELETE
    if old.user_id = me then
      return old;                                  -- leaving is always allowed
    end if;
    if not public.vayro_is_group_admin(v_chat, me) then
      raise exception 'only group admins can remove members' using errcode = '42501';
    end if;
    if old.user_id = v_creator then
      raise exception 'the group creator can''t be removed' using errcode = '42501';
    end if;
    return old;
  end if;
end $$;
drop trigger if exists vayro_chat_members_guard on public.chat_members;
create trigger vayro_chat_members_guard before insert or update or delete on public.chat_members
  for each row execute function public.vayro_chat_members_guard();

-- F1c. RPCs used by the website and the app
-- Group info: who is the creator, who are the admins. Old groups that have no
-- admin at all get one here (the creator when known, else the caller).
create or replace function public.vayro_group_meta(p_chat uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  v_creator uuid;
begin
  if not exists (select 1 from public.chat_members where chat_id = p_chat and user_id = me) then
    raise exception 'not a member' using errcode = '42501';
  end if;
  v_creator := public.vayro_group_creator(p_chat);
  if public.vayro_chat_is_group(p_chat)
     and not exists (select 1 from public.chat_members where chat_id = p_chat and role = 'admin') then
    update public.chat_members set role = 'admin'
     where chat_id = p_chat
       and user_id = coalesce((select user_id from public.chat_members where chat_id = p_chat and user_id = v_creator), me);
  end if;
  return jsonb_build_object(
    'creator', v_creator,
    'admins', coalesce((select jsonb_agg(user_id) from public.chat_members where chat_id = p_chat and role = 'admin'), '[]'::jsonb),
    'is_admin', public.vayro_is_group_admin(p_chat, me));
end $$;
revoke all on function public.vayro_group_meta(uuid) from public, anon;
grant execute on function public.vayro_group_meta(uuid) to authenticated;

create or replace function public.vayro_group_add(p_chat uuid, p_users uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  n int := 0;
  u uuid;
begin
  if not public.vayro_chat_is_group(p_chat) then raise exception 'not a group' using errcode = '22023'; end if;
  if not public.vayro_is_group_admin(p_chat, me) then raise exception 'only group admins can add members' using errcode = '42501'; end if;
  foreach u in array coalesce(p_users, '{}') loop
    if u is null or u = me then continue; end if;
    if public.vayro_is_blocked(me, u) then continue; end if;
    if not exists (select 1 from public.chat_members where chat_id = p_chat and user_id = u) then
      insert into public.chat_members (chat_id, user_id, role) values (p_chat, u, 'member');
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function public.vayro_group_add(uuid, uuid[]) from public, anon;
grant execute on function public.vayro_group_add(uuid, uuid[]) to authenticated;

create or replace function public.vayro_group_remove(p_chat uuid, p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if p_user = me then raise exception 'use vayro_group_leave' using errcode = '22023'; end if;
  if not public.vayro_is_group_admin(p_chat, me) then raise exception 'only group admins can remove members' using errcode = '42501'; end if;
  if p_user = public.vayro_group_creator(p_chat) then raise exception 'the group creator can''t be removed' using errcode = '42501'; end if;
  delete from public.chat_members where chat_id = p_chat and user_id = p_user;
end $$;
revoke all on function public.vayro_group_remove(uuid, uuid) from public, anon;
grant execute on function public.vayro_group_remove(uuid, uuid) to authenticated;

create or replace function public.vayro_group_set_admin(p_chat uuid, p_user uuid, p_admin boolean)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if not public.vayro_is_group_admin(p_chat, me) then raise exception 'only group admins can change admins' using errcode = '42501'; end if;
  if not p_admin and p_user = public.vayro_group_creator(p_chat) then raise exception 'the group creator stays admin' using errcode = '42501'; end if;
  update public.chat_members set role = case when p_admin then 'admin' else 'member' end
   where chat_id = p_chat and user_id = p_user;
end $$;
revoke all on function public.vayro_group_set_admin(uuid, uuid, boolean) from public, anon;
grant execute on function public.vayro_group_set_admin(uuid, uuid, boolean) to authenticated;

create or replace function public.vayro_group_leave(p_chat uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  heir uuid;
begin
  if not exists (select 1 from public.chat_members where chat_id = p_chat and user_id = me) then return; end if;
  if public.vayro_is_group_admin(p_chat, me)
     and not exists (select 1 from public.chat_members where chat_id = p_chat and role = 'admin' and user_id <> me) then
    select user_id into heir from public.chat_members where chat_id = p_chat and user_id <> me order by user_id limit 1;
    if heir is not null then
      update public.chat_members set role = 'admin' where chat_id = p_chat and user_id = heir;
    end if;
  end if;
  delete from public.chat_members where chat_id = p_chat and user_id = me;
end $$;
revoke all on function public.vayro_group_leave(uuid) from public, anon;
grant execute on function public.vayro_group_leave(uuid) to authenticated;

-- F2a. Contacts = people I share a one-to-one chat with
create or replace function public.vayro_is_contact(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select a = b or exists (
    select 1 from public.chat_members m1
      join public.chat_members m2 on m2.chat_id = m1.chat_id
     where m1.user_id = a and m2.user_id = b
       and not public.vayro_chat_is_group(m1.chat_id));
$$;
revoke all on function public.vayro_is_contact(uuid, uuid) from public, anon;
grant execute on function public.vayro_is_contact(uuid, uuid) to authenticated;

-- F2b. Statuses (24 hours). Content is encrypted on the device:
--   ciphertext/iv: AES-GCM of {"t": text, "bg": "#rrggbb", "m": {k, iv, mime, w, h, dur, th}}
--   with AAD "status:<user_id>|<id>", keys = the content key wrapped for every
--   contact device (same format as messages.keys).
create table if not exists public.statuses (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  kind        text not null default 'text' check (kind in ('text', 'image', 'video')),
  ciphertext  text not null,
  iv          text not null,
  keys        jsonb not null default '{}'::jsonb,
  sender_kid  text,
  media_path  text,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default (now() + interval '24 hours')
);
create index if not exists statuses_user_idx on public.statuses (user_id, created_at desc);
create index if not exists statuses_exp_idx on public.statuses (expires_at);
alter table public.statuses enable row level security;

create or replace function public.vayro_status_defaults()
returns trigger language plpgsql as $$
begin
  new.user_id := coalesce(auth.uid(), new.user_id);
  new.created_at := now();
  new.expires_at := now() + interval '24 hours';
  return new;
end $$;
drop trigger if exists vayro_status_defaults on public.statuses;
create trigger vayro_status_defaults before insert on public.statuses
  for each row execute function public.vayro_status_defaults();

drop policy if exists "statuses read contacts" on public.statuses;
create policy "statuses read contacts" on public.statuses for select to authenticated
  using (user_id = (select auth.uid())
         or (expires_at > now()
             and public.vayro_is_contact((select auth.uid()), user_id)
             and not public.vayro_is_blocked((select auth.uid()), user_id)));
drop policy if exists "statuses insert own" on public.statuses;
create policy "statuses insert own" on public.statuses for insert to authenticated
  with check (user_id = (select auth.uid()));
drop policy if exists "statuses delete own" on public.statuses;
create policy "statuses delete own" on public.statuses for delete to authenticated
  using (user_id = (select auth.uid()));
grant select, insert, delete on public.statuses to authenticated;

create table if not exists public.status_views (
  status_id  uuid not null references public.statuses(id) on delete cascade,
  viewer     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  viewed_at  timestamptz not null default now(),
  primary key (status_id, viewer)
);
alter table public.status_views enable row level security;
drop policy if exists "status_views insert own" on public.status_views;
create policy "status_views insert own" on public.status_views for insert to authenticated
  with check (viewer = (select auth.uid())
              and exists (select 1 from public.statuses s where s.id = status_id and s.user_id <> (select auth.uid())));
drop policy if exists "status_views read" on public.status_views;
create policy "status_views read" on public.status_views for select to authenticated
  using (viewer = (select auth.uid())
         or exists (select 1 from public.statuses s where s.id = status_id and s.user_id = (select auth.uid())));
grant select, insert on public.status_views to authenticated;

-- Remove expired rows (the apps also delete their own expired files first).
create or replace function public.vayro_status_cleanup()
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  delete from public.statuses where expires_at < now() - interval '2 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.vayro_status_cleanup() from public, anon;
grant execute on function public.vayro_status_cleanup() to authenticated;

-- Hourly clean-up when pg_cron is installed (optional).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('vayro-status-cleanup');
    exception when others then null;
    end;
    perform cron.schedule('vayro-status-cleanup', '17 * * * *', 'select public.vayro_status_cleanup()');
  end if;
end $$;

-- Realtime: new statuses / views show without refreshing
do $$
declare t text;
begin
  foreach t in array array['statuses', 'status_views'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      begin execute format('alter publication supabase_realtime add table public.%I', t); exception when others then null; end;
    end if;
  end loop;
end $$;

-- F2c. Storage bucket for status photos / videos (encrypted files)
insert into storage.buckets (id, name, public, file_size_limit)
values ('status', 'status', false, 52428800)
on conflict (id) do nothing;

create or replace function public.vayro_can_see_status_file(p_owner text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare o uuid;
begin
  begin o := p_owner::uuid; exception when others then return false; end;
  return o = auth.uid() or (public.vayro_is_contact(auth.uid(), o) and not public.vayro_is_blocked(auth.uid(), o));
end $$;
revoke all on function public.vayro_can_see_status_file(text) from public, anon;
grant execute on function public.vayro_can_see_status_file(text) to authenticated;

drop policy if exists "vayro status upload own" on storage.objects;
create policy "vayro status upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'status' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "vayro status read contacts" on storage.objects;
create policy "vayro status read contacts" on storage.objects for select to authenticated
  using (bucket_id = 'status' and public.vayro_can_see_status_file((storage.foldername(name))[1]));
drop policy if exists "vayro status delete own" on storage.objects;
create policy "vayro status delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'status' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- ---------------------------------------------------------------------
-- G. Private accounts + contact requests (2026-12-23, app 1.0.10/1.0.11)
--    Same as supabase/migrations/2026-12-23-private-accounts.sql
-- ---------------------------------------------------------------------
-- G1. Account type ------------------------------------------------------
do $$
begin
  if to_regclass('public.profiles') is not null then
    execute 'alter table public.profiles add column if not exists account_type text not null default ''public''';
    begin
      execute 'alter table public.profiles add constraint profiles_account_type_check check (account_type in (''public'', ''private''))';
    exception when duplicate_object then null;
    end;
  end if;
end $$;

-- G2. Contact requests --------------------------------------------------
create table if not exists public.contact_requests (
  id          uuid primary key default gen_random_uuid(),
  from_user   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  to_user     uuid not null references auth.users(id) on delete cascade,
  status      text not null default 'pending' check (status in ('pending', 'accepted', 'declined')),
  created_at  timestamptz not null default now(),
  answered_at timestamptz,
  unique (from_user, to_user),
  check (from_user <> to_user)
);
create index if not exists contact_requests_to_idx on public.contact_requests (to_user, status);
alter table public.contact_requests enable row level security;
alter table public.contact_requests replica identity full;
drop policy if exists "contact_requests read own" on public.contact_requests;
create policy "contact_requests read own" on public.contact_requests
  for select to authenticated
  using (from_user = (select auth.uid()) or to_user = (select auth.uid()));
-- The sender may withdraw a request; everything else goes through the functions below.
drop policy if exists "contact_requests sender deletes" on public.contact_requests;
create policy "contact_requests sender deletes" on public.contact_requests
  for delete to authenticated
  using (from_user = (select auth.uid()));
grant select, delete on public.contact_requests to authenticated;

do $$
begin
  begin execute 'alter publication supabase_realtime add table public.contact_requests'; exception when others then null; end;
end $$;

-- G3. Who may reach whom -----------------------------------------------
create or replace function public.vayro_account_type(p_user uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  begin
    execute 'select account_type from public.profiles where id = $1' into v using p_user;
  exception when undefined_column then v := 'public';
  end;
  return coalesce(v, 'public');
end $$;
revoke all on function public.vayro_account_type(uuid) from public, anon;
grant execute on function public.vayro_account_type(uuid) to authenticated;

create or replace function public.vayro_can_reach(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select a = b or (
    not public.vayro_is_blocked(a, b) and (
      public.vayro_account_type(b) <> 'private'
      or public.vayro_is_contact(a, b)
      or exists (select 1 from public.contact_requests r
                  where r.status = 'accepted'
                    and ((r.from_user = a and r.to_user = b) or (r.from_user = b and r.to_user = a)))));
$$;
revoke all on function public.vayro_can_reach(uuid, uuid) from public, anon;
grant execute on function public.vayro_can_reach(uuid, uuid) to authenticated;

-- G4. Send a request ------------------------------------------------------
create or replace function public.vayro_request_contact(p_to uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare me uuid := auth.uid(); r public.contact_requests;
begin
  if me is null then raise exception 'not signed in'; end if;
  if p_to is null or p_to = me then raise exception 'bad user'; end if;
  if public.vayro_is_blocked(me, p_to) then return jsonb_build_object('status', 'blocked'); end if;
  if public.vayro_can_reach(me, p_to) then return jsonb_build_object('status', 'accepted'); end if;
  -- They already asked me: asking back accepts it.
  select * into r from public.contact_requests where from_user = p_to and to_user = me;
  if found and r.status = 'pending' then
    update public.contact_requests set status = 'accepted', answered_at = now() where id = r.id;
    return jsonb_build_object('status', 'accepted', 'id', r.id);
  end if;
  insert into public.contact_requests (from_user, to_user, status)
       values (me, p_to, 'pending')
  on conflict (from_user, to_user) do update
       set status = 'pending', created_at = now(), answered_at = null
     where public.contact_requests.status <> 'accepted'
  returning * into r;
  if r.id is null then
    select * into r from public.contact_requests where from_user = me and to_user = p_to;
  end if;
  return jsonb_build_object('status', r.status, 'id', r.id);
end $$;
revoke all on function public.vayro_request_contact(uuid) from public, anon;
grant execute on function public.vayro_request_contact(uuid) to authenticated;

-- G5. Answer a request ------------------------------------------------------
create or replace function public.vayro_answer_request(p_id uuid, p_accept boolean)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare me uuid := auth.uid(); r public.contact_requests;
begin
  select * into r from public.contact_requests where id = p_id and to_user = me;
  if not found then raise exception 'request not found'; end if;
  update public.contact_requests
     set status = case when p_accept then 'accepted' else 'declined' end, answered_at = now()
   where id = p_id
  returning * into r;
  return jsonb_build_object('status', r.status, 'from_user', r.from_user, 'id', r.id);
end $$;
revoke all on function public.vayro_answer_request(uuid, boolean) from public, anon;
grant execute on function public.vayro_answer_request(uuid, boolean) to authenticated;

-- =====================================================================
-- H. Admins can delete announcements ("Vayro Official") — 2026-12-23, app 1.0.13
--
-- Safe to run again and again. Deletes nothing by itself.
--   * public.admin_delete_broadcast(p_id uuid) → boolean
--     Only admins (public.is_admin()) may call it, else error 42501.
--     Deletes the row from public.broadcasts; broadcast_targets and
--     broadcast_reads go with it (ON DELETE CASCADE), so it disappears from
--     every user's Vayro Official chat. Writes 'delete_broadcast' to the
--     append-only audit log. Returns false when it was already gone.
--   * RLS policy broadcasts_admin_delete: admins may also delete directly.
--   * Makes sure broadcasts is in the supabase_realtime publication, so the
--     apps drop a deleted announcement live (they also reload on refresh).
-- Until this runs, the Delete button shows "Can't delete yet: the server
-- needs the update in supabase/migrations/2026-12-23-announcement-delete.sql".
-- Announcements were never end-to-end encrypted; no chat data is touched.
-- =====================================================================

create or replace function public.admin_delete_broadcast(p_id uuid)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare b public.broadcasts;
begin
  if not public.is_admin() then
    raise exception 'Only admins can delete announcements' using errcode = '42501';
  end if;
  delete from public.broadcasts where id = p_id returning * into b;
  if not found then
    return false;
  end if;
  perform public.admin_log('delete_broadcast', null,
    jsonb_build_object('broadcast_id', b.id, 'title', b.title, 'audience', b.audience));
  return true;
end $$;
revoke all on function public.admin_delete_broadcast(uuid) from public, anon;
grant execute on function public.admin_delete_broadcast(uuid) to authenticated;

drop policy if exists broadcasts_admin_delete on public.broadcasts;
create policy broadcasts_admin_delete on public.broadcasts for delete to authenticated
  using (public.is_admin());

-- Live removal in the apps (no-op when it is already published).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'broadcasts') then
    execute 'alter publication supabase_realtime add table public.broadcasts';
  end if;
end $$;

-- Tell PostgREST about the new function right away.
notify pgrst, 'reload schema';

-- =====================================================================
-- I. Private accounts: fixes (2026-12-24, app 1.0.15)
--
-- Safe to run again and again. Never deletes data. Needs section G
-- (2026-12-23-private-accounts.sql).
--
-- What was wrong on the live database:
--   * profiles has column-level UPDATE grants and account_type was never
--     granted, so switching to Private failed with
--     "permission denied for table profiles" (42501) in the app and on the web.
--   * profiles RLS only shows people you share a chat with, so the apps could
--     not read the name / account type of a person from search or of someone
--     who sent a request ("Someone" in Requests, lock icon never shown).
--   * find_users returned photo and About of private accounts to everyone.
--   * start_direct_chat did not check vayro_can_reach, so a private account
--     could still be messaged without a request.
--
-- Fix:
--   I1. grant update (account_type) + vayro_set_account_type(p_type) RPC.
--   I2. vayro_people(p_ids): name, username, account type and can_reach for
--       any ids (max 200); photo / About only when the caller may reach them.
--   I3. find_users: same columns as before, photo / About empty for private
--       accounts the caller may not reach yet.
--   I4. start_direct_chat: a NEW chat with a private account needs an accepted
--       request (error 'private_account'); existing chats open as before.
-- =====================================================================

-- I1. Switch public / private --------------------------------------------
do $$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'profiles' and column_name = 'account_type') then
    execute 'grant update (account_type) on public.profiles to authenticated';
  end if;
end $$;

create or replace function public.vayro_set_account_type(p_type text)
returns text language plpgsql volatile security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  if p_type is null or p_type not in ('public', 'private') then raise exception 'bad account type'; end if;
  update public.profiles set account_type = p_type where id = me;
  return p_type;
end $$;
revoke all on function public.vayro_set_account_type(text) from public, anon;
grant execute on function public.vayro_set_account_type(text) to authenticated;

-- I2. People the apps know by id (search results, requests) ----------------
create or replace function public.vayro_people(p_ids uuid[])
returns table(id uuid, username text, display_name text, about text, avatar_path text, account_type text, can_reach boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name,
         case when r.ok then p.about end,
         case when r.ok then p.avatar_path end,
         coalesce(p.account_type, 'public'),
         r.ok
    from public.profiles p
   cross join lateral (select public.vayro_can_reach(auth.uid(), p.id) as ok) r
   where auth.uid() is not null
     and public.is_active()
     and p.id = any((coalesce(p_ids, '{}'::uuid[]))[1:200])
     and not public.blocked_me(p.id)
     and not public.is_blocked(p.id);
$$;
revoke all on function public.vayro_people(uuid[]) from public, anon;
grant execute on function public.vayro_people(uuid[]) to authenticated;

-- I3. Search hides photo / About of private accounts -----------------------
create or replace function public.find_users(q text)
returns table(id uuid, username text, display_name text, about text, avatar_path text)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name,
         case when public.vayro_can_reach(auth.uid(), p.id) then p.about end,
         case when public.vayro_can_reach(auth.uid(), p.id) then p.avatar_path end
  from profiles p left join auth.users u on u.id = p.id
  where public.is_active() and p.id <> auth.uid() and p.username is not null
    and not exists (select 1 from account_blocks b where b.user_id = p.id) and (
        (position('@' in q) > 0 and lower(u.email) = lower(trim(q)))
     or (position('@' in q) = 0 and char_length(trim(q)) >= 3
         and p.username like lower(trim(q)) || '%'))
  order by p.username limit 20;
$$;

-- I4. New chats with a private account need an accepted request -------------
create or replace function public.start_direct_chat(other uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare k text; cid uuid; me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  if not public.is_active() then raise exception 'account blocked'; end if;
  if other = me then raise exception 'cannot chat with yourself'; end if;
  if not exists (select 1 from profiles where id = other) or public.is_blocked(other) then raise exception 'no such user'; end if;
  k := least(me::text, other::text) || ':' || greatest(me::text, other::text);
  select id into cid from chats where direct_key = k;
  if cid is null then
    if not public.vayro_can_reach(me, other) then
      raise exception 'private_account' using hint = 'Send a request first (vayro_request_contact).';
    end if;
    insert into chats (is_group, direct_key, created_by) values (false, k, me)
      on conflict (direct_key) do nothing returning id into cid;
    if cid is null then select id into cid from chats where direct_key = k; end if;
    insert into chat_members (chat_id, user_id) values (cid, me), (cid, other) on conflict do nothing;
  end if;
  return cid;
end $$;
revoke all on function public.start_direct_chat(uuid) from public, anon;
grant execute on function public.start_direct_chat(uuid) to authenticated;

notify pgrst, 'reload schema';

-- ---------------------------------------------------------------------
-- J. Request notifications (2026-12-25, Vayro 1.0.19)
-- ---------------------------------------------------------------------
--
-- Idempotent; safe to run more than once. Needs section D of vayro-setup.sql
-- (vayro_push_secret, pg_net) and the 2026-12-23 private-accounts SQL
-- (public.contact_requests). Also redeploy the Edge Function `push-message`
-- (supabase/functions/push-message/index.ts) — it now also accepts
-- { request_id } and sends "<name> wants to message you" to the owner.
--
-- Fires when a request is created, and when a declined request is sent again
-- (status goes back to 'pending').
create or replace function public.vayro_request_push()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  secret text;
begin
  if new.status is distinct from 'pending' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status is not distinct from 'pending' then
    return new;
  end if;
  secret := public.vayro_push_secret();
  if secret is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://etgfticjyybdmqpduwif.supabase.co/functions/v1/push-message',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-vayro-secret', secret),
    body := jsonb_build_object('request_id', new.id),
    timeout_milliseconds := 8000
  );
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists vayro_request_push on public.contact_requests;
create trigger vayro_request_push after insert or update of status on public.contact_requests
  for each row execute function public.vayro_request_push();
