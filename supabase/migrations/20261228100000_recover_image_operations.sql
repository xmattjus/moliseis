-- Change 2A of #69, step 3: recoverable imports, bounded copies and cleanup runs
-- that can be told apart. The functions deployed before this migration keep
-- working with it; those of the same release need it first.

-- One row per external event image, written by the claim, so before the upload
-- that it names: an interrupted run or a lost answer cannot lose the identity
-- of an image that is public.
--   started:    nobody knows yet whether the image exists or is referenced;
--   associated: a submission references it;
--   refused:    it is certain that no row references it, but it may still exist;
--   destroyed:  Cloudinary no longer has it.
create table public.external_event_image_uploads (
  public_id uuid primary key default gen_random_uuid(),
  content_submission_id bigint references public.content_submissions (id) on delete set null,
  state text not null default 'started'
    check (state in ('started', 'associated', 'refused', 'destroyed')),
  claimed_at timestamptz not null default now()
);
alter table public.external_event_image_uploads enable row level security;
revoke all on table public.external_event_image_uploads from public, anon, authenticated, service_role;
grant select, insert, update on table public.external_event_image_uploads to service_role;

-- Unchanged except for the public_id, returned only with a new claim.
drop function public.claim_external_event_source_asset(bigint);
create function public.claim_external_event_source_asset(p_submission_id bigint)
returns table (outcome text, public_id uuid)
language plpgsql security invoker set search_path = '' as $$
declare
  submission public.content_submissions%rowtype;
  source public.external_event_records%rowtype;
begin
  select * into submission from public.content_submissions where id=p_submission_id for update;
  if not found then return query select 'not_found'::text, null::uuid; return; end if;
  if submission.external_event_record_id is null then return query select 'not_imported'::text, null::uuid; return; end if;
  if submission.status <> 'pending' then return query select 'not_pending'::text, null::uuid; return; end if;
  select * into source from public.external_event_records where id=submission.external_event_record_id for update;
  if not found then return query select 'not_found'::text, null::uuid; return; end if;
  if source.event_id is not null then return query select 'source_already_linked'::text, null::uuid; return; end if;
  if submission.source_asset_import_claimed_at is not null then return query select 'already_claimed'::text, null::uuid; return; end if;
  if exists(select 1 from public.submissions_assets where content_submission_id=submission.id) then return query select 'assets_present'::text, null::uuid; return; end if;
  update public.content_submissions set source_asset_import_claimed_at=clock_timestamp() where id=submission.id;
  return query
    insert into public.external_event_image_uploads as upload (content_submission_id)
    values (submission.id)
    returning 'claimed'::text, upload.public_id;
end;
$$;
revoke all on function public.claim_external_event_source_asset(bigint) from public, anon, authenticated;
grant execute on function public.claim_external_event_source_asset(bigint) to service_role;

-- Import images to destroy: the refused ones at once, a started one only after
-- 24 hours, when the run that could still associate it ended long ago. Any URL
-- that holds the name is a reference, and settles a started image instead.
-- Random, so images that keep failing cannot always hide the others.
create function public.recoverable_external_event_images(p_limit integer)
returns table (public_id uuid)
language sql
volatile
set search_path = ''
as $function$
  with unsettled as (
    select upload.public_id, upload.state,
      exists (
        select 1 from public.submissions_assets as asset
        where strpos(lower(asset.url), upload.public_id::text) > 0
      ) or exists (
        select 1 from public.media
        where strpos(lower(media.url), upload.public_id::text) > 0
      ) as referenced
    from public.external_event_image_uploads as upload
    where upload.state = 'refused'
      or (upload.state = 'started' and upload.claimed_at < now() - interval '24 hours')
  ), associated as (
    update public.external_event_image_uploads as upload
    set state = 'associated'
    from unsettled
    where upload.public_id = unsettled.public_id
      and unsettled.referenced and unsettled.state = 'started'
  )
  select unsettled.public_id
  from unsettled
  where not unsettled.referenced
  order by random()
  limit p_limit;
$function$;
revoke all on function public.recoverable_external_event_images(integer) from public, anon, authenticated;
grant execute on function public.recoverable_external_event_images(integer) to service_role;

-- Copies that a Public submission is making, or made without being created. The
-- submission quota counts only the created ones, and each failed copy can cost
-- one Admin API call of the allowance that the cleanup needs too.
create table public.submission_copy_reservations (
  id bigint generated always as identity primary key,
  user_id uuid references auth.users (id) on delete set null,
  images integer not null check (images > 0),
  reserved_at timestamptz not null default clock_timestamp()
);
alter table public.submission_copy_reservations enable row level security;
revoke all on table public.submission_copy_reservations from public, anon, authenticated, service_role;
grant select, insert, delete on table public.submission_copy_reservations to service_role;

-- Reserves before copying, so concurrent requests count too. A reservation
-- lasts one hour, unless its submission is created and deletes it.
--   25 images for a user: five full submissions, like the daily quota.
--   150 for everybody: with the 100 pages of a cleanup run, half of the 500
--   Admin API calls per hour of the free plan of Cloudinary.
create function public.reserve_submission_copies(p_user_id uuid, p_images integer)
returns table (outcome text, reservation_id bigint)
language plpgsql
set search_path = ''
as $function$
declare
  user_images bigint;
  all_images bigint;
begin
  lock table public.submission_copy_reservations in share row exclusive mode;
  delete from public.submission_copy_reservations as expired
  where expired.reserved_at <= clock_timestamp() - interval '1 hour';

  select coalesce(sum(held.images) filter (where held.user_id = p_user_id), 0),
    coalesce(sum(held.images), 0)
  into user_images, all_images
  from public.submission_copy_reservations as held;

  if user_images + p_images > 25 then
    return query select 'user_limit'::text, null::bigint;
  elsif all_images + p_images > 150 then
    return query select 'global_limit'::text, null::bigint;
  else
    return query
      insert into public.submission_copy_reservations as held (user_id, images)
      values (p_user_id, p_images)
      returning 'reserved'::text, held.id;
  end if;
end;
$function$;
revoke all on function public.reserve_submission_copies(uuid, integer) from public, anon, authenticated;
grant execute on function public.reserve_submission_copies(uuid, integer) to service_role;

-- A run of the cron and one sent by hand look the same without the mode.
alter table public.submission_image_cleanup_runs
  add column mode text not null default 'manual' check (mode in ('manual', 'scheduled')),
  add column blocked boolean not null default false;
comment on column public.submission_image_cleanup_runs.blocked is
  'A destructive run that destroyed nothing, because its sample was not a candidate of a complete scan. Not the same as complete.';
comment on column public.submission_image_cleanup_runs.listing_capacity is
  'Images that the run could list under each of the two prefixes.';

notify pgrst, 'reload schema';
