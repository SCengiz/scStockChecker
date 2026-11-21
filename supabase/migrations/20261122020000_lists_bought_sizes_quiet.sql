-- Bought items, the user's own sizes, quiet hours, and visible favourites-list changes.

-- "Aldım": tracking stops; list sync neither re-adds nor deletes a bought item.
alter table public.tracked_items add column bought_at timestamptz;

-- Saved sizes, applied to new products (letters like M, clothing numbers like 38,
-- shoe sizes like 39), and quiet hours (Istanbul time) with no checks at all.
alter table public.profiles
  add column size_letter text,
  add column size_number text,
  add column size_shoe text,
  add column auto_sizes boolean not null default true,
  add column quiet_enabled boolean not null default false,
  add column quiet_start smallint not null default 1 check (quiet_start between 0 and 23),
  add column quiet_end smallint not null default 8 check (quiet_end between 0 and 23);

-- What the last sync changed, shown on the list ("2 yeni, 1 çıkarıldı").
alter table public.watchlists
  add column last_added integer not null default 0,
  add column last_removed integer not null default 0,
  add column last_changed_at timestamptz;
