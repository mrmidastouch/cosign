begin;

-- Keep public terms available for the live public version. Private or older
-- amounts require the viewer's budget permission on this exact campaign.
create function public.get_campaign_version_financial_terms(
  p_campaign_id uuid,
  p_campaign_version integer
)
returns table (
  campaign_id uuid,
  campaign_version integer,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  planned_ad_budget_minor bigint,
  ad_budget_currency_code text
)
language sql stable security definer set search_path = ''
as $$
  select version.campaign_id, version.version, version.flat_pay_minor,
    version.currency_code, version.commission_terms, version.product_terms,
    version.reimbursement_terms, meta.planned_ad_budget_minor, meta.ad_budget_currency_code
  from public.campaign_versions version
  join public.campaigns campaign on campaign.id = version.campaign_id
  left join public.campaign_meta_ads_details meta
    on meta.campaign_id = version.campaign_id and meta.version = version.version
  where version.campaign_id = p_campaign_id and version.version = p_campaign_version
    and (
      cosign_private.can_read_public_campaign_version(version.campaign_id, version.version)
      or (
        cosign_private.can_read_member_campaign_version(version.campaign_id)
        and cosign_private.brand_workspace_member_has_permission(
          campaign.brand_workspace_id, (select auth.uid()), 'view_budget', campaign.id
        )
      )
    );
