-- Run once in the Supabase SQL editor after deploying check-stock and applying
-- the migrations. Replace <project-ref> and <cron-secret> (the same value as the
-- CRON_SECRET function secret).
-- Not a migration on purpose: it contains a secret and must not be committed filled in.
--
-- The job fires every 10 seconds but only calls check-stock when an item is due
-- (each item has its own next_check_at) or a favourites list needs a resync.
-- A second job, health-check, runs every minute: select public.health_check();

create extension if not exists pg_cron;
create extension if not exists pg_net;

select vault.create_secret('<cron-secret>', 'check_stock_cron_secret');

select cron.schedule(
  'check-stock',
  '10 seconds',
  $$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/check-stock',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'check_stock_cron_secret')
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 120000
  )
  -- Only call when something is due. Users who switched their tracking off are
  -- left out; only their newly added lists are read (once).
  where exists (select 1 from public.watchlists where last_synced_at is null)
    or (not (select paused from public.app_settings where id = 1)
      and (exists (select 1 from public.tracked_items i where active and (next_check_at is null or next_check_at <= now() + interval '3 seconds')
          and not exists (select 1 from public.profiles p where p.user_id = i.user_id and p.paused))
        or exists (select 1 from public.watchlists w where last_synced_at < now() - interval '5 minutes'
          and not exists (select 1 from public.profiles p where p.user_id = w.user_id and p.paused))));
  $$
);
