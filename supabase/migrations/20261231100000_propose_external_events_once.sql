-- Each external event is proposed once: the snapshots, hashes, watermarks, link
-- targets and ignore flag that repeated proposals needed are removed. Export the
-- dropped columns first (supabase/tools/README.md): nothing can rebuild them, so
-- a database with source records needs the receipt of that export.
-- Deploy admin-content-submissions and import-external-events right after this
-- migration: the versions deployed before it fail on the new schema.

-- Changes nothing when a row still uses what this migration removes. The locks
-- keep the answer true until the end of the transaction.
do $$
begin
  lock table public.content_submissions, public.external_event_records
    in access exclusive mode;
  if exists (
    select 1 from public.external_event_records where ignored_at is not null
  ) then
    raise exception 'an external event record is ignored' using errcode = '55000';
  end if;
  if exists (
    select 1 from public.content_submissions where target_event_id is not null
  ) then
    raise exception 'a submission has a link target' using errcode = '55000';
  end if;
  if exists (
    select 1 from public.content_submissions
    where external_event_record_id is not null
    group by external_event_record_id having count(*) > 1
  ) then
    raise exception 'an external event record has two submissions' using errcode = '55000';
  end if;
  if exists (
    select 1
    from public.content_submissions as submission
    join public.external_event_records as record
      on record.id = submission.external_event_record_id
    where submission.status = 'pending' and record.event_id is not null
  ) then
    raise exception 'a pending submission has a linked record' using errcode = '55000';
  end if;
  -- The operator leaves the SHA-256 of the saved file on a column that goes away.
  -- It must be the one of the same query on the values that are here now.
  if exists (select 1 from public.external_event_records)
    and col_description('public.external_event_records'::regclass, (
      select attnum from pg_attribute
      where attrelid = 'public.external_event_records'::regclass
        and attname = 'normalized'
    )) is distinct from (
      select 'export ' || encode(sha256(convert_to(jsonb_build_object(
        'external_event_records', (
          select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from (
            select id, normalized, normalization_version, moderation_hash,
              proposed_normalized, proposed_normalization_version, proposed_hash,
              metadata, metadata_version, ignored_at
            from public.external_event_records
          ) as r
        ),
        'content_submissions', (
          select coalesce(jsonb_agg(to_jsonb(s) order by s.id), '[]') from (
            select id, external_normalized, external_normalization_version,
              external_moderation_hash, target_event_id
            from public.content_submissions
            where num_nonnulls(external_normalized, external_normalization_version,
              external_moderation_hash, target_event_id) > 0
          ) as s
        )
      )::text, 'UTF8')), 'hex')
    )
  then
    raise exception 'no export of the values as they are now' using errcode = '55000';
  end if;
end;
$$;

drop function public.apply_external_event_submission(bigint, bigint, uuid, text[], text, text, boolean, text);
drop function public.link_content_submission_to_event(bigint, bigint, uuid, boolean, text);
drop function public.reject_external_event_submission(bigint, uuid, boolean, boolean, text);
drop function public.set_source_ignored(bigint, boolean);
drop function public.ingest_external_event(text, text, text, text, jsonb, integer, text, jsonb, integer, uuid);
drop function private.enqueue_external_event_proposal_if_needed(bigint, uuid);
drop function public.promote_content_submission(bigint, text, uuid, boolean, text);
drop trigger guard_submission_external_resolution on public.content_submissions;
drop function private.guard_submission_external_resolution();

create or replace function private.guard_submission_external_provenance()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.external_event_record_id is distinct from old.external_event_record_id then
    raise exception using errcode = '23514', message = 'external_provenance_immutable';
  end if;
  return new;
end;
$$;

-- The constraints on these columns go away with them.
alter table public.content_submissions
  drop column external_normalized,
  drop column external_normalization_version,
  drop column external_moderation_hash,
  drop column target_event_id;
alter table public.external_event_records
  drop column normalized,
  drop column normalization_version,
  drop column moderation_hash,
  drop column proposed_normalized,
  drop column proposed_normalization_version,
  drop column proposed_hash,
  drop column metadata,
  drop column metadata_version,
  drop column ignored_at;

drop index public.content_submissions_one_external_pending_idx;
create unique index content_submissions_external_event_record_idx
  on public.content_submissions (external_event_record_id);

