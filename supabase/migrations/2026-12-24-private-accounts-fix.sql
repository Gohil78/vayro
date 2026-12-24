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
