-- Change 1 of #69, step 1: stop all new submitter contact processing.
-- Contacts already stored stay readable by the operator for the provider
-- cleanup; a later migration drops the columns and the ignored parameters.

-- No moderation result email: remove the trigger, its function, anything it
-- already queued and its Vault configuration, in one transaction.
-- notify-submission-status must already be deleted and drained (design.md,
-- Migration Plan step 1): this cannot stop an invocation already running.
drop trigger if exists "notify-submission-status" on public.content_submissions;
drop function if exists private.notify_submission_status_webhook();
delete from net.http_request_queue q
  where q.url in (
      select s.decrypted_secret from vault.decrypted_secrets s
      where s.name = 'notify_submission_status_url'
    )
    or q.url like '%/functions/v1/notify-submission-status%';
delete from vault.secrets
  where name in ('notify_submission_status_url', 'notify_submission_status_webhook_secret');

alter table public.content_submissions
  alter column user_email drop not null,
  alter column user_name drop not null;

-- Public submit: the current submit-content still sends both contacts, so
-- they stay accepted as optional, ignored parameters until the second step.
drop function public.submit_content(uuid, uuid, text, text, text, jsonb, double precision, double precision, text, timestamp with time zone, timestamp with time zone, public.content_category, text, text, jsonb, boolean);
CREATE FUNCTION public.submit_content(p_user_id uuid, p_client_submission_id uuid, p_city text, p_name text, p_description text, p_description_delta jsonb, p_latitude double precision, p_longitude double precision, p_address text, p_start_date timestamp with time zone, p_end_date timestamp with time zone, p_category content_category, p_assets jsonb, p_all_day boolean DEFAULT false, p_user_email text DEFAULT NULL::text, p_user_name text DEFAULT NULL::text)
 RETURNS TABLE(outcome text, submission_id bigint)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  transaction_now timestamptz := transaction_timestamp();
  existing_submission_id bigint;
  quota_count integer;
  quota_window_started_at timestamptz;
  next_quota_count integer;
  next_window_started_at timestamptz;
  new_submission_id bigint;
  expected_asset_count integer;
  created_asset_count integer := 0;
  asset_result record;
begin
  -- This function is deliberately not STRICT: explicit rejection prevents a
  -- NULL RPC argument from becoming a silent null result at the PostgREST
  -- boundary.
  if p_user_id is null then
    raise exception 'p_user_id must not be null' using errcode = '22023';
  end if;

  if p_client_submission_id is null then
    raise exception 'p_client_submission_id must not be null'
      using errcode = '22023';
  end if;

  if p_assets is null or jsonb_typeof(p_assets) <> 'array' then
    raise exception 'p_assets must be a JSON array' using errcode = '22023';
  end if;

  -- A committed key is a replay even when the quota window has expired or the
  -- submission has entered moderation. It never mutates quota or payload.
  select content_submissions.id
  into existing_submission_id
  from public.content_submissions
  where content_submissions.user_id = p_user_id
    and content_submissions.client_submission_id = p_client_submission_id;

  if found then
    return query select 'replayed'::text, existing_submission_id;
    return;
  end if;

  -- Create the per-user serialization row if needed, then serialize both a
  -- same-key race and quota arbitration through its row lock.
  insert into public.submission_rate_limits (
    user_id,
    submission_count,
    window_started_at
  )
  values (p_user_id, 0, transaction_now)
  on conflict (user_id) do nothing;

  select submission_rate_limits.submission_count,
         submission_rate_limits.window_started_at
  into quota_count,
       quota_window_started_at
  from public.submission_rate_limits
  where submission_rate_limits.user_id = p_user_id
  for update;

  select content_submissions.id
  into existing_submission_id
  from public.content_submissions
  where content_submissions.user_id = p_user_id
    and content_submissions.client_submission_id = p_client_submission_id;

  if found then
    return query select 'replayed'::text, existing_submission_id;
    return;
  end if;

  -- Keep the established fixed-window policy exactly: equality with the
  -- 24-hour boundary is expired and starts a new window.
  if quota_window_started_at > transaction_now - interval '24 hours' then
    if quota_count >= 5 then
      return query select 'rate_limited'::text, null::bigint;
      return;
    end if;

    next_quota_count := quota_count + 1;
    next_window_started_at := quota_window_started_at;
  else
    next_quota_count := 1;
    next_window_started_at := transaction_now;
  end if;

  insert into public.content_submissions (
    user_id,
    client_submission_id,
    city,
    name,
    description,
    description_delta,
    latitude,
    longitude,
    address,
    start_date,
    end_date,
    all_day,
    category
  )
  values (
    p_user_id,
    p_client_submission_id,
    p_city,
    p_name,
    p_description,
    p_description_delta,
    p_latitude,
    p_longitude,
    p_address,
    p_start_date,
    p_end_date,
    p_all_day,
    coalesce(p_category, 'unknown'::public.content_category)
  )
  returning content_submissions.id into new_submission_id;

  expected_asset_count := jsonb_array_length(p_assets);
  for asset_result in
    select added_assets.outcome
    from public.add_submission_assets(new_submission_id, p_assets) as added_assets
  loop
    if asset_result.outcome <> 'created' then
      raise exception 'add_submission_assets returned unexpected outcome'
        using errcode = 'P0001';
    end if;

    created_asset_count := created_asset_count + 1;
  end loop;

  if created_asset_count <> expected_asset_count then
    raise exception 'add_submission_assets returned unexpected row count'
      using errcode = 'P0001';
  end if;

  update public.submission_rate_limits
  set submission_count = next_quota_count,
      window_started_at = next_window_started_at
  where submission_rate_limits.user_id = p_user_id;

  return query select 'created'::text, new_submission_id;
