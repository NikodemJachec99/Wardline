-- Adding a patient (migration 0006): nurse and doctor yes, admin and anon no.
-- The server picks a free code or takes one from a scanned card, writes the
-- admission into both history tables, and a retry with the same request id
-- returns the same patient. Run with `supabase test db`.
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

alter table public.location_history disable trigger lhist_no_truncate;
alter table public.status_history   disable trigger shist_no_truncate;
truncate public.status_history, public.location_history, public.patients, public.profiles, public.locations;
alter table public.location_history enable trigger lhist_no_truncate;
alter table public.status_history   enable trigger shist_no_truncate;

-- Fixtures. Fictional data only.
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000a1', 'nurse.test@wardline.test'),
  ('00000000-0000-4000-8000-0000000000a2', 'doctor.test@wardline.test'),
  ('00000000-0000-4000-8000-0000000000a3', 'admin.test@wardline.test');
insert into public.locations (id, display_name, kind, floor, beds)
  values ('TST', 'Test ward', 'ward', 1, 4);
insert into public.profiles (id, full_name, role) values
  ('00000000-0000-4000-8000-0000000000a1', 'Test Nurse', 'nurse'),
  ('00000000-0000-4000-8000-0000000000a2', 'Test Doctor', 'doctor'),
  ('00000000-0000-4000-8000-0000000000a3', 'Test Admin', 'admin');
insert into public.patients (id, patient_code, first_name, last_name, age, condition, current_location)
  values ('00000000-0000-4000-8000-0000000000b1', 'HPT-7K3M9QX2', 'Jan', 'Test', 54, 'Test', 'TST');

create function pg_temp.sign_in_as(p_user uuid) returns void
language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

-- 1. Admin manages people, not patients.
set local role authenticated;
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000a3');
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c1')$$,
  'PT403', 'FORBIDDEN', 'an admin cannot add a patient (PT403)');

-- 2. No user in the token.
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c2')$$,
  'PT401', 'UNAUTHENTICATED', 'no session cannot add a patient (PT401)');

-- 3. Anon may not call it at all.
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c3')$$,
  '42501', null, 'anon cannot execute create_patient');

-- 4. Nothing was written by the refused attempts.
reset role;
select is((select count(*)::int from public.patients), 1,
  'refused attempts added no patient');

-- 5-8. Invalid input from a nurse: PT422.
set local role authenticated;
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000a1');
select throws_ok(
  $$select public.create_patient(' ', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c4')$$,
  'PT422', 'NAME_REQUIRED', 'a blank first name is refused');
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 121, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c5')$$,
  'PT422', 'INVALID_AGE', 'an age above 120 is refused');
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'NOPE',
      '00000000-0000-4000-8000-0000000000c6')$$,
  'PT422', 'INVALID_LOCATION', 'an unknown department is refused');
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c7', 'HPT-OOOOOOOO')$$,
  'PT422', 'INVALID_CODE', 'a code with forbidden letters is refused');

-- 9. A code that already belongs to someone.
select throws_ok(
  $$select public.create_patient('Ola', 'Test', 30, 'Test', 'TST',
      '00000000-0000-4000-8000-0000000000c8', 'hpt-7k3m9qx2')$$,
  'PT422', 'CODE_TAKEN', 'a registered code is refused (after normalising)');

-- 10-11. Nurse with a code from a scanned card.
select is(
  (select patient_code from public.create_patient(' Ola ', 'Nowa', 30, 'Pneumonia', 'TST',
      '00000000-0000-4000-8000-0000000000d1', ' hpt-new00001 ', 'QR')),
  'HPT-NEW00001', 'a nurse adds a patient with the scanned code, normalised');
select is(
  (select first_name from public.patients where patient_code = 'HPT-NEW00001'),
  'Ola', 'the name is trimmed');

-- 12. Same request again: same patient, nothing new.
select is(
  (select patient_code from public.create_patient('Ola', 'Nowa', 30, 'Pneumonia', 'TST',
      '00000000-0000-4000-8000-0000000000d1', 'HPT-NEW00001', 'QR')),
  'HPT-NEW00001', 'a retry with the same request id returns the same patient');

-- 13-14. Doctor without a code: the server picks a valid, free one.
select pg_temp.sign_in_as('00000000-0000-4000-8000-0000000000a2');
select matches(
  (select patient_code from public.create_patient('Adam', 'Nowy', 41, 'Observation', 'TST',
      '00000000-0000-4000-8000-0000000000d2')),
  '^HPT-[0-9A-HJKMNP-TV-Z]{8}$', 'a doctor adds a patient and gets a generated code');
select is(
  (select status::text from public.patients where last_name = 'Nowy'),
  'admitted', 'a new patient starts as admitted');

-- 15-20. Admission history, attributed by the server.
reset role;
select is((select count(*)::int from public.patients), 3,
  'two patients were added, the retry added none');
select is((select count(*)::int from public.location_history), 2,
  'one admission row per new patient');
select is((select count(*)::int from public.status_history), 2,
  'one admitted status row per new patient');
select is(
  (select from_location from public.location_history
     where client_request_id = '00000000-0000-4000-8000-0000000000d1'),
  null, 'the admission has no from_location');
select is(
  (select updated_by from public.location_history
     where client_request_id = '00000000-0000-4000-8000-0000000000d1'),
  '00000000-0000-4000-8000-0000000000a1'::uuid, 'the admission names the nurse (auth.uid())');
select is(
  (select identified_by from public.location_history
     where client_request_id = '00000000-0000-4000-8000-0000000000d1'),
  'QR', 'the admission records how the card was read');

select * from finish();
rollback;
