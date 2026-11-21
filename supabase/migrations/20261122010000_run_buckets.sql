-- Check runs summed per time bucket, for the Log tab's activity chart and
-- history ranges (1/6/12/24 h) without sending thousands of rows to the app.
create function public.check_run_buckets(since timestamptz, bucket_seconds integer)
returns table (bucket timestamptz, runs integer, failed integer, items integer, came_in integer, avg_ms integer)
language sql stable security invoker set search_path = '' as $$
  select to_timestamp(floor(extract(epoch from started_at) / bucket_seconds) * bucket_seconds) as bucket,
         count(*)::int,
         count(*) filter (where error is not null or items_failed > 0)::int,
         coalesce(sum(items_checked), 0)::int,
         coalesce(sum(came_in), 0)::int,
         coalesce(avg(duration_ms), 0)::int
  from public.check_runs
  where started_at >= since
  group by 1
  order by 1 desc;
$$;
grant execute on function public.check_run_buckets(timestamptz, integer) to authenticated;