$$;
revoke all on function public.get_campaign_version_financial_terms(uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.get_campaign_version_financial_terms(uuid, integer)
  to anon, authenticated;

-- A delegated editor can omit amounts they cannot read. Build the canonical
-- save and receipt from the immutable base version, including on retries.
-- Reject supplied terms before comparing them with the hidden stored values.
create function cosign_private.preserve_campaign_draft_financial_terms(
  p_campaign_id uuid, p_expected_version integer, p_input jsonb
)
returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_workspace_id uuid;
  v_previous public.campaign_versions%rowtype;
  v_meta public.campaign_meta_ads_details%rowtype;
begin
  select campaign.brand_workspace_id into v_workspace_id
  from public.campaigns campaign
  where campaign.id = p_campaign_id and cosign_private.brand_workspace_member_has_permission(
    campaign.brand_workspace_id, v_actor, 'edit_campaigns', campaign.id
  );
  if not found or cosign_private.brand_workspace_member_has_permission(
    v_workspace_id, v_actor, 'view_budget', p_campaign_id
  ) then
    return p_input;
  end if;

  if exists (
    select 1 from pg_catalog.jsonb_each(p_input) field
    where field.key in (
      'flat_pay_minor', 'currency_code', 'commission_terms', 'product_terms',
      'reimbursement_terms', 'planned_ad_budget_minor', 'ad_budget_currency_code'
    ) and field.value <> 'null'::jsonb
  ) then
    raise exception 'brand_campaign_budget_scope_required' using errcode = '42501';
  end if;

  select * into v_previous from public.campaign_versions version
    where version.campaign_id = p_campaign_id and version.version = p_expected_version;
  if not found then
    return p_input;
  end if;
  p_input := p_input || pg_catalog.jsonb_build_object(
    'flat_pay_minor', v_previous.flat_pay_minor, 'currency_code', v_previous.currency_code,
    'commission_terms', v_previous.commission_terms, 'product_terms', v_previous.product_terms,
    'reimbursement_terms', v_previous.reimbursement_terms
  );
  if v_previous.kind = 'meta_ads' then
    select * into v_meta from public.campaign_meta_ads_details meta
      where meta.campaign_id = p_campaign_id and meta.version = p_expected_version;
    p_input := p_input || pg_catalog.jsonb_build_object(
      'planned_ad_budget_minor', v_meta.planned_ad_budget_minor,
      'ad_budget_currency_code', v_meta.ad_budget_currency_code
    );
  end if;
  return p_input;
end;
$$;
revoke all on function cosign_private.preserve_campaign_draft_financial_terms(uuid, integer, jsonb)
  from public, anon, authenticated, service_role;

-- All extended draft saves call one of these existing base writers. Keep
-- their input normalizers and exact-request checks as the single write path.
do $migration$
declare
  v_writer pg_catalog.regprocedure;
  v_definition text;
  v_hook text := E'begin\n  select next_version, is_retry, actor_user_id';
  v_common text := $common$
  v_input := cosign_private.preserve_campaign_draft_financial_terms(
    p_campaign_id, p_expected_version, v_input
  );
  p_flat_pay_minor := (v_input ->> 'flat_pay_minor')::bigint;
  p_currency_code := v_input ->> 'currency_code';
  p_commission_terms := v_input ->> 'commission_terms';
  p_product_terms := v_input ->> 'product_terms';
  p_reimbursement_terms := v_input ->> 'reimbursement_terms';
$common$;
  v_meta text := $meta$
  p_planned_ad_budget_minor := (v_input ->> 'planned_ad_budget_minor')::bigint;
  p_ad_budget_currency_code := v_input ->> 'ad_budget_currency_code';
$meta$;
  v_writers pg_catalog.regprocedure[] := array[
    'public.save_shop_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,text[])'::pg_catalog.regprocedure,
    'public.save_ugc_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,integer)'::pg_catalog.regprocedure,
    'public.save_meta_ads_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,bigint,text,text)'::pg_catalog.regprocedure
  ];
begin
  foreach v_writer in array v_writers loop
    v_definition := pg_catalog.pg_get_functiondef(v_writer);
    if pg_catalog.strpos(v_definition, v_hook) = 0 then
      raise exception 'Campaign draft writer changed before financial preservation: %', v_writer;
    end if;
    execute pg_catalog.replace(v_definition, v_hook, 'begin' || v_common ||
      case when v_writer = v_writers[3] then v_meta else '' end ||
      '  select next_version, is_retry, actor_user_id');
  end loop;
end;
$migration$;


-- The delegated editor saves only editorial fields. Lock the same workspace
-- row as the Team access writer so a concurrent permission change cannot
-- turn an omitted field into a request to clear the owner's terms.
create function public.save_assigned_campaign_draft(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid, p_draft jsonb
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  base public.campaign_versions%rowtype;
  meta public.campaign_meta_ads_details%rowtype;
  draft record;
  v_images text[];
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or pg_catalog.jsonb_typeof(p_draft) is distinct from 'object' then
    raise exception 'invalid_campaign_save_request' using errcode = '22023';
  end if;

  select campaign.* into v_campaign
  from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  where campaign.id = p_campaign_id
  for update of workspace;
  if not found or not cosign_private.brand_workspace_member_has_permission(
      v_campaign.brand_workspace_id, v_actor, 'edit_campaigns', v_campaign.id
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.campaign_versions version
    where version.campaign_id = p_campaign_id and version.version = p_expected_version
  ) then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  -- The base writers enforce omission for delegates who cannot see the amounts.
  if cosign_private.brand_workspace_member_has_permission(
    v_campaign.brand_workspace_id, v_actor, 'view_budget', v_campaign.id
  ) then
    select * into base from public.campaign_versions version
      where version.campaign_id = p_campaign_id and version.version = p_expected_version;
    if v_campaign.kind = 'meta_ads' then
      select * into meta from public.campaign_meta_ads_details details
        where details.campaign_id = p_campaign_id and details.version = p_expected_version;
    end if;
  end if;

  select input.* into draft from pg_catalog.jsonb_to_record(p_draft) input(
    p_title text, p_brief text, p_requirements text, p_deliverables_summary text,
    p_rights_summary text, p_account_requirements text, p_due_at timestamptz,
    p_example_urls text[], p_example_notes text[], p_deliverable_items jsonb,
    p_required_two_account_platforms text[],
    p_product_name text, p_shop_product_url text, p_product_video_url text,
    p_posting_model text, p_required_platform text, p_usage_terms text,
    p_revision_rounds integer, p_creator_account_setup text, p_follower_minimum integer,
    p_account_age_minimum text, p_creative_scope text
  );

  case v_campaign.kind
    when 'tiktok_shop' then
      select coalesce(pg_catalog.array_agg(image.storage_path order by image.position), '{}'::text[])
        into v_images from public.campaign_shop_images image
        where image.campaign_id = p_campaign_id and image.version = p_expected_version;
      return public.save_shop_campaign_draft_with_account_requirements(
        p_campaign_id := p_campaign_id, p_expected_version := p_expected_version,
        p_request_id := p_request_id, p_title := draft.p_title, p_brief := draft.p_brief,
        p_requirements := draft.p_requirements, p_deliverables_summary := draft.p_deliverables_summary,
        p_rights_summary := draft.p_rights_summary, p_account_requirements := draft.p_account_requirements,
        p_flat_pay_minor := base.flat_pay_minor, p_currency_code := base.currency_code,
        p_commission_terms := base.commission_terms, p_product_terms := base.product_terms,
        p_reimbursement_terms := base.reimbursement_terms, p_due_at := draft.p_due_at,
        p_example_urls := coalesce(draft.p_example_urls, '{}'::text[]),
        p_example_notes := coalesce(draft.p_example_notes, '{}'::text[]),
        p_deliverable_items := coalesce(draft.p_deliverable_items, '[]'::jsonb),
        p_required_two_account_platforms := coalesce(draft.p_required_two_account_platforms, '{}'::text[]),
        p_product_name := draft.p_product_name, p_shop_product_url := draft.p_shop_product_url,
        p_product_video_url := draft.p_product_video_url, p_product_image_paths := v_images
      );
    when 'ugc' then
      return public.save_ugc_campaign_draft_with_creator_requirements(
        p_campaign_id := p_campaign_id, p_expected_version := p_expected_version,
        p_request_id := p_request_id, p_title := draft.p_title, p_brief := draft.p_brief,
        p_requirements := draft.p_requirements, p_deliverables_summary := draft.p_deliverables_summary,
        p_rights_summary := draft.p_rights_summary, p_account_requirements := draft.p_account_requirements,
        p_flat_pay_minor := base.flat_pay_minor, p_currency_code := base.currency_code,
        p_commission_terms := base.commission_terms, p_product_terms := base.product_terms,
        p_reimbursement_terms := base.reimbursement_terms, p_due_at := draft.p_due_at,
        p_example_urls := coalesce(draft.p_example_urls, '{}'::text[]),
        p_example_notes := coalesce(draft.p_example_notes, '{}'::text[]),
        p_deliverable_items := coalesce(draft.p_deliverable_items, '[]'::jsonb),
        p_required_two_account_platforms := coalesce(draft.p_required_two_account_platforms, '{}'::text[]),
        p_posting_model := draft.p_posting_model, p_required_platform := draft.p_required_platform,
        p_usage_terms := draft.p_usage_terms, p_revision_rounds := draft.p_revision_rounds,
        p_creator_account_setup := draft.p_creator_account_setup,
        p_follower_minimum := draft.p_follower_minimum, p_account_age_minimum := draft.p_account_age_minimum
      );
    when 'meta_ads' then
      return public.save_meta_ads_campaign_draft_with_account_requirements(
        p_campaign_id := p_campaign_id, p_expected_version := p_expected_version,
        p_request_id := p_request_id, p_title := draft.p_title, p_brief := draft.p_brief,
        p_requirements := draft.p_requirements, p_deliverables_summary := draft.p_deliverables_summary,
        p_rights_summary := draft.p_rights_summary, p_account_requirements := draft.p_account_requirements,
        p_flat_pay_minor := base.flat_pay_minor, p_currency_code := base.currency_code,
        p_commission_terms := base.commission_terms, p_product_terms := base.product_terms,
        p_reimbursement_terms := base.reimbursement_terms, p_due_at := draft.p_due_at,
        p_example_urls := coalesce(draft.p_example_urls, '{}'::text[]),
        p_example_notes := coalesce(draft.p_example_notes, '{}'::text[]),
        p_deliverable_items := coalesce(draft.p_deliverable_items, '[]'::jsonb),
        p_required_two_account_platforms := coalesce(draft.p_required_two_account_platforms, '{}'::text[]),
        p_creative_scope := draft.p_creative_scope, p_usage_terms := draft.p_usage_terms,
        p_planned_ad_budget_minor := meta.planned_ad_budget_minor,
        p_ad_budget_currency_code := meta.ad_budget_currency_code
      );
  end case;
end;
$$;
revoke all on function public.save_assigned_campaign_draft(uuid, integer, uuid, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.save_assigned_campaign_draft(uuid, integer, uuid, jsonb)
  to authenticated;

commit;
