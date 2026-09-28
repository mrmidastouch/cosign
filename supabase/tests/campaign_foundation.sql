-- Run after campaign_foundation.sql in a disposable database.
do $$
begin
  if has_function_privilege('anon',
    'public.create_campaign_draft(uuid,public.cosign_campaign_type,public.cosign_campaign_visibility,uuid)',
    'execute') then
    raise exception 'anon can create campaign drafts';
  end if;
  if has_column_privilege('authenticated', 'public.campaigns',
      'create_request_id', 'select') then
    raise exception 'client can read campaign idempotency key';
  end if;
  if exists (
    select 1 from unnest(array[
      'campaigns', 'campaign_versions', 'campaign_shop_details',
      'campaign_shop_images', 'campaign_ugc_details',
      'campaign_meta_ads_details', 'campaign_examples'
    ]) as table_name
    where has_table_privilege('authenticated',
      'public.' || table_name, 'insert,update,delete')
      or has_table_privilege('anon',
        'public.' || table_name, 'insert,update,delete')
  ) then
    raise exception 'client can directly mutate campaigns';
  end if;
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'public'
        and tablename in (
          'campaigns', 'campaign_versions', 'campaign_shop_details',
          'campaign_shop_images', 'campaign_ugc_details',
          'campaign_meta_ads_details', 'campaign_examples'
        ) and rowsecurity) <> 7 then
    raise exception 'campaign RLS is not enabled on every table';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_workspace uuid;
  v_shop uuid;
  v_retry uuid;
begin
  select id into v_workspace from public.brand_workspaces
    where created_by_user_id = auth.uid();
  perform set_config('cosign.test.workspace_id', v_workspace::text, false);
  v_shop := public.create_campaign_draft(
    v_workspace, 'tiktok_shop', 'public',
    'a0000000-0000-0000-0000-000000000001'
  );
  v_retry := public.create_campaign_draft(
    v_workspace, 'tiktok_shop', 'public',
    'a0000000-0000-0000-0000-000000000001'
  );
  if v_shop <> v_retry then
    raise exception 'retry created a second Shop draft';
  end if;
  perform set_config('cosign.test.shop_id', v_shop::text, false);
  begin
    perform public.create_campaign_draft(
      v_workspace, 'ugc', 'public',
      'a0000000-0000-0000-0000-000000000001'
    );
    raise exception 'request ID was reused for different campaign inputs';
  exception when unique_violation then null;
  end;
  perform set_config('cosign.test.ugc_id', public.create_campaign_draft(
    v_workspace, 'ugc', 'public',
    'a0000000-0000-0000-0000-000000000002'
  )::text, false);
  perform set_config('cosign.test.meta_id', public.create_campaign_draft(
    v_workspace, 'meta_ads', 'public',
    'a0000000-0000-0000-0000-000000000003'
  )::text, false);
  perform set_config('cosign.test.private_id', public.create_campaign_draft(
    v_workspace, 'tiktok_shop', 'invite_only',
    'a0000000-0000-0000-0000-000000000004'
  )::text, false);
  perform set_config('cosign.test.second_shop_id', public.create_campaign_draft(
    v_workspace, 'tiktok_shop', 'public',
    'a0000000-0000-0000-0000-000000000005'
  )::text, false);
  if (select count(*) from public.campaigns) <> 5 then
    raise exception 'owner did not receive five draft records';
  end if;
  if (select count(*) from public.campaign_versions where version = 1) <> 5 then
    raise exception 'new drafts lack their first version';
  end if;
  update public.brand_onboarding_drafts
    set about = 'Still editable after campaign migration'
    where owner_user_id = auth.uid();
  if not found
      or (select count(*) from public.brand_onboarding_drafts
          where owner_user_id = auth.uid()) <> 2
      or exists (select 1 from public.brand_onboarding_drafts
                 where owner_user_id = auth.uid() and revision <> 2) then
    raise exception 'existing onboarding draft trigger was disrupted';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'campaign_draft_created') <> 5 then
    raise exception 'draft retry duplicated audit event';
  end if;
end;
$$;

-- Active team members can inspect brand drafts but only the owner may create.
insert into public.brand_memberships (workspace_id, user_id, role)
select id, '00000000-0000-0000-0000-000000000003', 'editor'
from public.brand_workspaces
where created_by_user_id = '00000000-0000-0000-0000-000000000006';

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
declare
  v_workspace uuid;
begin
  if (select count(*) from public.campaigns) <> 5 then
    raise exception 'active member cannot read brand drafts';
  end if;
  select id into v_workspace from public.brand_workspaces
    where id = (select brand_workspace_id from public.campaigns limit 1);
  begin
    perform public.create_campaign_draft(
      v_workspace, 'ugc', 'public',
      'a0000000-0000-0000-0000-000000000006'
    );
    raise exception 'non-owner member created a draft';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.campaigns) then
    raise exception 'creator saw unpublished brand drafts';
  end if;
  begin
    perform public.create_campaign_draft(
      current_setting('cosign.test.workspace_id')::uuid,
      'ugc', 'public', 'a0000000-0000-0000-0000-000000000007'
    );
    raise exception 'creator created a brand campaign';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Simulate a future server-only publication operation to exercise read RLS.
