-- Hedef fiyat: notify on a price drop only once the price reaches this (null = any drop).
alter table public.tracked_items
  add column if not exists target_price numeric check (target_price is null or target_price > 0);

-- "Az kaldı": a wanted size went from in stock to low on stock.
alter table public.stock_events drop constraint if exists stock_events_kind_check;
alter table public.stock_events add constraint stock_events_kind_check
  check (kind in ('in_stock', 'coming_soon', 'price_drop', 'low_stock'));
