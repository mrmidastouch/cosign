-- Run after migration nineteen. The detail test left a published campaign
-- under an unpublished Brand, giving us a direct RLS regression fixture.
do $$
begin
  if not has_function_privilege('anon',
      'cosign_private.can_read_public_campaign_version(uuid,integer)',
      'execute') then
    raise exception 'public campaign visibility helper grant missing';
  end if;
end;
$$;

set role anon;
do $$
declare v_campaign uuid := current_setting('cosign.test.detail_campaign')::uuid;
begin
  if exists (select 1 from public.campaigns where id = v_campaign)
      or exists (select 1 from public.campaign_versions
        where campaign_id = v_campaign and version = 2)
      or exists (select 1 from public.campaign_ugc_details
        where campaign_id = v_campaign and version = 2)
      or exists (select 1 from public.campaign_examples
        where campaign_id = v_campaign and version = 2) then
    raise exception 'unpublished Brand leaked campaign through direct RLS';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000042', false);
set role authenticated;
do $$
begin
  if exists (
    select 1 from public.campaigns
    where id = current_setting('cosign.test.detail_campaign')::uuid
  ) then
    raise exception 'outsider read unpublished Brand campaign';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000041', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaigns
      where id = current_setting('cosign.test.detail_campaign')::uuid) <> 1
      or (select count(*) from public.campaign_versions
        where campaign_id = current_setting('cosign.test.detail_campaign')::uuid) <> 3 then
    raise exception 'Brand owner lost own published and draft versions';
  end if;
end;
$$;
reset role;

update public.profiles p set published_at = now()
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = current_setting('cosign.test.detail_workspace')::uuid;

set role anon;
do $$
declare v_campaign uuid := current_setting('cosign.test.detail_campaign')::uuid;
begin
  if (select count(*) from public.campaigns where id = v_campaign) <> 1
      or (select count(*) from public.campaign_versions
        where campaign_id = v_campaign) <> 1
      or (select count(*) from public.campaign_ugc_details
        where campaign_id = v_campaign) <> 1
      or (select count(*) from public.campaign_examples
        where campaign_id = v_campaign) <> 1 then
    raise exception 'published Brand campaign not visible at fixed version';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000042', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaigns
      where id = current_setting('cosign.test.detail_campaign')::uuid) <> 1
      or (select count(*) from public.campaign_versions
        where campaign_id = current_setting('cosign.test.detail_campaign')::uuid) <> 1 then
    raise exception 'outsider could not read public published campaign';
  end if;
end;
$$;
reset role;

select 'campaign_public_brand_visibility PASS' as result;
