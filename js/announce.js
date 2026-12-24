// "Vayro Official" announcements: helpers shared by the admin panel
// (js/admin.js) and the app (js/app.js). Same rules as the Android app
// (app_flutter/lib/data/admin_api.dart, vayro_app.dart withoutAnnouncement).
// SQL that adds admin_delete_broadcast (the owner runs it in Supabase).
export const ANNOUNCEMENT_DELETE_SQL = 'supabase/migrations/2026-12-23-announcement-delete.sql';
/** Clear text for a refused announcement delete (same wording as the app). */
export function broadcastDeleteError(error) {
  const code = error?.code, msg = error?.message || String(error);
  if (code === 'PGRST202' || code === '42883' || (/admin_delete_broadcast/i.test(msg) && /could not find|does not exist/i.test(msg))) {
    return `Can’t delete yet: the server needs the update in ${ANNOUNCEMENT_DELETE_SQL} (run it in the Supabase SQL editor).`;
  }
  if (code === '42501') return 'Delete refused: only admins can delete announcements.';
  return 'Delete failed: ' + msg;
}

/** The list without the announcement whose id is `id` (ids compared as text). */
export function withoutAnnouncement(list, id) {
  return (list || []).filter((a) => String(a.id) !== String(id));
}
