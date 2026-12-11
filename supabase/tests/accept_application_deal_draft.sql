-- Run after the application Pass test in an empty disposable database.
-- snapshot_only=off exercises the acceptance workflow at its original point
-- in the migration chain. snapshot_only=on runs the full UGC snapshot check
-- after structured deliverable and account requirements are available.
\if :snapshot_only
-- Full field-by-field UGC snapshot regression; synthetic disposable rows only.
do $$
declare
  v_workspace_id uuid;
  v_campaign_id uuid := 'ae000000-0000-4000-8000-000000000001';
  v_application_id uuid := 'ae000000-0000-4000-8000-000000000002';
  v_creator_id uuid := '00000000-0000-0000-0000-000000000007';
  v_creator_profile_id uuid := '10000000-0000-0000-0000-000000000007';
  v_brand_id uuid;
  v_due_at timestamptz := now() + interval '45 days';
  v_deliverables jsonb := '[
    {"id":"ae000000-0000-4000-8000-000000000011",
     "title":"Vertical product demo","instructions":"Show the product in use."},
    {"id":"ae000000-0000-4000-8000-000000000012",
     "title":"Creator testimonial","instructions":"Use the approved talking points."}
  ]'::jsonb;
begin
  select workspace.id into v_workspace_id
    from public.brand_workspaces workspace
    where workspace.created_by_user_id = '00000000-0000-0000-0000-000000000006';
  if v_workspace_id is null then
    raise exception 'missing synthetic Brand workspace';
  end if;

  insert into public.campaigns (
    id, brand_workspace_id, kind, visibility, state, application_intake,
    capacity, latest_version, published_version, published_at,
    created_by_user_id, create_request_id
  ) values (
    v_campaign_id, v_workspace_id, 'ugc', 'invite_only', 'draft', 'closed',
    1, 1, null, null, '00000000-0000-0000-0000-000000000006',
    'ae000000-0000-4000-8000-000000000003'
  );
  insert into public.campaign_versions (
    campaign_id, version, kind, title, brief, requirements,
    deliverables_summary, rights_summary, account_requirements,
    flat_pay_minor, currency_code, commission_terms, product_terms,
    reimbursement_terms, due_at, deliverable_items,
    required_two_account_platforms
  ) values (
    v_campaign_id, 1, 'ugc', 'Pinned UGC brief v1',
    'Create a vertical product demo and testimonial.',
    'Use only the approved claims.',
    'Two linked creator deliverables.',
    'Organic usage for 30 days.',
    'Use an established public TikTok Shop account.',
    18500, 'USD', '5% of attributed sales', 'One sample product',
    'Shipping reimbursed up to $25 with receipt.', v_due_at,
    v_deliverables, '{}'::public.cosign_social_platform[]
  );
  insert into public.campaign_ugc_details (
    campaign_id, version, posting_model, required_platform,
    usage_terms, revision_rounds, creator_account_setup,
    follower_minimum, account_age_minimum
  ) values (
    v_campaign_id, 1, 'Creator posts to own account', 'tiktok_shop',
    'Organic usage for 30 days after publication.', 2,
    'existing_account', 1200, '6_months'
  );
  insert into public.campaign_examples (
    campaign_id, version, position, reference_url, note
  ) values
    (v_campaign_id, 1, 1, 'https://example.test/ugc-reference-one', 'Opening style'),
    (v_campaign_id, 1, 2, 'https://example.test/ugc-reference-two', 'Product framing');
  update public.campaigns set state = 'published', published_version = 1,
      published_at = now()
    where id = v_campaign_id;

  insert into public.campaign_applications (
    id, campaign_id, campaign_version, creator_user_id,
    creator_profile_id, state, pitch
  ) values (
    v_application_id, v_campaign_id, 1, v_creator_id,
    v_creator_profile_id, 'submitted', 'Synthetic field-by-field UGC snapshot check.'
  );
  insert into public.application_account_selections (
    application_id, creator_user_id, connection_id, position
  ) values (
    v_application_id, v_creator_id,
    '30000000-0000-0000-0000-000000000007', 1
  );
  select workspace.profile_id into v_brand_id
    from public.brand_workspaces workspace where workspace.id = v_workspace_id;
  perform set_config('cosign.test.snapshot_campaign_id', v_campaign_id::text, false);
  perform set_config('cosign.test.snapshot_application_id', v_application_id::text, false);
  perform set_config('cosign.test.snapshot_workspace_id', v_workspace_id::text, false);
  perform set_config('cosign.test.snapshot_brand_id', v_brand_id::text, false);
