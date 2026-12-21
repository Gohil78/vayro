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
