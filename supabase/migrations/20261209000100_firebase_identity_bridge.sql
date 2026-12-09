-- AV-06.34: UUID-preserving Firebase-to-Supabase identity bridge.
-- Preserves public.profiles.id (UUID) and all 20 downstream UUID foreign keys.
-- Gate D (additive schema), Gate E (RLS/helpers), Gate G (profiles_id_fkey).
-- DO NOT EXECUTE ON PRODUCTION WITHOUT EXPLICIT GATE APPROVAL.

-- ---------------------------------------------------------------------------
-- 1. Additive identity mapping on public.profiles (Gate D)
-- ---------------------------------------------------------------------------
alter table public.profiles
  add column if not exists firebase_uid text;

create unique index if not exists profiles_firebase_uid_unique_idx
  on public.profiles (firebase_uid)
  where firebase_uid is not null;

-- Allow Firebase-only profiles (which do not have a row in auth.users) to
-- generate their internal UUID primary key. (Gate G)
alter table public.profiles
  drop constraint if exists profiles_id_fkey;

alter table public.profiles
  alter column id set default gen_random_uuid();

-- ---------------------------------------------------------------------------
-- 2. Secure profile resolver: JWT sub -> internal profiles.id UUID (Gate D/E)
-- ---------------------------------------------------------------------------
create or replace function public.current_profile_id()
returns uuid
language plpgsql
stable
security definer
set search_path = public, auth
as $$
declare
  v_sub text;
  v_profile_id uuid;
begin
  v_sub := nullif(auth.jwt() ->> 'sub', '');
  if v_sub is null then
    return null;
  end if;

  -- Primary lookup: Firebase Third-Party Auth UID
  select p.id
    into v_profile_id
    from public.profiles p
   where p.firebase_uid = v_sub
   limit 1;

  if v_profile_id is not null then
    return v_profile_id;
  end if;

  -- Legacy fallback: Supabase Auth UUID (preserves existing Supabase users)
  if v_sub ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select p.id
      into v_profile_id
      from public.profiles p
     where p.id = v_sub::uuid
     limit 1;
    return v_profile_id;
  end if;

  return null;
end;
$$;

revoke all on function public.current_profile_id() from public;
grant execute on function public.current_profile_id() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Update column defaults & private RLS helpers (Gate E)
-- ---------------------------------------------------------------------------
alter table public.safe_zones
  alter column created_by set default public.current_profile_id();

alter table public.webrtc_signals
  alter column from_user_id set default public.current_profile_id();

create or replace function private.is_family_member(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members m
    join public.families f on f.id = m.family_id
    where m.family_id = p_family_id
      and m.user_id = public.current_profile_id()
      and m.status = 'active'
      and f.deleted_at is null
  );
$$;

create or replace function private.is_family_parent(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members m
    join public.families f on f.id = m.family_id
    where m.family_id = p_family_id
      and m.user_id = public.current_profile_id()
      and m.role = 'parent'
      and m.status = 'active'
      and f.deleted_at is null
  );
$$;

create or replace function private.shares_active_family(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members mine
    join public.family_members theirs on theirs.family_id = mine.family_id
    join public.families f on f.id = mine.family_id
    where mine.user_id = public.current_profile_id()
      and theirs.user_id = p_user_id
      and mine.status = 'active'
      and theirs.status = 'active'
      and f.deleted_at is null
  );
$$;

-- ---------------------------------------------------------------------------
-- 4. Update RLS policies to use public.current_profile_id() (Gate E)
-- ---------------------------------------------------------------------------
drop policy if exists profiles_select_self_or_family on public.profiles;
create policy profiles_select_self_or_family
  on public.profiles
  for select
  to authenticated
  using (id = public.current_profile_id() or private.shares_active_family(id));

drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self
  on public.profiles
  for update
  to authenticated
  using (id = public.current_profile_id())
  with check (id = public.current_profile_id());

drop policy if exists families_update_owner on public.families;
create policy families_update_owner
  on public.families
  for update
  to authenticated
  using (owner_id = public.current_profile_id() and deleted_at is null)
  with check (owner_id = public.current_profile_id());

drop policy if exists devices_select_parent_or_child on public.devices;
create policy devices_select_parent_or_child
  on public.devices
  for select
  to authenticated
  using (private.is_family_parent(family_id) or child_user_id = public.current_profile_id());

drop policy if exists pairing_requests_select_participants on public.pairing_requests;
create policy pairing_requests_select_participants
  on public.pairing_requests
  for select
  to authenticated
  using (
    child_user_id = public.current_profile_id()
    or parent_user_id = public.current_profile_id()
    or private.is_family_parent(family_id)
  );

