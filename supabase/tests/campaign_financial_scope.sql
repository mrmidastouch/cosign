begin;

insert into auth.users (id) values
  ('c2500000-0000-4000-8000-000000000001'),
  ('c2500000-0000-4000-8000-000000000002'),
  ('c2500000-0000-4000-8000-000000000003');

select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000001', true);
do $$
declare
  v_workspace uuid;
  v_ugc uuid;
  v_meta uuid;
  v_shop uuid;
  v_editor uuid := 'c2500000-0000-4000-8000-000000000002';
  v_actor uuid := auth.uid();
  v_creator uuid := 'c2500000-0000-4000-8000-000000000003';
  v_creator_profile uuid;
  v_application uuid;
  v_deal uuid;
  v_team_version bigint;
  v_image text;
begin
  v_workspace := public.begin_brand_signup('financial_scope_brand', 'Financial Scope QA');
  update public.profiles set published_at = now() where owner_user_id = v_actor;
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace, v_editor, 'editor') returning team_version into v_team_version;
  v_ugc := public.create_campaign_draft(v_workspace, 'ugc', 'invite_only', gen_random_uuid());
  v_shop := public.create_campaign_draft(v_workspace, 'tiktok_shop', 'invite_only', gen_random_uuid());
  v_meta := public.create_campaign_draft(v_workspace, 'meta_ads', 'public', gen_random_uuid());

  v_image := v_shop::text || '/c2500000-0000-4000-8000-000000000004.png';
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('campaign-shop-media', v_image, v_actor::text, '{"mimetype":"image/png"}');
  perform public.register_shop_campaign_media(v_shop, v_image, gen_random_uuid());
  perform public.save_shop_campaign_draft_with_account_requirements(v_shop, 1, gen_random_uuid(),
    p_title := 'Shop budget fixture', p_flat_pay_minor := 8000, p_currency_code := 'USD',
    p_product_image_paths := array['campaign-shop-media/' || v_image]);
  perform public.save_ugc_campaign_draft_with_creator_requirements(v_ugc, 1, gen_random_uuid(),
    p_title := 'Private UGC budget fixture', p_flat_pay_minor := 12500, p_currency_code := 'USD',
    p_commission_terms := 'Private commission', p_product_terms := 'Private product terms',
    p_reimbursement_terms := 'Private reimbursements', p_creator_account_setup := 'new_account');
  perform public.save_meta_ads_campaign_draft_with_account_requirements(v_meta, 1, gen_random_uuid(),
    p_title := 'Public Meta budget fixture', p_requirements := 'Promote a new product.',
    p_flat_pay_minor := 10000, p_currency_code := 'USD',
    p_planned_ad_budget_minor := 40000, p_ad_budget_currency_code := 'USD');
  update public.campaigns set state = 'published', published_at = now(), published_version = 2
    where id = v_meta;
  perform public.save_meta_ads_campaign_draft_with_account_requirements(v_meta, 2, gen_random_uuid(),
    p_title := 'Private new Meta version', p_flat_pay_minor := 20000, p_currency_code := 'USD',
    p_planned_ad_budget_minor := 50000, p_ad_budget_currency_code := 'USD');

  perform public.set_brand_workspace_member_access(
    v_workspace, v_editor, v_team_version, 0,
    '{"can_view_campaigns":true,"can_edit_campaigns":true,"can_review_applications":false,
      "can_approve_deliverables":false,"can_message_creators":false,"can_view_budget":false,
      "can_manage_spend":false,"can_invite_members":false}',
    array[v_shop, v_ugc, v_meta], gen_random_uuid());

  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  v_creator_profile := public.begin_creator_signup('financial_scope_creator', 'Financial Scope Creator');
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  insert into public.campaign_applications
    (campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_meta, 2, v_creator, v_creator_profile, 'accepted') returning id into v_application;
  insert into public.deals (application_id, campaign_id, campaign_version, brand_workspace_id,
      creator_user_id, creator_profile_id, accepted_by_user_id)
    values (v_application, v_meta, 2, v_workspace, v_creator, v_creator_profile, v_actor)
    returning id into v_deal;

  perform set_config('cosign.test.finance_workspace', v_workspace::text, true);
  perform set_config('cosign.test.finance_ugc', v_ugc::text, true);
  perform set_config('cosign.test.finance_shop', v_shop::text, true);
  perform set_config('cosign.test.finance_meta', v_meta::text, true);
  perform set_config('cosign.test.finance_deal', v_deal::text, true);
  perform set_config('cosign.test.finance_team_version', v_team_version::text, true);
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000002', true);
do $$
declare
  v_ugc uuid := current_setting('cosign.test.finance_ugc')::uuid;
  v_meta uuid := current_setting('cosign.test.finance_meta')::uuid;
  v_shop uuid := current_setting('cosign.test.finance_shop')::uuid;
  v_request uuid := 'c2500000-0000-4000-8000-000000000005';
  v_editor jsonb := '{"p_title":"Delegated UGC edit","p_creator_account_setup":"new_account","p_follower_minimum":700,
    "p_flat_pay_minor":1,"p_commission_terms":"Replace hidden terms"}';
  v_guess bigint;
