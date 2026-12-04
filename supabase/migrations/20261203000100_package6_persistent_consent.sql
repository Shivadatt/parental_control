-- Package 6: Persistent Audio/Video consent, one-click accepted sessions,
-- lease renewal, and Child stop-sharing atomic RPCs.

create table if not exists public.device_remote_consents (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete cascade,
  device_id uuid not null references public.devices(id) on delete cascade,
  child_user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('audio', 'video')),
  enabled boolean not null default false,
  version integer not null default 1 check (version >= 1),
  updated_at timestamptz not null default now(),
  constraint device_remote_consents_device_kind_key unique (device_id, kind)
);

create index if not exists device_remote_consents_family_idx
  on public.device_remote_consents (family_id, device_id);

alter table public.device_remote_consents enable row level security;

drop policy if exists device_remote_consents_select_participants
  on public.device_remote_consents;
create policy device_remote_consents_select_participants
  on public.device_remote_consents
  for select
  to authenticated
  using (
    auth.uid() = child_user_id
    or private.is_family_parent(family_id)
  );

revoke all on public.device_remote_consents from public;
revoke all on public.device_remote_consents from anon, authenticated;
grant select on public.device_remote_consents to authenticated;
grant all on public.device_remote_consents to service_role;

-- Child-only persistent consent toggle with monotonic version and immediate
-- termination of any matching open session on revocation.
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

  if not p_enabled then
    update public.remote_sessions
    set status = 'ended',
        ended_at = now(),
        ended_by = p_child_user_id,
        ended_reason = 'consent_revoked'
    where device_id = p_device_id
      and kind = p_kind
      and status in ('requested', 'accepted', 'active');
  end if;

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

-- Update request_remote_session to enforce live persistent Child consent and
-- issue an accepted session immediately (no per-session prompt fallback).
create or replace function public.request_remote_session(
  p_device_id uuid,
  p_parent_user_id uuid,
  p_kind text
)
returns public.remote_sessions
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_device public.devices;
  v_consent public.device_remote_consents;
  v_session public.remote_sessions;
begin
  if p_kind is null or p_kind not in ('audio', 'video') then
    raise exception 'invalid_kind' using errcode = 'P0001';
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
  if not private.is_parent_of_family(p_parent_user_id, v_device.family_id) then
    raise exception 'not_family_parent' using errcode = '42501';
  end if;

  update public.remote_sessions
  set status = 'expired',
      ended_at = now(),
      ended_reason = 'expired'
  where device_id = p_device_id
    and status in ('requested', 'accepted', 'active')
    and expires_at is not null
    and expires_at <= now();

  if exists (
    select 1
    from public.remote_sessions
    where device_id = p_device_id
      and status in ('requested', 'accepted', 'active')
  ) then
    raise exception 'session_in_progress' using errcode = 'P0001';
  end if;

  select * into v_consent
  from public.device_remote_consents
  where device_id = p_device_id
    and kind = p_kind;

  if not found or v_consent.enabled is not true or v_consent.version < 1 then
    raise exception 'consent_required' using errcode = 'P0001';
  end if;

  insert into public.remote_sessions (
    family_id,
    device_id,
    parent_user_id,
    child_user_id,
    kind,
    status,
    requested_at,
    accepted_at,
    expires_at,
    consent_recorded,
    session_nonce
  )
  values (
    v_device.family_id,
    v_device.id,
    p_parent_user_id,
    v_device.child_user_id,
    p_kind,
    'accepted',
    now(),
    now(),
    now() + interval '2 minutes',
    true,
    gen_random_uuid()
  )
  returning * into v_session;

  return v_session;
end;
$$;

revoke all on function public.request_remote_session(uuid, uuid, text) from public;
revoke all on function public.request_remote_session(uuid, uuid, text) from anon, authenticated;
grant execute on function public.request_remote_session(uuid, uuid, text) to service_role;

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
  set expires_at = least(
        coalesce(started_at, accepted_at, now()) + interval '120 minutes',
        now() + interval '30 minutes'
      )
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

create or replace function public.child_stop_remote_session(
  p_session_id uuid,
  p_child_user_id uuid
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
  set status = 'ended',
      ended_at = now(),
      ended_by = p_child_user_id,
      ended_reason = 'child_stopped'
  where id = p_session_id
    and child_user_id = p_child_user_id
    and status in ('requested', 'accepted', 'active')
  returning * into v_session;

  if not found then
    select * into v_session from public.remote_sessions where id = p_session_id;
    if not found then
      raise exception 'session_not_found' using errcode = 'P0002';
    end if;
    if v_session.child_user_id <> p_child_user_id then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  end if;

  return v_session;
end;
$$;

revoke all on function public.child_stop_remote_session(uuid, uuid) from public;
revoke all on function public.child_stop_remote_session(uuid, uuid) from anon, authenticated;
grant execute on function public.child_stop_remote_session(uuid, uuid) to service_role;
