-- Live updates for the app's Log and İstatistik screens: the app subscribes to
-- these changes (row level security still applies) and reloads at once.
--   check_runs    a check round finished (items, stock, load all changed)
--   stock_events  something came in / sold out / dropped in price
--   app_settings  tracking switched on/off, back-off, load
alter publication supabase_realtime add table public.check_runs, public.stock_events, public.app_settings;
