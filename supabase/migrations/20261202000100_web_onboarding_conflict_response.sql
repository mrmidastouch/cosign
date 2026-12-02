-- A stale draft is a business conflict, not a transient serialization failure.
-- Keep the existing RPCs for native clients and translate the named conflict
-- only at the web boundary; the delegated functions retain ownership and replay checks.
create function public.complete_creator_onboarding_web(
  p_profile_id uuid, p_expected_revision bigint, p_request_id uuid
) returns uuid language plpgsql security invoker set search_path = '' as $$
begin
  return public.complete_creator_onboarding(p_profile_id, p_expected_revision, p_request_id);
exception when serialization_failure then
  if sqlerrm = 'onboarding_draft_changed' then
    raise exception 'onboarding_draft_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

create function public.complete_brand_onboarding_web(
  p_profile_id uuid, p_expected_revision bigint, p_request_id uuid
) returns uuid language plpgsql security invoker set search_path = '' as $$
begin
  return public.complete_brand_onboarding(p_profile_id, p_expected_revision, p_request_id);
exception when serialization_failure then
  if sqlerrm = 'onboarding_draft_changed' then
    raise exception 'onboarding_draft_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

revoke all on function public.complete_creator_onboarding_web(uuid,bigint,uuid) from public, anon;
revoke all on function public.complete_brand_onboarding_web(uuid,bigint,uuid) from public, anon;
grant execute on function public.complete_creator_onboarding_web(uuid,bigint,uuid) to authenticated;
grant execute on function public.complete_brand_onboarding_web(uuid,bigint,uuid) to authenticated;
