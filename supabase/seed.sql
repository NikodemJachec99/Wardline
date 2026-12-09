-- seed.sql — departments, fictional patients and their history (docs/PLAN.md §5.6, §14). Issue #19.
-- SIMULATION ONLY: every name, code and condition here is made up.
--
-- Loaded by `supabase db reset` after the migrations (config.toml [db.seed]).
-- Data only: no schema, RLS or grants. Safe to run twice: rows that already
-- exist are left alone, and a patient that already exists gets no new history.
--
-- Sources: departments, map geometry, staff and the first 12 patients come
-- from design/handoff/sample-data.json (map.d -> map_h). Times are relative to
-- now(), so "today" on the dashboard always has data.
--
-- Staff: the five accounts of tools/seed_accounts (#18), same e-mails. They are
-- created here WITHOUT a password, because history rows need an author
-- (updated_by / changed_by). Run tools/seed_accounts/seed_accounts.sh afterwards
-- to set passwords; it finds the existing accounts and only updates them.

-- 1. Departments: 12 on 3 floors. Floor plate = 10 x 6 design units.
insert into public.locations (id, display_name, short_name, kind, floor, beds, map_x, map_y, map_w, map_h) values
  ('ER',  'Emergency Department', 'Emergency', 'emergency',  0, 24, 0,   0,   4,   3),
  ('RAD', 'Radiology',            null,        'diagnostic', 0, 14, 4.3, 0,   2.7, 3),
  ('LAB', 'Laboratory',           null,        'lab',        0, 12, 7.3, 0,   2.7, 3),
  ('ADM', 'Admissions',           null,        'other',      0, 10, 0,   3.4, 4,   2.6),
  ('INT', 'Internal Medicine',    null,        'ward',       1, 32, 0,   0,   5,   3),
  ('CAR', 'Cardiology',           null,        'ward',       1, 20, 5.3, 0,   4.7, 3),
  ('SUR', 'Surgery',              null,        'ward',       1, 24, 0,   3.4, 4.6, 2.6),
  ('OR',  'Operating Theatre',    null,        'surgery',    1,  8, 4.9, 3.4, 3.3, 2.6),
  ('ICU', 'Intensive Care',       null,        'icu',        2,  8, 0,   0,   3,   3),
  ('NEU', 'Neurology',            null,        'ward',       2, 20, 3.3, 0,   3.4, 3),
  ('ORT', 'Orthopaedics',         null,        'ward',       2, 22, 7,   0,   3,   3),
  ('REH', 'Rehabilitation',       null,        'ward',       2, 16, 0,   3.4, 8.2, 2.6)
on conflict (id) do nothing;

do $seed$
declare
  -- Fixed ids for the seed's own staff accounts (only used when the e-mail is new).
  v_staff constant jsonb := '[
    {"id":"5eed0000-0000-4000-8000-000000000001","email":"nurse1@wardline.test", "name":"Anna Nowak",      "role":"nurse", "home":"INT","shift":"Day shift 07:00–19:00"},
    {"id":"5eed0000-0000-4000-8000-000000000002","email":"nurse2@wardline.test", "name":"Marek Kowal",     "role":"nurse", "home":"ER", "shift":null},
    {"id":"5eed0000-0000-4000-8000-000000000003","email":"doctor1@wardline.test","name":"Dr Piotr Zając",  "role":"doctor","home":"INT","shift":"08:00–16:00"},
    {"id":"5eed0000-0000-4000-8000-000000000004","email":"doctor2@wardline.test","name":"Dr Julia Wróbel", "role":"doctor","home":"CAR","shift":null},
    {"id":"5eed0000-0000-4000-8000-000000000005","email":"admin@wardline.test",  "name":"Katarzyna Wilk",  "role":"admin", "home":null, "shift":null}
  ]';
  s        jsonb;
  v_nurses uuid[];
  v_docs   uuid[];
  v_id     uuid;
  p        record;
  v_pid    uuid;
  v_at     timestamptz;
  v_step   interval;
  v_moves  int;
  v_status int;
  v_total  int;
  t        int;   -- transfers written
  c        int;   -- status changes written
  k        int;   -- event number
  v_ids    text[] := array['NFC', 'NFC', 'NFC', 'QR', 'Search'];
