-- Check of public.pilot_weekly_metrics() on a small, known data set.
-- Run against a local database: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/metrics.sql
begin;

-- Last week's Monday at 10:00 Israel time, so every row lands in the same, finished week.
create temp table anchor as
  select ((public.pilot_week_start(now()) - 6)::timestamp + interval '10 hours') at time zone 'Asia/Jerusalem' as t0;

insert into auth.users (id, phone, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', '972500000011', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000a2', '972500000012', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b1', '972500000013', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', '972500000014', 'authenticated', 'authenticated');
-- Insert profiles directly too, for databases without the auth trigger in place.
insert into public.profiles (id) select id from auth.users on conflict do nothing;

insert into public.provider_profiles (user_id, status, created_at)
  select '00000000-0000-0000-0000-0000000000b1'::uuid, 'approved', t0 from anchor union all
  select '00000000-0000-0000-0000-0000000000b2', 'pending',  t0 from anchor;

-- a1 posted two weeks ago too, so a1 is returning and a2 is new.
insert into public.tasks (id, customer_id, category_id, title, area_id, scheduled_at, created_at)
  select '20000000-0000-0000-0000-000000000000'::uuid, '00000000-0000-0000-0000-0000000000a1'::uuid, 'assembly', 'Old task', 'bat-yam-north', t0, t0 - interval '14 days' from anchor;

-- Last week: 4 tasks.
--  1: offer after 30 min, chosen, done, reviewed 5 stars
--  2: offer after 3 hours
--  3: offer after 30 hours (misses the 24h target)
--  4: no offer, expired
insert into public.tasks (id, customer_id, category_id, title, area_id, scheduled_at, created_at)
  select ('20000000-0000-0000-0000-00000000000' || i)::uuid,
         case when i = 4 then '00000000-0000-0000-0000-0000000000a2'::uuid else '00000000-0000-0000-0000-0000000000a1'::uuid end,
         'assembly', 'Task ' || i, 'bat-yam-north', t0 + interval '2 days', t0
    from anchor, generate_series(1, 4) i;

insert into public.offers (id, task_id, provider_id, price, created_at)
  select '30000000-0000-0000-0000-000000000001'::uuid, '20000000-0000-0000-0000-000000000001'::uuid, '00000000-0000-0000-0000-0000000000b1'::uuid, 200, t0 + interval '30 minutes' from anchor union all
  select '30000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000b1', 300, t0 + interval '3 hours' from anchor union all
  select '30000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000b1', 150, t0 + interval '30 hours' from anchor;

update public.tasks t set status = 'done', chosen_offer_id = '30000000-0000-0000-0000-000000000001',
       chosen_provider_id = '00000000-0000-0000-0000-0000000000b1', final_price = 250, done_at = a.t0 + interval '1 day'
  from anchor a where t.id = '20000000-0000-0000-0000-000000000001';
update public.tasks set status = 'expired' where id = '20000000-0000-0000-0000-000000000004';

insert into public.reviews (task_id, author_id, target_id, role, stars, created_at)
  select '20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'customer', 5, t0 + interval '1 day' from anchor;

do $$
declare
  m record;
begin
  select * into m from public.pilot_weekly_metrics(4) where week_start = public.pilot_week_start(now()) - 7;
  if m is null then raise exception 'last week missing'; end if;
  if m.tasks_created <> 4 then raise exception 'tasks_created %', m.tasks_created; end if;
  if m.offer_24h_pct <> 50 then raise exception 'offer_24h_pct %', m.offer_24h_pct; end if;
  if m.median_first_offer_min <> 180 then raise exception 'median_first_offer_min %', m.median_first_offer_min; end if;
  if m.tasks_no_offer <> 1 then raise exception 'tasks_no_offer %', m.tasks_no_offer; end if;
  if m.tasks_assigned <> 1 then raise exception 'tasks_assigned %', m.tasks_assigned; end if;
  if m.tasks_expired <> 1 then raise exception 'tasks_expired %', m.tasks_expired; end if;
  if m.completed <> 1 or m.completed_total <> 1 then raise exception 'completed % / %', m.completed, m.completed_total; end if;
  if m.revenue_nis <> 250 then raise exception 'revenue_nis %', m.revenue_nis; end if;
  if m.reviews <> 1 or m.avg_stars <> 5 then raise exception 'reviews % / %', m.reviews, m.avg_stars; end if;
  if m.new_customers <> 1 or m.returning_customers <> 1 then raise exception 'customers % / %', m.new_customers, m.returning_customers; end if;
  if m.new_providers <> 2 or m.active_providers <> 1 then raise exception 'providers % / %', m.new_providers, m.active_providers; end if;
  if (select count(*) from public.pilot_weekly_metrics(4)) <> 4 then raise exception 'expected 4 weeks'; end if;
  raise notice 'ok: weekly metrics';
end $$;

-- A signed-in user who is not an admin cannot read the metrics.
do $$ begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
end $$;
do $$
begin
  perform public.pilot_weekly_metrics();
  raise exception 'non-admin read the metrics';
exception when others then
  if sqlerrm like 'non-admin%' then raise; end if;
  raise notice 'ok (denied): non-admin reads metrics';
end $$;

rollback;
