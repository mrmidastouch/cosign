-- Run after all earlier campaign tests in an empty disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_applicants(uuid,integer,text,text,timestamptz,uuid,integer)',
      'execute')
    or not has_function_privilege('authenticated',
      'public.list_brand_applicants(uuid,integer,text,text,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'Brand applicant queue grants are wrong';
  end if;
end;
$$;

-- Two real application rows for one campaign, each tied to a different
-- completed Creator and a different explicitly selected Shop account.
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
)
select profile.id, 'Experienced Shop creator', array['tiktok_shop'],
  array['beauty'], array['storytelling', 'editing', 'voiceover'],
  array['https://example.com/work-one']
from public.profiles profile
where profile.owner_user_id = '00000000-0000-0000-0000-000000000001'
on conflict (profile_id) do nothing;
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
)
select profile.id, 'New Shop creator', array['tiktok_shop'],
  array['home'], array['editing', 'voiceover', 'storytelling'],
  array['https://example.com/work-five']
from public.profiles profile
where profile.owner_user_id = '00000000-0000-0000-0000-000000000005'
on conflict (profile_id) do nothing;

select set_config('cosign.test.shop_campaign_updated_before', updated_at::text, false)
from public.campaigns
where id = current_setting('cosign.test.shop_id')::uuid;
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch, submitted_at
)
select '96000000-0000-0000-0000-000000000005',
  current_setting('cosign.test.shop_id')::uuid, 1,
  account.user_id, account.profile_id, 'under_review',
  'A second Creator pitch', pg_catalog.now() + interval '1 day'
from public.creator_accounts account
where account.user_id = '00000000-0000-0000-0000-000000000005';
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '96000000-0000-0000-0000-000000000005',
  '00000000-0000-0000-0000-000000000005',
  '30000000-0000-0000-0000-000000000005', 1
);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
  v_updated_before timestamptz := current_setting(
    'cosign.test.shop_campaign_updated_before'
  )::timestamptz;
  v_updated_after timestamptz;
  v_new record;
  v_first record;
begin
  select updated_at into v_updated_after from public.campaigns
    where id = v_campaign;
  select * into v_first from public.list_brand_campaign_summaries(
    current_setting('cosign.test.workspace_id')::uuid, p_limit => 1
  );
  if v_updated_after is null or v_updated_after <= v_updated_before
      or not found or v_first.campaign_id is distinct from v_campaign then
    raise exception 'new application did not surface its campaign in Brand Desk activity';
  end if;
  if (select count(*) from public.list_brand_applicants(v_campaign, 1)) <> 2
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, 'to_review')) <> 2
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, 'submitted')) <> 1
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, 'accepted')) <> 0
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 2)) <> 0 then
    raise exception 'Brand applicant version/status filters are wrong';
  end if;
  if (select count(*) from public.list_brand_applicants(
      v_campaign, 1, 'all', 'Creator One')) <> 1
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, 'all', 'new_creator')) <> 1
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, 'all', 'not a creator')) <> 0 then
    raise exception 'Brand applicant identity search is wrong';
  end if;
  select * into v_new from public.list_brand_applicants(v_campaign, 1)
    where application_id = '96000000-0000-0000-0000-000000000005';
  if not found or v_new.creator_handle <> 'new_creator'
      or v_new.creator_experience <> 'New Shop creator'
      or v_new.creator_signature is null
      or pg_catalog.jsonb_array_length(v_new.selected_accounts) <> 1
      or v_new.selected_accounts->0->>'platform' <> 'tiktok_shop'
      or v_new.selected_accounts->0->>'display_handle' <> '@shop_five'
      or v_new.selected_accounts::text like '%shop-five%'
      or v_new.selected_accounts::text like '%@insta_five%' then
    raise exception 'queue omitted profile or leaked unselected/provider account';
  end if;
  select * into v_first from public.list_brand_applicants(
    v_campaign, 1, p_limit => 1
  );
  if v_first.application_id <> v_new.application_id
      or (select count(*) from public.list_brand_applicants(
        v_campaign, 1, p_before_at => v_first.submitted_at,
        p_before_id => v_first.application_id, p_limit => 1
      )) <> 1
      or exists (select 1 from public.list_brand_applicants(
        v_campaign, 1, p_before_at => v_first.submitted_at,
        p_before_id => v_first.application_id, p_limit => 1
      ) where application_id = v_first.application_id) then
    raise exception 'Brand applicant cursor repeated or skipped row';
  end if;
  begin
    perform * from public.list_brand_applicants(v_campaign, p_limit => 51);
    raise exception 'unbounded applicant page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_applicant_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_applicants(
      v_campaign, p_before_at => pg_catalog.now()
    );
    raise exception 'half an applicant cursor accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_applicant_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_applicants(v_campaign, p_filter => 'random');
    raise exception 'unknown applicant filter accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_applicant_query' then raise; end if;
  end;
end;
$$;
reset role;

-- A Creator may lose public profile visibility later. The Brand retains the
-- application and selected deal-account evidence, but the profile fields
-- remain unavailable rather than bypassing publication privacy.
update public.profiles set published_at = null
where owner_user_id = '00000000-0000-0000-0000-000000000005';
set role authenticated;
do $$
declare v_row record;
begin
  select * into v_row from public.list_brand_applicants(
    current_setting('cosign.test.shop_id')::uuid, 1
  ) where application_id = '96000000-0000-0000-0000-000000000005';
  if not found or v_row.creator_handle is not null
      or v_row.creator_signature is not null
      or pg_catalog.jsonb_array_length(v_row.selected_accounts) <> 1 then
    raise exception 'unpublished Creator profile leaked or application vanished';
  end if;
end;
$$;
reset role;
update public.profiles set published_at = pg_catalog.now()
where owner_user_id = '00000000-0000-0000-0000-000000000005';

-- Active members may review; revoked members, Creators, and outsiders cannot.
update public.brand_memberships set revoked_at = null
where workspace_id = current_setting('cosign.test.workspace_id')::uuid
  and user_id = '00000000-0000-0000-0000-000000000003';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_applicants(
    current_setting('cosign.test.shop_id')::uuid, 1
  )) <> 2 then
    raise exception 'active Brand member could not inspect applicants';
  end if;
end;
$$;
reset role;
update public.brand_memberships set revoked_at = pg_catalog.now()
where workspace_id = current_setting('cosign.test.workspace_id')::uuid
  and user_id = '00000000-0000-0000-0000-000000000003';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_applicants(
      current_setting('cosign.test.shop_id')::uuid, 1
    );
    raise exception 'revoked member retained applicant access';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_applicants(
      current_setting('cosign.test.shop_id')::uuid, 1
    );
    raise exception 'Creator read Brand applicant queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_applicants(
      current_setting('cosign.test.shop_id')::uuid, 1
    );
    raise exception 'outsider read Brand applicant queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  begin
    perform * from public.list_brand_applicants(
      current_setting('cosign.test.shop_id')::uuid, 1
    );
    raise exception 'anonymous applicant read succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'brand_applicant_queue PASS' as result;