end;
$$;

-- A workspace member with review permission must also be assigned to this
-- exact campaign before accepting its application.
-- Keep the snapshot reviewer separate from the capacity-race fixture, which
-- uses synthetic user 8 earlier in the ordered migration suite.
insert into auth.users (id) values ('b5000000-0000-4000-8000-000000000009');
insert into public.brand_memberships (workspace_id, user_id, role)
select current_setting('cosign.test.snapshot_workspace_id')::uuid,
  'b5000000-0000-4000-8000-000000000009', 'editor';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_review_applications, updated_by_user_id
) values (
  current_setting('cosign.test.snapshot_workspace_id')::uuid,
  'b5000000-0000-4000-8000-000000000009', true,
  '00000000-0000-0000-0000-000000000006'
);

select set_config('request.jwt.claim.sub',
  'b5000000-0000-4000-8000-000000000009', false);
set role authenticated;
do $$
begin
  begin
    perform public.accept_campaign_application(
      current_setting('cosign.test.snapshot_application_id')::uuid,
      'submitted', 'ae000000-0000-4000-8000-000000000005'
    );
    raise exception 'unassigned_brand_member_accepted_application';
  exception when others then
    if sqlerrm = 'unassigned_brand_member_accepted_application' then
      raise;
    end if;
    if sqlstate <> '42501' or sqlerrm <> 'application_unavailable' then
      raise;
    end if;
  end;
end;
$$;
reset role;

insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.snapshot_workspace_id')::uuid,
  'b5000000-0000-4000-8000-000000000009',
  current_setting('cosign.test.snapshot_campaign_id')::uuid,
  '00000000-0000-0000-0000-000000000006'
);

select set_config('request.jwt.claim.sub',
  'b5000000-0000-4000-8000-000000000009', false);
set role authenticated;
do $$
declare
  v_deal_id uuid;
begin
  v_deal_id := public.accept_campaign_application(
    current_setting('cosign.test.snapshot_application_id')::uuid,
    'submitted', 'ae000000-0000-4000-8000-000000000004'
  );
  if public.accept_campaign_application(
      current_setting('cosign.test.snapshot_application_id')::uuid,
      'submitted', 'ae000000-0000-4000-8000-000000000004'
    ) is distinct from v_deal_id then
    raise exception 'assigned reviewer retry did not return the original deal';
  end if;
  perform set_config('cosign.test.snapshot_deal_id', v_deal_id::text, false);
end;
$$;
reset role;

-- Read the accepted application version as the disposable test owner. Creator
-- RLS intentionally hides application rows from direct table reads.
do $$
declare
  v_application_version integer;
  v_campaign_id uuid := current_setting('cosign.test.snapshot_campaign_id')::uuid;
  v_application_id uuid := current_setting('cosign.test.snapshot_application_id')::uuid;
  v_deal_id uuid := current_setting('cosign.test.snapshot_deal_id')::uuid;
  v_brand_id uuid := current_setting('cosign.test.snapshot_brand_id')::uuid;
  v_snapshot jsonb;
