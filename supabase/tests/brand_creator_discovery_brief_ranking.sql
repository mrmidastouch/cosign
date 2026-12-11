-- Run after 20261113000400 on a disposable migration-chain database.
begin;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', true);

do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_discoverable_creators_ranked_by_brief(uuid,uuid,integer,text,text,integer,text,timestamptz,uuid,integer)',
      'execute')
    or not has_function_privilege('authenticated',
      'public.list_brand_discoverable_creators_ranked_by_brief(uuid,uuid,integer,text,text,integer,text,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'Ranked Creator discovery grants are wrong';
  end if;
end;
$$;

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  latest_version, published_version, published_at,
  created_by_user_id, create_request_id
) values
  ('c4000000-0000-4000-8000-000000000001',
   '20000000-0000-0000-0000-000000000001', 'ugc', 'public', 'draft',
   'closed', 1, null, null,
   '00000000-0000-0000-0000-000000000002',
   'd4000000-0000-4000-8000-000000000001'),
  ('c4000000-0000-4000-8000-000000000002',
   '20000000-0000-0000-0000-000000000001', 'ugc', 'public', 'draft',
   'closed', 1, null, null,
   '00000000-0000-0000-0000-000000000002',
   'd4000000-0000-4000-8000-000000000002');
insert into public.campaign_versions (
  campaign_id, version, kind, title, brief, requirements,
  deliverables_summary, account_requirements
) values
  ('c4000000-0000-4000-8000-000000000001', 1, 'ugc',
   'Published beauty brief', 'beauty skincare tutorials',
   'editing video', null, null),
  ('c4000000-0000-4000-8000-000000000001', 2, 'ugc',
   'Unpublished gaming edit', 'gaming streams', null, null, null),
  ('c4000000-0000-4000-8000-000000000002', 1, 'ugc',
   'Unpublished draft', 'beauty skincare tutorials editing video',
   null, null, null);
insert into public.campaign_ugc_details (
  campaign_id, version, kind, creator_account_setup,
  follower_minimum, account_age_minimum
) values (
  'c4000000-0000-4000-8000-000000000001', 1, 'ugc',
  'new_account', 0, null
);
update public.campaigns
set state = 'published', application_intake = 'open',
    published_version = 1, published_at = now(), latest_version = 2
where id = 'c4000000-0000-4000-8000-000000000001';

update public.profiles set published_at = now()
  where id = '10000000-0000-0000-0000-000000000002';
insert into auth.users (id) values
  ('a4000000-0000-4000-8000-000000000094'),
  ('a4000000-0000-4000-8000-000000000095'),
  ('a4000000-0000-4000-8000-000000000096'),
  ('a4000000-0000-4000-8000-000000000097'),
  ('a4000000-0000-4000-8000-000000000098');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('b4000000-0000-4000-8000-000000000094', 'creator',
    'ranked_beauty', 'Ranked Beauty',
    'a4000000-0000-4000-8000-000000000094', now() - interval '4 days'),
  ('b4000000-0000-4000-8000-000000000095', 'creator',
    'ranked_beauty_two', 'Ranked Beauty Two',
    'a4000000-0000-4000-8000-000000000095', now() - interval '3 days'),
  ('b4000000-0000-4000-8000-000000000096', 'creator',
    'ranked_other', 'Ranked Other',
    'a4000000-0000-4000-8000-000000000096', now() - interval '2 days'),
  ('b4000000-0000-4000-8000-000000000097', 'creator',
    'ranked_incomplete', 'Ranked Incomplete',
    'a4000000-0000-4000-8000-000000000097', now() - interval '1 day');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('a4000000-0000-4000-8000-000000000094', 'b4000000-0000-4000-8000-000000000094', 'complete'),
  ('a4000000-0000-4000-8000-000000000095', 'b4000000-0000-4000-8000-000000000095', 'complete'),
  ('a4000000-0000-4000-8000-000000000096', 'b4000000-0000-4000-8000-000000000096', 'complete'),
  ('a4000000-0000-4000-8000-000000000097', 'b4000000-0000-4000-8000-000000000097', 'complete');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values
  ('b4000000-0000-4000-8000-000000000094',
    'beauty skincare tutorials editing creator', array['ugc'],
    array['beauty', 'skincare'], array['storytelling'], array[]::text[]),
  ('b4000000-0000-4000-8000-000000000095',
    'beauty skincare tutorials editing creator', array['ugc'],
    array['beauty', 'skincare'], array['storytelling'], array[]::text[]),
  ('b4000000-0000-4000-8000-000000000096',
    'gaming streams creator', array['tiktok_shop'],
    array['gaming'], array['live'], array[]::text[]),
  ('b4000000-0000-4000-8000-000000000097',
    'beauty tutorials editing creator', array['ugc'],
    array[]::text[], array['storytelling'], array[]::text[]);

-- A workspace editor with broad campaign-view capability still cannot rank
-- against one brief until that specific campaign is assigned to them.
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  '20000000-0000-0000-0000-000000000001',
  'a4000000-0000-4000-8000-000000000098', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, updated_by_user_id
) values (
  '20000000-0000-0000-0000-000000000001',
  'a4000000-0000-4000-8000-000000000098', true,
  '00000000-0000-0000-0000-000000000002'
);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := '20000000-0000-0000-0000-000000000001';
  v_campaign uuid := 'c4000000-0000-4000-8000-000000000001';
  v_rows record;
  v_cursor_score integer;
  v_cursor_key text;
  v_cursor_at timestamptz;
  v_cursor_id uuid;
  v_seen uuid[];
  v_paged_seen uuid[] := array[]::uuid[];
  v_count integer := 0;
  v_previous_score integer;
