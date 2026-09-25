-- Run after the public Board-card and Shop media tests in a disposable DB.
do $$
begin
  if not has_function_privilege('anon',
      'public.get_public_campaign_detail(uuid)', 'execute')
      or has_table_privilege('anon', 'public.brand_workspaces', 'select') then
    raise exception 'public campaign detail grants are wrong';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000041'),
  ('00000000-0000-0000-0000-000000000042');
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000041', false);
set role authenticated;
select set_config('cosign.test.detail_workspace',
  public.begin_brand_signup('detail_brand', 'Detail Brand')::text, false);
select set_config('cosign.test.detail_campaign',
  public.create_campaign_draft(
    current_setting('cosign.test.detail_workspace')::uuid,
    'ugc', 'public', '61000000-0000-0000-0000-000000000041'
  )::text, false);
select public.save_ugc_campaign_draft(
  current_setting('cosign.test.detail_campaign')::uuid,
  1, '62000000-0000-0000-0000-000000000041',
  p_title => 'Published UGC brief',
  p_brief => 'Make one original short video',
  p_requirements => 'Creator owns the footage',
  p_deliverables_summary => 'One video link',
  p_rights_summary => 'Usage terms in the signed deal',
  p_account_requirements => 'No public account needed',
  p_flat_pay_minor => 12500,
  p_currency_code => 'USD',
  p_example_urls => array['https://example.com/reference'],
  p_example_notes => array['Visual direction'],
  p_posting_model => 'content_only',
  p_usage_terms => 'Limited organic use',
  p_revision_rounds => 1
);
reset role;

-- Trusted fixture moves a valid saved brief and Brand profile to public state.
update public.profiles p set published_at = now()
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = current_setting('cosign.test.detail_workspace')::uuid;
update public.campaigns set state = 'published',
  application_intake = 'open', published_version = 2, published_at = now()
where id = current_setting('cosign.test.detail_campaign')::uuid;

set role anon;
do $$
declare v_detail jsonb;
begin
  v_detail := public.get_public_campaign_detail(
    current_setting('cosign.test.detail_campaign')::uuid
  );
  if v_detail is null
      or v_detail->>'title' <> 'Published UGC brief'
      or v_detail->>'campaign_type' <> 'ugc'
      or (v_detail->>'published_version')::integer <> 2
      or v_detail->>'brand_handle' <> 'detail_brand'
      or v_detail->'ugc'->>'posting_model' <> 'content_only'
      or pg_catalog.jsonb_array_length(v_detail->'examples') <> 1
      or v_detail->'shop' <> 'null'::jsonb
      or v_detail ? 'brand_workspace_id'
      or v_detail ? 'created_by_user_id'
      or v_detail ? 'owner_user_id'
      or v_detail ? 'work_email' then
    raise exception 'public detail lost terms or exposed private fields';
  end if;
  if public.get_public_campaign_detail(
      '00000000-0000-0000-0000-000000000099'
    ) is not null then
    raise exception 'unknown campaign exposed a detail';
  end if;
end;
$$;
reset role;

-- A later saved version is not part of the public detail.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000041', false);
set role authenticated;
select public.save_ugc_campaign_draft(
  current_setting('cosign.test.detail_campaign')::uuid,
  2, '62000000-0000-0000-0000-000000000042',
  p_title => 'Unpublished revised brief',
  p_brief => 'Private edit',
  p_posting_model => 'content_only'
);
reset role;
set role anon;
do $$
begin
  if public.get_public_campaign_detail(
    current_setting('cosign.test.detail_campaign')::uuid
  )->>'title' <> 'Published UGC brief' then
    raise exception 'unpublished version leaked into public detail';
  end if;
end;
$$;
reset role;

update public.campaigns set visibility = 'invite_only'
where id = current_setting('cosign.test.detail_campaign')::uuid;
set role anon;
do $$
begin
  if public.get_public_campaign_detail(
    current_setting('cosign.test.detail_campaign')::uuid
  ) is not null then
    raise exception 'invite-only campaign exposed public detail';
  end if;
end;
$$;
reset role;

update public.campaigns set visibility = 'public', state = 'paused'
where id = current_setting('cosign.test.detail_campaign')::uuid;
set role anon;
do $$
begin
  if public.get_public_campaign_detail(
    current_setting('cosign.test.detail_campaign')::uuid
  ) is not null then
    raise exception 'paused campaign exposed public detail';
  end if;
end;
$$;
reset role;

update public.campaigns set state = 'published'
where id = current_setting('cosign.test.detail_campaign')::uuid;
update public.profiles p set published_at = null
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = current_setting('cosign.test.detail_workspace')::uuid;
set role anon;
do $$
begin
  if public.get_public_campaign_detail(
    current_setting('cosign.test.detail_campaign')::uuid
  ) is not null then
    raise exception 'unpublished Brand exposed public campaign detail';
  end if;
end;
$$;
reset role;

-- Earlier Shop fixture has one registered, referenced image. It should
-- appear only when the Brand profile is published.
update public.profiles p set published_at = now()
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = (
    select c.brand_workspace_id from public.campaigns c
    where c.id = current_setting('cosign.test.shop_media_campaign')::uuid
  );
set role anon;
do $$
declare v_detail jsonb;
begin
  v_detail := public.get_public_campaign_detail(
    current_setting('cosign.test.shop_media_campaign')::uuid
  );
  if v_detail->>'campaign_type' <> 'tiktok_shop'
      or pg_catalog.jsonb_array_length(v_detail->'shop'->'images') <> 1
      or v_detail->'shop'->'images'->0->>'storage_path'
        not like 'campaign-shop-media/%' then
    raise exception 'published Shop detail did not use registered media';
  end if;
end;
$$;
reset role;

select 'public_campaign_detail PASS' as result;