begin
  select application.campaign_version into v_application_version
    from public.campaign_applications application
    where application.id = current_setting('cosign.test.snapshot_application_id')::uuid
      and application.state = 'accepted';
  if v_application_version is null then
    raise exception 'accepted synthetic application or version is missing';
  end if;
  perform set_config('cosign.test.snapshot_accepted_application_version',
    v_application_version::text, false);

  select jsonb_build_object(
      'version', to_jsonb(campaign_version_row),
      'ugc', to_jsonb(ugc) - 'campaign_id' - 'version' - 'kind',
      'examples', coalesce((select jsonb_agg(jsonb_build_object(
          'position', example.position, 'reference_url', example.reference_url,
          'note', example.note
        ) order by example.position) from public.campaign_examples example
        where example.campaign_id = campaign_version_row.campaign_id
          and example.version = campaign_version_row.version), '[]'::jsonb),
      'selected_accounts', coalesce((select jsonb_agg(jsonb_build_object(
          'position', selection.position, 'connection_id', selection.connection_id,
          'platform', connection.platform, 'display_handle', connection.display_handle
        ) order by selection.position)
        from public.application_account_selections selection
        join public.creator_social_connections connection
          on connection.id = selection.connection_id
        where selection.application_id = v_application_id), '[]'::jsonb),
      'contract_terms', contract.commercial_terms,
      'brand', jsonb_build_object(
        'id', brand.id, 'handle', brand.handle,
        'display_name', brand.display_name, 'avatar_path', brand.avatar_path))
    into v_snapshot
    from public.campaign_versions campaign_version_row
    join public.campaign_ugc_details ugc
      on ugc.campaign_id = campaign_version_row.campaign_id
        and ugc.version = campaign_version_row.version
    join public.contract_versions contract
      on contract.deal_id = v_deal_id and contract.version = 1
    join public.profiles brand on brand.id = v_brand_id
    where campaign_version_row.campaign_id = v_campaign_id
      and campaign_version_row.version = v_application_version;
  if v_snapshot is null then
    raise exception 'could not capture applied campaign snapshot for acceptance assertions';
  end if;
  perform set_config('cosign.test.snapshot_expected', v_snapshot::text, false);
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
declare
  v_deal_id uuid := current_setting('cosign.test.snapshot_deal_id')::uuid;
  v_campaign_id uuid := current_setting('cosign.test.snapshot_campaign_id')::uuid;
  v_application_id uuid := current_setting('cosign.test.snapshot_application_id')::uuid;
  v_workspace record;
  v_snapshot jsonb := current_setting('cosign.test.snapshot_expected')::jsonb;
  v_version jsonb := current_setting('cosign.test.snapshot_expected')::jsonb->'version';
  v_ugc jsonb := current_setting('cosign.test.snapshot_expected')::jsonb->'ugc';
  v_expected_examples jsonb;
  v_selected_accounts jsonb;
  v_contract_terms jsonb;
