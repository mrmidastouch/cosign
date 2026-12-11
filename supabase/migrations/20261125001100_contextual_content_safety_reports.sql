-- Capture a verified content reference in the existing private safety queue.
-- Existing Creator/Circle reports keep their current representation.
begin;

alter table cosign_private.creator_safety_reports
  add column content_kind text,
  add column content_id uuid,
  add column content_context_id uuid,
  add column content_version integer,
  add constraint safety_report_content_shape check (
    (content_kind is null and content_id is null
      and content_context_id is null and content_version is null)
    or (content_kind is not null and content_id is not null and (
      (content_kind = 'profile' and content_context_id is null and content_version is null)
      or (content_kind = 'campaign' and content_context_id is null
        and content_version is not null and content_version > 0)
      or (content_kind in ('deal_message', 'campaign_message', 'friend_message')
        and content_context_id is not null and content_version is null)
    ))
  );
create index safety_report_recent_content_idx
  on cosign_private.creator_safety_reports (reporter_user_id, created_at desc)
  where content_kind is not null;

create function cosign_private.redact_safety_report_content_after_erasure()
returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.details = 'Details removed after account deletion.' then
    new.content_kind := null;
    new.content_id := null;
    new.content_context_id := null;
    new.content_version := null;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.redact_safety_report_content_after_erasure()
  from public, anon, authenticated;
create trigger safety_report_content_erasure
  before update of details on cosign_private.creator_safety_reports
  for each row execute function cosign_private.redact_safety_report_content_after_erasure();

