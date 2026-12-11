-- BR-016 Brand workspace member scopes and campaign assignments.
-- Owners retain full workspace access. Other members receive no access until
-- an owner assigns explicit scopes and campaigns. Cosign staff access remains
-- in the separate staff-workspace model. Budget scope never exposes payment
-- methods or Stripe credentials.

alter table public.campaigns
  add constraint campaigns_id_workspace_access_key unique (id, brand_workspace_id);

create table public.brand_workspace_member_access (
  workspace_id uuid not null,
  user_id uuid not null,
  can_view_campaigns boolean not null default false,
  can_edit_campaigns boolean not null default false,
  can_review_applications boolean not null default false,
  can_approve_deliverables boolean not null default false,
  can_message_creators boolean not null default false,
  can_view_budget boolean not null default false,
  can_manage_spend boolean not null default false,
  can_invite_members boolean not null default false,
  access_version bigint not null default 1 check (access_version > 0),
  updated_by_user_id uuid not null references auth.users (id) on delete restrict,
  updated_at timestamptz not null default now(),
  primary key (workspace_id, user_id),
  foreign key (workspace_id, user_id)
    references public.brand_memberships (workspace_id, user_id) on delete cascade
);

create table public.brand_workspace_campaign_assignments (
  workspace_id uuid not null,
  user_id uuid not null,
  campaign_id uuid not null,
  assigned_by_user_id uuid not null references auth.users (id) on delete restrict,
  assigned_at timestamptz not null default now(),
  primary key (workspace_id, user_id, campaign_id),
  foreign key (workspace_id, user_id)
    references public.brand_workspace_member_access (workspace_id, user_id) on delete cascade,
  foreign key (campaign_id, workspace_id)
    references public.campaigns (id, brand_workspace_id) on delete cascade
);
create index brand_workspace_campaign_assignments_campaign_idx
  on public.brand_workspace_campaign_assignments (campaign_id, user_id);

alter table public.brand_workspace_member_access enable row level security;
alter table public.brand_workspace_campaign_assignments enable row level security;
revoke all on public.brand_workspace_member_access,
  public.brand_workspace_campaign_assignments from public, anon, authenticated;

create table cosign_private.brand_workspace_access_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  member_user_id uuid not null,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  result_version bigint not null check (result_version > 0),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.brand_workspace_access_requests enable row level security;
revoke all on cosign_private.brand_workspace_access_requests
  from public, anon, authenticated, service_role;

create function cosign_private.brand_workspace_member_has_permission(
  p_workspace_id uuid,
  p_user_id uuid,
  p_permission text,
  p_campaign_id uuid default null
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_user_id
      and p_user_id = auth.uid()
      and membership.revoked_at is null
      and (
        membership.role = 'owner'
        or exists (
          select 1
          from public.brand_workspace_member_access access
          where access.workspace_id = membership.workspace_id
            and access.user_id = membership.user_id
            and case p_permission
              when 'view_campaigns' then access.can_view_campaigns
              when 'edit_campaigns' then access.can_edit_campaigns
              when 'review_applications' then access.can_review_applications
              when 'approve_deliverables' then access.can_approve_deliverables
              when 'message_creators' then access.can_message_creators
              when 'view_budget' then access.can_view_budget
              when 'manage_spend' then access.can_manage_spend
              when 'invite_members' then access.can_invite_members
              else false
            end
            and (
              p_campaign_id is null
              or exists (
                select 1 from public.brand_workspace_campaign_assignments assignment
                where assignment.workspace_id = access.workspace_id
                  and assignment.user_id = access.user_id
                  and assignment.campaign_id = p_campaign_id
              )
            )
        )
      )
  );
