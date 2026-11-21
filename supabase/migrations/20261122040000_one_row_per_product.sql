-- One tracked item per product colour per user, which can belong to several
-- favourites lists at once. A product in two lists is checked, notified,
-- counted and marked "bought" once.
--   watchlist_ids: the lists the product is in (empty for single products)
--   standalone:    the user also added it on its own; it then stays when it
--                  leaves every list

alter table public.tracked_items
  add column watchlist_ids uuid[] not null default '{}',
  add column standalone boolean not null default false;

update public.tracked_items
set watchlist_ids = case when watchlist_id is null then '{}' else array[watchlist_id] end,
    standalone = watchlist_id is null;

-- Merge copies into the oldest row: union of lists, history moved over.
create temporary table item_merge on commit drop as
select t.id as dup, k.keep
from public.tracked_items t
join (
  select distinct on (user_id, url, coalesce(color_id, ''))
         user_id, url, coalesce(color_id, '') as color, id as keep
  from public.tracked_items
  order by user_id, url, coalesce(color_id, ''), created_at, id
) k on k.user_id = t.user_id and k.url = t.url and k.color = coalesce(t.color_id, '')
where t.id <> k.keep;

update public.tracked_items k
set watchlist_ids = array(
      select distinct x from public.tracked_items t, unnest(t.watchlist_ids) x
      where t.id = k.id or t.id in (select dup from item_merge where keep = k.id)),
    standalone = k.standalone or exists (
      select 1 from item_merge m join public.tracked_items t on t.id = m.dup
      where m.keep = k.id and t.standalone),
    wanted_sizes = case when cardinality(k.wanted_sizes) > 0 then k.wanted_sizes else coalesce((
      select t.wanted_sizes from item_merge m join public.tracked_items t on t.id = m.dup
      where m.keep = k.id and cardinality(t.wanted_sizes) > 0 limit 1), k.wanted_sizes) end,
    bought_at = coalesce(k.bought_at, (
      select max(t.bought_at) from item_merge m join public.tracked_items t on t.id = m.dup
      where m.keep = k.id))
where k.id in (select keep from item_merge);
update public.tracked_items set active = false where bought_at is not null and active;

update public.stock_events e set item_id = m.keep from item_merge m where e.item_id = m.dup;
delete from public.tracked_items where id in (select dup from item_merge);

drop index if exists public.tracked_items_user_list_product_color;
create unique index tracked_items_user_product_color
  on public.tracked_items (user_id, url, (coalesce(color_id, '')));
create index tracked_items_watchlist_ids on public.tracked_items using gin (watchlist_ids);

alter table public.tracked_items drop column watchlist_id;

-- Add a list's new products: new rows, or the list joins an existing row.
create function public.list_add_items(p_list uuid, p_user uuid, p_brand text, p_wanted text[], p_items jsonb)
returns void
language sql
as $$
  insert into public.tracked_items (user_id, brand, url, color_id, wanted_sizes, watchlist_ids)
  select p_user, p_brand, x.url, x.color_id, p_wanted, array[p_list]
  from jsonb_to_recordset(p_items) as x(url text, color_id text)
  on conflict (user_id, url, (coalesce(color_id, ''))) do update
  set watchlist_ids = case
    when p_list = any(tracked_items.watchlist_ids) then tracked_items.watchlist_ids
    else array_append(tracked_items.watchlist_ids, p_list) end;
$$;

-- Take products out of a list; a product in no list (and not added on its own) is deleted.
create function public.list_remove_items(p_list uuid, p_ids uuid[])
returns void
language sql
as $$
  update public.tracked_items set watchlist_ids = array_remove(watchlist_ids, p_list)
  where id = any(p_ids);
  delete from public.tracked_items
  where id = any(p_ids) and cardinality(watchlist_ids) = 0 and not standalone;
$$;

revoke execute on function public.list_add_items(uuid, uuid, text, text[], jsonb) from public, anon, authenticated;
revoke execute on function public.list_remove_items(uuid, uuid[]) from public, anon, authenticated;

-- Deleting a list takes its products out of it (the old foreign key cascade).
create function public.watchlist_deleted() returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.list_remove_items(old.id, array(
    select id from public.tracked_items where old.id = any(watchlist_ids)));
  return old;
end;
$$;

create trigger watchlist_deleted after delete on public.watchlists
  for each row execute function public.watchlist_deleted();