begin
  if not exists (select 1 from public.campaign_versions where campaign_id = v_ugc and version = 2)
      or exists (select 1 from public.get_campaign_version_financial_terms(v_ugc, 2))
      or exists (select 1 from public.get_campaign_version_financial_terms(v_meta, 3)) then
    raise exception 'assigned viewer cannot distinguish financial and editorial access';
  end if;
  if not exists (
    select 1 from public.get_campaign_version_financial_terms(v_meta, 2)
    where flat_pay_minor = 10000 and planned_ad_budget_minor = 40000
  ) then
    raise exception 'the public version lost its public financial terms';
  end if;
  begin
    perform flat_pay_minor from public.campaign_versions where campaign_id = v_ugc;
    raise exception 'raw campaign compensation still readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform planned_ad_budget_minor from public.campaign_meta_ads_details where campaign_id = v_meta;
    raise exception 'raw ad budget still readable';
  exception when insufficient_privilege then null;
  end;

  foreach v_guess in array array[12500, 1]::bigint[] loop
    begin
      perform public.save_ugc_campaign_draft(v_ugc, 2, gen_random_uuid(),
        p_title := 'Untrusted financial input', p_flat_pay_minor := v_guess);
      raise exception 'an unbudgeted editor could test submitted compensation by saving';
    exception when insufficient_privilege then
      if sqlerrm <> 'brand_campaign_budget_scope_required' then raise; end if;
    end;
  end loop;

  if public.save_assigned_campaign_draft(v_ugc, 2, v_request, v_editor) <> 3
      or public.save_assigned_campaign_draft(v_ugc, 2, v_request, v_editor) <> 3
      or public.save_assigned_campaign_draft(v_meta, 3, gen_random_uuid(),
        '{"p_title":"Delegated Meta edit","p_planned_ad_budget_minor":1}') <> 4
      or public.save_assigned_campaign_draft(v_shop, 2, gen_random_uuid(),
        '{"p_title":"Delegated Shop edit","p_product_image_paths":[]}') <> 3 then
    raise exception 'delegated saves did not retain all category contracts';
  end if;
  begin
    perform public.save_assigned_campaign_draft(v_ugc, 2, v_request, '{"p_title":"Changed original request"}');
    raise exception 'changed editorial retry was accepted';
  exception when unique_violation then
    if sqlerrm <> 'campaign_request_conflict' then raise; end if;
  end;
  if exists (select 1 from public.get_campaign_version_financial_terms(v_ugc, 3)) then
    raise exception 'saving opened a financial read';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000001', true);
do $$
declare
  v_workspace uuid := current_setting('cosign.test.finance_workspace')::uuid;
  v_ugc uuid := current_setting('cosign.test.finance_ugc')::uuid;
  v_meta uuid := current_setting('cosign.test.finance_meta')::uuid;
  v_shop uuid := current_setting('cosign.test.finance_shop')::uuid;
  v_editor uuid := 'c2500000-0000-4000-8000-000000000002';