$$;
revoke all on function cosign_private.brand_workspace_member_has_permission(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function cosign_private.brand_workspace_member_has_permission(uuid, uuid, text, uuid)
  to authenticated;

create or replace function cosign_private.can_read_member_campaign_version(
  p_campaign_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.campaigns campaign
    where campaign.id = p_campaign_id
      and cosign_private.brand_workspace_member_has_permission(
        campaign.brand_workspace_id, auth.uid(), 'view_campaigns', campaign.id
      )
  );
$$;
revoke all on function cosign_private.can_read_member_campaign_version(uuid)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_member_campaign_version(uuid)
  to authenticated;

drop policy campaigns_authenticated_read on public.campaigns;
create policy campaigns_authenticated_read on public.campaigns
  for select to authenticated
  using (
    (visibility = 'public' and state = 'published'
      and published_version is not null)
    or cosign_private.brand_workspace_member_has_permission(
      brand_workspace_id, auth.uid(), 'view_campaigns', id
    )
  );

create function cosign_private.guard_brand_campaign_edit_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then return new; end if;
  if not cosign_private.brand_workspace_member_has_permission(
      new.brand_workspace_id, auth.uid(), 'edit_campaigns', new.id
  ) then
    raise exception 'brand_campaign_edit_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_campaign_edit_scope()
  from public, anon, authenticated;
create trigger brand_campaign_edit_scope_guard
  before update of state, application_intake, capacity, applications_close_at, visibility
  on public.campaigns
  for each row execute function cosign_private.guard_brand_campaign_edit_scope();

drop policy campaign_applications_brand_queue_read on public.campaign_applications;
create policy campaign_applications_brand_queue_read
  on public.campaign_applications for select to authenticated
  using (exists (
    select 1 from public.campaigns campaign
    where campaign.id = campaign_applications.campaign_id
      and cosign_private.brand_workspace_member_has_permission(
        campaign.brand_workspace_id, auth.uid(), 'review_applications', campaign.id
      )
  ));

create function public.list_brand_workspace_member_access(p_workspace_id uuid)
returns table (
  member_user_id uuid,
  email text,
  can_view_campaigns boolean,
  can_edit_campaigns boolean,
  can_review_applications boolean,
  can_approve_deliverables boolean,
  can_message_creators boolean,
  can_view_budget boolean,
  can_manage_spend boolean,
  can_invite_members boolean,
  campaign_ids uuid[],
  access_version bigint,
  team_version bigint
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or not exists (
    select 1 from public.brand_memberships owner_membership
    where owner_membership.workspace_id = p_workspace_id
      and owner_membership.user_id = auth.uid()
      and owner_membership.role = 'owner'
      and owner_membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  return query
    select member.user_id, account.email::text,
      coalesce(access.can_view_campaigns, false),
      coalesce(access.can_edit_campaigns, false),
      coalesce(access.can_review_applications, false),
      coalesce(access.can_approve_deliverables, false),
      coalesce(access.can_message_creators, false),
      coalesce(access.can_view_budget, false),
      coalesce(access.can_manage_spend, false),
      coalesce(access.can_invite_members, false),
      coalesce(array(
        select assignment.campaign_id
        from public.brand_workspace_campaign_assignments assignment
        where assignment.workspace_id = member.workspace_id
          and assignment.user_id = member.user_id
        order by assignment.campaign_id
      ), array[]::uuid[]),
      coalesce(access.access_version, 0), member.team_version
    from public.brand_memberships member
    join auth.users account on account.id = member.user_id
    left join public.brand_workspace_member_access access
      on access.workspace_id = member.workspace_id and access.user_id = member.user_id
    where member.workspace_id = p_workspace_id
      and member.revoked_at is null and member.role <> 'owner'
    order by lower(account.email), member.user_id;
end;
$$;
revoke all on function public.list_brand_workspace_member_access(uuid)
  from public, anon;
grant execute on function public.list_brand_workspace_member_access(uuid) to authenticated;

create function public.list_brand_workspace_campaign_access_targets(p_workspace_id uuid)
returns table (
  campaign_id uuid,
  title text,
  campaign_type public.cosign_campaign_type,
  campaign_state public.cosign_campaign_state
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = auth.uid()
      and membership.role = 'owner' and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  return query
    select campaign.id, version.title, campaign.kind, campaign.state
    from public.campaigns campaign
    left join public.campaign_versions version
      on version.campaign_id = campaign.id
      and version.version = campaign.latest_version
    where campaign.brand_workspace_id = p_workspace_id
      and campaign.state <> 'removed'
    order by campaign.updated_at desc, campaign.id;
end;
$$;
revoke all on function public.list_brand_workspace_campaign_access_targets(uuid)
  from public, anon;
grant execute on function public.list_brand_workspace_campaign_access_targets(uuid)
  to authenticated;

create function public.set_brand_workspace_member_access(
  p_workspace_id uuid,
  p_member_user_id uuid,
  p_expected_team_version bigint,
  p_expected_access_version bigint,
  p_permissions jsonb,
  p_campaign_ids uuid[],
  p_request_id uuid
)
returns table (member_user_id uuid, access_version bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_member public.brand_memberships%rowtype;
  v_previous jsonb;
  v_input jsonb;
  v_saved cosign_private.brand_workspace_access_requests%rowtype;
  v_next_version bigint;
  v_campaign_ids uuid[];
  v_previous_campaign_ids uuid[];
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_member_user_id is null
      or p_expected_team_version is null or p_expected_team_version < 1
      or p_expected_access_version is null or p_expected_access_version < 0
      or p_request_id is null or p_permissions is null
      or jsonb_typeof(p_permissions) <> 'object'
      or p_campaign_ids is null or cardinality(p_campaign_ids) > 100
      or (select count(distinct id) from unnest(p_campaign_ids) id) <> cardinality(p_campaign_ids)
      or exists (select 1 from unnest(p_campaign_ids) id where id is null)
      or (p_permissions - array[
        'can_view_campaigns', 'can_edit_campaigns', 'can_review_applications',
        'can_approve_deliverables', 'can_message_creators', 'can_view_budget',
        'can_manage_spend', 'can_invite_members'
      ]) <> '{}'::jsonb
      or (select count(*) from jsonb_each(p_permissions)) <> 8
      or exists (
        select 1 from jsonb_each(p_permissions) permission
        where jsonb_typeof(permission.value) <> 'boolean'
      )
      or cardinality(p_campaign_ids) > 0 and not (
        (p_permissions->>'can_view_campaigns')::boolean
        or (p_permissions->>'can_edit_campaigns')::boolean
        or (p_permissions->>'can_review_applications')::boolean
        or (p_permissions->>'can_approve_deliverables')::boolean
        or (p_permissions->>'can_message_creators')::boolean
        or (p_permissions->>'can_view_budget')::boolean
        or (p_permissions->>'can_manage_spend')::boolean
      ) then
    raise exception 'invalid_brand_workspace_access_request' using errcode = '22023';
  end if;
  if (
    not (p_permissions->>'can_view_campaigns')::boolean
    and (
      (p_permissions->>'can_edit_campaigns')::boolean
      or (p_permissions->>'can_review_applications')::boolean
      or (p_permissions->>'can_approve_deliverables')::boolean
      or (p_permissions->>'can_message_creators')::boolean
      or (p_permissions->>'can_view_budget')::boolean
      or (p_permissions->>'can_manage_spend')::boolean
    )
  ) or (
    (p_permissions->>'can_manage_spend')::boolean
    and not (p_permissions->>'can_view_budget')::boolean
  ) then
    raise exception 'invalid_brand_workspace_access_permission_combination'
      using errcode = '22023';
  end if;

  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships owner_membership
    where owner_membership.workspace_id = p_workspace_id
      and owner_membership.user_id = v_actor
      and owner_membership.role = 'owner'
      and owner_membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  v_campaign_ids := coalesce((select array_agg(id order by id) from unnest(p_campaign_ids) id), array[]::uuid[]);
  v_input := jsonb_build_object(
    'workspace_id', p_workspace_id,
    'member_user_id', p_member_user_id,
    'expected_team_version', p_expected_team_version,
    'expected_access_version', p_expected_access_version,
    'permissions', p_permissions,
    'campaign_ids', to_jsonb(v_campaign_ids)
  );
  perform pg_advisory_xact_lock(hashtextextended(
    'cosign:brand:access:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_saved from cosign_private.brand_workspace_access_requests saved
    where saved.actor_user_id = v_actor and saved.request_id = p_request_id;
  if found then
    if v_saved.workspace_id <> p_workspace_id
        or v_saved.member_user_id <> p_member_user_id
        or v_saved.input <> v_input then
      raise exception 'brand_workspace_access_request_conflict' using errcode = '23505';
    end if;
    return query select v_saved.member_user_id, v_saved.result_version;
    return;
  end if;

  select * into v_member from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_member_user_id for update;
  if not found or v_member.revoked_at is not null or v_member.role = 'owner' then
    raise exception 'brand_workspace_access_member_unavailable' using errcode = '42501';
  end if;
  if v_member.team_version <> p_expected_team_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;
  if exists (
    select 1 from unnest(v_campaign_ids) assignment_id
    where not exists (
      select 1 from public.campaigns campaign
      where campaign.id = assignment_id and campaign.brand_workspace_id = p_workspace_id
        and campaign.state <> 'removed'
    )
  ) then
    raise exception 'brand_workspace_access_campaign_unavailable' using errcode = '42501';
  end if;

  select coalesce(to_jsonb(access) - 'workspace_id' - 'user_id' - 'updated_at'
    - 'updated_by_user_id', '{}'::jsonb) into v_previous
    from public.brand_workspace_member_access access
    where access.workspace_id = p_workspace_id and access.user_id = p_member_user_id;
  select coalesce(array_agg(assignment.campaign_id order by assignment.campaign_id), array[]::uuid[])
    into v_previous_campaign_ids
    from public.brand_workspace_campaign_assignments assignment
    where assignment.workspace_id = p_workspace_id and assignment.user_id = p_member_user_id;
  if p_expected_access_version = 0 and coalesce(v_previous, '{}'::jsonb) <> '{}'::jsonb then
    raise exception 'brand_workspace_access_version_changed' using errcode = '40001';
  elsif p_expected_access_version > 0 and (
    v_previous is null or v_previous = '{}'::jsonb
    or (v_previous->>'access_version')::bigint <> p_expected_access_version
  ) then
    raise exception 'brand_workspace_access_version_changed' using errcode = '40001';
  end if;

  v_next_version := p_expected_access_version + 1;
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, can_edit_campaigns,
    can_review_applications, can_approve_deliverables, can_message_creators,
    can_view_budget, can_manage_spend, can_invite_members, access_version,
    updated_by_user_id, updated_at
  ) values (
    p_workspace_id, p_member_user_id,
    (p_permissions->>'can_view_campaigns')::boolean,
    (p_permissions->>'can_edit_campaigns')::boolean,
    (p_permissions->>'can_review_applications')::boolean,
    (p_permissions->>'can_approve_deliverables')::boolean,
    (p_permissions->>'can_message_creators')::boolean,
    (p_permissions->>'can_view_budget')::boolean,
    (p_permissions->>'can_manage_spend')::boolean,
    (p_permissions->>'can_invite_members')::boolean,
    v_next_version, v_actor, now()
  ) on conflict (workspace_id, user_id) do update set
    can_view_campaigns = excluded.can_view_campaigns,
    can_edit_campaigns = excluded.can_edit_campaigns,
    can_review_applications = excluded.can_review_applications,
    can_approve_deliverables = excluded.can_approve_deliverables,
    can_message_creators = excluded.can_message_creators,
    can_view_budget = excluded.can_view_budget,
    can_manage_spend = excluded.can_manage_spend,
    can_invite_members = excluded.can_invite_members,
    access_version = excluded.access_version,
    updated_by_user_id = excluded.updated_by_user_id,
    updated_at = excluded.updated_at;

  delete from public.brand_workspace_campaign_assignments assignment
    where assignment.workspace_id = p_workspace_id
      and assignment.user_id = p_member_user_id;
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) select p_workspace_id, p_member_user_id, campaign_id, v_actor
    from unnest(v_campaign_ids) campaign_id;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_member_access_changed', 'brand_workspace_member',
    p_member_user_id, p_request_id,
    jsonb_build_object(
      'workspace_id', p_workspace_id,
      'previous', v_previous,
      'previous_campaign_ids', to_jsonb(v_previous_campaign_ids),
      'permissions', p_permissions,
      'campaign_ids', to_jsonb(v_campaign_ids),
      'access_version', v_next_version
    )
  );
  insert into cosign_private.brand_workspace_access_requests (
    actor_user_id, request_id, workspace_id, member_user_id, input, result_version
  ) values (v_actor, p_request_id, p_workspace_id, p_member_user_id, v_input, v_next_version);
  return query select p_member_user_id, v_next_version;
end;
$$;
revoke all on function public.set_brand_workspace_member_access(uuid, uuid, bigint, bigint, jsonb, uuid[], uuid)
  from public, anon;
grant execute on function public.set_brand_workspace_member_access(uuid, uuid, bigint, bigint, jsonb, uuid[], uuid)
  to authenticated;

-- Campaign draft and money changes are checked at their canonical write paths.
create or replace function cosign_private.begin_campaign_draft_save(
  p_campaign_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_kind public.cosign_campaign_type,
  p_input jsonb
)
returns table(next_version integer, is_retry boolean, actor_user_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.campaign_draft_save_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_request_id is null or p_kind is null or p_input is null then
    raise exception 'invalid_campaign_save_request' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:save:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.kind <> p_kind then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_campaign.brand_workspace_id, v_actor, 'edit_campaigns', v_campaign.id
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_draft_save_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> p_input then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return query select v_prior.version, true, v_actor;
    return;
  end if;

  if v_campaign.state not in ('draft', 'published', 'paused') then
    raise exception 'campaign_not_editable' using errcode = '55000';
  end if;
  if p_expected_version <> v_campaign.latest_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  if v_campaign.latest_version = 2147483647 then
    raise exception 'campaign_version_exhausted' using errcode = '22003';
  end if;
  return query select v_campaign.latest_version + 1, false, v_actor;
end;
$$;

-- Applicant reads and decisions require the corresponding campaign scope.
create or replace function public.list_brand_applicants(
  p_campaign_id uuid,
  p_campaign_version integer default null,
  p_filter text default 'all',
  p_search text default null,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  application_id uuid,
  campaign_id uuid,
  campaign_version integer,
  application_state public.cosign_application_state,
  pitch text,
  submitted_at timestamptz,
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  creator_avatar_path text,
  creator_bio text,
  creator_experience text,
  creator_niches text[],
  creator_signature text[],
  creator_work_example_urls text[],
  selected_accounts jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_workspace_id uuid;
  v_search text := nullif(pg_catalog.btrim(p_search), '');
begin
  if p_campaign_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null)
      or (p_campaign_version is not null and p_campaign_version < 1)
      or p_filter is null or p_filter not in (
        'all', 'to_review', 'submitted', 'under_review', 'accepted',
        'passed', 'withdrawn_by_creator', 'campaign_closed'
      )
      or (p_search is not null and (
        p_search <> pg_catalog.btrim(p_search)
        or pg_catalog.char_length(p_search) > 80
        or p_search ~ '[[:cntrl:]]'
      )) then
    raise exception 'invalid_brand_applicant_query' using errcode = '22023';
  end if;

  select campaign.brand_workspace_id into v_workspace_id
    from public.campaigns campaign where campaign.id = p_campaign_id;
  if auth.uid() is null or v_workspace_id is null or not
      cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, auth.uid(), 'review_applications', p_campaign_id
      ) then
    raise exception 'brand_campaign_unavailable' using errcode = '42501';
  end if;

  return query
    with page as materialized (
      select application.id, application.campaign_id,
        application.campaign_version, application.state,
        application.pitch, application.submitted_at,
        application.creator_user_id, application.creator_profile_id,
        profile.id as visible_profile_id,
        profile.handle, profile.display_name, profile.avatar_path,
        profile.bio
      from public.campaign_applications application
      left join public.profiles profile
        on profile.id = application.creator_profile_id
          and profile.kind = 'creator' and profile.published_at is not null
      where application.campaign_id = p_campaign_id
        and (p_campaign_version is null
          or application.campaign_version = p_campaign_version)
        and (
          p_filter = 'all'
          or (p_filter = 'to_review' and application.state in (
            'submitted', 'under_review'
          ))
          or application.state::text = p_filter
        )
        and (v_search is null or (
          profile.id is not null and (
            pg_catalog.strpos(pg_catalog.lower(profile.display_name),
              pg_catalog.lower(v_search)) > 0
            or pg_catalog.strpos(pg_catalog.lower(profile.handle),
              pg_catalog.lower(v_search)) > 0
          )
        ))
        and (p_before_at is null or
          (application.submitted_at, application.id) < (p_before_at, p_before_id))
      order by application.submitted_at desc, application.id desc
      limit p_limit
    )
    select page.id, page.campaign_id, page.campaign_version, page.state,
      page.pitch, page.submitted_at, page.creator_profile_id,
      page.handle, page.display_name, page.avatar_path, page.bio,
      details.experience, details.niches, details.creative_signature,
      details.work_example_urls,
      coalesce(accounts.selected_accounts, '[]'::jsonb)
    from page
    left join public.creator_profile_details details
      on details.profile_id = page.visible_profile_id
    cross join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'position', selection.position,
        'platform', connection.platform,
        'display_handle', connection.display_handle,
        'state', connection.state,
        'ownership_verified_at', connection.ownership_verified_at,
        'last_synced_at', connection.last_synced_at
      ) order by selection.position) as selected_accounts
      from public.application_account_selections selection
      join public.creator_social_connections connection
        on connection.id = selection.connection_id
          and connection.creator_user_id = page.creator_user_id
      where selection.application_id = page.id
        and selection.creator_user_id = page.creator_user_id
    ) accounts
    order by page.submitted_at desc, page.id desc;
end;
$$;
revoke all on function public.list_brand_applicants(uuid, integer, text, text, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.list_brand_applicants(uuid, integer, text, text, timestamptz, uuid, integer)
  to authenticated;

drop policy deals_creator_or_brand_member_read on public.deals;
create policy deals_creator_or_brand_member_read on public.deals for select to authenticated
  using (
    deals.creator_user_id = auth.uid()
    or cosign_private.brand_workspace_member_has_permission(
      deals.brand_workspace_id, auth.uid(), 'view_campaigns', deals.campaign_id
    )
  );

-- Payment amounts are more sensitive than general campaign visibility. A
-- Brand teammate needs the explicit budget permission; Creators continue to
-- read only obligations belonging to their own deals.
drop policy deal_payment_obligations_party_read
  on public.deal_payment_obligations;
create policy deal_payment_obligations_party_read
  on public.deal_payment_obligations for select to authenticated
  using (exists (
    select 1 from public.deals deal
    where deal.id = deal_payment_obligations.deal_id
      and (
        deal.creator_user_id = auth.uid()
        or cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, auth.uid(), 'view_budget', deal.campaign_id
        )
      )
  ));

create or replace function public.get_brand_payment_obligation_summary(
  p_workspace_id uuid
)
returns table (
  currency_code text,
  awaiting_receipt_count integer,
  awaiting_receipt_amount_minor text,
  returned_count integer,
  returned_amount_minor text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or not
      cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'view_budget', null
      ) then
    raise exception 'brand_payment_summary_unavailable' using errcode = '42501';
  end if;

  return query
  select obligation.currency_code,
    pg_catalog.count(*) filter (
      where obligation.funding_status = 'not_received'
    )::integer,
    coalesce(pg_catalog.sum(obligation.amount_minor) filter (
      where obligation.funding_status = 'not_received'
    ), 0)::text,
    pg_catalog.count(*) filter (
      where obligation.funding_status = 'returned'
    )::integer,
    coalesce(pg_catalog.sum(obligation.amount_minor) filter (
      where obligation.funding_status = 'returned'
    ), 0)::text
  from public.deal_payment_obligations obligation
  join public.deals deal on deal.id = obligation.deal_id
  where deal.brand_workspace_id = p_workspace_id
    and cosign_private.brand_workspace_member_has_permission(
      deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
    )
    and obligation.funding_status in ('not_received', 'returned')
  group by obligation.currency_code
  order by obligation.currency_code;
end;
$$;
revoke all on function public.get_brand_payment_obligation_summary(uuid)
  from public, anon, authenticated;
grant execute on function public.get_brand_payment_obligation_summary(uuid)
  to authenticated;
drop policy contract_draft_brand_read on public.contract_versions;
create policy contract_draft_brand_read on public.contract_versions
  for select to authenticated using (exists (
    select 1 from public.deals deal
    where deal.id = contract_versions.deal_id
      and cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, auth.uid(), 'view_campaigns', deal.campaign_id
      )
  ));

