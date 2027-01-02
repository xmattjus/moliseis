-- Publishes a submission only with the photos that the administrator reviewed.
-- A photo change whose reply was lost can commit after the editor read the list,
-- and photos do not change modified_at, so only a check under the parent lock
-- can see it. Deploy before the admin-content-submissions version that calls it.
-- The version deployed before keeps using promote_content_submission.
create function public.promote_reviewed_content_submission(
  p_submission_id bigint,
  p_target text,
  p_handled_by uuid,
  -- Without a list there is no check: apps released before do not send it.
  p_asset_ids bigint[] default null
)
returns table (outcome text, target_type text, entity_id bigint)
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  if p_asset_ids is not null then
    -- Every photo change takes the same lock. A handled submission is left to
    -- the established function, so that a replay keeps its answer.
    perform 1
    from public.content_submissions as parent
    where parent.id = p_submission_id and parent.status = 'pending'
    for update;
    if found and array(
      select asset.id
      from public.submissions_assets as asset
      where asset.content_submission_id = p_submission_id
      order by asset.id
    ) is distinct from array(
      select distinct reviewed.id
      from unnest(p_asset_ids) as reviewed(id)
      order by reviewed.id
    ) then
      return query select 'assets_changed'::text, null::text, null::bigint;
      return;
    end if;
  end if;

  return query select promoted.outcome, promoted.target_type, promoted.entity_id
  from public.promote_content_submission(
    p_submission_id, p_target, p_handled_by
  ) as promoted;
end;
$function$;
revoke all on function public.promote_reviewed_content_submission(bigint, text, uuid, bigint[]) from public, anon, authenticated;
grant execute on function public.promote_reviewed_content_submission(bigint, text, uuid, bigint[]) to service_role;

notify pgrst, 'reload schema';
