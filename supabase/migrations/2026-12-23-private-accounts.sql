-- =====================================================================
-- G. Private accounts and contact requests (2026-12-23, app 1.0.10 / 1.0.11)
--
-- Safe to run again and again. Never deletes data.
--   * profiles.account_type: 'public' (default, everyone as before) or 'private'.
--   * public.contact_requests: "Request sent" / Accept / Decline, in realtime.
--   * vayro_can_reach(a, b): may a start a chat with b? true when b is public,
--     a = b, a and b already share a one-to-one chat (existing partners count
--     as accepted), or a request between them was accepted. Never when blocked.
--   * vayro_request_contact(p_to): returns {status: 'accepted'|'pending'|'blocked'}.
--     'accepted' means the caller may call start_direct_chat right away.
--   * vayro_answer_request(p_id, p_accept): only the receiver answers;
--     returns {status, from_user}. The receiver's app then opens the chat.
-- Needs sections A (vayro_is_blocked) and F (vayro_is_contact) of vayro-setup.sql.
-- Until this runs, both apps treat everyone as public (old behaviour).
-- =====================================================================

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