begin
  select pg_catalog.array_agg(creator_profile_id) into v_seen
  from (
    select creator_profile_id from
      public.list_brand_discoverable_creators_ranked_by_brief(
        v_workspace, v_campaign, 1, 'ranked_', null,
        null, null, null, null, 10
      )
  ) ranked;
  if pg_catalog.cardinality(v_seen) <> 4 then
    raise exception 'Brief ranking excluded a published Creator profile';
  end if;
  if (select pg_catalog.count(*) from
      public.list_brand_discoverable_creators_ranked_by_brief(
        v_workspace, v_campaign, 1, 'ranked_', null,
        null, null, null, null, 10
      ) where creator_brief_fit_score = 100) <> 2
    or (select creator_brief_fit_score from
      public.list_brand_discoverable_creators_ranked_by_brief(
        v_workspace, v_campaign, 1, 'ranked_', null,
        null, null, null, null, 10
      ) order by creator_brief_fit_sort_score desc,
        creator_brief_fit_rotation_key asc limit 1) <> 100
    or (select creator_brief_fit_score from
      public.list_brand_discoverable_creators_ranked_by_brief(
        v_workspace, v_campaign, 1, 'ranked_', null,
        null, null, null, null, 10
      ) order by creator_brief_fit_sort_score desc,
        creator_brief_fit_rotation_key asc offset 2 limit 1) <> 0
    or (select creator_brief_fit_score from
      public.list_brand_discoverable_creators_ranked_by_brief(
        v_workspace, v_campaign, 1, 'ranked_', null,
        null, null, null, null, 10
      ) order by creator_brief_fit_sort_score desc,
        creator_brief_fit_rotation_key asc offset 3 limit 1) is not null then
    raise exception 'Fit score or incomplete-profile ordering is incorrect';
  end if;

  if (select count(*) from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, v_campaign, 1, 'ranked_', 'ugc',
      null, null, null, null, 10)) <> 3 then
    raise exception 'Campaign type filter did not remain independent of fit ranking';
  end if;

  loop
    select * into v_rows from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, v_campaign, 1, 'ranked_', null,
      v_cursor_score, v_cursor_key, v_cursor_at, v_cursor_id, 1
    );
    exit when not found;
    if v_rows.creator_profile_id = any(v_paged_seen) then
      raise exception 'Ranked keyset pagination returned a duplicate Creator';
    end if;
    v_count := v_count + 1;
    if v_count > 4 then raise exception 'Ranked pagination did not terminate'; end if;
    if v_count > 1 and v_rows.creator_brief_fit_sort_score > v_previous_score then
      raise exception 'Ranked pagination reversed fit score order';
    end if;
    v_paged_seen := array_append(v_paged_seen, v_rows.creator_profile_id);
    v_previous_score := v_rows.creator_brief_fit_sort_score;
    v_cursor_score := v_rows.creator_brief_fit_sort_score;
    v_cursor_key := v_rows.creator_brief_fit_rotation_key;
    v_cursor_at := v_rows.published_at;
    v_cursor_id := v_rows.creator_profile_id;
  end loop;
  if v_count <> 4 or pg_catalog.cardinality(v_paged_seen) <> 4 then
    raise exception 'Ranked keyset pagination skipped profiles';
  end if;

  begin
    perform * from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, v_campaign, 1, null, null,
      null, '00000000000000000000000000000000', null, null, 1
    );
    raise exception 'Partial ranked cursor was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_discovery_query' then raise; end if;
  end;

  begin
    perform * from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, v_campaign, 2, null, null,
      null, null, null, null, 1
    );
    raise exception 'An unpublished campaign version was accepted';
  exception when no_data_found then
    if sqlerrm <> 'campaign_unavailable' then raise; end if;
  end;

  begin
    perform * from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, 'c4000000-0000-4000-8000-000000000002', 1, null, null,
      null, null, null, null, 1
    );
    raise exception 'An unpublished campaign was accepted';
  exception when no_data_found then
    if sqlerrm <> 'campaign_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'a4000000-0000-4000-8000-000000000098', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := '20000000-0000-0000-0000-000000000001';
  v_campaign uuid := 'c4000000-0000-4000-8000-000000000001';
begin
  begin
    perform * from public.list_brand_discoverable_creators_ranked_by_brief(
      v_workspace, v_campaign, 1, null, null,
      null, null, null, null, 1
    );
    raise exception 'Unassigned Brand editor ranked against a campaign brief';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_discovery_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  '20000000-0000-0000-0000-000000000001',
  'a4000000-0000-4000-8000-000000000098',
  'c4000000-0000-4000-8000-000000000001',
  '00000000-0000-0000-0000-000000000002'
);
set local role authenticated;
do $$
begin
  if (select count(*) from
      public.list_brand_discoverable_creators_ranked_by_brief(
        '20000000-0000-0000-0000-000000000001',
        'c4000000-0000-4000-8000-000000000001', 1, 'ranked_', null,
        null, null, null, null, 10
      )) <> 4 then
    raise exception 'Assigned Brand editor could not rank the assigned campaign';
  end if;
end;
$$;
reset role;
rollback;

select 'brand_creator_discovery_brief_ranking PASS' as result;
