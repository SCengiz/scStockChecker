-- Master switch: while paused, no stock checks, list syncs or "checks stopped" alarms.
alter table public.app_settings
  add column paused boolean not null default false;

create or replace function public.health_check() returns void
language plpgsql security definer set search_path = '' as $$
declare
  last_run timestamptz;
  topic text;
begin
  if exists (select 1 from public.app_settings
             where id = 1 and (paused or backoff_until > now())) then
    return;
  end if;
  select max(started_at) into last_run from public.check_runs;
  if last_run is not null and last_run > now() - interval '3 minutes' then
    return;
  end if;
  if exists (select 1 from public.app_settings
             where id = 1 and last_health_alert_at > now() - interval '1 hour') then
    return;
  end if;
  update public.app_settings set last_health_alert_at = now() where id = 1;
  for topic in select ntfy_topic from public.profiles where coalesce(ntfy_topic, '') <> '' loop
    perform net.http_post(
      url := 'https://ntfy.sh',
      body := jsonb_build_object(
        'topic', topic,
        'title', 'Stok Takip: kontroller durdu',
        'message', 'Son kontrol: ' || coalesce(to_char(last_run at time zone 'Europe/Istanbul', 'HH24:MI'), 'yok')
                   || '. Uygulamadaki Log sekmesine bakın.',
        'tags', jsonb_build_array('warning'),
        'priority', 4
      ),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );
  end loop;
end;
$$;
revoke execute on function public.health_check() from public, anon, authenticated;
