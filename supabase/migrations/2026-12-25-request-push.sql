-- Vayro 1.0.19: push notification for a new contact request (private accounts).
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
