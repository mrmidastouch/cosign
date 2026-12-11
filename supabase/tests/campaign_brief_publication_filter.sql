-- Use the normal draft and publication RPCs against rollback-only fixtures.
begin;

create function pg_temp.save_publication_filter_ugc(
  p_campaign uuid, p_version integer, p_field text, p_text text
) returns integer language sql as $$
  select public.save_ugc_campaign_draft_with_creator_requirements(
    p_campaign_id => p_campaign, p_expected_version => p_version, p_request_id => pg_catalog.gen_random_uuid(),
    p_title => case when p_field in ('title', 'missing_brief') then p_text else 'Local moderation regression' end,
    p_brief => case p_field when 'brief' then p_text when 'missing_brief' then null else 'Fixture campaign brief' end,
    p_requirements => case when p_field = 'requirements' then p_text else 'Submit an original video' end,
    p_deliverables_summary => case when p_field = 'deliverables_summary' then p_text else 'One short-form video' end,
    p_rights_summary => case when p_field = 'rights_summary' then p_text else 'Limited usage rights' end,
    p_account_requirements => case when p_field = 'account_requirements' then p_text else 'Use an eligible account' end,
    p_flat_pay_minor => 12500, p_currency_code => 'USD',
    p_commission_terms => case when p_field = 'commission_terms' then p_text end,
    p_product_terms => case when p_field = 'product_terms' then p_text end,
    p_reimbursement_terms => case when p_field = 'reimbursement_terms' then p_text end,
    p_example_urls => array['https://example.test/work'],
    p_example_notes => array[case when p_field = 'example_note' then p_text else 'Framing reference' end],
    p_posting_model => case when p_field = 'posting_model' then p_text else 'Creator posts' end,
    p_usage_terms => case when p_field = 'usage_terms' then p_text else 'Organic portfolio use' end,
    p_deliverable_items => pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'id', pg_catalog.gen_random_uuid(),
      'title', case when p_field = 'item_title' then p_text else 'Video' end,
      'instructions', case when p_field = 'item_instructions' then p_text else 'Use a plain backdrop' end
    )),
    p_creator_account_setup => 'new_account'
  );
$$;
grant execute on function pg_temp.save_publication_filter_ugc(uuid, integer, text, text) to authenticated;

create function pg_temp.require_filtered_publication(
  p_campaign uuid, p_version integer, p_request uuid, p_invite_only boolean
) returns void language plpgsql as $$
declare
  v_detail text;
  v_hint text;
begin
  if p_invite_only then
    perform public.publish_invite_only_campaign(p_campaign, p_version, p_request);
  else
    perform public.publish_public_campaign(p_campaign, p_version, p_request);
  end if;
  raise exception 'blocked draft reached publication';
exception when invalid_parameter_value then
  get stacked diagnostics v_detail = pg_exception_detail, v_hint = pg_exception_hint;
  if sqlerrm <> 'campaign_publish_content_filtered'
      or coalesce(v_detail, '') <> '' or coalesce(v_hint, '') <> '' then
    raise;
  end if;
end;
$$;
grant execute on function pg_temp.require_filtered_publication(uuid, integer, uuid, boolean) to authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000000025';
  v_outsider constant uuid := '00000000-0000-0000-0000-000000000001';
  v_phrase constant text := 'A ＳＡＭＰＬＥ---Claim for fixture coverage.';
  v_workspace uuid;
  v_public uuid;
  v_private uuid;
  v_meta uuid;
  v_shop uuid;
  v_field text;
  v_version integer;
  v_published integer;
  v_initial_request uuid := pg_catalog.gen_random_uuid();
  v_private_request uuid := pg_catalog.gen_random_uuid();
  v_request uuid;
  v_blocked uuid[] := '{}'::uuid[];
  v_campaign_before jsonb;
  v_audit_count bigint;
  v_receipt_count bigint;
  v_rank_keys text[];
  v_image_name text;
  v_image_paths text[] := '{}'::text[];
