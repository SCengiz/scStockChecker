-- Shared settings (global pause, check tiers) can be changed only by admins.
-- Admins live in their own table: profiles is writable by its owner.
create table if not exists public.admins (
  user_id uuid primary key references auth.users on delete cascade
);
alter table public.admins enable row level security;
drop policy if exists "see own admin row" on public.admins;
create policy "see own admin row" on public.admins for select to authenticated
  using (user_id = auth.uid());

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

drop policy if exists "signed-in users change settings" on public.app_settings;
create policy "admins change settings" on public.app_settings for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "signed-in users change tiers" on public.check_tiers;
drop policy if exists "signed-in users add tiers" on public.check_tiers;
drop policy if exists "signed-in users delete custom tiers" on public.check_tiers;
create policy "admins change tiers" on public.check_tiers for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admins add tiers" on public.check_tiers for insert to authenticated
  with check (public.is_admin() and key is null);
create policy "admins delete custom tiers" on public.check_tiers for delete to authenticated
  using (public.is_admin() and key is null);

-- The first account (the owner) is the admin.
insert into public.admins (user_id)
  select id from auth.users where email = 'admin@stoktakip.app'
  on conflict do nothing;
