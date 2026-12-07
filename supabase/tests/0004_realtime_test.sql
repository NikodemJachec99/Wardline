-- Realtime publication (#42): live tables in, reference tables out.
begin;
create extension if not exists pgtap with schema extensions;
select plan(2);

select set_eq(
  $$ select tablename::text from pg_publication_tables
     where pubname = 'supabase_realtime' and schemaname = 'public' $$,
  array['patients', 'location_history', 'status_history'],
  'supabase_realtime publishes exactly patients and both history tables'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.patients'::regclass),
  'published tables stay under RLS (Realtime applies the read policies)'
);

select * from finish();
rollback;
