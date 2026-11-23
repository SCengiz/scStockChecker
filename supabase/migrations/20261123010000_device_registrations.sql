-- iPhones that sent their device id through the udid function, so they can be
-- registered for ad hoc installs (outside TestFlight). Only the service role reads it.
create table if not exists public.device_registrations (
  udid text primary key,
  product text,
  version text,
  device_name text,
  created_at timestamptz not null default now()
);
alter table public.device_registrations enable row level security;
