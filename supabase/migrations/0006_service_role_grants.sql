-- 0006_service_role_grants.sql — table access for the service role (#18).
--
-- Newer Supabase projects no longer grant table privileges in `public` to
-- the API roles by default. Without this, tools/seed_accounts (Admin API +
-- REST with the service_role key) gets 403 on `locations` and `profiles`.
-- Projects that still have the old default grants: a no-op (safe to re-run).
-- service_role is server-only and bypasses RLS; it never ships in the app.
-- anon / authenticated grants stay with 0002_rls.sql (#27). UPDATE/DELETE on
-- the history tables still fail: the append-only triggers (0002) stop everyone.

grant select, insert, update, delete on all tables in schema public to service_role;

-- Tables added by later migrations (0007 and later) get the same access.
alter default privileges in schema public
  grant select, insert, update, delete on tables to service_role;
