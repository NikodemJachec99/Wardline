-- 0005_admin_roles.sql — an admin changes a staff member's role (PLAN 9.3).
--
-- PLAN 9.3 sketched an Edge Function with the service role. A SECURITY
-- DEFINER RPC gives the same guarantee (the check runs on the server, the
-- client never holds the service_role key) with no extra deploy, and it is
-- tested with pgTAP like transfer_patient and set_patient_status.
--
--   PT401 no session · PT403 caller is not an admin · PT404 unknown staff
--   PT422 own role (nobody changes their own role, PLAN §2 req. 8)
--
-- Saving the same role again returns the profile unchanged (a retry after a
-- timeout is safe). A real change ends the person's sessions, so their other
-- phones have to sign in again (design: "Applies immediately and signs the
-- person out"). Their permissions change at once anyway: RLS and the RPCs
-- read the role from profiles on every call.

create function public.set_staff_role(
  p_user_id uuid,
  p_role    public.user_role
)
returns public.profiles
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_prof public.profiles;
begin
  if auth.uid() is null then
    raise exception 'UNAUTHENTICATED' using errcode = 'PT401';
  end if;
  if public.current_user_role() is distinct from 'admin' then
    raise exception 'FORBIDDEN' using errcode = 'PT403',
      hint = 'Only admins can change roles.';
  end if;
  if p_user_id is null or p_role is null then
    raise exception 'INVALID_REQUEST' using errcode = 'PT422';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'OWN_ROLE' using errcode = 'PT422',
      hint = 'Nobody can change their own role.';
  end if;

  select * into v_prof from public.profiles where id = p_user_id for update;
  if not found then
    raise exception 'UNKNOWN_STAFF' using errcode = 'PT404';
  end if;
  if v_prof.role = p_role then
    return v_prof;
  end if;

  update public.profiles set role = p_role where id = p_user_id
  returning * into v_prof;

  -- Sign the person out everywhere (refresh tokens go with the sessions).
  delete from auth.sessions where user_id = p_user_id;

  return v_prof;
end
$$;

revoke all on function public.set_staff_role(uuid, public.user_role) from public, anon;
grant execute on function public.set_staff_role(uuid, public.user_role) to authenticated;

-- Phones follow role changes live (the admin list, and a person whose role
-- changed). RLS read policy on profiles applies to Realtime as well.
alter publication supabase_realtime add table public.profiles;
