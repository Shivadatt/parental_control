-- FN-06.05 SQL Migration Candidate (NOT executed against Production)
--
-- Purpose:
--   Separate Child modality consent revocation from Parent session lifecycle.
--   Revoking Audio or Video consent updates `device_remote_consents` and
--   prevents new sessions of that kind, without ending an active session row
--   (so the remaining consented modality continues in combined sessions and
--   session termination/cleanup remains exclusively under Parent authority).

create or replace function public.upsert_device_consent(
  p_device_id uuid,
  p_child_user_id uuid,
  p_kind text,
  p_enabled boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_device public.devices;
  v_audio jsonb;
  v_video jsonb;
begin
  if p_kind is null or p_kind not in ('audio', 'video') then
    raise exception 'invalid_kind' using errcode = 'P0001';
  end if;
  if p_enabled is null then
    raise exception 'invalid_enabled' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_device_id::text, 0));

  select * into v_device
  from public.devices
  where id = p_device_id;

  if not found then
    raise exception 'device_not_found' using errcode = 'P0002';
  end if;
  if v_device.status <> 'active' then
    raise exception 'device_not_active' using errcode = 'P0001';
  end if;
  if v_device.child_user_id <> p_child_user_id then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  insert into public.device_remote_consents (
    family_id,
    device_id,
    child_user_id,
    kind,
    enabled,
    version,
    updated_at
  )
  values (
    v_device.family_id,
    v_device.id,
    p_child_user_id,
    p_kind,
    p_enabled,
    1,
    now()
  )
  on conflict (device_id, kind) do update
  set enabled = excluded.enabled,
      version = public.device_remote_consents.version + 1,
      updated_at = now(),
      family_id = v_device.family_id,
      child_user_id = p_child_user_id;

  -- FN-06.05: Do NOT end `remote_sessions` here when `not p_enabled`.
  -- The Child app stops the revoked modality's capture/transmission immediately,
  -- while the session row remains under Parent-only termination authority.

  select jsonb_build_object(
    'enabled', c.enabled,
    'version', c.version,
    'updated_at', c.updated_at
  )
  into v_audio
  from public.device_remote_consents c
  where c.device_id = p_device_id and c.kind = 'audio';

  select jsonb_build_object(
    'enabled', c.enabled,
    'version', c.version,
    'updated_at', c.updated_at
  )
  into v_video
  from public.device_remote_consents c
  where c.device_id = p_device_id and c.kind = 'video';

  return jsonb_build_object(
    'device_id', p_device_id,
    'audio', coalesce(v_audio, jsonb_build_object('enabled', false, 'version', 0, 'updated_at', null)),
    'video', coalesce(v_video, jsonb_build_object('enabled', false, 'version', 0, 'updated_at', null))
  );
end;
$$;

revoke all on function public.upsert_device_consent(uuid, uuid, text, boolean) from public;
revoke all on function public.upsert_device_consent(uuid, uuid, text, boolean) from anon, authenticated;
grant execute on function public.upsert_device_consent(uuid, uuid, text, boolean) to service_role;

-- Rollback:
--   Re-apply `public.upsert_device_consent` from
--   `supabase/migrations/20261203000100_package6_persistent_consent.sql` (lines 39-142)
--   to restore automatic `ended_reason = 'consent_revoked'` session termination.