create function public.get_my_content_report_receipt(p_request_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select report.id from cosign_private.creator_safety_reports report
  where report.reporter_user_id = auth.uid() and report.request_id = p_request_id
    and report.content_kind is not null;
$$;
revoke all on function public.get_my_content_report_receipt(uuid)
  from public, anon, authenticated;
grant execute on function public.get_my_content_report_receipt(uuid) to authenticated;

create function public.submit_content_safety_report(
  p_kind text, p_content_id uuid, p_context_id uuid, p_version integer,
  p_category text, p_details text, p_request_id uuid
)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_target uuid;
  v_current_version integer;
  v_prior cosign_private.creator_safety_reports%rowtype;
  v_report uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_kind is null or p_kind not in ('profile', 'campaign', 'deal_message', 'campaign_message', 'friend_message')
      or p_content_id is null or p_request_id is null or p_category is null
      or p_category not in ('harassment', 'spam', 'impersonation', 'unsafe_content', 'other')
      or p_details is null or p_details <> pg_catalog.btrim(p_details)
      or pg_catalog.char_length(p_details) not between 1 and 1200
      or (p_kind = 'campaign' and (p_version is null or p_version < 1))
      or (p_kind <> 'campaign' and p_version is not null)
      or ((p_kind in ('profile', 'campaign')) <> (p_context_id is null)) then
    raise exception 'invalid_content_report' using errcode = '22023';
  end if;

  -- A reporter's limit and exact retry are serialized across content types.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:content-report:' || v_actor::text, 0
  ));
  select * into v_prior from cosign_private.creator_safety_reports report
    where report.reporter_user_id = v_actor and report.request_id = p_request_id;
  if found then
    if v_prior.content_kind is distinct from p_kind or v_prior.content_id is distinct from p_content_id
        or v_prior.content_context_id is distinct from p_context_id or v_prior.content_version is distinct from p_version
        or v_prior.category is distinct from p_category or v_prior.details is distinct from p_details then
      raise exception 'content_report_request_conflict' using errcode = '23505';
    end if;
    return v_prior.id;
  end if;

  case p_kind
    when 'profile' then
      select profile.owner_user_id into v_target from public.profiles profile
        where profile.id = p_content_id and profile.published_at is not null;
    when 'campaign' then
      select brand.owner_user_id, campaign.published_version into v_target, v_current_version
      from public.campaigns campaign
      join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
      join public.profiles brand on brand.id = workspace.profile_id
        and brand.kind = 'brand' and brand.published_at is not null
      where campaign.id = p_content_id and campaign.visibility = 'public' and campaign.state = 'published'
        and campaign.published_version is not null and campaign.published_at is not null;
      if v_target is not null and v_current_version <> p_version then
        raise exception 'content_report_campaign_changed' using errcode = '40001';
      end if;
    when 'deal_message' then
      select message.sender_user_id into v_target from public.deal_private_messages message
      join public.deals deal on deal.id = message.deal_id
      where message.id = p_content_id and deal.id = p_context_id
        and (deal.creator_user_id = v_actor or cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, v_actor, 'message_creators', deal.campaign_id
        ));
    when 'campaign_message' then
      select message.sender_user_id into v_target from public.campaign_room_messages message
      join public.campaigns campaign on campaign.id = message.campaign_id
      where message.id = p_content_id and campaign.id = p_context_id
        and (cosign_private.brand_workspace_member_has_permission(
          campaign.brand_workspace_id, v_actor, 'message_creators', campaign.id
        ) or exists (
          select 1 from public.deals deal where deal.campaign_id = campaign.id and deal.creator_user_id = v_actor
        ));
    when 'friend_message' then
      perform cosign_private.require_complete_creator(v_actor);
      select message.sender_user_id into v_target from public.creator_friend_messages message
      join public.creator_friend_threads thread on thread.id = message.thread_id
      join public.creator_friend_connections connection on connection.id = thread.connection_id
      where message.id = p_content_id and thread.id = p_context_id
        and v_actor in (connection.user_low_id, connection.user_high_id) and connection.state = 'accepted'
        and not exists (
          select 1 from public.creator_friend_blocks block
          where (block.blocker_user_id, block.blocked_user_id) in (
            (connection.user_low_id, connection.user_high_id), (connection.user_high_id, connection.user_low_id)
          )
        );
  end case;
  if v_target is null or v_target = v_actor then
    raise exception 'content_report_unavailable' using errcode = '42501';
  end if;
  if (select count(*) from cosign_private.creator_safety_reports report
      where report.reporter_user_id = v_actor and report.content_kind is not null
        and report.created_at >= pg_catalog.statement_timestamp() - interval '1 day') >= 5 then
    raise exception 'content_report_limit_reached' using errcode = '54000';
  end if;

  insert into cosign_private.creator_safety_reports (
    request_id, reporter_user_id, target_user_id, category, details,
    content_kind, content_id, content_context_id, content_version
  ) values (
    p_request_id, v_actor, v_target, p_category, p_details,
    p_kind, p_content_id, p_context_id, p_version
  ) returning id into v_report;
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'content_safety_report_submitted', 'creator_safety_report', v_report,
    p_request_id, pg_catalog.jsonb_build_object('kind', p_kind));
  return v_report;
end;
$$;
revoke all on function public.submit_content_safety_report(text, uuid, uuid, integer, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.submit_content_safety_report(text, uuid, uuid, integer, text, text, uuid)
  to authenticated;

create function public.list_safety_report_content(p_report_ids uuid[])
returns table (report_id uuid, content_kind text, content_id uuid, context_id uuid, content_version integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('creator_safety_reports:review');
begin
  if p_report_ids is null or pg_catalog.cardinality(p_report_ids) not between 1 and 25
      or pg_catalog.array_position(p_report_ids, null) is not null then
    raise exception 'invalid_safety_report_content_query' using errcode = '22023';
  end if;
  return query
    with selected as (
      select report.id, report.content_kind, report.content_id, report.content_context_id, report.content_version
      from cosign_private.creator_safety_reports report
      where report.id = any(p_report_ids) and report.content_kind is not null
    ), audit as (
      insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      select v_actor, 'safety_report_content_viewed', 'creator_safety_report', selected.id,
        pg_catalog.jsonb_build_object('purpose', 'staff_review')
      from selected returning subject_id
    )
    select selected.id, selected.content_kind, selected.content_id,
      selected.content_context_id, selected.content_version
    from selected join audit on audit.subject_id = selected.id;
end;
$$;
revoke all on function public.list_safety_report_content(uuid[]) from public, anon, authenticated;
grant execute on function public.list_safety_report_content(uuid[]) to authenticated;

commit;
