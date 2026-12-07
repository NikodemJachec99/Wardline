-- 0004_realtime.sql — Realtime for the live board (#42, docs/PLAN.md §5.4).
--
-- Clients subscribe to postgres_changes on these three tables and refetch.
-- Realtime applies the SELECT policies from 0002_rls.sql: only signed-in
-- staff get events, anon gets nothing. Locations and profiles change rarely
-- and are refetched with everything else, so they are not published.

alter publication supabase_realtime
  add table public.patients, public.location_history, public.status_history;
