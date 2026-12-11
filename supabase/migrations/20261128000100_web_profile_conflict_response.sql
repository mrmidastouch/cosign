-- Preserve the existing mobile RPC contract while returning a non-retryable
-- application error for stale web saves. The delegated functions enforce owner
-- scope and retain their original idempotency and revision checks.
create function public.update_my_creator_profile_web(
  p_profile_id uuid, p_expected_revision bigint, p_request_id uuid,
  p_handle text, p_display_name text, p_avatar_path text, p_bio text,
  p_experience text, p_campaign_types text[], p_niches text[],
  p_creative_signature text[], p_work_example_urls text[]
) returns bigint language plpgsql security invoker set search_path = '' as $$
begin
  return public.update_my_creator_profile(
    p_profile_id, p_expected_revision, p_request_id, p_handle, p_display_name,
    p_avatar_path, p_bio, p_experience, p_campaign_types, p_niches,
    p_creative_signature, p_work_example_urls
  );
exception when serialization_failure then
  if sqlerrm = 'profile_changed' then
    raise exception 'profile_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

create function public.update_my_brand_profile_web(
  p_profile_id uuid, p_expected_revision bigint, p_request_id uuid,
  p_handle text, p_display_name text, p_avatar_path text, p_website text,
  p_years_in_business integer, p_industry text, p_about text,
  p_campaign_types text[], p_partnership_goal text
) returns bigint language plpgsql security invoker set search_path = '' as $$
begin
  return public.update_my_brand_profile(
    p_profile_id, p_expected_revision, p_request_id, p_handle, p_display_name,
    p_avatar_path, p_website, p_years_in_business, p_industry, p_about,
    p_campaign_types, p_partnership_goal
  );
exception when serialization_failure then
  if sqlerrm = 'profile_changed' then
    raise exception 'profile_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

revoke all on function public.update_my_creator_profile_web(uuid,bigint,uuid,text,text,text,text,text,text[],text[],text[],text[]) from public, anon;
revoke all on function public.update_my_brand_profile_web(uuid,bigint,uuid,text,text,text,text,integer,text,text,text[],text) from public, anon;
grant execute on function public.update_my_creator_profile_web(uuid,bigint,uuid,text,text,text,text,text,text[],text[],text[],text[]) to authenticated;
grant execute on function public.update_my_brand_profile_web(uuid,bigint,uuid,text,text,text,text,integer,text,text,text[],text) to authenticated;
