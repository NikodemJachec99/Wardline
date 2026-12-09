-- Admin role change (PLAN 9.3): only an admin, never their own role, the
-- change ends the person's sessions. Run with `supabase test db`.
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

-- Fixtures (as the test owner, bypassing RLS). Fictional data only.
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000e1', 'nurse.roles@wardline.test'),
  ('00000000-0000-4000-8000-0000000000e2', 'doctor.roles@wardline.test'),
  ('00000000-0000-4000-8000-0000000000e3', 'admin.roles@wardline.test');
insert into public.profiles (id, full_name, role) values
  ('00000000-0000-4000-8000-0000000000e1', 'Roles Nurse', 'nurse'),
  ('00000000-0000-4000-8000-0000000000e2', 'Roles Doctor', 'doctor'),
  ('00000000-0000-4000-8000-0000000000e3', 'Roles Admin', 'admin');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000e1');

create function pg_temp.sign_in_as(p_user uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

set local role authenticated;

-- 1-2. Nurse and doctor: PT403.
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000e1');
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e2', 'nurse')$$,
  'PT403', 'FORBIDDEN', 'a nurse cannot change roles (PT403)');
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000e2');
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e1', 'admin')$$,
  'PT403', 'FORBIDDEN', 'a doctor cannot change roles (PT403)');

-- 3. No user in the token: PT401.
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e1', 'doctor')$$,
  'PT401', 'UNAUTHENTICATED', 'no session cannot change roles (PT401)');

-- 4. Admin, own role: PT422.
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000e3');
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e3', 'nurse')$$,
  'PT422', 'OWN_ROLE', 'an admin cannot change their own role (PT422)');

-- 5. Admin, unknown person: PT404.
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000ff', 'nurse')$$,
  'PT404', 'UNKNOWN_STAFF', 'unknown staff member (PT404)');

-- 6-7. Admin, real change: role saved, returned profile carries it.
select is(
  (select role from public.set_staff_role('00000000-0000-4000-8000-0000000000e1', 'doctor')),
  'doctor'::public.user_role, 'an admin changes a nurse into a doctor');
reset role;
select is(
  (select role from public.profiles where id = '00000000-0000-4000-8000-0000000000e1'),
  'doctor'::public.user_role, 'the new role is stored');

-- 8. The change signed the person out everywhere.
select is(
  (select count(*)::int from auth.sessions where user_id = '00000000-0000-4000-8000-0000000000e1'),
  0, 'the person''s sessions are gone');

-- 9. Same role again is a no-op (safe retry), not an error.
insert into auth.sessions (id, user_id) values
  ('00000000-0000-4000-8000-0000000000f2', '00000000-0000-4000-8000-0000000000e1');
set local role authenticated;
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000e3');
select lives_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e1', 'doctor')$$,
  'saving the same role again is fine');
reset role;
select is(
  (select count(*)::int from auth.sessions where user_id = '00000000-0000-4000-8000-0000000000e1'),
  1, 'a no-op save does not sign the person out');

-- 11. The new role takes effect at once: the person now passes doctor checks.
set local role authenticated;
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000e1');
select is(public.current_user_role(), 'doctor'::public.user_role,
  'permissions follow the new role immediately');

-- 12. Anon may not call it.
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);
select throws_ok(
  $$select public.set_staff_role('00000000-0000-4000-8000-0000000000e1', 'nurse')$$,
  '42501', null, 'anon cannot execute set_staff_role');

reset role;
select * from finish();
rollback;
