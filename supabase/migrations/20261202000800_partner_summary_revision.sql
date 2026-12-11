begin;

-- Build both sections from the same database snapshot and use the identical
-- projection for the audited read and the unaudited revision check.
create function cosign_private.partner_summary_projection(p_actor uuid)
returns jsonb
language sql stable
set search_path = ''
set timezone = 'UTC'
as $$
  with assigned as materialized (
    select workspace.id as workspace_id, profile.display_name as brand_name, assignment.relationship_kind
    from cosign_private.partner_brand_assignments assignment
    join public.brand_workspaces workspace on workspace.id = assignment.brand_workspace_id
    join public.profiles profile on profile.id = workspace.profile_id
      and profile.kind = 'brand'::public.cosign_profile_kind
    where assignment.partner_user_id = p_actor and assignment.revoked_at is null
  )
  select pg_catalog.jsonb_build_object(
    'brands', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'workspace_id', brand.workspace_id,
        'brand_name', brand.brand_name,
        'relationship_kind', brand.relationship_kind
      ) order by brand.brand_name, brand.workspace_id)
      from assigned brand
    ), '[]'::jsonb),
    'campaigns', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'campaign_id', campaign.id,
        'workspace_id', brand.workspace_id,
        'brand_name', brand.brand_name,
        'campaign_title', coalesce(nullif(pg_catalog.btrim(version.title), ''), 'Untitled campaign'),
        'campaign_kind', campaign.kind,
        'campaign_state', campaign.state,
        'visibility', campaign.visibility,
        'created_at', campaign.created_at,
        'published_at', campaign.published_at
      ) order by campaign.updated_at desc, campaign.id)
      from assigned brand
      join public.campaigns campaign on campaign.brand_workspace_id = brand.workspace_id
      left join public.campaign_versions version
        on version.campaign_id = campaign.id and version.version = campaign.latest_version
    ), '[]'::jsonb)
  );
$$;
revoke all on function cosign_private.partner_summary_projection(uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.partner_summary_revision(p_summary jsonb)
returns text
language sql immutable
set search_path = ''
as $$
  select pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_summary::text, 'UTF8')), 'hex');
$$;
revoke all on function cosign_private.partner_summary_revision(jsonb)
  from public, anon, authenticated, service_role;

create or replace function public.get_my_partner_summary()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_summary jsonb;
begin
  if v_actor is null or not public.has_current_partner_account() then
    raise exception 'partner_account_unavailable' using errcode = '42501';
  end if;

  v_summary := cosign_private.partner_summary_projection(v_actor);
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
  values (v_actor, 'cosign_partner_summary_read', 'cosign_partner_account', v_actor,
    pg_catalog.jsonb_build_object(
      'brand_count', pg_catalog.jsonb_array_length(v_summary -> 'brands'),
      'campaign_count', pg_catalog.jsonb_array_length(v_summary -> 'campaigns')
    ));
  return v_summary;
end;
$$;

create function public.get_my_partner_summary_snapshot()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v_summary jsonb := public.get_my_partner_summary();
begin
  return v_summary || pg_catalog.jsonb_build_object(
    'revision', cosign_private.partner_summary_revision(v_summary)
  );
end;
$$;
revoke all on function public.get_my_partner_summary_snapshot() from public, anon, service_role;
grant execute on function public.get_my_partner_summary_snapshot() to authenticated;
comment on function public.get_my_partner_summary_snapshot() is
  'Audited assigned Partner summary with a revision calculated from its exact response.';

create function public.get_my_partner_summary_revision()
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null or not public.has_current_partner_account() then
    raise exception 'partner_account_unavailable' using errcode = '42501';
  end if;

  return cosign_private.partner_summary_revision(cosign_private.partner_summary_projection(v_actor));
end;
$$;
revoke all on function public.get_my_partner_summary_revision() from public, anon, service_role;
grant execute on function public.get_my_partner_summary_revision() to authenticated;
comment on function public.get_my_partner_summary_revision() is
  'Read-only revision of the active Partner’s current assigned summaries. Returns no Brand or campaign fields.';

commit;
