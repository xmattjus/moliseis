-- Change 2A of #69, step 1: sanitized copies of uploaded images.
-- Still accepts references to uploads (content_submissions/<sha256>), because
-- the Edge Functions that copy them are deployed after this migration. The
-- next migration refuses them.

-- Canonical identity of an app upload or of its server-owned copy, whatever
-- the cloud name, version, transformations or extension, and with or without an
-- explicit port, which the Admin validator accepted before. Null for any other
-- URL. Transformation segments always contain an underscore, signatures are
-- s--...--; any other segment is a folder, so another image.
create function public.managed_image_public_id(p_url text)
returns text
language sql
immutable
parallel safe
as $function$
  select lower(substring(
    p_url from '(?i)^https://res\.cloudinary\.com(?::[0-9]*)?/[^/?#]+/image/upload/(?:(?:s--[^/?#]+--|[^/?#]*_[^/?#]*)/)*(?:v[0-9]+/)?(content_submissions/[0-9a-f]{64}|submissions/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?:\.[a-z0-9]+)?(?:[?#].*)?$'
  ));
$function$;
revoke all on function public.managed_image_public_id(text) from public, anon, authenticated;
grant execute on function public.managed_image_public_id(text) to service_role;

-- The URL seems to name an upload or a copy, but in a form that
-- managed_image_public_id does not recognize, so nobody can tell which image it
-- needs. Before copies the Admin validator checked only the parsed hostname and
-- stored the raw text: escapes, dot segments, backslashes, credentials or
-- another delivery type all passed. This is not a URL parser: it looks for the
-- name in the unescaped text, and callers refuse instead of guessing.
create function public.is_ambiguous_managed_image_url(p_url text)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $function$
  select public.managed_image_public_id(p_url) is null
    and exists (
      select 1
      from (
        select string_agg(
          coalesce(
            chr(nullif(get_byte(decode(piece.part[1], 'hex'), 0), 0)),
            piece.part[2]
          ),
          '' order by piece.position
        ) as url
        from regexp_matches(
          regexp_replace(p_url, '[[:space:][:cntrl:]]', '', 'g'),
          '%([0-9a-f]{2})|(.)', 'gi'
        ) with ordinality as piece(part, position)
      ) as unescaped
      -- The URL names cloudinary.com, anywhere and however escaped, or its own
      -- host can be Cloudinary's: it mentions the name, or it has characters
      -- other than ASCII, which can stand for it. The word elsewhere, such as
      -- in the folder of another site, names no Cloudinary image.
      where (
          unescaped.url ~* 'cloudinary(?:\.|%(?:25)*2e)com'
          or unescaped.url ~* '^[^:]*:[/\\]*[^/\\?#]*(?:cloudinary|[^!-~])'
        )
        and unescaped.url ~* 'submissions(?:[/\\]|%(?:25)*(?:2f|5c)).*([0-9a-f]{64}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})'
    );
$function$;
revoke all on function public.is_ambiguous_managed_image_url(text) from public, anon, authenticated;
grant execute on function public.is_ambiguous_managed_image_url(text) to service_role;

create index submissions_assets_managed_image_idx
  on public.submissions_assets (public.managed_image_public_id(url));
create index media_managed_image_idx
  on public.media (public.managed_image_public_id(url));

-- The upload receipt an Admin staged association was made from. The row's url
-- is the copy, so replay needs the receipt.
alter table public.submissions_assets add column source_receipt jsonb;

create or replace function public.add_submission_assets(
  p_submission_id bigint,
  p_assets jsonb
)
returns table (
  outcome text,
  id bigint,
  url text,
  width integer,
  height integer
)
language plpgsql
security invoker
as $function$
declare
  existing_count integer;
  requested_count integer;
  submission_status public.submission_status;
