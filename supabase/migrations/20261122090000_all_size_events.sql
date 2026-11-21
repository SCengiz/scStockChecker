-- Restocks of sizes the user does not track are recorded too (for statistics,
-- never notified). wanted = false marks them.
alter table public.stock_events add column if not exists wanted boolean not null default true;