end;
$function$;
revoke all on function public.submit_content(uuid, uuid, text, text, text, jsonb, double precision, double precision, text, timestamp with time zone, timestamp with time zone, public.content_category, jsonb, boolean, text, text) from public, anon, authenticated;
grant execute on function public.submit_content(uuid, uuid, text, text, text, jsonb, double precision, double precision, text, timestamp with time zone, timestamp with time zone, public.content_category, jsonb, boolean, text, text) to service_role;

-- Admin create no longer takes the operator's contacts.
drop function public.admin_create_submission(uuid, uuid, text, text, jsonb);
CREATE FUNCTION public.admin_create_submission(p_user_id uuid, p_client_submission_id uuid, p_input jsonb)
 RETURNS TABLE(outcome text, submission_id bigint)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  persisted_id bigint;
begin
  if p_user_id is null or p_client_submission_id is null
     or p_client_submission_id::text !~
       '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
     or p_input is null or jsonb_typeof(p_input) <> 'object' then
    raise exception 'Invalid Admin Create identity or input' using errcode = '22023';
  end if;

  insert into public.content_submissions (
    user_id, client_submission_id,
    category, city, name, description, description_delta,
    start_date, end_date, all_day, latitude, longitude
  ) values (
    p_user_id, p_client_submission_id,
    coalesce((p_input->>'category')::public.content_category, 'unknown'),
    p_input->>'city', p_input->>'name', p_input->>'description',
    nullif(p_input->'description_delta', 'null'::jsonb),
    (p_input->>'start_date')::timestamptz,
    (p_input->>'end_date')::timestamptz,
    coalesce((p_input->>'all_day')::boolean, false),
    (p_input->>'latitude')::double precision,
    (p_input->>'longitude')::double precision
  )
  on conflict on constraint content_submissions_user_id_client_submission_id_key
  do nothing
  returning content_submissions.id into persisted_id;

  if found then
    return query select 'created'::text, persisted_id;
    return;
  end if;

  -- A separate READ COMMITTED statement sees the winner after the unique
  -- conflict has waited for its commit. Never use a no-op DO UPDATE: replay
  -- must not fire update/moderation/timestamp triggers.
  select existing.id into persisted_id
  from public.content_submissions as existing
  where existing.user_id = p_user_id
    and existing.client_submission_id = p_client_submission_id;
  if not found then
    -- A privileged concurrent deletion is not permission to invent success.
    raise exception 'Admin Create replay target unavailable' using errcode = '40001';
  end if;
  return query select 'replayed'::text, persisted_id;
