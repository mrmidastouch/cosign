-- Screen public Creator and Brand profile text. Rules are approved separately
-- for each role. Draft bodies and private contact data stay outside the filter.
create table cosign_private.public_profile_text_filter_rules (
  profile_kind public.cosign_profile_kind not null,
  phrase text not null check (
    pg_catalog.char_length(phrase) between 3 and 120
    and phrase = cosign_private.normalize_creator_circle_message_for_filter(phrase)
  ),
  approval_reference text not null check (
    pg_catalog.char_length(pg_catalog.btrim(approval_reference)) between 1 and 160
  ),
  created_at timestamptz not null default pg_catalog.now(),
  primary key (profile_kind, phrase)
);

alter table cosign_private.public_profile_text_filter_rules enable row level security;
revoke all on table cosign_private.public_profile_text_filter_rules from public, anon, authenticated;

create function cosign_private.public_profile_text_matches_rule(
  p_kind public.cosign_profile_kind, p_fields text[]
)
returns boolean language sql stable set search_path = ''
as $$
  select exists (
    select 1 from pg_catalog.unnest(p_fields) field(content)
    join cosign_private.public_profile_text_filter_rules rule
      on rule.profile_kind = p_kind and pg_catalog.strpos(
        ' ' || cosign_private.normalize_creator_circle_message_for_filter(field.content) || ' ',
        ' ' || rule.phrase || ' '
      ) > 0
  )
$$;

create function cosign_private.filter_public_profile_text()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_identity text[];
  v_content text[];
  v_details text[];
  v_publication boolean := new.published_at is not null;
begin
  if tg_op = 'UPDATE' then
    -- Unpublishing and approved erasure must be able to remove public data.
    if new.published_at is null then return new; end if;
    v_publication := v_publication and old.published_at is null;
  end if;

  if tg_op = 'INSERT' or v_publication then
    v_identity := array[new.display_name, new.handle];
  else
    v_identity := array[
      case when new.display_name is distinct from old.display_name then new.display_name end,
      case when new.handle is distinct from old.handle then new.handle end
    ];
  end if;
  if cosign_private.public_profile_text_matches_rule(new.kind, v_identity) then
    raise exception 'profile_public_identity_filtered' using errcode = '22023';
  end if;
  if new.published_at is null then return new; end if;

  if v_publication then
    if new.kind = 'creator' then
      select array[detail.experience] || detail.campaign_types || detail.niches || detail.creative_signature
        into v_details from public.creator_profile_details detail where detail.profile_id = new.id;
    else
      select array[detail.industry, detail.about, detail.partnership_goal] || detail.campaign_types
        into v_details from public.brand_profile_details detail where detail.profile_id = new.id;
    end if;
    v_content := array[new.bio] || coalesce(v_details, array[]::text[]);
  elsif new.bio is distinct from old.bio then
    v_content := array[new.bio];
  end if;
  if cosign_private.public_profile_text_matches_rule(new.kind, v_content) then
    raise exception 'profile_public_content_filtered' using errcode = '22023';
  end if;
  return new;
end;
$$;

create function cosign_private.filter_public_profile_details()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_kind public.cosign_profile_kind;
  v_content text[];
begin
  select profile.kind into v_kind from public.profiles profile
  where profile.id = new.profile_id and profile.published_at is not null;
  if not found then return new; end if;

  if tg_table_name = 'creator_profile_details' then
    if tg_op = 'INSERT' then
      v_content := array[new.experience] || new.campaign_types || new.niches || new.creative_signature;
    else
      v_content := array[case when new.experience is distinct from old.experience then new.experience end]
        || case when new.campaign_types is distinct from old.campaign_types then new.campaign_types end
        || case when new.niches is distinct from old.niches then new.niches end
        || case when new.creative_signature is distinct from old.creative_signature then new.creative_signature end;
    end if;
  else
    if tg_op = 'INSERT' then
      v_content := array[new.industry, new.about, new.partnership_goal] || new.campaign_types;
    else
      v_content := array[
        case when new.industry is distinct from old.industry then new.industry end,
        case when new.about is distinct from old.about then new.about end,
        case when new.partnership_goal is distinct from old.partnership_goal then new.partnership_goal end
      ] || case when new.campaign_types is distinct from old.campaign_types then new.campaign_types end;
    end if;
  end if;
  if cosign_private.public_profile_text_matches_rule(v_kind, v_content) then
    raise exception 'profile_public_content_filtered' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function cosign_private.public_profile_text_matches_rule(public.cosign_profile_kind, text[])
  from public, anon, authenticated;
