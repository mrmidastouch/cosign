-- Read only the current public profile attached to the exact report. Profile
-- biography history is not retained; never present this read as a snapshot.
create function public.get_staff_safety_report_profile_evidence(p_report_id uuid)
returns table (
  report_id uuid, profile_id uuid, profile_kind text, display_name text,
  handle text, bio text, updated_since_report boolean
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('creator_safety_reports:review');
begin
  return query
    with evidence as (
      select report.id as report_id, profile.id as profile_id, profile.kind::text as profile_kind,
        profile.display_name, profile.handle, profile.bio, profile.updated_at > report.created_at as updated_since_report
      from cosign_private.creator_safety_reports report
      join public.profiles profile on profile.id = report.content_id
        and profile.owner_user_id = report.target_user_id and profile.published_at is not null
      where report.id = p_report_id and report.content_kind = 'profile'
    ), audit as (
      insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      select v_actor, 'creator_safety_report_profile_evidence_read', 'creator_safety_report', evidence.report_id,
        pg_catalog.jsonb_build_object('profile_kind', evidence.profile_kind, 'updated_since_report', evidence.updated_since_report)
      from evidence returning subject_id
    )
    select evidence.report_id, evidence.profile_id, evidence.profile_kind, evidence.display_name,
      evidence.handle, evidence.bio, evidence.updated_since_report
    from evidence join audit on audit.subject_id = evidence.report_id;
end;
$$;

revoke all on function public.get_staff_safety_report_profile_evidence(uuid) from public, anon, authenticated;
grant execute on function public.get_staff_safety_report_profile_evidence(uuid) to authenticated;
