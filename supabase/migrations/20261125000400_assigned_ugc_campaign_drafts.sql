-- Use the same campaign assignment as the other draft writers. The existing
-- draft writer still checks versions and exact retries, and the commercial
-- terms trigger still enforces its separate spend permission.
begin;

do $migration$
declare
  v_definition text := pg_catalog.pg_get_functiondef(
    'public.save_ugc_campaign_draft_with_creator_requirements(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,integer,jsonb,text[],text,integer,text)'::pg_catalog.regprocedure
  );
  -- Preserve the exact authorization predicate while allowing deployments
  -- whose function source was formatted with different whitespace.
  v_owner_check text := $scope$or[[:space:]]+not[[:space:]]+exists[[:space:]]*\([[:space:]]*select[[:space:]]+1[[:space:]]+from[[:space:]]+public\.brand_memberships[[:space:]]+membership[[:space:]]+where[[:space:]]+membership\.workspace_id[[:space:]]*=[[:space:]]*v_campaign\.brand_workspace_id[[:space:]]+and[[:space:]]+membership\.user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+and[[:space:]]+membership\.role[[:space:]]*=[[:space:]]*'owner'[[:space:]]+and[[:space:]]+membership\.revoked_at[[:space:]]+is[[:space:]]+null[[:space:]]*\)$scope$;
  v_assignment_check text := $scope$or not cosign_private.brand_workspace_member_has_permission(
        v_campaign.brand_workspace_id, v_actor, 'edit_campaigns', v_campaign.id
      )$scope$;
begin
  if (select pg_catalog.count(*) from pg_catalog.regexp_matches(v_definition, v_owner_check, 'g')) <> 1 then
    raise exception 'UGC draft authorization boundary has changed';
  end if;
  execute pg_catalog.regexp_replace(v_definition, v_owner_check, v_assignment_check);
end;
$migration$;

-- Extend the existing summary response without duplicating its permission and
-- pagination logic. Clients can require the new flag before showing a
-- delegated UGC edit on older backends.
alter function public.list_brand_campaign_summaries(uuid, timestamptz, uuid, integer)
  set schema cosign_private;
revoke all on function cosign_private.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated, service_role;

create function public.list_brand_campaign_summaries(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  campaign_id uuid,
  campaign_type public.cosign_campaign_type,
  visibility public.cosign_campaign_visibility,
  campaign_state public.cosign_campaign_state,
  application_intake public.cosign_application_intake,
  applications_close_at timestamptz,
  latest_version integer,
  published_version integer,
  updated_at timestamptz,
  title text,
  latest_draft_title text,
  deliverables_summary text,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  applicant_count bigint,
  pending_review_count bigint,
  all_pending_review_count bigint,
  edit_campaigns_visible boolean,
  review_applications_visible boolean,
  budget_visible boolean,
  view_campaigns_visible boolean,
  edit_ugc_creator_requirements_visible boolean
)
language sql stable security definer set search_path = ''
as $$
  select summary.*, summary.campaign_type = 'ugc' and summary.edit_campaigns_visible
  from cosign_private.list_brand_campaign_summaries(
    p_workspace_id, p_before_at, p_before_id, p_limit
  ) summary
  order by summary.updated_at desc, summary.campaign_id desc;
$$;
revoke all on function public.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_campaign_summaries(
  uuid, timestamptz, uuid, integer
) to authenticated;

commit;
