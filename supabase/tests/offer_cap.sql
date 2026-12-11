-- Offer cap (migration 0002): at most 5 live offers per task, and a withdrawn offer frees a slot.
-- Run against a local database: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/offer_cap.sql
begin;

insert into auth.users (id, phone, aud, role)
select ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, '9725000001' || lpad(i::text, 2, '0'), 'authenticated', 'authenticated'
  from generate_series(0, 7) i;
insert into public.provider_profiles (user_id, bio, status)
select ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, 'p', 'approved' from generate_series(1, 7) i;

create function pg_temp.as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
end $$;

select pg_temp.as_user('00000000-0000-0000-0000-000000000100');
insert into public.tasks (id, customer_id, category_id, title, area_id, scheduled_at)
values ('10000000-0000-0000-0000-000000000009', auth.uid(), 'car', 'Need a driver', 'bat-yam-north', now() + interval '1 day');

do $$
declare
  i int;
  ok int := 0;
begin
  for i in 1..6 loop
    perform pg_temp.as_user(('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid);
    begin
      insert into public.offers (task_id, provider_id, price) values ('10000000-0000-0000-0000-000000000009', auth.uid(), 100 + i);
      ok := ok + 1;
    exception when others then
      raise notice 'ok (denied): offer % over the cap', i;
    end;
  end loop;
  if ok <> 5 then raise exception 'expected 5 accepted offers, got %', ok; end if;
end $$;

reset role;
do $$
begin
  if (select offer_count from public.tasks where id = '10000000-0000-0000-0000-000000000009') <> 5 then
    raise exception 'offer_count should be 5';
  end if;
  update public.offers set status = 'withdrawn'
   where id = (select id from public.offers where task_id = '10000000-0000-0000-0000-000000000009' order by price limit 1);
  if (select offer_count from public.tasks where id = '10000000-0000-0000-0000-000000000009') <> 4 then
    raise exception 'offer_count should drop to 4 after a withdrawal';
  end if;
  raise notice 'OFFER CAP CHECKS PASSED';
end $$;

rollback;