begin
  select status
  into submission_status
  from public.content_submissions
  where content_submissions.id = p_submission_id
  for update;

  if not found then
    return query select 'not_found'::text, null::bigint, null::text, null::integer, null::integer;
    return;
  end if;

  if submission_status <> 'pending' then
    return query select 'not_pending'::text, null::bigint, null::text, null::integer, null::integer;
    return;
  end if;

  if jsonb_typeof(p_assets) <> 'array' then
    raise exception 'p_assets must be a JSON array' using errcode = '22023';
  end if;

  requested_count := jsonb_array_length(p_assets);
  select count(*)
  into existing_count
  from public.submissions_assets
  where content_submission_id = p_submission_id;

  if existing_count + requested_count > 5 then
    return query select 'limit_reached'::text, null::bigint, null::text, null::integer, null::integer;
    return;
  end if;

  -- Last step before the insert, under the parent lock: a copy gets its first
  -- reference within one hour of its creation or never, so the cleanup can
  -- destroy an older unreferenced copy without coordination.
  if exists (
    select 1
    from jsonb_to_recordset(p_assets) as asset(
      url text,
      copy_created_at timestamptz
    )
    where public.managed_image_public_id(asset.url) like 'submissions/%'
      and (
        asset.copy_created_at > clock_timestamp() - interval '1 hour'
        and asset.copy_created_at <= clock_timestamp() + interval '5 minutes'
      ) is not true
  ) then
    raise exception 'asset_copy_outside_window' using errcode = '22023';
  end if;

  return query
  with inserted as (
    insert into public.submissions_assets (
      content_submission_id,
      url,
      width,
      height,
      mime_type,
      duration_seconds,
      source_receipt
    )
    select
      p_submission_id,
      asset.url,
      asset.width,
      asset.height,
      asset.mime_type,
      asset.duration_seconds,
      asset.source_receipt
    from jsonb_to_recordset(p_assets) as asset(
      url text,
      width integer,
      height integer,
      mime_type text,
      duration_seconds integer,
      source_receipt jsonb
    )
    returning submissions_assets.id, submissions_assets.url, submissions_assets.width, submissions_assets.height
  )
  select 'created'::text, inserted.id, inserted.url, inserted.width, inserted.height
  from inserted;
end;
$function$;

-- Read-only replay of an Admin staged association: the image of one upload in
-- one submission. Rows older than source_receipt recorded the receipt itself.
-- No row means no association yet.
create function public.find_admin_submission_asset(
  p_submission_id bigint,
  p_receipt jsonb
)
returns table (outcome text, id bigint, url text, width integer, height integer)
language sql
stable
set search_path = ''
as $function$
  select
    case when matched.same_metadata then 'replayed' else 'metadata_conflict' end,
    case when matched.same_metadata then matched.id end,
    case when matched.same_metadata then matched.url end,
    case when matched.same_metadata then matched.width end,
    case when matched.same_metadata then matched.height end
  from (
    select asset.id, asset.url, asset.width, asset.height,
      (recorded.width, recorded.height, recorded.mime_type, recorded.duration_seconds)
        is not distinct from
        (receipt.width, receipt.height, receipt.mime_type, receipt.duration_seconds)
        as same_metadata
    from public.submissions_assets as asset
    cross join lateral jsonb_to_record(coalesce(
      asset.source_receipt,
      jsonb_build_object(
        'url', asset.url, 'width', asset.width, 'height', asset.height,
        'mime_type', asset.mime_type, 'duration_seconds', asset.duration_seconds
      )
    )) as recorded(
      url text, width integer, height integer, mime_type text, duration_seconds integer
    )
    cross join jsonb_to_record(p_receipt) as receipt(
      url text, width integer, height integer, mime_type text, duration_seconds integer
    )
    where asset.content_submission_id = p_submission_id
      and coalesce(public.managed_image_public_id(recorded.url), recorded.url)
        = coalesce(public.managed_image_public_id(receipt.url), receipt.url)
  ) as matched
  order by matched.same_metadata desc, matched.id
  limit 1;
