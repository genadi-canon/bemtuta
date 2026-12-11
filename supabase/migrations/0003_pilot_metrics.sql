-- Weekly pilot metrics. Weeks start on Sunday, Israel time.
-- Pilot targets (handoff doc): ~150 completed jobs by the end of week 12, and over 70% of
-- requests get an offer within 24 hours.
--
-- Usage (Supabase SQL editor, the admin page, or the cron route with the service role):
--   select * from public.pilot_weekly_metrics();        -- last 12 weeks, newest first
--   select * from public.pilot_weekly_metrics(4);

create function public.pilot_week_start(ts timestamptz) returns date
language sql immutable as $$
  -- date_trunc('week') starts on Monday; shift by a day so weeks start on Sunday.
  select (date_trunc('week', (ts at time zone 'Asia/Jerusalem') + interval '1 day') - interval '1 day')::date
$$;

create function public.pilot_weekly_metrics(p_weeks int default 12)
returns table (
  week_start date,
  tasks_created int,
  offer_24h_pct int,           -- % of this week's tasks that got a first offer within 24h (tasks younger than 24h excluded)
  median_first_offer_min int,  -- median minutes from task creation to first offer
  tasks_no_offer int,          -- this week's tasks that still have no offer
  tasks_assigned int,          -- this week's tasks where the customer chose an offer
  tasks_cancelled int,
  tasks_expired int,
  completed int,               -- jobs marked done during the week
  completed_total int,         -- running total up to the end of the week
  revenue_nis int,             -- sum of final prices of jobs completed during the week
  reviews int,
  avg_stars numeric,           -- customers' ratings of providers written during the week
  new_customers int,           -- customers whose first task was posted this week
  returning_customers int,     -- customers who posted this week and had posted before
  new_providers int,           -- provider sign-ups
  active_providers int,        -- providers who sent at least one offer this week
  approved_providers int       -- approved providers right now (no history kept)
)
language plpgsql stable security definer set search_path = public as $$
begin
  -- Admins, the service role (cron) and direct SQL only.
  if coalesce(auth.role(), '') in ('anon', 'authenticated') and not public.is_admin() then
    raise exception 'admins only';
  end if;

  return query
  with weeks as (
    select (public.pilot_week_start(now()) - 7 * g)::date as ws
      from generate_series(0, greatest(p_weeks, 1) - 1) g
  ),
  t as (
    select tk.*,
           public.pilot_week_start(tk.created_at) as ws,
           (select min(o.created_at) from public.offers o where o.task_id = tk.id) as first_offer_at
      from public.tasks tk
  ),
  first_task as (
    select customer_id, min(created_at) as first_at from public.tasks group by customer_id
  ),
  done as (
    select public.pilot_week_start(done_at) as ws, count(*)::int as n, coalesce(sum(final_price), 0)::int as revenue
      from public.tasks where done_at is not null group by 1
  ),
  rv as (
    select public.pilot_week_start(created_at) as ws,
           count(*)::int as n,
           round(avg(stars) filter (where role = 'customer'), 2) as avg_stars
      from public.reviews group by 1
  ),
  prov as (
    select public.pilot_week_start(created_at) as ws, count(*)::int as n from public.provider_profiles group by 1
  ),
  act as (
    select public.pilot_week_start(created_at) as ws, count(distinct provider_id)::int as n from public.offers group by 1
  ),
  cohort as (
    select t.ws,
           count(*)::int as created,
           count(*) filter (where t.created_at < now() - interval '24 hours')::int as judged,
           count(*) filter (where t.created_at < now() - interval '24 hours'
                              and t.first_offer_at <= t.created_at + interval '24 hours')::int as fast,
           percentile_cont(0.5) within group (order by extract(epoch from t.first_offer_at - t.created_at) / 60)
             filter (where t.first_offer_at is not null) as median_min,
           count(*) filter (where t.first_offer_at is null)::int as no_offer,
           count(*) filter (where t.chosen_offer_id is not null)::int as assigned,
           count(*) filter (where t.status = 'cancelled')::int as cancelled,
           count(*) filter (where t.status = 'expired')::int as expired,
           count(distinct t.customer_id) filter (where ft.first_at >= t.ws::timestamp at time zone 'Asia/Jerusalem')::int as new_cust,
           count(distinct t.customer_id) filter (where ft.first_at <  t.ws::timestamp at time zone 'Asia/Jerusalem')::int as ret_cust
      from t join first_task ft using (customer_id)
     group by t.ws
  )
  select w.ws,
         coalesce(c.created, 0),
         case when coalesce(c.judged, 0) > 0 then round(100.0 * c.fast / c.judged)::int end,
         round(c.median_min)::int,
         coalesce(c.no_offer, 0),
         coalesce(c.assigned, 0),
         coalesce(c.cancelled, 0),
         coalesce(c.expired, 0),
         coalesce(d.n, 0),
         (select coalesce(sum(d2.n), 0)::int from done d2 where d2.ws <= w.ws),
         coalesce(d.revenue, 0),
         coalesce(r.n, 0),
         r.avg_stars,
         coalesce(c.new_cust, 0),
         coalesce(c.ret_cust, 0),
         coalesce(p.n, 0),
         coalesce(a.n, 0),
         (select count(*)::int from public.provider_profiles where status = 'approved')
    from weeks w
    left join cohort c on c.ws = w.ws
    left join done d on d.ws = w.ws
    left join rv r on r.ws = w.ws
    left join prov p on p.ws = w.ws
    left join act a on a.ws = w.ws
   order by w.ws desc;
end $$;

revoke execute on function public.pilot_weekly_metrics(int) from public, anon;
grant execute on function public.pilot_weekly_metrics(int) to authenticated, service_role;