begin
  v_expected_examples := v_snapshot->'examples';
  v_selected_accounts := v_snapshot->'selected_accounts';
  v_contract_terms := v_snapshot->'contract_terms';
  select * into v_workspace from public.get_creator_deal_workspace(v_deal_id);

  if v_workspace.deal_id is distinct from v_deal_id then
    raise exception 'deal workspace deal_id mismatch';
  end if;
  if v_workspace.campaign_id is distinct from v_campaign_id then
    raise exception 'deal workspace campaign_id mismatch';
  end if;
  if v_workspace.campaign_version is distinct from 1 then
    raise exception 'deal workspace campaign_version mismatch: got %, expected 1', v_workspace.campaign_version;
  end if;
  if v_workspace.deal_origin is distinct from 'campaign_application' then
    raise exception 'deal workspace deal_origin mismatch: got %', v_workspace.deal_origin;
  end if;
  if v_workspace.deal_stage is distinct from 'contract_pending'::public.cosign_deal_stage then
    raise exception 'deal workspace deal_stage mismatch: got %', v_workspace.deal_stage;
  end if;
  if current_setting('cosign.test.snapshot_accepted_application_version')::integer
      is distinct from v_workspace.campaign_version then
    raise exception 'accepted application version differs from deal workspace campaign_version: accepted %, workspace %',
      current_setting('cosign.test.snapshot_accepted_application_version'),
      v_workspace.campaign_version;
  end if;
  if v_workspace.campaign_type is distinct from 'ugc'::public.cosign_campaign_type then
    raise exception 'deal workspace campaign_type mismatch: got %', v_workspace.campaign_type;
  end if;
  if v_workspace.title is distinct from v_version->>'title' then
    raise exception 'deal workspace title mismatch: got %, expected %', v_workspace.title, v_version->>'title';
  end if;
  if v_workspace.brief is distinct from v_version->>'brief' then
    raise exception 'deal workspace brief differs from the applied campaign version';
  end if;
  if v_workspace.requirements is distinct from v_version->>'requirements' then
    raise exception 'deal workspace requirements differ from the applied campaign version';
  end if;
  if v_workspace.deliverables_summary is distinct from v_version->>'deliverables_summary' then
    raise exception 'deal workspace deliverables summary differs from the applied campaign version';
  end if;
  if v_workspace.deliverable_items is distinct from v_version->'deliverable_items' then
    raise exception 'deal workspace deliverable items differ from the applied campaign version';
  end if;
  if to_jsonb(v_workspace.required_two_account_platforms) is distinct from v_version->'required_two_account_platforms' then
    raise exception 'deal workspace required platforms differ from the applied campaign version';
  end if;
  if v_workspace.rights_summary is distinct from v_version->>'rights_summary' then
    raise exception 'deal workspace rights differ from the applied campaign version';
  end if;
  if v_workspace.account_requirements is distinct from v_version->>'account_requirements' then
    raise exception 'deal workspace account requirements differ from the applied campaign version';
  end if;
  if v_workspace.due_at is distinct from (v_version->>'due_at')::timestamptz then
    raise exception 'deal workspace due date differs from the applied campaign version';
  end if;
  if v_workspace.flat_pay_minor is distinct from (v_version->>'flat_pay_minor')::bigint
      or v_workspace.currency_code is distinct from v_version->>'currency_code'
      or v_workspace.commission_terms is distinct from v_version->>'commission_terms'
      or v_workspace.product_terms is distinct from v_version->>'product_terms'
      or v_workspace.reimbursement_terms is distinct from v_version->>'reimbursement_terms' then
    raise exception 'deal workspace compensation differs from the applied campaign version';
  end if;
  if v_workspace.ugc_details is distinct from v_ugc then
    raise exception 'deal workspace UGC details differ from the applied campaign version';
  end if;
  if v_workspace.shop_details is not null or v_workspace.meta_ads_details is not null then
    raise exception 'UGC deal workspace contains another campaign category snapshot';
  end if;
  if v_workspace.examples is distinct from v_expected_examples then
    raise exception 'deal workspace examples differ from the applied campaign version';
  end if;
  if v_workspace.shop_images is distinct from '[]'::jsonb then
    raise exception 'UGC deal workspace unexpectedly contains Shop images';
  end if;
  if v_workspace.brand_profile_id is distinct from (v_snapshot->'brand'->>'id')::uuid
      or v_workspace.brand_handle is distinct from v_snapshot->'brand'->>'handle'
      or v_workspace.brand_display_name is distinct from v_snapshot->'brand'->>'display_name'
      or v_workspace.brand_avatar_path is distinct from v_snapshot->'brand'->>'avatar_path' then
    raise exception 'deal workspace Brand identity differs from its Brand workspace';
  end if;
  if v_contract_terms->'category_details' is distinct from
      v_ugc
      or v_contract_terms->'examples' is distinct from v_expected_examples
      or v_contract_terms->'selected_accounts' is distinct from v_selected_accounts
      or v_contract_terms->>'campaign_id' is distinct from v_campaign_id::text
      or v_contract_terms->>'campaign_version' is distinct from '1'
      or v_contract_terms->>'title' is distinct from v_version->>'title'
      or v_contract_terms->>'flat_pay_minor' is distinct from v_version->>'flat_pay_minor'
      or v_contract_terms->>'currency_code' is distinct from v_version->>'currency_code'
      or v_contract_terms->>'commission_terms' is distinct from v_version->>'commission_terms'
      or v_contract_terms->>'product_terms' is distinct from v_version->>'product_terms'
      or v_contract_terms->>'reimbursement_terms' is distinct from v_version->>'reimbursement_terms' then
    raise exception 'accepted draft category, example, or selected-account snapshot is mismatched';
  end if;
  if v_selected_accounts->0->>'connection_id' is distinct from
      '30000000-0000-0000-0000-000000000007'
      or v_selected_accounts->0->>'platform' is distinct from 'tiktok_shop'
      or v_workspace.ugc_details->>'required_platform' is distinct from 'tiktok_shop'
      or v_workspace.ugc_details->>'creator_account_setup' is distinct from 'existing_account'
      or v_workspace.ugc_details->>'follower_minimum' is distinct from '1200'
      or v_workspace.ugc_details->>'account_age_minimum' is distinct from '6_months' then
    raise exception 'UGC account or platform requirement did not match the applied version';
  end if;
end;
$$;
reset role;

-- Publish a later version with deliberately changed values; the accepted deal
-- and its Creator workspace must remain on version one.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
do $$
declare
  v_campaign_id uuid := current_setting('cosign.test.snapshot_campaign_id')::uuid;
  v_version_two jsonb := '[
    {"id":"ae000000-0000-4000-8000-000000000021",
     "title":"Later demo","instructions":"Different future brief."}
  ]'::jsonb;