begin
  if not exists (
    select 1 from public.get_campaign_version_financial_terms(v_ugc, 3)
    where flat_pay_minor = 12500 and currency_code = 'USD'
      and commission_terms = 'Private commission' and product_terms = 'Private product terms'
      and reimbursement_terms = 'Private reimbursements'
  ) or not exists (
    select 1 from public.get_campaign_version_financial_terms(v_meta, 4)
    where flat_pay_minor = 20000 and planned_ad_budget_minor = 50000 and ad_budget_currency_code = 'USD'
  ) or not exists (
    select 1 from public.campaign_shop_images where campaign_id = v_shop and version = 3
  ) or (select count(*) from public.audit_events where action = 'campaign_draft_saved'
      and request_id = 'c2500000-0000-4000-8000-000000000005') <> 1 then
    raise exception 'delegated save changed owner-managed values or wrote a second receipt';
  end if;
  perform public.set_brand_workspace_member_access(
    v_workspace, v_editor, current_setting('cosign.test.finance_team_version')::bigint, 1,
    '{"can_view_campaigns":true,"can_edit_campaigns":true,"can_review_applications":false,
      "can_approve_deliverables":false,"can_message_creators":false,"can_view_budget":true,
      "can_manage_spend":true,"can_invite_members":false}',
    array[v_shop, v_ugc, v_meta], gen_random_uuid());
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000002', true);
do $$
declare
  v_ugc uuid := current_setting('cosign.test.finance_ugc')::uuid;
begin
  if public.save_assigned_campaign_draft(v_ugc, 2, 'c2500000-0000-4000-8000-000000000005',
      '{"p_title":"Delegated UGC edit","p_creator_account_setup":"new_account","p_follower_minimum":700}') <> 3
      or not exists (select 1 from public.get_campaign_version_financial_terms(v_ugc, 3)
        where flat_pay_minor = 12500) then
    raise exception 'budget grant lost the same saved receipt or exact private financial view';
  end if;
  if public.save_assigned_campaign_draft(v_ugc, 3, gen_random_uuid(),
      '{"p_title":"Another editorial edit","p_flat_pay_minor":1}') <> 4 then
    raise exception 'assigned save failed after a budget grant';
  end if;
  if not exists (select 1 from public.get_campaign_version_financial_terms(v_ugc, 4)
      where flat_pay_minor = 12500) then
    raise exception 'the delegated editor changed stored terms after a permission grant';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from public.get_campaign_version_financial_terms(
      current_setting('cosign.test.finance_ugc')::uuid, 3)) then
    raise exception 'unrelated user could read exact private compensation';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', true);
set local role anon;
do $$
declare v_meta uuid := current_setting('cosign.test.finance_meta')::uuid;
begin
  if not exists (select 1 from public.get_campaign_version_financial_terms(v_meta, 2)
      where flat_pay_minor = 10000 and planned_ad_budget_minor = 40000)
    or (public.get_public_campaign_detail(v_meta, 2) ->> 'flat_pay_minor')::bigint
      is distinct from 10000
    or exists (select 1 from public.get_campaign_version_financial_terms(v_meta, 3)) then
    raise exception 'anonymous financial reads widened beyond the live published brief';
  end if;
end;
$$;
reset role;

update public.campaigns set state = 'filled_or_closed', application_intake = 'closed'
where id = current_setting('cosign.test.finance_meta')::uuid;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c2500000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from public.get_campaign_version_financial_terms(
      current_setting('cosign.test.finance_meta')::uuid, 2))
    or not exists (select 1 from public.get_creator_deal_workspace(
        current_setting('cosign.test.finance_deal')::uuid)
      where campaign_version = 2 and flat_pay_minor = 10000
        and (meta_ads_details ->> 'planned_ad_budget_minor')::bigint = 40000) then
    raise exception 'closure lost exact accepted financial terms or reopened the public version';
  end if;
end;
$$;

rollback;

select 'campaign_financial_scope PASS' as result;
