begin;

create function public.get_staff_safety_report_campaign_evidence(p_report_id uuid)
returns table (report_id uuid, campaign_id uuid, published_version integer, title text, brief text)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('creator_safety_reports:review');
begin
  return query
    with evidence as (
      select report.id, version.campaign_id, version.version, version.title, version.brief
      from cosign_private.creator_safety_reports report
      join public.campaigns campaign on campaign.id = report.content_id
        and report.content_version <= campaign.published_version
      join public.campaign_versions version on version.campaign_id = campaign.id
        and version.version = report.content_version
      where report.id = p_report_id and report.content_kind = 'campaign'
        and pg_catalog.btrim(version.title) <> '' and pg_catalog.btrim(version.brief) <> ''
    ), audit as (
      insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      select v_actor, 'creator_safety_report_campaign_evidence_read', 'creator_safety_report', evidence.id,
        pg_catalog.jsonb_build_object('published_version', evidence.version)
      from evidence returning subject_id
    )
    select evidence.id, evidence.campaign_id, evidence.version, evidence.title, evidence.brief
    from evidence join audit on audit.subject_id = evidence.id;
end;
$$;

revoke all on function public.get_staff_safety_report_campaign_evidence(uuid)
  from public, anon, authenticated;
grant execute on function public.get_staff_safety_report_campaign_evidence(uuid) to authenticated;

commit;