create or replace function public.list_deal_private_messages(
  p_deal_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  message_id uuid,
  body text,
  sent_at timestamptz,
  sender_role text,
  sent_by_me boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_deal_message_query' using errcode = '22023';
  end if;
  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null or not (
      v_deal.creator_user_id = v_actor or
      cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, v_actor, 'message_creators', v_deal.campaign_id
      )
    ) then
    raise exception 'deal_thread_unavailable' using errcode = '42501';
  end if;

  return query
    select message.id, message.body, message.sent_at,
      case when message.sender_user_id = v_deal.creator_user_id
        then 'creator'::text else 'brand'::text end,
      message.sender_user_id = v_actor
    from public.deal_private_messages message
    where message.deal_id = v_deal.id
      and (p_before_at is null
        or (message.sent_at, message.id) < (p_before_at, p_before_id))
    order by message.sent_at desc, message.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_deal_private_messages(uuid, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_deal_private_messages(uuid, timestamptz, uuid, integer)
  to authenticated;

create or replace function public.list_campaign_room_messages(
  p_campaign_id uuid,
  p_channel text,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  message_id uuid,
  body text,
  sent_at timestamptz,
  sender_role text,
  sent_by_me boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_channel not in ('main', 'announcement')
      or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_campaign_room_query' using errcode = '22023';
  end if;
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id;
  if v_campaign.id is null or not (
    cosign_private.brand_workspace_member_has_permission(
      v_campaign.brand_workspace_id, v_actor, 'message_creators', v_campaign.id
    ) or exists (
      select 1 from public.deals deal
      where deal.campaign_id = v_campaign.id
        and deal.creator_user_id = v_actor
    )
  ) then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  return query
    select message.id, message.body, message.sent_at,
      message.sender_role,
      message.sender_user_id = v_actor
    from public.campaign_room_messages message
    where message.campaign_id = v_campaign.id
      and message.channel = p_channel
      and (p_before_at is null or
        (message.sent_at, message.id) < (p_before_at, p_before_id))
    order by message.sent_at desc, message.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_campaign_room_messages(uuid, text, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_campaign_room_messages(uuid, text, timestamptz, uuid, integer)
  to authenticated;

create function cosign_private.guard_campaign_commercial_terms_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_workspace_id uuid;
  v_previous public.campaign_versions%rowtype;
begin
  if v_actor is null then return new; end if;
  select campaign.brand_workspace_id into v_workspace_id
    from public.campaigns campaign where campaign.id = new.campaign_id;
  if v_workspace_id is null then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if new.version > 1 then
    select * into v_previous from public.campaign_versions version
      where version.campaign_id = new.campaign_id
        and version.version = new.version - 1;
  end if;
  if v_previous.campaign_id is null
      or new.flat_pay_minor is distinct from v_previous.flat_pay_minor
      or new.currency_code is distinct from v_previous.currency_code
      or new.commission_terms is distinct from v_previous.commission_terms
      or new.product_terms is distinct from v_previous.product_terms
      or new.reimbursement_terms is distinct from v_previous.reimbursement_terms then
    if not cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, v_actor, 'manage_spend', new.campaign_id
    ) then
      raise exception 'brand_campaign_spend_scope_required' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_campaign_commercial_terms_scope()
  from public, anon, authenticated;
create trigger campaign_commercial_terms_scope_guard
  before insert or update of flat_pay_minor, currency_code, commission_terms,
    product_terms, reimbursement_terms on public.campaign_versions
  for each row execute function cosign_private.guard_campaign_commercial_terms_scope();

create function cosign_private.guard_campaign_meta_ad_budget_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_workspace_id uuid;
  v_previous_budget bigint;
  v_previous_currency text;
begin
  if v_actor is null then return new; end if;
  select campaign.brand_workspace_id into v_workspace_id
    from public.campaigns campaign where campaign.id = new.campaign_id;
  if v_workspace_id is null then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  select detail.planned_ad_budget_minor, detail.ad_budget_currency_code
    into v_previous_budget, v_previous_currency
    from public.campaign_meta_ads_details detail
    where detail.campaign_id = new.campaign_id and detail.version = new.version - 1;
  if new.planned_ad_budget_minor is distinct from v_previous_budget
      or new.ad_budget_currency_code is distinct from v_previous_currency then
    if not cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, v_actor, 'manage_spend', new.campaign_id
    ) then
      raise exception 'brand_campaign_spend_scope_required' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_campaign_meta_ad_budget_scope()
  from public, anon, authenticated;
create trigger campaign_meta_ad_budget_scope_guard
  before insert on public.campaign_meta_ads_details
  for each row execute function cosign_private.guard_campaign_meta_ad_budget_scope();

create function public.get_brand_workspace_team_capabilities(p_workspace_id uuid)
returns table (can_invite_members boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;
  return query select cosign_private.brand_workspace_member_has_permission(
    p_workspace_id, auth.uid(), 'invite_members', null
  );
end;
$$;
revoke all on function public.get_brand_workspace_team_capabilities(uuid)
  from public, anon;
grant execute on function public.get_brand_workspace_team_capabilities(uuid)
  to authenticated;

create or replace function public.list_brand_workspace_team(p_workspace_id uuid)
returns table (
  entry_type text, entry_id uuid, user_id uuid, email text, role text,
  status text, created_at timestamptz, expires_at timestamptz, version bigint
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_is_owner boolean;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      p_workspace_id, v_actor, 'invite_members', null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;
  select exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) into v_is_owner;
  return query
    select 'member'::text, membership.user_id, membership.user_id,
      account.email::text, membership.role,
      case when membership.revoked_at is null then 'active' else 'revoked' end,
      membership.created_at, null::timestamptz, membership.team_version
    from public.brand_memberships membership
    left join auth.users account on account.id = membership.user_id
    where membership.workspace_id = p_workspace_id
      and (v_is_owner or membership.user_id = v_actor)
    union all
    select 'invitation'::text, invitation.id, null::uuid,
      invitation.invited_email, invitation.role,
      case
        when invitation.status in ('sending', 'pending')
            and invitation.expires_at <= pg_catalog.now() then 'expired'
        else invitation.status
      end,
      invitation.created_at, invitation.expires_at, invitation.version
    from cosign_private.brand_workspace_invitations invitation
    where invitation.workspace_id = p_workspace_id
      and invitation.status in ('sending', 'pending', 'delivery_failed')
    order by 7 desc, 1, 2;
end;
$$;
revoke all on function public.list_brand_workspace_team(uuid)
  from public, anon;
grant execute on function public.list_brand_workspace_team(uuid) to authenticated;

create or replace function public.cancel_brand_workspace_invitation(
  p_workspace_id uuid,
  p_invitation_id uuid,
  p_expected_version bigint,
  p_request_id uuid
)
returns table (invitation_id uuid, status text, version bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_invitation_id is null
      or p_expected_version is null or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_brand_workspace_team_request' using errcode = '22023';
  end if;
  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not cosign_private.brand_workspace_member_has_permission(
      p_workspace_id, v_actor, 'invite_members', null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;
  select * into v_invitation from cosign_private.brand_workspace_invitations invitation
    where invitation.id = p_invitation_id and invitation.workspace_id = p_workspace_id
    for update;
  if not found then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  if v_invitation.status = 'cancelled' then
    return query select v_invitation.id, v_invitation.status, v_invitation.version;
    return;
  end if;
  if v_invitation.version <> p_expected_version then
    raise exception 'brand_workspace_team_version_changed' using errcode = '40001';
  end if;
  if v_invitation.status not in ('sending', 'pending', 'delivery_failed') then
    raise exception 'brand_workspace_invitation_unavailable' using errcode = '42501';
  end if;
  update cosign_private.brand_workspace_invitations invitation set
    token_hash = null, status = 'cancelled', updated_at = pg_catalog.now(),
    version = invitation.version + 1
    where invitation.id = p_invitation_id returning * into v_invitation;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_workspace_invitation_cancelled', 'brand_workspace_invitation',
    v_invitation.id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id)
  );
  return query select v_invitation.id, v_invitation.status, v_invitation.version;
end;
$$;
revoke all on function public.cancel_brand_workspace_invitation(uuid, uuid, bigint, uuid)
  from public, anon;
grant execute on function public.cancel_brand_workspace_invitation(uuid, uuid, bigint, uuid)
  to authenticated;

create or replace function public.issue_brand_workspace_invitation(
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_email text,
  p_role text,
  p_request_id uuid,
  p_token_hash text
)
returns table (
  invitation_id uuid, invited_email text, role text, status text,
  expires_at timestamptz, should_send boolean
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
  v_invitation cosign_private.brand_workspace_invitations%rowtype;
  v_existing_user uuid;
begin
  if p_workspace_id is null or p_actor_user_id is null or p_request_id is null
      or p_role is distinct from 'member' or p_token_hash is null
      or p_token_hash !~ '^[0-9a-f]{64}$' or p_email is null
      or pg_catalog.char_length(v_email) not between 3 and 320
      or v_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'invalid_brand_workspace_invitation' using errcode = '22023';
  end if;
  perform 1 from public.brand_workspaces workspace
    where workspace.id = p_workspace_id for update;
  if not found or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_actor_user_id and membership.revoked_at is null
      and (
        membership.role = 'owner'
        or exists (
          select 1 from public.brand_workspace_member_access access
          where access.workspace_id = membership.workspace_id
            and access.user_id = membership.user_id
            and access.can_invite_members
        )
      )
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;
  select * into v_invitation from cosign_private.brand_workspace_invitations invitation
    where invitation.invited_by_user_id = p_actor_user_id
      and invitation.request_id = p_request_id for update;
  if found then
    if v_invitation.workspace_id <> p_workspace_id
        or v_invitation.invited_email <> v_email or v_invitation.role <> p_role then
      raise exception 'brand_workspace_invitation_request_conflict' using errcode = '23505';
    end if;
    if v_invitation.status in ('sending', 'pending')
        and v_invitation.expires_at <= pg_catalog.now() then
      update cosign_private.brand_workspace_invitations invitation set
        status = 'expired', token_hash = null,
        updated_at = pg_catalog.now(), version = invitation.version + 1
        where invitation.id = v_invitation.id returning * into v_invitation;
    elsif v_invitation.status = 'sending'
        and v_invitation.updated_at < pg_catalog.now() - interval '5 minutes' then
      update cosign_private.brand_workspace_invitations invitation set
        status = 'delivery_failed', token_hash = null,
        updated_at = pg_catalog.now(), version = invitation.version + 1
        where invitation.id = v_invitation.id returning * into v_invitation;
    end if;
    return query select v_invitation.id, v_invitation.invited_email,
      v_invitation.role, v_invitation.status, v_invitation.expires_at, false;
    return;
  end if;
  select account.id into v_existing_user from auth.users account
    where pg_catalog.lower(account.email) = v_email limit 1;
  if v_existing_user is not null then
    if exists (select 1 from public.creator_accounts account
        where account.user_id = v_existing_user)
        or exists (select 1 from cosign_private.staff_accounts staff
          where staff.user_id = v_existing_user and staff.revoked_at is null) then
      raise exception 'account_role_conflict' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.brand_memberships membership
        where membership.workspace_id = p_workspace_id
          and membership.user_id = v_existing_user and membership.revoked_at is null) then
      raise exception 'brand_workspace_member_already_active' using errcode = '23505';
    end if;
  end if;
  update cosign_private.brand_workspace_invitations invitation set
    status = 'superseded', token_hash = null, updated_at = pg_catalog.now(),
    version = invitation.version + 1
    where invitation.workspace_id = p_workspace_id
      and invitation.invited_email = v_email
      and invitation.status in ('sending', 'pending');
  insert into cosign_private.brand_workspace_invitations (
    workspace_id, invited_email, invited_by_user_id, role,
    request_id, token_hash, status, expires_at
  ) values (
    p_workspace_id, v_email, p_actor_user_id, p_role,
    p_request_id, p_token_hash, 'sending', pg_catalog.now() + interval '7 days'
  ) returning * into v_invitation;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    p_actor_user_id, 'brand_workspace_invitation_issued', 'brand_workspace_invitation',
    v_invitation.id, p_request_id,
    pg_catalog.jsonb_build_object('workspace_id', p_workspace_id, 'role', p_role)
  );
  return query select v_invitation.id, v_invitation.invited_email,
    v_invitation.role, v_invitation.status, v_invitation.expires_at, true;
end;
$$;
revoke all on function public.issue_brand_workspace_invitation(uuid, uuid, text, text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.issue_brand_workspace_invitation(uuid, uuid, text, text, uuid, text)
  to service_role;

-- State transitions are the write boundary for applicant review/acceptance.
-- This trigger also protects RPCs introduced after this migration.
create function cosign_private.guard_brand_application_review_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
begin
  if new.state is not distinct from old.state or v_actor is null
      or v_actor = new.creator_user_id then
    return new;
  end if;
  select * into v_campaign from public.campaigns campaign
    where campaign.id = new.campaign_id;
  if v_campaign.id is null or not cosign_private.brand_workspace_member_has_permission(
      v_campaign.brand_workspace_id, v_actor, 'review_applications', v_campaign.id
  ) then
    raise exception 'brand_application_review_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_application_review_scope()
  from public, anon, authenticated;
create trigger campaign_application_review_scope_guard
  before update of state on public.campaign_applications
  for each row execute function cosign_private.guard_brand_application_review_scope();

create function cosign_private.guard_brand_deliverable_review_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
begin
  if new.state is not distinct from old.state or v_actor is null then
    return new;
  end if;
  select * into v_deal from public.deals deal where deal.id = new.deal_id;
  if v_deal.id is null or v_actor = v_deal.creator_user_id then
    return new;
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
    raise exception 'brand_deliverable_review_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_deliverable_review_scope()
  from public, anon, authenticated;
create trigger deal_deliverable_review_scope_guard
  before update of state on public.deal_deliverables
  for each row execute function cosign_private.guard_brand_deliverable_review_scope();

create function cosign_private.guard_brand_deal_message_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_deal public.deals%rowtype;
begin
  if auth.uid() is null then return new; end if;
  select * into v_deal from public.deals deal where deal.id = new.deal_id;
  if v_deal.id is null or new.sender_user_id = v_deal.creator_user_id then
    return new;
  end if;
  if new.sender_user_id <> auth.uid() or not
      cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, auth.uid(), 'message_creators', v_deal.campaign_id
      ) then
    raise exception 'brand_creator_messaging_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_deal_message_scope()
  from public, anon, authenticated;
create trigger deal_private_message_brand_scope_guard
  before insert on public.deal_private_messages
  for each row execute function cosign_private.guard_brand_deal_message_scope();

create function cosign_private.guard_brand_campaign_message_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_campaign public.campaigns%rowtype;
begin
  if auth.uid() is null or new.sender_role = 'creator' then return new; end if;
  if new.sender_user_id <> auth.uid() then
    raise exception 'campaign_message_sender_mismatch' using errcode = '42501';
  end if;
  select * into v_campaign from public.campaigns campaign
    where campaign.id = new.campaign_id;
  if v_campaign.id is null or not cosign_private.brand_workspace_member_has_permission(
      v_campaign.brand_workspace_id, auth.uid(), 'message_creators', v_campaign.id
  ) then
    raise exception 'brand_creator_messaging_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_campaign_message_scope()
  from public, anon, authenticated;
create trigger campaign_room_message_brand_scope_guard
  before insert on public.campaign_room_messages
  for each row execute function cosign_private.guard_brand_campaign_message_scope();