begin
  if exists (select 1 from cosign_private.campaign_brief_publication_filter_rules)
      or not exists (select 1 from pg_catalog.pg_class
        where oid = 'cosign_private.campaign_brief_publication_filter_rules'::regclass and relrowsecurity)
      or has_table_privilege('anon', 'cosign_private.campaign_brief_publication_filter_rules', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.campaign_brief_publication_filter_rules', 'select,insert,update,delete') then
    raise exception 'publication rules must ship empty and remain private';
  end if;

  select workspace.id into strict v_workspace from public.brand_workspaces workspace
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand';
  update public.brand_memberships set revoked_at = null
  where workspace_id = v_workspace and user_id = v_owner and role = 'owner';
  -- Free the verified workspace's existing synthetic UGC slot for this first
  -- public publication. The surrounding transaction rolls the old slot back.
  update public.campaigns set state = 'filled_or_closed', application_intake = 'closed'
  where brand_workspace_id = v_workspace and visibility = 'public' and kind = 'ugc'
    and state in ('published', 'paused');

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_public := public.create_campaign_draft(v_workspace, 'ugc', 'public', pg_catalog.gen_random_uuid());
  v_private := public.create_campaign_draft(v_workspace, 'ugc', 'invite_only', pg_catalog.gen_random_uuid());
  v_published := pg_temp.save_publication_filter_ugc(v_public, 1, 'title', v_phrase);
  if public.publish_public_campaign(v_public, v_published, v_initial_request) is distinct from v_published then
    raise exception 'empty policy did not allow the valid original publication';
  end if;
  reset role;

  insert into cosign_private.campaign_brief_publication_filter_rules (phrase, approval_reference)
  values ('sample claim', 'disposable publication regression');

  v_version := v_published;
  foreach v_field in array array['title', 'brief', 'requirements', 'deliverables_summary',
      'item_title', 'item_instructions', 'rights_summary', 'account_requirements',
      'commission_terms', 'product_terms', 'reimbursement_terms', 'posting_model',
      'usage_terms', 'example_note'] loop
    set local role authenticated;
    v_version := pg_temp.save_publication_filter_ugc(v_public, v_version, v_field, v_phrase);
    reset role;
    select pg_catalog.to_jsonb(campaign) into strict v_campaign_before
    from public.campaigns campaign where campaign.id = v_public;
    if v_campaign_before->>'latest_version' is distinct from v_version::text
        or v_campaign_before->>'published_version' is distinct from v_published::text then
      raise exception 'draft saving failed or moved the published pointer for %', v_field;
    end if;
    select count(*) into v_audit_count from public.audit_events;
    select count(*) into v_receipt_count from cosign_private.campaign_publish_requests;
    v_request := pg_catalog.gen_random_uuid();
    v_blocked := pg_catalog.array_append(v_blocked, v_request);
    set local role authenticated;
    perform pg_temp.require_filtered_publication(v_public, v_version, v_request, false);
    reset role;
    if (select pg_catalog.to_jsonb(campaign) from public.campaigns campaign where campaign.id = v_public)
        is distinct from v_campaign_before
        or (select count(*) from public.audit_events) <> v_audit_count
        or (select count(*) from cosign_private.campaign_publish_requests) <> v_receipt_count then
      raise exception 'blocked public % changed campaign, receipt, or audit state', v_field;
    end if;
  end loop;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform public.publish_public_campaign(v_public, v_version, pg_catalog.gen_random_uuid());
    raise exception 'unauthorized actor reached the public moderation result';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  begin
    perform public.publish_public_campaign(v_public, v_version + 1, pg_catalog.gen_random_uuid());
    raise exception 'version mismatch reached the public moderation result';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'campaign_version_conflict' then raise; end if;
  end;
  v_version := pg_temp.save_publication_filter_ugc(v_public, v_version, 'title', 'A guide to sample claims');
  if public.publish_public_campaign(v_public, v_version, pg_catalog.gen_random_uuid()) is distinct from v_version then
    raise exception 'corrected version or whole-phrase boundary did not publish';
  end if;
  if (public.get_public_campaign_detail(v_public, v_version)->>'title') is distinct from 'A guide to sample claims' then
    raise exception 'public detail did not advance to the corrected version';
  end if;
  reset role;

  select count(*) into v_audit_count from public.audit_events;
  select count(*) into v_receipt_count from cosign_private.campaign_publish_requests;
  set local role authenticated;
  if public.publish_public_campaign(v_public, v_published, v_initial_request) is distinct from v_published then
    raise exception 'exact publication replay changed after the rule and later publication';
  end if;
  reset role;
  if (select published_version from public.campaigns where id = v_public) is distinct from v_version
      or (select count(*) from public.audit_events) <> v_audit_count
      or (select count(*) from cosign_private.campaign_publish_requests) <> v_receipt_count then
    raise exception 'exact replay changed a newer listing or generated a second audit or receipt';
  end if;

  set local role authenticated;
  v_version := pg_temp.save_publication_filter_ugc(v_private, 1, 'missing_brief', v_phrase);
  begin
    perform public.publish_invite_only_campaign(v_private, v_version, pg_catalog.gen_random_uuid());
    raise exception 'incomplete private draft reached publication';
  exception when invalid_parameter_value then
    if sqlerrm <> 'campaign_brief_incomplete' then raise; end if;
  end;
  v_version := pg_temp.save_publication_filter_ugc(v_private, v_version, 'item_instructions', v_phrase);
  reset role;

  select pg_catalog.array_agg(rank_key) into v_rank_keys from cosign_private.creator_rank_milestones
  where active and private_campaign_access;
  update cosign_private.creator_rank_milestones set active = false where rank_key = any(v_rank_keys);
  set local role authenticated;
  begin
    perform public.publish_invite_only_campaign(v_private, v_version, pg_catalog.gen_random_uuid());
    raise exception 'invite-only rank requirement was bypassed';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'private_campaign_access_unavailable' then raise; end if;
  end;
  reset role;
  update cosign_private.creator_rank_milestones set active = true where rank_key = any(v_rank_keys);

  select pg_catalog.to_jsonb(campaign) into strict v_campaign_before
  from public.campaigns campaign where campaign.id = v_private;
  select count(*) into v_audit_count from public.audit_events;
  select count(*) into v_receipt_count from cosign_private.campaign_publish_requests;
  v_request := pg_catalog.gen_random_uuid();
  v_blocked := pg_catalog.array_append(v_blocked, v_request);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform public.publish_invite_only_campaign(v_private, v_version, pg_catalog.gen_random_uuid());
    raise exception 'unauthorized actor reached private moderation';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform pg_temp.require_filtered_publication(v_private, v_version, v_request, true);
  reset role;
  if (select pg_catalog.to_jsonb(campaign) from public.campaigns campaign where campaign.id = v_private)
      is distinct from v_campaign_before or v_campaign_before->'published_version' is distinct from 'null'::jsonb
      or (select count(*) from public.audit_events) <> v_audit_count
      or (select count(*) from cosign_private.campaign_publish_requests) <> v_receipt_count then
    raise exception 'blocked invite-only publication changed campaign, receipt, or audit state';
  end if;
  set local role authenticated;
  v_version := pg_temp.save_publication_filter_ugc(v_private, v_version, 'title', 'Corrected private brief');
  if public.publish_invite_only_campaign(v_private, v_version, v_private_request) is distinct from v_version then
    raise exception 'corrected private draft could not be published';
  end if;
  reset role;
  if not exists (select 1 from public.campaigns where id = v_private
      and published_version = v_version and application_intake = 'closed')
      or public.get_public_campaign_detail(v_private) is not null then
    raise exception 'private publication became visible on the public board';
  end if;

  insert into cosign_private.campaign_brief_publication_filter_rules (phrase, approval_reference)
  values ('corrected private brief', 'disposable invite-only replay regression');
  select count(*) into v_audit_count from public.audit_events;
  select count(*) into v_receipt_count from cosign_private.campaign_publish_requests;
  set local role authenticated;
  if public.publish_invite_only_campaign(v_private, v_version, v_private_request) is distinct from v_version then
    raise exception 'exact invite-only publication replay changed after a matching rule was added';
  end if;
  reset role;
  if (select count(*) from public.audit_events) <> v_audit_count
      or (select count(*) from cosign_private.campaign_publish_requests) <> v_receipt_count then
    raise exception 'exact invite-only replay generated a second audit or receipt';
  end if;

  set local role authenticated;
  v_meta := public.create_campaign_draft(v_workspace, 'meta_ads', 'invite_only', pg_catalog.gen_random_uuid());
  v_version := public.save_meta_ads_campaign_draft(v_meta, 1, pg_catalog.gen_random_uuid(),
    p_title => 'Meta test briefing', p_brief => 'Local creative fixture', p_requirements => 'Explain the product',
    p_deliverables_summary => 'One concept', p_flat_pay_minor => 12500, p_currency_code => 'USD',
    p_creative_scope => v_phrase, p_usage_terms => 'Limited paid use');
  v_request := pg_catalog.gen_random_uuid();
  v_blocked := pg_catalog.array_append(v_blocked, v_request);
  perform pg_temp.require_filtered_publication(v_meta, v_version, v_request, true);

  v_shop := public.create_campaign_draft(v_workspace, 'tiktok_shop', 'invite_only', pg_catalog.gen_random_uuid());
  for position in 1..3 loop
    v_image_name := v_shop::text || '/' || pg_catalog.gen_random_uuid()::text || '.jpg';
    insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('campaign-shop-media', v_image_name, v_owner::text, '{"mimetype":"image/jpeg"}');
    v_image_paths := pg_catalog.array_append(v_image_paths,
      public.register_shop_campaign_media(v_shop, v_image_name, pg_catalog.gen_random_uuid()));
  end loop;
  v_version := public.save_shop_campaign_draft(v_shop, 1, pg_catalog.gen_random_uuid(),
    p_title => 'Shop test briefing', p_brief => 'Local product fixture',
    p_deliverables_summary => 'One product clip', p_product_terms => 'Product provided',
    p_product_name => v_phrase, p_shop_product_url => 'https://example.test/product',
    p_product_image_paths => v_image_paths);
  v_request := pg_catalog.gen_random_uuid();
  v_blocked := pg_catalog.array_append(v_blocked, v_request);
  perform pg_temp.require_filtered_publication(v_shop, v_version, v_request, true);
  reset role;

  if exists (select 1 from public.campaigns where id in (v_meta, v_shop) and published_version is not null)
      or exists (select 1 from cosign_private.campaign_publish_requests where request_id = any(v_blocked))
      or exists (select 1 from public.audit_events where request_id = any(v_blocked)) then
    raise exception 'a filtered draft retained a published pointer, receipt, or audit';
  end if;
end;
$$;

rollback;
select 'campaign_brief_publication_filter PASS' as result;
