-- iPhones that receive native push (APNs) for a user. The app registers its
-- token after the user allows notifications; dead tokens are removed by the
-- server when Apple rejects them.
create table public.device_tokens (
  token text primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  -- "sandbox" for Xcode builds, "production" for TestFlight / App Store.
  environment text not null check (environment in ('sandbox', 'production')),
  updated_at timestamptz not null default now()
);
create index device_tokens_user on public.device_tokens (user_id);

alter table public.device_tokens enable row level security;
create policy "own devices" on public.device_tokens
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());
