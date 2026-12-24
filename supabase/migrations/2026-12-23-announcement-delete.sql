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