$function$;
revoke all on function public.find_admin_submission_asset(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.find_admin_submission_asset(bigint, jsonb) to service_role;

-- p_asset is the copy to store, with its source_receipt. Without one, p_asset
-- is the receipt itself: the contract of the function deployed before copies.
create or replace function public.add_admin_submission_asset_once(
  p_submission_id bigint,
  p_asset jsonb
)
returns table (outcome text, id bigint, url text, width integer, height integer)
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  parent_status public.submission_status;
  source_receipt jsonb := coalesce(p_asset->'source_receipt', p_asset);
  receipt record;
begin
  if p_submission_id is null or p_asset is null
     or jsonb_typeof(p_asset) <> 'object'
     or jsonb_typeof(source_receipt) <> 'object' then
    raise exception 'Invalid Admin asset request' using errcode = '22023';
  end if;
  select * into receipt from jsonb_to_record(source_receipt) as value(
    url text, width integer, height integer, mime_type text, duration_seconds integer
  );
  if receipt.url is null or receipt.url = '' or receipt.width is null
     or receipt.width <= 0 or receipt.height is null or receipt.height <= 0
     or (
       p_asset ? 'source_receipt'
       and (public.managed_image_public_id(receipt.url) like 'content\_submissions/%')
         is not true
     ) then
    raise exception 'Invalid Admin asset receipt' using errcode = '22023';
  end if;

  select parent.status into parent_status
  from public.content_submissions as parent
  where parent.id = p_submission_id
  for update;
  if not found then
    return query select 'not_found'::text, null::bigint, null::text, null::integer, null::integer;
    return;
  end if;

  return query select existing.outcome, existing.id, existing.url, existing.width, existing.height
  from public.find_admin_submission_asset(p_submission_id, source_receipt) as existing;
  if found then
    return;
  end if;

  if parent_status <> 'pending' then
    return query select 'not_pending'::text, null::bigint, null::text, null::integer, null::integer;
    return;
  end if;

  -- Re-entering the same parent lock is safe; the established function owns
  -- insertion/capacity. Legacy/Public batch semantics are unchanged.
  return query select added.outcome, added.id, added.url, added.width, added.height
  from public.add_submission_assets(p_submission_id, jsonb_build_array(p_asset)) as added;
end;
$function$;

-- Read-only Public lookup, made before any copy. submit_content stays the
-- authority on both answers. No row means a new submission within the quota.
create function public.find_content_submission_replay(
  p_user_id uuid,
  p_client_submission_id uuid
)
returns table (outcome text, submission_id bigint)
language sql
stable
set search_path = ''
as $function$
  with committed as (
    select existing.id
    from public.content_submissions as existing
    where existing.user_id = p_user_id
      and existing.client_submission_id = p_client_submission_id
  )
  select 'replayed'::text, committed.id from committed
  union all
  select 'rate_limited'::text, null::bigint
  from public.submission_rate_limits as quota
  where quota.user_id = p_user_id
    and quota.window_started_at > transaction_timestamp() - interval '24 hours'
    and quota.submission_count >= 5
    and not exists (select 1 from committed);
$function$;
revoke all on function public.find_content_submission_replay(uuid, uuid) from public, anon, authenticated;
grant execute on function public.find_content_submission_replay(uuid, uuid) to service_role;

-- Cleanup candidates among the listed images ([{public_id, created_at}]): past
-- their grace period and referenced by no row, soft-deleted media and rejected
-- submissions included. STABLE, so the whole batch sees one snapshot. While any
-- row holds an ambiguous reference no image is provably unreferenced, so the
-- check fails and the run destroys nothing.
create function public.unreferenced_submission_images(p_images jsonb)
returns table (public_id text)
language plpgsql
stable
set search_path = ''
as $function$
begin
  if exists (
    select 1 from public.submissions_assets as asset
    where public.is_ambiguous_managed_image_url(asset.url)
  ) or exists (
    select 1 from public.media
    where public.is_ambiguous_managed_image_url(media.url)
  ) then
    raise exception 'ambiguous_image_reference' using errcode = '55000';
  end if;

  return query
  select image.public_id
  from jsonb_to_recordset(p_images) as image(public_id text, created_at timestamptz)
  where (
      (
        image.public_id ~ '^content_submissions/[0-9a-f]{64}$'
        and image.created_at < now() - interval '48 hours'
      )
      or (
        image.public_id ~ '^submissions/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        and image.created_at < now() - interval '24 hours'
      )
    )
    and not exists (
      select 1 from public.submissions_assets as asset
      where public.managed_image_public_id(asset.url) = image.public_id
    )
    and not exists (
      select 1 from public.media
      where public.managed_image_public_id(media.url) = image.public_id
    );
end;
$function$;
revoke all on function public.unreferenced_submission_images(jsonb) from public, anon, authenticated;
grant execute on function public.unreferenced_submission_images(jsonb) to service_role;

-- One row per cleanup run, checked by the operator. An unfinished run keeps
-- ended_at null. In a dry run the candidates count as undestroyed.
create table public.submission_image_cleanup_runs (
  id bigint generated always as identity primary key,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  dry_run boolean not null,
  complete boolean not null default false,
  listing_capacity integer not null,
  uploads_listed integer not null default 0,
  uploads_kept integer not null default 0,
  uploads_destroyed integer not null default 0,
  uploads_undestroyed integer not null default 0,
  copies_listed integer not null default 0,
  copies_kept integer not null default 0,
  copies_destroyed integer not null default 0,
  copies_undestroyed integer not null default 0
);
alter table public.submission_image_cleanup_runs enable row level security;
revoke all on table public.submission_image_cleanup_runs from public, anon, authenticated, service_role;
grant select, insert, update on table public.submission_image_cleanup_runs to service_role;

-- Unchanged except for the asset_not_sanitized refusal.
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

notify pgrst, 'reload schema';
