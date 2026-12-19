-- =====================================================================
-- Vayro 2026-12-20: "Open the app" push when someone sends you a file.
-- Paste this whole file into Supabase → SQL Editor → New query → Run.
-- Safe to run more than once. It only ADDS things; it does not change the
-- existing `push` function, tables, policies or data.
--
-- What it does
--   When a message row with a file is inserted (kind image / video / audio /
--   doc — that includes the website's big phone-to-phone files, which are a
--   'doc' row without media_path), the database calls the new Edge Function
--   `push-file` with ONLY the message id. The function sends a data push
--   titled "Open the app" with "<Sender> is trying to send you a file
--   (<size>)" to every receiver who is offline (last seen > 150 s ago),
--   skipping muted chats and blocked people, and using "Vayro / New message"
--   for hidden chats.
--   The file NAME is end-to-end encrypted, so the server never sees it. The
--   Android app decrypts the message on the phone and shows the full text
--   "<Sender> is trying to send you a file (<name>, <size>)".
--
-- Needs: the Edge Function in supabase/functions/push-file/index.ts deployed
-- with "Verify JWT" OFF, and the FCM_SERVICE_ACCOUNT secret (the same one the
-- existing `push` function uses). See README-FLUTTER.md.
-- =====================================================================

create extension if not exists pg_net with schema extensions;

-- 1. A shared secret so only this database can call push-file. It is created
--    once, kept in Supabase Vault, and read by the function through the
--    service-role-only helper below. Nothing to copy by hand.
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'vayro_push_file_secret') then
    perform vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'vayro_push_file_secret',
                                'Shared secret between the messages trigger and the push-file Edge Function');
  end if;
end $$;

create or replace function public.vayro_push_file_secret()
returns text language sql stable security definer set search_path = public as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'vayro_push_file_secret' limit 1;
$$;
revoke all on function public.vayro_push_file_secret() from public, anon, authenticated;
grant execute on function public.vayro_push_file_secret() to service_role;

-- 2. Push tokens, whatever the existing table is called. register_push_token()
--    (from schema.sql) stores them; this finds that table from the function's
--    own source and exposes it as a service-role-only view.
do $$
declare
  src text;
  tbl text;
  ucol text;
  pcol text;
  m text[];
begin
  select p.prosrc into src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'register_push_token'
   limit 1;
  if src is null then
    raise warning 'vayro: register_push_token() not found — push-file cannot find push tokens';
    return;
  end if;
  m := regexp_match(src, 'insert\s+into\s+(?:public\.)?"?([A-Za-z0-9_]+)"?', 'i');
  if m is null then
    raise warning 'vayro: could not find the push token table in register_push_token(); create the view public.vayro_push_targets(user_id, token, platform) by hand';
    return;
  end if;
  tbl := m[1];
  select column_name into ucol from information_schema.columns
   where table_schema = 'public' and table_name = tbl and column_name in ('user_id', 'uid', 'owner', 'user')
   order by array_position(array['user_id', 'uid', 'owner', 'user'], column_name::text) limit 1;
  select column_name into pcol from information_schema.columns
   where table_schema = 'public' and table_name = tbl and column_name = 'platform';
  if ucol is null or not exists (select 1 from information_schema.columns
                                  where table_schema = 'public' and table_name = tbl and column_name = 'token') then
    raise warning 'vayro: table public.% has no (user_id, token) columns; create public.vayro_push_targets(user_id, token, platform) by hand', tbl;
    return;
  end if;
  execute format('create or replace view public.vayro_push_targets as select %I as user_id, token, %s as platform from public.%I',
                 ucol, coalesce(quote_ident(pcol), 'null::text'), tbl);
  execute 'revoke all on public.vayro_push_targets from public, anon, authenticated';
  execute 'grant select on public.vayro_push_targets to service_role';
  raise notice 'vayro: push tokens read from public.%', tbl;
end $$;

-- 3. The trigger: after a file message is inserted, ask push-file to notify.
--    It never blocks or fails the insert.
create or replace function public.vayro_file_push()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  secret text;
begin
  if new.kind not in ('image', 'video', 'audio', 'doc') or new.deleted_at is not null then
    return new;
  end if;
  secret := public.vayro_push_file_secret();
  if secret is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://etgfticjyybdmqpduwif.supabase.co/functions/v1/push-file',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-vayro-secret', secret),
    body := jsonb_build_object('message_id', new.id),
    timeout_milliseconds := 8000
  );
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists vayro_file_push on public.messages;
create trigger vayro_file_push after insert on public.messages
  for each row execute function public.vayro_file_push();

-- To turn it off later:
--   drop trigger if exists vayro_file_push on public.messages;