-- The first valid observation creates the record and its submission. Later ones
-- write nothing and return the submission only while it is pending, because it
-- may still be waiting for its first image. Never locks an existing submission.
create function public.ingest_external_event(
  p_provider text,
  p_external_id text,
  p_occurrence_key text,
  p_source_url text,
  p_name text,
  p_city text,
  p_all_day boolean,
  p_start_date timestamptz,
  p_end_date timestamptz,
  p_internal_notes text,
  p_importer_user_id uuid
)
returns table (submission_id bigint, created boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  record_id bigint;
  proposal_id bigint;
begin
  -- Waits for a concurrent first observation of the same identity.
  insert into public.external_event_records (
    provider, external_id, occurrence_key, source_url
  )
  values (p_provider, p_external_id, p_occurrence_key, p_source_url)
  on conflict (provider, external_id, occurrence_key) do nothing
  returning id into record_id;

  if record_id is null then
    select submission.id into proposal_id
    from public.external_event_records as record
    join public.content_submissions as submission
      on submission.external_event_record_id = record.id
    where record.provider = p_provider
      and record.external_id = p_external_id
      and record.occurrence_key is not distinct from p_occurrence_key
      and submission.status = 'pending';
    return query select proposal_id, false;
    return;
  end if;

  -- A human submission may have no dates, so no table constraint covers this.
  if p_start_date is null then
    raise exception using errcode = '22023', message = 'start_date_required';
  end if;
  -- Only the account's existence is checked: no contact is read from Auth.
  if not exists (select 1 from auth.users where id = p_importer_user_id) then
    raise exception using errcode = '22023', message = 'external_importer_identity_invalid';
  end if;

  insert into public.content_submissions (
    user_id, name, city, all_day, start_date, end_date, internal_notes,
    external_event_record_id
  )
  values (
    p_importer_user_id, p_name, p_city, p_all_day, p_start_date, p_end_date,
    p_internal_notes, record_id
  )
  returning id into proposal_id;
  return query select proposal_id, true;
end;
$function$;
revoke all on function public.ingest_external_event(text, text, text, text, text, text, boolean, timestamptz, timestamptz, text, uuid) from public, anon, authenticated;
grant execute on function public.ingest_external_event(text, text, text, text, text, text, boolean, timestamptz, timestamptz, text, uuid) to service_role;

-- As in 20261227100000, except that an imported submission links its source
-- record here and nothing else.
create function public.promote_content_submission(
  p_submission_id bigint,
  p_target text,
  p_handled_by uuid
)
returns table (outcome text, target_type text, entity_id bigint)
language plpgsql
security definer
set search_path = ''
as $function$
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
  source_record_id bigint;
begin
  -- Programmer/API contract errors are validated before acquiring any lock.
  -- The function is deliberately not STRICT: PostgREST RPC calls with NULL
  -- arguments silently skip STRICT functions and return a null result instead
  -- of raising, so null inputs are rejected explicitly here.
  if p_target is null or p_target not in ('place', 'event') then
    raise exception 'p_target must be ''place'' or ''event'''
      using errcode = '22023';
  end if;

  if p_handled_by is null then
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
         all_day,
         external_event_record_id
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
       submission_all_day,
       source_record_id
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
    -- Stored event dates are never silently discarded on place publication, and
    -- an imported submission is always an event.
    if submission_start_date is not null
       or submission_end_date is not null
       or source_record_id is not null then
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

  -- Uploads made before stripping existed can hold personal metadata: publish
  -- only their sanitized copies. An ambiguous URL may name such an upload.
  if exists (
    select 1
    from public.submissions_assets
    where submissions_assets.content_submission_id = p_submission_id
      and (
        public.managed_image_public_id(submissions_assets.url)
          like 'content\_submissions/%'
        or public.is_ambiguous_managed_image_url(submissions_assets.url)
      )
  ) then
    return query select 'asset_not_sanitized'::text, null::text, null::bigint;
    return;
  end if;

  if submission_category = 'unknown' then
    return query select 'category_required'::text, null::text, null::bigint;
    return;
  end if;

  -- Create the target, then copy every current source asset set-wise. Source
  -- assets are kept unchanged as the immutable audit record; MIME and duration
  -- have no media destination. Unexpected failures propagate and roll back the
  -- caller's entire transaction (target, media, linkage and status).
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
  -- version. handled_at stays owned by the handle_handled_at trigger.
  update public.content_submissions
  set promoted_place_id =
        case when p_target = 'place' then new_entity_id end,
      promoted_event_id =
        case when p_target = 'event' then new_entity_id end,
      handled_by = p_handled_by,
      modified_at = now(),
      status = 'accepted'
  where content_submissions.id = p_submission_id;

  -- Locks the source record after the submission, like the image claim. One
  -- submission per record means that nothing else can have linked it.
  if source_record_id is not null then
    update public.external_event_records
    set event_id = new_entity_id,
        modified_at = greatest(clock_timestamp(), modified_at + interval '1 microsecond')
    where id = source_record_id
      and event_id is null;
    if not found then
      raise exception 'external_record_already_linked' using errcode = '55000';
    end if;
  end if;

  return query select 'created'::text, p_target, new_entity_id;
end;
$function$;
revoke all on function public.promote_content_submission(bigint, text, uuid) from public, anon, authenticated;
grant execute on function public.promote_content_submission(bigint, text, uuid) to service_role;

notify pgrst, 'reload schema';
