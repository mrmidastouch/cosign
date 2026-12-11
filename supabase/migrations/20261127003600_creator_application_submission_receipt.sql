-- Recover only the exact saved Creator application submission associated with
-- this actor's idempotency key. Historical submissions remain confirmable
-- after campaign publication/version or application state changes.
begin;

create function public.get_my_creator_application_submission_receipt(
  p_campaign_id uuid,
  p_expected_published_version integer,
  p_selected_connection_ids uuid[],
  p_pitch text,
  p_request_id uuid
)
returns table (application_id uuid, application_state text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_connection_ids uuid[] := coalesce(p_selected_connection_ids, '{}'::uuid[]);
  v_pitch text := nullif(pg_catalog.btrim(p_pitch), '');
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_published_version', p_expected_published_version,
    'selected_connection_ids', coalesce(p_selected_connection_ids, '{}'::uuid[]),
    'pitch', nullif(pg_catalog.btrim(p_pitch), '')
  );
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_published_version is null
      or p_expected_published_version <= 0 or p_request_id is null
      or pg_catalog.char_length(v_pitch) > 1500
      or pg_catalog.cardinality(v_connection_ids) > 10
      or exists (
        select 1 from pg_catalog.unnest(v_connection_ids) as selected(connection_id)
        where selected.connection_id is null
      )
      or (select pg_catalog.count(*) from pg_catalog.unnest(v_connection_ids))
        <> (select pg_catalog.count(distinct selected.connection_id)
          from pg_catalog.unnest(v_connection_ids) as selected(connection_id)) then
    raise exception 'invalid_application_request' using errcode = '22023';
  end if;

  return query
    select application.id, application.state::text
    from cosign_private.application_submit_requests request
    join public.campaign_applications application
      on application.id = request.application_id
      and application.creator_user_id = request.actor_user_id
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id
      and request.input = v_input
      and application.campaign_id = p_campaign_id
      and application.campaign_version = p_expected_published_version;
end;
$$;

revoke all on function public.get_my_creator_application_submission_receipt(
  uuid, integer, uuid[], text, uuid
) from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_application_submission_receipt(
  uuid, integer, uuid[], text, uuid
) to authenticated;
comment on function public.get_my_creator_application_submission_receipt(
  uuid, integer, uuid[], text, uuid
) is
  'Read-only authenticated confirmation of one exact Creator application submission. Matches the actor/request key, canonical campaign/version/ordered selected connection IDs/normalized pitch input, and saved application owner/campaign/version. Returns the current saved state after later decisions, withdrawal, or campaign version changes; absent/mismatched/foreign requests return no rows. Invalid input follows submit_campaign_application validation. No writes, notifications, or audit events.';

commit;