begin
  insert into public.campaign_versions (
    campaign_id, version, kind, title, brief, requirements,
    deliverables_summary, rights_summary, account_requirements,
    flat_pay_minor, currency_code, commission_terms, product_terms,
    reimbursement_terms, due_at, deliverable_items,
    required_two_account_platforms
  ) values (
    v_campaign_id, 2, 'ugc', 'Unrelated UGC brief v2',
    'This later publication must not alter the accepted deal.',
    'Different future claims.', 'One different future deliverable.',
    'Future usage rights.', 'Different future account requirements.',
    9900, 'CAD', 'No commission', 'Future product sample',
    'No reimbursement.', now() + interval '60 days', v_version_two,
    '{}'::public.cosign_social_platform[]
  );
  insert into public.campaign_ugc_details (
    campaign_id, version, posting_model, required_platform,
    usage_terms, revision_rounds, creator_account_setup,
    follower_minimum, account_age_minimum
  ) values (
    v_campaign_id, 2, 'Brand posts the content', 'instagram',
    'Future paid usage.', 0, 'new_account', null, null
  );
  insert into public.campaign_examples (
    campaign_id, version, position, reference_url, note
  ) values (
    v_campaign_id, 2, 1, 'https://example.test/later-reference', 'Future example'
  );
  update public.campaigns set latest_version = 2, published_version = 2,
      published_at = now()
    where id = v_campaign_id;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
declare
  v_workspace record;
begin
  select * into v_workspace from public.get_creator_deal_workspace(
    current_setting('cosign.test.snapshot_deal_id')::uuid
  );
  if v_workspace.campaign_version is distinct from 1
      or v_workspace.title is distinct from 'Pinned UGC brief v1'
      or v_workspace.brief is distinct from 'Create a vertical product demo and testimonial.'
      or v_workspace.flat_pay_minor is distinct from 18500
      or v_workspace.currency_code is distinct from 'USD'
      or v_workspace.deliverable_items->0->>'title' is distinct from 'Vertical product demo'
      or v_workspace.ugc_details->>'required_platform' is distinct from 'tiktok_shop'
      or v_workspace.examples->0->>'note' is distinct from 'Opening style' then
    raise exception 'later campaign publication rewrote the accepted version-one deal workspace';
  end if;
end;
$$;
reset role;

select 'accept_application_deal_full_snapshot PASS' as result;
\else
do $$
begin
  if has_function_privilege('anon',
      'public.accept_campaign_application(uuid,public.cosign_application_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.accept_campaign_application(uuid,public.cosign_application_state,uuid)',
        'execute')
      or has_table_privilege('authenticated', 'public.deals', 'insert')
      or has_table_privilege('authenticated', 'public.contract_versions', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.deal_accept_notification_outbox', 'select')
      or (select count(*) from pg_catalog.pg_tables
        where schemaname = 'public' and tablename in ('deals', 'contract_versions')
          and rowsecurity) <> 2
      or (select count(*) from public.deals) <> 0 then
    raise exception 'deal grants, RLS, or initial state are wrong';
  end if;
end;
$$;

-- A second valid application to the same Shop campaign exercises capacity.
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000007');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000007', 'creator',
  'creator_seven', 'Creator Seven',
  '00000000-0000-0000-0000-000000000007', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000007',
  '10000000-0000-0000-0000-000000000007'
);
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id,
  display_handle, state, ownership_verified_at
) values (
  '30000000-0000-0000-0000-000000000007',
  '00000000-0000-0000-0000-000000000007',
  'tiktok_shop', 'shop-seven', '@shop_seven', 'healthy', now()
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
) values (
  '96000000-0000-0000-0000-000000000007',
  current_setting('cosign.test.shop_id')::uuid, 1,
  '00000000-0000-0000-0000-000000000007',
  '10000000-0000-0000-0000-000000000007',
  'submitted', 'Third eligible Shop applicant'
);
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values (
  '96000000-0000-0000-0000-000000000007',
  '00000000-0000-0000-0000-000000000007',
  '30000000-0000-0000-0000-000000000007', 1
);
update public.campaigns set capacity = 1
  where id = current_setting('cosign.test.shop_id')::uuid;

-- Intake is paused; reviewing an already submitted application still works.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := current_setting('cosign.test.shop_application_id')::uuid;
  v_request uuid := '99000000-0000-0000-0000-000000000001';
  v_deal uuid;