revoke all on function cosign_private.filter_public_profile_text() from public, anon, authenticated;
revoke all on function cosign_private.filter_public_profile_details() from public, anon, authenticated;

create trigger profiles_screen_public_text
before insert or update of handle, display_name, bio, published_at on public.profiles
for each row execute function cosign_private.filter_public_profile_text();

create trigger creator_profile_details_screen_public_text
before insert or update of experience, campaign_types, niches, creative_signature on public.creator_profile_details
for each row execute function cosign_private.filter_public_profile_details();

create trigger brand_profile_details_screen_public_text
before insert or update of industry, about, partnership_goal, campaign_types on public.brand_profile_details
for each row execute function cosign_private.filter_public_profile_details();

-- A rule added after signup can flag an identity that was saved while private.
-- Let the current owner correct the exact unpublished identity and keep the draft.
create function public.update_my_onboarding_profile_identity(
  p_profile_id uuid, p_expected_revision bigint, p_handle text, p_display_name text,
  p_workspace_id uuid default null
)
returns bigint language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_handle text := pg_catalog.btrim(p_handle);
  v_name text := pg_catalog.btrim(p_display_name);
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_profile_id is null or p_expected_revision is null or p_expected_revision < 1
      or v_handle is null or pg_catalog.char_length(v_handle) not between 1 and 80
      or v_name is null or pg_catalog.char_length(v_name) not between 1 and 120 then
    raise exception 'invalid_onboarding_profile_identity' using errcode = '22023';
  end if;

  select * into v_profile from public.profiles profile
  where profile.id = p_profile_id and profile.owner_user_id = v_actor and profile.published_at is null
  for update;
  if not found or not (
    (v_profile.kind = 'creator' and p_workspace_id is null and exists (
      select 1 from public.creator_accounts account
      where account.profile_id = p_profile_id and account.user_id = v_actor
        and account.onboarding_state = 'in_progress'
    )) or (v_profile.kind = 'brand' and exists (
      select 1 from public.brand_workspaces workspace
      join public.brand_memberships member on member.workspace_id = workspace.id
      where workspace.id = p_workspace_id and workspace.profile_id = p_profile_id
        and workspace.created_by_user_id = v_actor
        and member.user_id = v_actor and member.role = 'owner' and member.revoked_at is null
    ))
  ) then
    raise exception 'onboarding_profile_identity_unavailable' using errcode = '42501';
  end if;

  if cosign_private.public_profile_text_matches_rule(v_profile.kind, array[v_handle, v_name]) then
    raise exception 'profile_public_identity_filtered' using errcode = '22023';
  end if;
  if v_profile.handle = v_handle and v_profile.display_name = v_name then
    return v_profile.profile_revision;
  end if;
  if v_profile.profile_revision <> p_expected_revision then
    raise exception 'onboarding_profile_identity_changed' using errcode = '40001';
  end if;

  update public.profiles profile
  set handle = v_handle, display_name = v_name, profile_revision = p_expected_revision + 1
  where profile.id = p_profile_id;
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
  values (v_actor, 'onboarding_profile_identity_updated', 'profile', p_profile_id,
    pg_catalog.jsonb_build_object('revision', p_expected_revision + 1));
  return p_expected_revision + 1;
end;
$$;

revoke all on function public.update_my_onboarding_profile_identity(uuid, bigint, text, text, uuid)
  from public, anon;
grant execute on function public.update_my_onboarding_profile_identity(uuid, bigint, text, text, uuid)
  to authenticated;
