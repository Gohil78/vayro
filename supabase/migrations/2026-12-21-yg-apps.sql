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