begin
  -- 2. Staff accounts (no password) and their profiles.
  for s in select * from jsonb_array_elements(v_staff) loop
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                            confirmation_token, recovery_token, email_change, email_change_token_new)
    values ('00000000-0000-0000-0000-000000000000', (s->>'id')::uuid, 'authenticated', 'authenticated',
            s->>'email', '', now(), '{"provider":"email","providers":["email"]}', '{}', now(), now(),
            '', '', '', '')
    on conflict do nothing;

    select id into v_id from auth.users where email = s->>'email';

    insert into auth.identities (provider_id, user_id, identity_data, provider, created_at, updated_at)
    values (v_id::text, v_id, jsonb_build_object('sub', v_id::text, 'email', s->>'email'), 'email', now(), now())
    on conflict do nothing;

    insert into public.profiles (id, full_name, role, home_location, shift_label)
    values (v_id, s->>'name', (s->>'role')::public.user_role, s->>'home', s->>'shift')
    on conflict (id) do nothing;

    if s->>'role' = 'nurse'  then v_nurses := v_nurses || v_id; end if;
    if s->>'role' = 'doctor' then v_docs   := v_docs   || v_id; end if;
  end loop;

  -- 3. Patients. path = every department the patient was in, admission first,
  -- current last. statuses = status changes, 'admitted' first, current last.
  for p in
    select (row_number() over ())::int as n, x.*
    from (values
      -- First 12: design/handoff/sample-data.json (Jan Kowalczyk = the design's "Jan today").
      ('HPT-7K3M9QX2', 'Jan',        'Kowalczyk',     54, 'Pneumonia',                  interval '2 hours 34 minutes', array['ER','RAD','INT','LAB'],  array['admitted','in_treatment']),
      ('HPT-4QW8N2KD', 'Maria',      'Zielińska',     67, 'COPD exacerbation',          interval '1 hour 10 minutes',  array['ER'],                    array['admitted']),
      ('HPT-9RT2KM5C', 'Adam',       'Wójcik',        41, 'Suspected kidney stones',    interval '3 hours',            array['ER','RAD'],              array['admitted']),
      ('HPT-3HV6PQ8N', 'Krystyna',   'Mazur',         72, 'Heart failure',              interval '4 days',             array['ER','INT'],              array['admitted','in_treatment','ready_for_discharge']),
      ('HPT-6XK4WB2J', 'Zofia',      'Kamińska',      63, 'Atrial fibrillation',        interval '2 days',             array['ER','CAR'],              array['admitted','in_treatment']),
      ('HPT-2DF7YQ9M', 'Tomasz',     'Wiśniewski',    58, 'Chest pain observation',     interval '3 days',             array['ER','LAB','CAR'],        array['admitted','in_treatment','ready_for_discharge']),
      ('HPT-8NC3ZT6R', 'Piotr',      'Lewandowski',   35, 'Radius fracture',            interval '1 day 2 hours',      array['ER','RAD','OR','ORT'],   array['admitted','in_treatment']),
      ('HPT-5JW9KD4P', 'Helena',     'Dąbrowska',     81, 'Dehydration',                interval '6 hours',            array['ADM','INT'],             array['admitted']),
      ('HPT-1QH8VX3B', 'Michał',     'Szymański',     47, 'Head injury observation',    interval '20 hours',           array['ER','RAD','ICU'],        array['admitted','in_treatment']),
      ('HPT-7PB2MN8S', 'Agnieszka',  'Jankowska',     29, 'Allergic reaction',          interval '50 minutes',         array['ER'],                    array['admitted','in_treatment']),
      ('HPT-4KR6TC1H', 'Stanisław',  'Wojciechowski', 76, 'Diabetes decompensation',    interval '2 days 5 hours',     array['ER','LAB','INT'],        array['admitted','in_treatment']),
      ('HPT-9VG3HJ7N', 'Barbara',    'Kwiatkowska',   69, 'Stroke observation',         interval '5 hours',            array['ER','RAD','NEU'],        array['admitted']),
      -- 18 more fictional patients.
      ('HPT-3MZ8RW5A', 'Krzysztof',  'Nowicki',       52, 'Appendicitis',               interval '1 day 4 hours',      array['ER','RAD','OR','SUR'],   array['admitted','in_treatment']),
      ('HPT-6TQ2HN9E', 'Ewelina',    'Pawlak',        38, 'Pneumonia',                  interval '9 hours',            array['ADM','INT'],             array['admitted']),
      ('HPT-8BX5KF2W', 'Andrzej',    'Michalski',     61, 'Hip replacement recovery',   interval '6 days',             array['ADM','OR','ORT','REH'],  array['admitted','in_treatment']),
      ('HPT-2WN7DM4G', 'Joanna',     'Król',          44, 'Gallbladder inflammation',   interval '3 days 3 hours',     array['ER','RAD','SUR'],        array['admitted','in_treatment','ready_for_discharge']),
      ('HPT-5CR9TV3K', 'Marian',     'Wieczorek',     83, 'Hip fracture',               interval '7 hours',            array['ER','RAD','ORT'],        array['admitted']),
      ('HPT-9HF4QZ6M', 'Natalia',    'Jabłońska',     26, 'Migraine observation',       interval '1 day',              array['ER','NEU'],              array['admitted','in_treatment']),
      ('HPT-4AT8YC2P', 'Grzegorz',   'Majewski',      57, 'Myocardial infarction',      interval '1 day 6 hours',      array['ER','CAR','ICU'],        array['admitted','in_treatment']),
      ('HPT-7DV3NW8Q', 'Alicja',     'Olszewska',     71, 'Pneumonia',                  interval '3 days 8 hours',     array['ER','INT'],              array['admitted','in_treatment']),
      ('HPT-1KS6GR4T', 'Robert',     'Stępień',       49, 'Lower back pain',            interval '2 hours',            array['ADM','RAD'],             array['admitted']),
      ('HPT-6MW2PB7V', 'Danuta',     'Malinowska',    78, 'Heart failure',              interval '4 days 2 hours',     array['ER','CAR'],              array['admitted','in_treatment']),
      ('HPT-3YE9JH5X', 'Paweł',      'Górski',        33, 'Knee ligament injury',       interval '2 days',             array['ER','RAD','ORT'],        array['admitted','in_treatment','ready_for_discharge']),
      ('HPT-8QK4TS1Y', 'Irena',      'Witkowska',     66, 'Post-operative observation', interval '2 days 1 hour',      array['ADM','OR','SUR'],        array['admitted','in_treatment']),
      ('HPT-2PG7XA9Z', 'Łukasz',     'Walczak',       40, 'Blood test monitoring',      interval '1 hour 30 minutes',  array['ADM','LAB'],             array['admitted']),
      ('HPT-5NB3RE8C', 'Teresa',     'Sikora',        74, 'Stroke rehabilitation',      interval '8 days',             array['ER','NEU','REH'],        array['admitted','in_treatment']),
      ('HPT-9ZJ6CW2D', 'Kamil',      'Baran',         22, 'Concussion observation',     interval '40 minutes',         array['ER'],                    array['admitted']),
      ('HPT-4GM8KX5F', 'Elżbieta',   'Rutkowska',     85, 'Sepsis',                     interval '2 days 4 hours',     array['ER','INT','ICU'],        array['admitted','in_treatment']),
      ('HPT-7RA2VD6H', 'Wojciech',   'Michalak',      59, 'Diabetic foot ulcer',        interval '10 hours',           array['ADM','SUR'],             array['admitted']),
      ('HPT-1VC5HT9J', 'Magdalena',  'Szewczyk',      31, 'Abdominal pain',             interval '25 minutes',         array['ADM'],                   array['admitted'])
    ) as x(code, first_name, last_name, age, condition, ago, path, statuses)
  loop
    v_moves  := cardinality(p.path) - 1;
    v_status := cardinality(p.statuses) - 1;
    v_total  := v_moves + v_status;
    v_at     := now() - p.ago;

    insert into public.patients (patient_code, first_name, last_name, age, condition, admission_date,
                                 current_location, status, last_updated, location_updated_at, version)
    values (p.code, p.first_name, p.last_name, p.age, p.condition, v_at,
            p.path[cardinality(p.path)], p.statuses[cardinality(p.statuses)]::public.patient_status,
            v_at, v_at, 1 + v_total)
    on conflict (patient_code) do nothing
    returning id into v_pid;

    continue when v_pid is null;   -- already seeded: keep its history as it is

    -- Admission: from_location null, status null -> admitted.
    insert into public.location_history (patient_id, from_location, to_location, created_at, updated_by)
    values (v_pid, null, p.path[1], v_at, v_nurses[1 + p.n % 2]);
    insert into public.status_history (patient_id, from_status, to_status, created_at, changed_by)
    values (v_pid, null, 'admitted', v_at, v_docs[1 + p.n % 2]);

    -- Later events spread evenly between admission and now, transfers and status
    -- changes alternating, so the timeline reads like a real stay.
    v_step := p.ago / (v_total + 1);
    t := 0; c := 0;
    for k in 1 .. v_total loop
      v_at := now() - p.ago + v_step * k;
      if t < v_moves and (c >= v_status or k % 2 = 1) then
        t := t + 1;
        insert into public.location_history (patient_id, from_location, to_location, created_at, updated_by, identified_by)
        values (v_pid, p.path[t], p.path[t + 1], v_at, v_nurses[1 + (p.n + k) % 2], v_ids[1 + (p.n + k) % 5]);
        update public.patients set location_updated_at = v_at, last_updated = v_at where id = v_pid;
      else
        c := c + 1;
        insert into public.status_history (patient_id, from_status, to_status, created_at, changed_by)
        values (v_pid, p.statuses[c]::public.patient_status, p.statuses[c + 1]::public.patient_status,
                v_at, v_docs[1 + (p.n + k) % 2]);
        update public.patients set last_updated = v_at where id = v_pid;
      end if;
    end loop;
  end loop;
end
$seed$;
