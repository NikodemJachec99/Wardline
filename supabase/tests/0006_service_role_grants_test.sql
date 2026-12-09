-- 0006_service_role_grants.sql (#18): service_role can read and write every
-- public table (tools/seed_accounts needs it). That it still cannot rewrite
-- history is in 0002_history_append_only_test.sql. Run with `supabase test db`.
begin;
create extension if not exists pgtap with schema extensions;
select plan(11);

select ok(has_table_privilege('service_role', 'public.' || t, 'SELECT'), 'service_role selects ' || t)
from unnest(array['locations', 'profiles', 'patients', 'location_history', 'status_history']) as t;

select ok(has_table_privilege('service_role', 'public.' || t, 'INSERT'), 'service_role inserts ' || t)
from unnest(array['locations', 'profiles', 'patients', 'location_history', 'status_history']) as t;

-- New tables in public get the same access (default privileges).
create table public.grants_probe (id int);
select ok(has_table_privilege('service_role', 'public.grants_probe', 'INSERT'),
  'a table created later is writable by service_role too');

select * from finish();
rollback;
