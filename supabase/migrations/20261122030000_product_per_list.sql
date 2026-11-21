-- A product may be in several favourites lists (each list mirrors the brand
-- list exactly); it stays unique per list, and once among single products.
drop index if exists public.tracked_items_user_product_color;
create unique index tracked_items_user_list_product_color
  on public.tracked_items (user_id, coalesce(watchlist_id::text, ''), url, coalesce(color_id, ''));
