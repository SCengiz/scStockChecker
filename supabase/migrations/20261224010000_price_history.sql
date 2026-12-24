-- One row per price change of a tracked item, for the chart on the product page.
create table if not exists public.price_history (
  id bigint generated always as identity primary key,
  item_id uuid not null references public.tracked_items on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  price numeric not null,
  recorded_at timestamptz not null default now()
);
create index if not exists price_history_item on public.price_history (item_id, recorded_at);
alter table public.price_history enable row level security;
drop policy if exists "own price history" on public.price_history;
create policy "own price history" on public.price_history for select to authenticated
  using (user_id = auth.uid());

-- What is already known: prices noted with stock events, then the current one.
with known as (
  select e.item_id, t.user_id, e.price, e.started_at as at
    from public.stock_events e join public.tracked_items t on t.id = e.item_id
    where e.price is not null
  union all
  select id, user_id, price, coalesce(last_ok_at, created_at, now())
    from public.tracked_items where price is not null
), steps as (
  select *, lag(price) over (partition by item_id order by at) as before from known
)
insert into public.price_history (item_id, user_id, price, recorded_at)
  select item_id, user_id, price, at from steps where before is distinct from price
    and not exists (select 1 from public.price_history);

create or replace function public.record_price() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.price is not null and (tg_op = 'INSERT' or new.price is distinct from old.price) then
    insert into public.price_history (item_id, user_id, price) values (new.id, new.user_id, new.price);
  end if;
  return null;
end;
$$;
revoke execute on function public.record_price() from public, anon, authenticated;
drop trigger if exists tracked_items_record_price on public.tracked_items;
create trigger tracked_items_record_price
  after insert or update of price on public.tracked_items
  for each row execute function public.record_price();
