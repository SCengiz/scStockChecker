-- Everyone switches their own tracking on and off. app_settings.paused now follows
-- by itself: true only while nobody is tracking (older app versions still read it).
alter table public.profiles add column if not exists paused boolean not null default false;
update public.profiles set paused = (select paused from public.app_settings where id = 1);

create or replace function public.sync_global_pause() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  everyone_paused boolean := not exists (select 1 from public.profiles where not paused);
begin
  update public.app_settings set paused = everyone_paused
    where id = 1 and paused is distinct from everyone_paused;
  return null;
end;
$$;
revoke execute on function public.sync_global_pause() from public, anon, authenticated;
drop trigger if exists profiles_sync_global_pause on public.profiles;
create trigger profiles_sync_global_pause
  after insert or delete or update of paused on public.profiles
  for each statement execute function public.sync_global_pause();
