-- AV-02.79: Parent-controlled active-session lifetime.
-- Removes the fixed 120-minute hard cap in public.renew_remote_session so an
-- active session remains open as a sliding 30-minute renewable lease until
-- Parent End, Child consent withdrawal, device revocation, or >30m inactivity.

create or replace function public.renew_remote_session(
  p_session_id uuid,
  p_actor_user_id uuid
)
returns public.remote_sessions
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_session public.remote_sessions;
begin
  update public.remote_sessions
  set expires_at = now() + interval '30 minutes'
  where id = p_session_id
    and status = 'active'
    and (parent_user_id = p_actor_user_id or child_user_id = p_actor_user_id)
    and (expires_at is null or expires_at > now())
  returning * into v_session;

  if not found then
    raise exception 'session_not_open' using errcode = 'P0001';
  end if;

  return v_session;
end;
$$;

revoke all on function public.renew_remote_session(uuid, uuid) from public;
revoke all on function public.renew_remote_session(uuid, uuid) from anon, authenticated;
grant execute on function public.renew_remote_session(uuid, uuid) to service_role;