end;
$function$;
revoke all on function public.admin_create_submission(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.admin_create_submission(uuid, uuid, jsonb) to service_role;

-- External proposals carry only the technical user_id.
CREATE FUNCTION private.enqueue_external_event_proposal_if_needed(p_record_id bigint, p_user_id uuid)
 RETURNS TABLE(pending_submission_id bigint, pending_created boolean)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  source public.external_event_records%rowtype;
  pending_id bigint;
begin
  select r.* into strict source from public.external_event_records r
    where r.id = p_record_id for update;
  if source.ignored_at is not null or (source.event_id is not null and exists (
    select 1 from public.events e where e.id = source.event_id and e.deleted_at is not null
  )) then
    return query select null::bigint, false;
    return;
  end if;
  select s.id into pending_id from public.content_submissions s
    where s.external_event_record_id = source.id and s.status = 'pending';
  if found then
    return query select pending_id, false;
    return;
  end if;
  if source.proposed_hash = source.moderation_hash
    and source.proposed_normalization_version = source.normalization_version then
    return query select null::bigint, false;
    return;
  end if;
  if p_user_id is null then
    raise exception using errcode = '22023', message = 'external_importer_identity_invalid';
  end if;
  -- Mechanical typed projection only: no Unicode/Quill/time/coordinate
  -- canonicalization, hashing or merge decisions are implemented in SQL.
  insert into public.content_submissions (
    user_id, client_submission_id, status,
    name, category, description, description_delta, city, latitude, longitude,
    all_day, start_date, end_date, internal_notes,
    external_event_record_id, external_normalized,
    external_normalization_version, external_moderation_hash
  ) values (
    p_user_id, null, 'pending',
    source.normalized->>'name', (source.normalized->>'category')::public.content_category,
    source.normalized->>'description', nullif(source.normalized->'description_delta', 'null'::jsonb),
    source.normalized->>'city', (source.normalized->>'latitude')::double precision,
    (source.normalized->>'longitude')::double precision, (source.normalized->>'all_day')::boolean,
    (source.normalized->>'start_date')::timestamptz, (source.normalized->>'end_date')::timestamptz,
    source.metadata->>'internal_notes', source.id, source.normalized,
    source.normalization_version, source.moderation_hash
  ) returning id into pending_id;
  return query select pending_id, true;
end;
$function$;
revoke all on function private.enqueue_external_event_proposal_if_needed(bigint, uuid) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.ingest_external_event(p_provider text, p_external_id text, p_occurrence_key text, p_source_url text, p_normalized jsonb, p_normalization_version integer, p_moderation_hash text, p_metadata jsonb, p_metadata_version integer, p_importer_user_id uuid)
 RETURNS TABLE(outcome text, record_id bigint, event_id bigint, pending_submission_id bigint, pending_created boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  source public.external_event_records%rowtype;
  contributor record;
  proposal record;
  start_instant timestamptz;
  end_instant timestamptz;
begin
  -- Readiness is validated before persistence, not SQL canonicalization.
  if p_normalized->>'start_date' is null then
    return query select 'start_date_required'::text, null::bigint, null::bigint, null::bigint, false;
    return;
  end if;
  start_instant := (p_normalized->>'start_date')::timestamptz;
  end_instant := (p_normalized->>'end_date')::timestamptz;
  if end_instant < start_instant then
    return query select 'invalid_date_range'::text, null::bigint, null::bigint, null::bigint, false;
    return;
  end if;
  insert into public.external_event_records (
    provider, external_id, occurrence_key, source_url, normalized,
    normalization_version, moderation_hash, metadata, metadata_version
  ) values (
    p_provider, p_external_id, p_occurrence_key, p_source_url, p_normalized,
    p_normalization_version, p_moderation_hash, p_metadata, p_metadata_version
  ) on conflict (provider, external_id, occurrence_key) do nothing;
  select r.* into strict source from public.external_event_records r
    where r.provider = p_provider and r.external_id = p_external_id
      and r.occurrence_key is not distinct from p_occurrence_key for update;
  if source.normalization_version <> p_normalization_version then
    return query select 'normalization_mismatch'::text, source.id, source.event_id, null::bigint, false;
    return;
  end if;
  if row(source.source_url, source.normalized, source.normalization_version,
         source.moderation_hash, source.metadata, source.metadata_version)
     is distinct from row(p_source_url, p_normalized, p_normalization_version,
                          p_moderation_hash, p_metadata, p_metadata_version) then
    update public.external_event_records r
      set source_url = p_source_url, normalized = p_normalized,
          normalization_version = p_normalization_version, moderation_hash = p_moderation_hash,
          metadata = p_metadata, metadata_version = p_metadata_version,
          modified_at = greatest(clock_timestamp(), r.modified_at + interval '1 microsecond')
      where r.id = source.id;
  end if;
  -- Existing source workflows inherit historical technical identity. The env
  -- identity seeds only a workflow with no imported submission history.
  select s.user_id into contributor
    from public.content_submissions s where s.external_event_record_id = source.id
    order by s.handled_at desc nulls last, s.id desc limit 1;
  if not found then
    -- Only the account's existence is checked: no contact is read from Auth.
    if not exists (select 1 from auth.users u where u.id = p_importer_user_id) then
      raise exception using errcode = '22023', message = 'external_importer_identity_invalid';
    end if;
    select p_importer_user_id as user_id into contributor;
  end if;
  select * into proposal from private.enqueue_external_event_proposal_if_needed(
    source.id, contributor.user_id
  );
  return query select 'ingested'::text, source.id, source.event_id,
    proposal.pending_submission_id, proposal.pending_created;
end;
$function$;

CREATE OR REPLACE FUNCTION public.set_source_ignored(p_external_event_record_id bigint, p_ignored boolean DEFAULT false)
 RETURNS TABLE(outcome text, pending_submission_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  source public.external_event_records%rowtype;
  contributor record;
  proposal record;
begin
  if p_ignored is distinct from false then
    raise exception using errcode='22023', message='ignore_requires_reject';
  end if;
  select r.* into source from public.external_event_records r where r.id=p_external_event_record_id for update;
  if not found then return query select 'not_found'::text,null::bigint; return; end if;
  update public.external_event_records r set ignored_at=null,
    modified_at=case when r.ignored_at is not null then greatest(clock_timestamp(),r.modified_at+interval '1 microsecond') else r.modified_at end
    where r.id=source.id;
  select s.user_id into contributor from public.content_submissions s
    where s.external_event_record_id=source.id
    order by s.handled_at desc nulls last,s.id desc limit 1;
  if not found then
    raise exception using errcode='22023', message='external_importer_identity_invalid';
  end if;
  select * into proposal from private.enqueue_external_event_proposal_if_needed(source.id,
    contributor.user_id);
  return query select 'unignored'::text,proposal.pending_submission_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reject_external_event_submission(p_submission_id bigint, p_handled_by uuid, p_ignore_source boolean DEFAULT false, p_acknowledge_current_source boolean DEFAULT false, p_expected_source_hash text DEFAULT NULL::text)
 RETURNS TABLE(outcome text, pending_submission_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  submission public.content_submissions%rowtype;
  source public.external_event_records%rowtype;
  proposal record;
  previous_context text;
begin
  if p_handled_by is null or p_ignore_source is null or p_acknowledge_current_source is null then
    raise exception using errcode = '22023', message = 'invalid_external_resolution_arguments';
  end if;
  select s.* into submission from public.content_submissions s where s.id=p_submission_id for update;
  if not found then return query select 'not_found'::text, null::bigint; return; end if;
  if submission.external_event_record_id is null then return query select 'not_imported'::text, null::bigint; return; end if;
  if submission.status <> 'pending' then return query select 'not_pending'::text, null::bigint; return; end if;
  select r.* into strict source from public.external_event_records r where r.id=submission.external_event_record_id for update;
  if p_acknowledge_current_source and (
    submission.external_moderation_hash = source.moderation_hash
    or p_expected_source_hash is distinct from source.moderation_hash
  ) then return query select 'source_changed'::text, null::bigint; return; end if;
  previous_context := current_setting('app.external_resolution', true);
  perform set_config('app.external_resolution','on',true);
  update public.content_submissions set status='rejected', handled_by=p_handled_by,
    modified_at=clock_timestamp() where id=submission.id;
  perform set_config('app.external_resolution',coalesce(previous_context,''),true);
  update public.external_event_records r set
    ignored_at=case when p_ignore_source then clock_timestamp() else r.ignored_at end,
    proposed_normalized=case when p_acknowledge_current_source then source.normalized else submission.external_normalized end,
    proposed_normalization_version=case when p_acknowledge_current_source then source.normalization_version else submission.external_normalization_version end,
    proposed_hash=case when p_acknowledge_current_source then source.moderation_hash else submission.external_moderation_hash end,
    modified_at=greatest(clock_timestamp(),r.modified_at+interval '1 microsecond')
    where r.id=source.id;
  select * into proposal from private.enqueue_external_event_proposal_if_needed(source.id,
    submission.user_id);
  return query select 'rejected'::text, proposal.pending_submission_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.link_content_submission_to_event(p_submission_id bigint, p_target_event_id bigint, p_handled_by uuid, p_acknowledge_current_source boolean DEFAULT false, p_expected_source_hash text DEFAULT NULL::text)
 RETURNS TABLE(outcome text, event_id bigint, pending_submission_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  submission public.content_submissions%rowtype;
  source public.external_event_records%rowtype;
  target public.events%rowtype;
  proposal record;
  previous_context text;
begin
  if p_target_event_id is null or p_target_event_id<=0 or p_handled_by is null or p_acknowledge_current_source is null then
    raise exception using errcode='22023',message='invalid_external_resolution_arguments';
  end if;
  select s.* into submission from public.content_submissions s where s.id=p_submission_id for update;
  if not found then return query select 'not_found'::text,null::bigint,null::bigint; return; end if;
  -- Durable same-target discovery precedes pending, discriminator, source and
  -- Event checks, so a committed resolution can be retried without new writes.
  if submission.status='accepted' and submission.target_event_id is not null then
    if submission.target_event_id=p_target_event_id then
      return query select 'already_resolved'::text,p_target_event_id,null::bigint;
    else return query select 'target_conflict'::text,null::bigint,null::bigint; end if;
    return;
  end if;
  if submission.status<>'pending' then return query select 'not_pending'::text,null::bigint,null::bigint; return; end if;
  if submission.start_date is null then return query select 'not_event_submission'::text,null::bigint,null::bigint; return; end if;
  if submission.external_event_record_id is not null then
    select r.* into strict source from public.external_event_records r where r.id=submission.external_event_record_id for update;
    if source.event_id is not null and source.event_id<>p_target_event_id then
      return query select 'relink_conflict'::text,null::bigint,null::bigint; return;
    end if;
  end if;
  if p_acknowledge_current_source and (
    submission.external_event_record_id is null or submission.external_moderation_hash=source.moderation_hash
    or p_expected_source_hash is distinct from source.moderation_hash
  ) then return query select 'source_changed'::text,null::bigint,null::bigint; return; end if;
  select e.* into target from public.events e where e.id=p_target_event_id for update;
  if not found then return query select 'event_not_found'::text,null::bigint,null::bigint; return; end if;
  if target.deleted_at is not null then return query select 'event_inactive'::text,null::bigint,null::bigint; return; end if;
  if submission.external_event_record_id is not null then
    previous_context:=current_setting('app.external_resolution',true);
    perform set_config('app.external_resolution','on',true);
  end if;
  update public.content_submissions set status='accepted',target_event_id=p_target_event_id,
    handled_by=p_handled_by,modified_at=clock_timestamp() where id=submission.id;
  if submission.external_event_record_id is not null then
    perform set_config('app.external_resolution',coalesce(previous_context,''),true);
    update public.external_event_records r set event_id=p_target_event_id,
      proposed_normalized=case when p_acknowledge_current_source then source.normalized else submission.external_normalized end,
      proposed_hash=case when p_acknowledge_current_source then source.moderation_hash else submission.external_moderation_hash end,
      proposed_normalization_version=case when p_acknowledge_current_source then source.normalization_version else submission.external_normalization_version end,
      modified_at=greatest(clock_timestamp(),r.modified_at+interval '1 microsecond') where r.id=source.id;
    select * into proposal from private.enqueue_external_event_proposal_if_needed(source.id,
      submission.user_id);
    return query select 'linked'::text,p_target_event_id,proposal.pending_submission_id;
  else return query select 'linked'::text,p_target_event_id,null::bigint; end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.apply_external_event_submission(p_submission_id bigint, p_target_event_id bigint, p_handled_by uuid, p_groups_to_apply text[], p_submission_version_token text, p_event_version_token text, p_acknowledge_current_source boolean DEFAULT false, p_expected_source_hash text DEFAULT NULL::text)
 RETURNS TABLE(outcome text, event_id bigint, pending_submission_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  submission public.content_submissions%rowtype;
  source public.external_event_records%rowtype;
  target public.events%rowtype;
  proposal record;
  resolved_city_id bigint;
  previous_context text;
  submission_token timestamptz;
  event_token timestamptz;
begin
  if p_target_event_id is null or p_target_event_id<=0 or p_handled_by is null or p_acknowledge_current_source is null then
    raise exception using errcode='22023',message='invalid_external_resolution_arguments';
  end if;
  select s.* into submission from public.content_submissions s where s.id=p_submission_id for update;
  if not found then return query select 'not_found'::text,null::bigint,null::bigint; return; end if;
  if submission.status='accepted' and submission.target_event_id is not null then
    if submission.target_event_id=p_target_event_id then
      return query select 'already_resolved'::text,p_target_event_id,null::bigint;
    else return query select 'target_conflict'::text,null::bigint,null::bigint; end if;
    return;
  end if;
  if submission.status<>'pending' then return query select 'not_pending'::text,null::bigint,null::bigint; return; end if;
  if submission.external_event_record_id is null then return query select 'not_imported'::text,null::bigint,null::bigint; return; end if;
  select r.* into strict source from public.external_event_records r where r.id=submission.external_event_record_id for update;
  if source.event_id is null then return query select 'source_not_linked'::text,null::bigint,null::bigint; return; end if;
  if source.event_id<>p_target_event_id then return query select 'relink_conflict'::text,null::bigint,null::bigint; return; end if;
  if source.proposed_normalized is null then return query select 'base_required'::text,null::bigint,null::bigint; return; end if;
  if source.proposed_normalization_version<>submission.external_normalization_version or source.normalization_version<>submission.external_normalization_version then
    return query select 'normalization_mismatch'::text,null::bigint,null::bigint; return;
  end if;
  if p_acknowledge_current_source and (submission.external_moderation_hash=source.moderation_hash
    or p_expected_source_hash is distinct from source.moderation_hash) then
    return query select 'source_changed'::text,null::bigint,null::bigint; return;
  end if;
  select e.* into target from public.events e where e.id=p_target_event_id for update;
  if not found then return query select 'event_not_found'::text,null::bigint,null::bigint; return; end if;
  if target.deleted_at is not null then return query select 'event_inactive'::text,null::bigint,null::bigint; return; end if;
  begin submission_token:=p_submission_version_token::timestamptz;
  exception when invalid_datetime_format or datetime_field_overflow then
    return query select 'submission_changed'::text,null::bigint,null::bigint; return;
  end;
  if submission.modified_at is distinct from submission_token then return query select 'submission_changed'::text,null::bigint,null::bigint; return; end if;
  begin event_token:=p_event_version_token::timestamptz;
  exception when invalid_datetime_format or datetime_field_overflow then
    return query select 'event_changed'::text,null::bigint,null::bigint; return;
  end;
  if target.modified_at is distinct from event_token then return query select 'event_changed'::text,null::bigint,null::bigint; return; end if;
  -- Locked Event readiness applies even when schedule is not an applied group.
  if submission.start_date is null then return query select 'start_date_required'::text,null::bigint,null::bigint; return; end if;
  if submission.end_date<submission.start_date then return query select 'invalid_date_range'::text,null::bigint,null::bigint; return; end if;
  if p_groups_to_apply is null or array_ndims(p_groups_to_apply)>1 or exists (
    select 1 from unnest(p_groups_to_apply) g where g is null or g not in ('name','category','description','schedule','location')
  ) or cardinality(p_groups_to_apply)<>(select count(distinct g) from unnest(p_groups_to_apply) g) then
    return query select 'invalid_groups'::text,null::bigint,null::bigint; return;
  end if;
  if 'location'=any(p_groups_to_apply) then
    if submission.latitude is null or submission.longitude is null then
      return query select 'coordinates_required'::text,null::bigint,null::bigint; return;
    end if;
    if submission.latitude < -90::double precision or submission.latitude > 90::double precision
      or submission.longitude < -180::double precision or submission.longitude > 180::double precision then
      return query select 'invalid_coordinates'::text,null::bigint,null::bigint; return;
    end if;
    select c.id into resolved_city_id from public.cities c where c.name=submission.city and c.deleted_at is null for share;
    if not found then return query select 'city_not_found'::text,null::bigint,null::bigint; return; end if;
  end if;
  if cardinality(p_groups_to_apply)>0 then
    update public.events e set
      name=case when 'name'=any(p_groups_to_apply) then submission.name else e.name end,
      category=case when 'category'=any(p_groups_to_apply) then submission.category else e.category end,
      description=case when 'description'=any(p_groups_to_apply) then submission.description else e.description end,
      description_delta=case when 'description'=any(p_groups_to_apply) then submission.description_delta else e.description_delta end,
      start_date=case when 'schedule'=any(p_groups_to_apply) then submission.start_date else e.start_date end,
      end_date=case when 'schedule'=any(p_groups_to_apply) then submission.end_date else e.end_date end,
      all_day=case when 'schedule'=any(p_groups_to_apply) then submission.all_day else e.all_day end,
      city_id=case when 'location'=any(p_groups_to_apply) then resolved_city_id else e.city_id end,
      latitude=case when 'location'=any(p_groups_to_apply) then submission.latitude else e.latitude end,
      longitude=case when 'location'=any(p_groups_to_apply) then submission.longitude else e.longitude end
      where e.id=target.id;
  end if;
  previous_context:=current_setting('app.external_resolution',true);
  perform set_config('app.external_resolution','on',true);
  update public.content_submissions set status='accepted',target_event_id=p_target_event_id,
    handled_by=p_handled_by,modified_at=clock_timestamp() where id=submission.id;
  perform set_config('app.external_resolution',coalesce(previous_context,''),true);
  update public.external_event_records r set
    proposed_normalized=case when p_acknowledge_current_source then source.normalized else submission.external_normalized end,
    proposed_hash=case when p_acknowledge_current_source then source.moderation_hash else submission.external_moderation_hash end,
    proposed_normalization_version=case when p_acknowledge_current_source then source.normalization_version else submission.external_normalization_version end,
    modified_at=greatest(clock_timestamp(),r.modified_at+interval '1 microsecond') where r.id=source.id;
  select * into proposal from private.enqueue_external_event_proposal_if_needed(source.id,
    submission.user_id);
  return query select 'applied'::text,p_target_event_id,proposal.pending_submission_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.promote_content_submission(p_submission_id bigint, p_target text, p_handled_by uuid, p_acknowledge_current_source boolean DEFAULT false, p_expected_source_hash text DEFAULT NULL::text)
 RETURNS TABLE(outcome text, target_type text, entity_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  submission_status public.submission_status;
  linked_place_id bigint;
  linked_event_id bigint;
  submission_city text;
  submission_name text;
  submission_description text;
  submission_description_delta jsonb;
  submission_latitude double precision;
  submission_longitude double precision;
  submission_category public.content_category;
  submission_start_date timestamptz;
  submission_end_date timestamptz;
  submission_all_day boolean;
  resolved_city_id bigint;
  new_entity_id bigint;
  reviewed_submission public.content_submissions%rowtype;
  source_record public.external_event_records%rowtype;
  previous_context text;
  proposal record;
begin
  -- Programmer/API contract errors are validated before acquiring any lock.
  -- The function is deliberately not STRICT: PostgREST RPC calls with NULL
  -- arguments silently skip STRICT functions and return a null result instead
  -- of raising, so null inputs are rejected explicitly here.
  if p_target is null or p_target not in ('place', 'event') then
    raise exception 'p_target must be ''place'' or ''event'''
      using errcode = '22023';
  end if;

  if p_handled_by is null or p_acknowledge_current_source is null then
    raise exception 'p_handled_by must not be null'
      using errcode = '22023';
  end if;

  -- Lock the parent submission first; every readiness check and the asset
  -- snapshot below happen while this lock is held. The Milestone 0 asset
  -- RPCs take the same parent lock, so assets cannot change between this
  -- snapshot and the media copy.
  select status,
         promoted_place_id,
         promoted_event_id,
         city,
         name,
         description,
         description_delta,
         latitude,
         longitude,
         category,
         start_date,
         end_date,
         all_day
  into submission_status,
       linked_place_id,
       linked_event_id,
       submission_city,
       submission_name,
       submission_description,
       submission_description_delta,
       submission_latitude,
       submission_longitude,
       submission_category,
       submission_start_date,
       submission_end_date,
       submission_all_day
  from public.content_submissions
  where content_submissions.id = p_submission_id
  for update;

  if not found then
    return query select 'not_found'::text, null::text, null::bigint;
    return;
  end if;

  -- Idempotency discovery happens before the pending check: after a successful
  -- promotion the status is accepted, and a retry caused by a client timeout
  -- must discover the original result instead of reporting not_pending.
  if linked_place_id is not null or linked_event_id is not null then
    if linked_place_id is not null then
      return query select 'already_promoted'::text, 'place'::text, linked_place_id;
    else
      return query select 'already_promoted'::text, 'event'::text, linked_event_id;
    end if;
    return;
  end if;

  -- Without a durable promotion link only pending submissions may be promoted;
  -- accepted historical rows without links and rejected rows stay untouched.
  if submission_status <> 'pending' then
    return query select 'not_pending'::text, null::text, null::bigint;
    return;
  end if;

  -- Imported resolution follows submission -> record before Event creation.
  select s.* into reviewed_submission from public.content_submissions s where s.id=p_submission_id;
  if reviewed_submission.external_event_record_id is not null then
    select r.* into strict source_record from public.external_event_records r
      where r.id=reviewed_submission.external_event_record_id for update;
    if p_target='event' and source_record.event_id is not null then
      return query select 'source_already_linked'::text,null::text,null::bigint;
      return;
    end if;
  end if;

  if p_acknowledge_current_source and (
    reviewed_submission.external_event_record_id is null
    or reviewed_submission.external_moderation_hash = source_record.moderation_hash
    or p_expected_source_hash is distinct from source_record.moderation_hash
  ) then
    return query select 'source_changed'::text,null::text,null::bigint;
    return;
  end if;

  -- Readiness checks. All happen while the row lock is held; none mutate.
  if btrim(submission_name) = '' then
    return query select 'invalid_name'::text, null::text, null::bigint;
    return;
  end if;

  if submission_latitude is null or submission_longitude is null then
    return query select 'coordinates_required'::text, null::text, null::bigint;
    return;
  end if;

  -- PostgreSQL float comparisons treat NaN as greater than every non-NaN
  -- value, including infinity, so these predicates classify NaN, +Infinity and
  -- -Infinity as out of range. They mirror the places/events CHECK forms.
  if submission_latitude < -90::double precision
     or submission_latitude > 90::double precision
     or submission_longitude < -180::double precision
     or submission_longitude > 180::double precision then
    return query select 'invalid_coordinates'::text, null::text, null::bigint;
    return;
  end if;

  if p_target = 'place' then
    -- Stored event dates are never silently discarded on place publication.
    if submission_start_date is not null
       or submission_end_date is not null then
      return query select 'place_has_event_dates'::text, null::text, null::bigint;
      return;
    end if;
  else
    if submission_start_date is null then
      return query select 'start_date_required'::text, null::text, null::bigint;
      return;
    end if;

    -- Equal start/end is valid; only an end strictly before start is rejected.
    if submission_end_date is not null
       and submission_end_date < submission_start_date then
      return query select 'invalid_date_range'::text, null::text, null::bigint;
      return;
    end if;
  end if;

  -- Resolve the city/locality inside the same transaction: exact stored-name
  -- equality against an active row; promotion never creates or upserts cities.
  -- FOR SHARE blocks concurrent UPDATE / soft-delete / DELETE of the city row
  -- until commit, guaranteeing publication references an active city (plain
  -- RESTRICT alone cannot, because soft-delete is an UPDATE). It stays
  -- self-compatible: concurrent promotions resolving the same city do not
  -- serialize on it. FOR KEY SHARE would be insufficient -- it would not block
  -- a deleted_at update.
  select cities.id
  into resolved_city_id
  from public.cities
  where cities.name = submission_city
    and cities.deleted_at is null
  for share;

  if not found then
    return query select 'city_not_found'::text, null::text, null::bigint;
    return;
  end if;

  -- Zero source assets are valid. Reject any asset violating media constraints
  -- before creating the target; the snapshot is stable under the held lock.
  if exists (
    select 1
    from public.submissions_assets
    where submissions_assets.content_submission_id = p_submission_id
      and (
        submissions_assets.url not like 'https://%'
        or submissions_assets.width <= 0
        or submissions_assets.height <= 0
      )
  ) then
    return query select 'invalid_asset'::text, null::text, null::bigint;
    return;
  end if;

  if submission_category = 'unknown' then
    return query select 'category_required'::text, null::text, null::bigint;
    return;
  end if;

  -- Create the target, then copy every current source asset set-wise. Source
  -- assets are kept unchanged as the immutable audit record; MIME and duration
  -- have no media destination. Unexpected failures propagate and roll back the
  -- caller's entire transaction (target, media, linkage, status and any
  -- transactional notification enqueue).
  if p_target = 'place' then
    insert into public.places (
      name,
      description,
      description_delta,
      latitude,
      longitude,
      city_id,
      category
    )
    values (
      submission_name,
      submission_description,
      submission_description_delta,
      submission_latitude,
      submission_longitude,
      resolved_city_id,
      submission_category
    )
    returning places.id into new_entity_id;

    insert into public.media (url, width, height, place_id)
    select assets.url, assets.width, assets.height, new_entity_id
    from public.submissions_assets as assets
    where assets.content_submission_id = p_submission_id;
  else
    insert into public.events (
      name,
      description,
      description_delta,
      start_date,
      end_date,
      all_day,
      latitude,
      longitude,
      city_id,
      category
    )
    values (
      submission_name,
      submission_description,
      submission_description_delta,
      submission_start_date,
      submission_end_date,
      submission_all_day,
      submission_latitude,
      submission_longitude,
      resolved_city_id,
      submission_category
    )
    returning events.id into new_entity_id;

    insert into public.media (url, width, height, event_id)
    select assets.url, assets.width, assets.height, new_entity_id
    from public.submissions_assets as assets
    where assets.content_submission_id = p_submission_id;
  end if;

  -- Final mutation: the durable link, trusted service-role supplied handled_by,
  -- explicit status-resolution modified_at (content edits have a DB-owned token),
  -- and accepted status commit
  -- in one statement so the promotion-link CHECK sees one consistent row
  -- version. handled_at stays owned by the handle_handled_at trigger and the
  -- notify-submission-status trigger observes pending -> accepted; its pg_net
  -- enqueue rolls back with this transaction while its own failures are
  -- swallowed there and never roll back moderation.
  if reviewed_submission.external_event_record_id is not null then
    previous_context := current_setting('app.external_resolution',true);
    perform set_config('app.external_resolution','on',true);
  end if;
  update public.content_submissions
  set promoted_place_id =
        case when p_target = 'place' then new_entity_id end,
      promoted_event_id =
        case when p_target = 'event' then new_entity_id end,
      handled_by = p_handled_by,
      modified_at = now(),
      status = 'accepted'
  where content_submissions.id = p_submission_id;

  if reviewed_submission.external_event_record_id is not null then
    perform set_config('app.external_resolution',coalesce(previous_context,''),true);
    update public.external_event_records r set event_id=new_entity_id,
      proposed_normalized=case when p_acknowledge_current_source then source_record.normalized else reviewed_submission.external_normalized end,
      proposed_hash=case when p_acknowledge_current_source then source_record.moderation_hash else reviewed_submission.external_moderation_hash end,
      proposed_normalization_version=case when p_acknowledge_current_source then source_record.normalization_version else reviewed_submission.external_normalization_version end,
      modified_at=greatest(clock_timestamp(),r.modified_at+interval '1 microsecond')
      where r.id=source_record.id;
    select * into proposal from private.enqueue_external_event_proposal_if_needed(source_record.id,
      reviewed_submission.user_id);
  end if;

  return query select 'created'::text, p_target, new_entity_id;
end;
$function$;

drop function private.enqueue_external_event_proposal_if_needed(bigint, uuid, text, text);
drop function private.external_event_importer_identity(uuid);