update public.campaign_versions
  set title = 'Shop public v1', brief = 'Shop brief'
  where campaign_id = current_setting('cosign.test.shop_id')::uuid and version = 1;
insert into public.campaign_versions (campaign_id, version, kind, title)
  values (current_setting('cosign.test.shop_id')::uuid, 2,
    'tiktok_shop', 'Shop private edit v2');
update public.campaigns set latest_version = 2
  where id = current_setting('cosign.test.shop_id')::uuid;
insert into public.campaign_shop_details (
  campaign_id, version, product_name
) values
  (current_setting('cosign.test.shop_id')::uuid, 1, 'Public product'),
  (current_setting('cosign.test.shop_id')::uuid, 2, 'Unpublished product');
insert into public.campaign_shop_images (
  campaign_id, version, position, storage_path
) values
  (current_setting('cosign.test.shop_id')::uuid, 1, 1, 'shop/public-1.jpg'),
  (current_setting('cosign.test.shop_id')::uuid, 1, 2, 'shop/public-2.jpg'),
  (current_setting('cosign.test.shop_id')::uuid, 2, 1, 'shop/private-edit.jpg');
insert into public.campaign_examples (campaign_id, version, position, reference_url)
  values (current_setting('cosign.test.shop_id')::uuid, 1, 1,
    'https://example.com/public-reference');
insert into public.campaign_ugc_details (campaign_id, version, posting_model)
  values (current_setting('cosign.test.ugc_id')::uuid, 1, 'brand usage');
insert into public.campaign_meta_ads_details (campaign_id, version, creative_scope)
  values (current_setting('cosign.test.meta_id')::uuid, 1, 'paid creative');
insert into public.campaign_shop_details (campaign_id, version, product_name)
  values (current_setting('cosign.test.private_id')::uuid, 1, 'Private product');

do $$
begin
  begin
    insert into public.campaign_shop_details (campaign_id, version)
      values (current_setting('cosign.test.ugc_id')::uuid, 1);
    raise exception 'Shop detail attached to UGC version';
  exception when foreign_key_violation then null;
  end;
end;
$$;

update public.campaigns
  set state = 'published', application_intake = 'open',
      published_version = 1, published_at = now()
  where id in (
    current_setting('cosign.test.shop_id')::uuid,
    current_setting('cosign.test.ugc_id')::uuid,
    current_setting('cosign.test.meta_id')::uuid,
    current_setting('cosign.test.private_id')::uuid
  );
do $$
begin
  begin
    update public.campaigns
      set state = 'draft', published_version = null, published_at = null
      where id = current_setting('cosign.test.shop_id')::uuid;
    raise exception 'published version pointer was cleared';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    update public.campaign_versions set title = 'silently rewritten'
      where campaign_id = current_setting('cosign.test.shop_id')::uuid
        and version = 1;
    raise exception 'published brief was mutable';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into public.campaign_shop_images (
      campaign_id, version, position, storage_path
    ) values (current_setting('cosign.test.shop_id')::uuid,
      1, 3, 'shop/late-added.jpg');
    raise exception 'published product media was mutable';
  exception when object_not_in_prerequisite_state then null;
  end;
  update public.campaign_versions set title = 'Shop private edit v2 revised'
    where campaign_id = current_setting('cosign.test.shop_id')::uuid
      and version = 2;
end;
$$;
do $$
begin
  begin
    update public.campaigns
      set state = 'published', published_version = 1, published_at = now()
      where id = current_setting('cosign.test.second_shop_id')::uuid;
    raise exception 'second active public Shop listing was accepted';
  exception when unique_violation then null;
  end;
end;
$$;

-- An anonymous request with an owner UUID in its claim must still see only
-- public, published versions. Private campaigns never enter Board reads.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role anon;
do $$
begin
  if (select count(*) from public.campaigns) <> 3
     or (select count(*) from public.campaign_versions) <> 3 then
    raise exception 'anon campaign/brief visibility is wrong';
  end if;
  if (select count(*) from public.campaign_shop_details) <> 1
     or (select count(*) from public.campaign_shop_images) <> 2
     or (select count(*) from public.campaign_ugc_details) <> 1
     or (select count(*) from public.campaign_meta_ads_details) <> 1
     or (select count(*) from public.campaign_examples) <> 1 then
    raise exception 'anon category/version detail visibility is wrong';
  end if;
  if exists (select 1 from public.campaign_versions
      where title = 'Shop private edit v2 revised') then
    raise exception 'anon saw unpublished edit';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaigns) <> 3
     or (select count(*) from public.campaign_versions) <> 3 then
    raise exception 'unrelated user saw private campaigns or versions';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaigns) <> 5
     or (select count(*) from public.campaign_versions) <> 6 then
    raise exception 'owner lost draft or historical version visibility';
  end if;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000003'
    and workspace_id = (
      select brand_workspace_id from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid
    );
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaigns) <> 3
     or (select count(*) from public.campaign_versions) <> 3 then
    raise exception 'revoked member retained draft/version access';
  end if;
end;
$$;
reset role;

select 'campaign_foundation PASS' as result;
