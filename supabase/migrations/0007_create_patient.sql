-- 0007_create_patient.sql — a nurse or a doctor admits a new patient.
-- SIMULATION ONLY: fictional patients.
--
-- PLAN §2.2 extension ("Dodawanie pacjenta": Nurse yes, Doctor yes, Admin no).
-- The app then writes the patient code to a blank NFC tag or shows its QR.
-- Scanning still never writes: registering an unknown code from a scan is a
-- separate form the user submits on purpose.
--
--   PT401 no session · PT403 role is not nurse/doctor
--   PT422 missing request id, blank name/condition, age outside 0-120,
--         unknown location, bad code format, CODE_TAKEN
--
-- p_patient_code null = the server picks a free code. A code from a scanned
-- card is normalised (trim + upper case, same as PatientCode.tryParse).
-- Idempotency: the admission row in location_history carries the
-- client_request_id, so a retry with the same id returns the same patient.

create function public.create_patient(
  p_first_name    text,
  p_last_name     text,
  p_age           integer,
  p_condition     text,
  p_location      text,
  p_request_id    uuid,
  p_patient_code  text default null,
  p_identified_by text default null
)
returns public.patients
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_role     public.user_role;
  v_pat      public.patients;
  v_evt      public.location_history;
  v_code     text;
  v_alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  v_bytes    bytea;
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = 'PT401';
  end if;
  v_role := public.current_user_role();
  if v_role is null or v_role not in ('nurse', 'doctor') then
    raise exception 'FORBIDDEN' using errcode = 'PT403',
      hint = 'Only nurses and doctors can add patients.';
  end if;
  if p_request_id is null then
    raise exception 'REQUEST_ID_REQUIRED' using errcode = 'PT422';
  end if;

  -- Retry of the same intent: return the patient it created.
  select * into v_evt from public.location_history where client_request_id = p_request_id;
  if found then
    if v_evt.from_location is not null then
      raise exception 'REQUEST_ID_REUSED' using errcode = 'PT422';
    end if;
    select * into v_pat from public.patients where id = v_evt.patient_id;
    return v_pat;
  end if;

  if coalesce(trim(p_first_name), '') = '' or coalesce(trim(p_last_name), '') = '' then
    raise exception 'NAME_REQUIRED' using errcode = 'PT422';
  end if;
  if coalesce(trim(p_condition), '') = '' then
    raise exception 'CONDITION_REQUIRED' using errcode = 'PT422';
  end if;
  if p_age is null or p_age < 0 or p_age > 120 then
    raise exception 'INVALID_AGE' using errcode = 'PT422';
  end if;
  if not exists (select 1 from public.locations where id = p_location) then
    raise exception 'INVALID_LOCATION' using errcode = 'PT422';
  end if;
  if p_identified_by is not null and p_identified_by not in ('NFC', 'QR', 'Search') then
    raise exception 'INVALID_IDENTIFIED_BY' using errcode = 'PT422';
  end if;

  if p_patient_code is not null then
    v_code := upper(trim(p_patient_code));
    if v_code !~ '^HPT-[0-9A-HJKMNP-TV-Z]{8}$' then
      raise exception 'INVALID_CODE' using errcode = 'PT422';
    end if;
    if exists (select 1 from public.patients where patient_code = v_code) then
      raise exception 'CODE_TAKEN' using errcode = 'PT422';
    end if;
  else
    loop
      v_bytes := uuid_send(gen_random_uuid());
      v_code := 'HPT-';
      for i in 0 .. 7 loop
        v_code := v_code || substr(v_alphabet, 1 + get_byte(v_bytes, i) % 32, 1);
      end loop;
      exit when not exists (select 1 from public.patients where patient_code = v_code);
    end loop;
  end if;

  begin
    insert into public.patients
      (patient_code, first_name, last_name, age, condition, current_location, status)
    values
      (v_code, trim(p_first_name), trim(p_last_name), p_age, trim(p_condition), p_location, 'admitted')
    returning * into v_pat;
  exception when unique_violation then
    -- Two phones registered the same card at the same moment.
    raise exception 'CODE_TAKEN' using errcode = 'PT422';
  end;

  -- Admission, as in supabase/seed.sql: from_location null, status null -> admitted.
  insert into public.location_history
    (patient_id, from_location, to_location, updated_by, identified_by, client_request_id)
  values
    (v_pat.id, null, p_location, auth.uid(), p_identified_by, p_request_id);
  insert into public.status_history (patient_id, from_status, to_status, changed_by)
  values (v_pat.id, null, 'admitted', auth.uid());

  return v_pat;
end
$$;

revoke all on function public.create_patient(text, text, integer, text, text, uuid, text, text) from public, anon;
grant execute on function public.create_patient(text, text, integer, text, text, uuid, text, text) to authenticated;
