-- Pin two-account rules to the same receipt as the other draft extensions.
-- An empty rule is also a saved value. New writes still require the latest
-- unpublished version, while a confirmed receipt can outlive that version.
begin;

alter table cosign_private.campaign_deliverable_save_requests
  add column required_two_account_platforms public.cosign_social_platform[];

update cosign_private.campaign_deliverable_save_requests request
  set required_two_account_platforms = version.required_two_account_platforms
from public.campaign_versions version
where version.campaign_id = request.campaign_id and version.version = request.saved_version;

create or replace function cosign_private.finish_campaign_account_requirements_save(
  p_actor uuid,
  p_request_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_saved_version integer,
  p_required_platforms text[]
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_kind public.cosign_campaign_type;
  v_ugc_required_platform text;
  v_required_platforms public.cosign_social_platform[];
  v_recorded_platforms public.cosign_social_platform[];
begin
  if p_actor is null or p_actor <> auth.uid() then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_saved_version is null or p_saved_version <= p_expected_version
      or p_required_platforms is null
      or pg_catalog.cardinality(p_required_platforms) > 5
      or exists (select 1 from pg_catalog.unnest(p_required_platforms) item(value)
        where item.value is null)
      or (select pg_catalog.count(*) from pg_catalog.unnest(p_required_platforms) item(value))
        <> (select pg_catalog.count(distinct item.value)
          from pg_catalog.unnest(p_required_platforms) item(value)) then
    raise exception 'invalid_campaign_account_requirements' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(
      item.value::public.cosign_social_platform order by item.value
    ), '{}'::public.cosign_social_platform[])
    into v_required_platforms
    from pg_catalog.unnest(p_required_platforms) item(value);

  -- The preceding draft and deliverable writers have checked current
  -- permission, the rest of the payload, and the resulting version.
  select request.required_two_account_platforms
    into v_recorded_platforms
    from cosign_private.campaign_deliverable_save_requests request
    where request.actor_user_id = p_actor
      and request.request_id = p_request_id and request.campaign_id = p_campaign_id
      and request.expected_version = p_expected_version and request.saved_version = p_saved_version;
  if not found then
    raise exception 'campaign_request_conflict' using errcode = '23505';
  end if;
  if v_recorded_platforms is not null then
    if v_recorded_platforms <> v_required_platforms then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return p_saved_version;
  end if;

  select campaign.kind into v_kind from public.campaigns campaign
    where campaign.id = p_campaign_id and campaign.latest_version = p_saved_version
      and (campaign.published_version is null or p_saved_version > campaign.published_version);
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  if v_kind = 'tiktok_shop' and not
      (v_required_platforms <@ array['tiktok_shop']::public.cosign_social_platform[]) then
    raise exception 'campaign_account_platform_invalid' using errcode = '22023';
  elsif v_kind = 'meta_ads' and not
      (v_required_platforms <@ array['instagram', 'facebook']::public.cosign_social_platform[]) then
    raise exception 'campaign_account_platform_invalid' using errcode = '22023';
  elsif v_kind = 'ugc' and pg_catalog.cardinality(v_required_platforms) > 0 then
    select nullif(pg_catalog.lower(pg_catalog.btrim(detail.required_platform)), '')
      into v_ugc_required_platform
      from public.campaign_ugc_details detail
      where detail.campaign_id = p_campaign_id and detail.version = p_saved_version;
    if v_ugc_required_platform = 'tiktok shop' then
      v_ugc_required_platform := 'tiktok_shop';
    end if;
    if v_ugc_required_platform is not null then
      if v_ugc_required_platform not in (
          'tiktok', 'tiktok_shop', 'instagram', 'facebook', 'youtube'
        ) or v_required_platforms <> array[
          v_ugc_required_platform::public.cosign_social_platform
        ] then
        raise exception 'campaign_account_platform_invalid' using errcode = '22023';
      end if;
    end if;
  end if;

  if pg_catalog.cardinality(v_required_platforms) > 0 then
    update public.campaign_versions version set required_two_account_platforms = v_required_platforms
      where version.campaign_id = p_campaign_id and version.version = p_saved_version
        and version.required_two_account_platforms = '{}';
    if not found then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      p_actor, 'campaign_multi_account_requirement_saved', 'campaign', p_campaign_id, p_request_id,
      pg_catalog.jsonb_build_object('version', p_saved_version, 'platforms', pg_catalog.to_jsonb(v_required_platforms))
    );
  end if;

  update cosign_private.campaign_deliverable_save_requests request
    set required_two_account_platforms = v_required_platforms
    where request.actor_user_id = p_actor and request.request_id = p_request_id;
  return p_saved_version;
end;
$$;

commit;