drop policy if exists device_policies_select_parent_or_child on public.device_policies;
create policy device_policies_select_parent_or_child
  on public.device_policies
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists device_commands_select_parent_or_child on public.device_commands;
create policy device_commands_select_parent_or_child
  on public.device_commands
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists usage_daily_select_parent_or_child on public.usage_daily;
create policy usage_daily_select_parent_or_child
  on public.usage_daily
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists location_events_select_parent_or_child on public.location_events;
create policy location_events_select_parent_or_child
  on public.location_events
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists device_apps_select_parent_or_child on public.device_apps;
create policy device_apps_select_parent_or_child
  on public.device_apps
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists safety_alerts_select_parent_or_child on public.safety_alerts;
create policy safety_alerts_select_parent_or_child
  on public.safety_alerts
  for select
  to authenticated
  using (private.is_family_parent(family_id) or exists (
    select 1 from public.devices d
    where d.id = device_id and d.child_user_id = public.current_profile_id()
  ));

drop policy if exists remote_sessions_select_participants on public.remote_sessions;
create policy remote_sessions_select_participants
  on public.remote_sessions
  for select
  to authenticated
  using (
    parent_user_id = public.current_profile_id()
    or child_user_id = public.current_profile_id()
  );

drop policy if exists webrtc_signals_select_participant on public.webrtc_signals;
create policy webrtc_signals_select_participant
  on public.webrtc_signals
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.remote_sessions s
      where s.id = session_id
        and s.status in ('accepted', 'active')
        and (
          s.parent_user_id = public.current_profile_id()
          or s.child_user_id = public.current_profile_id()
        )
    )
  );

drop policy if exists webrtc_signals_insert_participant on public.webrtc_signals;
create policy webrtc_signals_insert_participant
  on public.webrtc_signals
  for insert
  to authenticated
  with check (
    from_user_id = public.current_profile_id()
    and exists (
      select 1
      from public.remote_sessions s
      where s.id = session_id
        and s.status in ('accepted', 'active')
        and (
          s.parent_user_id = public.current_profile_id()
          or s.child_user_id = public.current_profile_id()
        )
    )
  );

drop policy if exists device_remote_consents_select_participants on public.device_remote_consents;
create policy device_remote_consents_select_participants
  on public.device_remote_consents
  for select
  to authenticated
  using (
    public.current_profile_id() = child_user_id
    or private.is_family_parent(family_id)
  );

-- ---------------------------------------------------------------------------
-- 5. Update Realtime topic authorization helper (Gate E)
-- ---------------------------------------------------------------------------
create or replace function private.realtime_topic_allowed(p_topic text)
returns boolean
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_kind text;
  v_id text;
  v_uuid uuid;
  v_profile_id uuid;
begin
  if p_topic is null or p_topic = '' then
    return false;
  end if;
  v_kind := split_part(p_topic, ':', 1);
  v_id := split_part(p_topic, ':', 2);
  if v_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  v_uuid := v_id::uuid;
  v_profile_id := public.current_profile_id();
  if v_profile_id is null then
    return false;
  end if;

  if v_kind in ('safety-alerts', 'remote-session-family') then
    return private.is_family_member(v_uuid);
  end if;

  if v_kind in ('remote-session', 'webrtc-signals') then
    return exists (
      select 1
      from public.remote_sessions s
      where s.id = v_uuid
        and (s.child_user_id = v_profile_id or private.is_family_parent(s.family_id))
    );
  end if;

  return false;
end;
$$;

revoke all on function private.realtime_topic_allowed(text)
  from public, anon, authenticated;
grant execute on function private.realtime_topic_allowed(text) to authenticated;

-- ---------------------------------------------------------------------------
-- Data-Preserving Rollback Notes (DO NOT DELETE FIREBASE-ONLY PROFILES)
-- ---------------------------------------------------------------------------
-- 1. Never delete Firebase-only public.profiles rows to restore profiles_id_fkey;
--    deleting profiles cascades to families, devices, pairing_requests,
--    audit_logs, and device_remote_consents.
-- 2. Never re-add profiles_id_fkey while Firebase-only profiles exist without
--    matching auth.users rows.
-- 3. To roll back safely without data loss: revert client/Edge Function code
--    and restore auth.uid() policies/helpers ONLY if no Firebase-only users
--    need access, while keeping profiles.firebase_uid intact (forward-only
--    schema addition).