begin
  if (select application_intake from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid) <> 'paused' then
    raise exception 'fixture must have paused intake';
  end if;
  v_deal := public.accept_campaign_application(
    v_application, 'submitted', v_request);
  if v_deal is null then raise exception 'Accept returned no deal'; end if;
  if public.accept_campaign_application(
      v_application, 'submitted', v_request) <> v_deal
      or (select state from public.campaign_applications
        where id = v_application) <> 'accepted'
      or (select count(*) from public.deals
        where application_id = v_application) <> 1
      or (select commercial_terms->>'campaign_version'
        from public.contract_versions where deal_id = v_deal) <> '1'
      or (select commercial_terms->>'kind'
        from public.contract_versions where deal_id = v_deal) <> 'tiktok_shop'
      or (select jsonb_array_length(commercial_terms->'selected_accounts')
        from public.contract_versions where deal_id = v_deal) <> 1
      or (select legal_template_version from public.contract_versions
        where deal_id = v_deal) is not null
      or (select sent_at from public.contract_versions
        where deal_id = v_deal) is not null then
    raise exception 'Accept did not create one pinned unsent contract draft';
  end if;
  begin
    perform public.accept_campaign_application(
      v_application, 'under_review', v_request);
    raise exception 'changed expected state reused Accept request key';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted', v_request);
    raise exception 'Accept request key reused for another application';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000002');
    raise exception 'second Creator accepted over configured cap';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_acceptance_capacity_reached' then raise; end if;
  end;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '99000000-0000-0000-0000-000000000003');
    raise exception 'passed application accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;
end;
$$;
reset role;

-- Capacity is brand-controlled. Increasing it permits a second acceptance
-- without editing the first deal's pinned contract version.
update public.campaigns set capacity = 2
  where id = current_setting('cosign.test.shop_id')::uuid;
set role authenticated;
do $$
begin
  if public.accept_campaign_application(
    '96000000-0000-0000-0000-000000000007', 'submitted',
    '99000000-0000-0000-0000-000000000004'
  ) is null then
    raise exception 'capacity increase did not permit acceptance';
  end if;
end;
$$;
reset role;

-- Closing a listing is distinct from pausing intake for existing reviews.
update public.campaigns set state = 'filled_or_closed',
  application_intake = 'closed'
  where id = current_setting('cosign.test.ugc_id')::uuid;
set role authenticated;
do $$
declare v_ugc_application uuid;
begin
  select id into v_ugc_application from public.campaign_applications
    where campaign_id = current_setting('cosign.test.ugc_id')::uuid
      and state = 'submitted';
  if v_ugc_application is null then
    raise exception 'missing UGC application fixture';
  end if;
  begin
    perform public.accept_campaign_application(
      v_ugc_application, 'submitted',
      '99000000-0000-0000-0000-000000000009');
    raise exception 'closed listing accepted a new deal';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_not_available_for_acceptance' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.deals
      where campaign_id = current_setting('cosign.test.shop_id')::uuid) <> 2
      or (select count(*) from public.contract_versions) <> 2
      or (select count(*) from public.audit_events
        where action = 'campaign_application_accepted') <> 2
      or (select count(*) from cosign_private.deal_accept_notification_outbox) <> 2
      or (select count(*) from cosign_private.application_decision_requests
        where operation = 'accept') <> 2 then
    raise exception 'Accept history or outbox was duplicated';
  end if;
end;
$$;

-- Accepted work enters Creator Deals, but the unsent Brand draft stays private.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.deals) <> 1
      or (select stage from public.deals limit 1) <> 'contract_pending'
      or exists (select 1 from public.contract_versions)
      or exists (select 1 from public.campaign_applications) then
    raise exception 'Creator accepted-work or private draft visibility is wrong';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'unrelated Creator saw accepted work';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'revoked Brand member saw deal or draft';
  end if;
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000005');
    raise exception 'revoked member accepted application';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.deals)
      or exists (select 1 from public.contract_versions) then
    raise exception 'outsider saw deal or draft';
  end if;
end;
$$;
reset role;

set role anon;
do $$
begin
  begin
    perform public.accept_campaign_application(
      '96000000-0000-0000-0000-000000000007', 'submitted',
      '99000000-0000-0000-0000-000000000006');
    raise exception 'anonymous accepted application';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'accept_application_deal_draft PASS' as result;
\endif
