-- Change 2A of #69, step 2: new rows reference copies, never uploads.
-- Deploy only after the Edge Functions that copy uploads. After the first
-- destructive cleanup run this boundary is permanent: accepting uploads again,
-- even in a rollback, would let a late destroy reach a referenced image.
-- Rows written before stay valid, and replays of them still succeed.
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

  -- Uploads are shared by content and may be destroyed as soon as no row
  -- references them, so no new row may reference one, nor hold a URL that may
  -- name one.
  if exists (
    select 1
    from jsonb_to_recordset(p_assets) as asset(url text)
    where public.managed_image_public_id(asset.url) like 'content\_submissions/%'
      or public.is_ambiguous_managed_image_url(asset.url)
  ) then
    raise exception 'asset_upload_not_copied' using errcode = '22023';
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

notify pgrst, 'reload schema';
