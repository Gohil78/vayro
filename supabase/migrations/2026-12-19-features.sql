-- =====================================================================
-- Vayro 2026-12-19: WhatsApp-parity features.
-- Paste this whole file into Supabase → SQL Editor → New query → Run.
-- Safe to run more than once. It only ADDS things; existing tables,
-- policies, functions and data are not changed.
--
--   1. chat_prefs       per-user chat settings (pin, mute, archive, hide,
--                       mark unread, clear chat, delete chat) synced across devices
--   2. blocks           who blocked whom + vayro_is_blocked() helper
--   3. block enforcement: trigger + restrictive RLS policy on messages,
--                       trigger on call_pings (no ringing push to a blocker)
--   4. profile_private  owner-only row for the hidden-chats PIN/password hash
--   5. reports          "Report contact" (readable by admins only)
--   6. realtime         chat_prefs + blocks changes are pushed to the user's devices
-- =====================================================================

-- 1. chat_prefs ---------------------------------------------------------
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

-- 2. blocks ---------------------------------------------------------------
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

-- 3. enforcement ------------------------------------------------------------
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

-- 4. profile_private (hidden chats lock) ------------------------------------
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

-- 5. reports -----------------------------------------------------------------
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

-- 6. realtime ----------------------------------------------------------------
do $$ begin
  begin execute 'alter publication supabase_realtime add table public.chat_prefs'; exception when others then null; end;
  begin execute 'alter publication supabase_realtime add table public.blocks'; exception when others then null; end;
end $$;

-- Done. Nothing else is needed: live typing preview and big-file (P2P)
-- transfers use Realtime broadcast only and write nothing to the database.
