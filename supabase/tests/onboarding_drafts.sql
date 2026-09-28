-- Run after the identity, signup, and onboarding draft migrations.
do $$
begin
  if has_table_privilege('anon', 'public.creator_onboarding_drafts', 'select')
      or has_table_privilege('anon', 'public.brand_onboarding_drafts', 'select') then
    raise exception 'anonymous draft read grant exists';
  end if;
  if has_column_privilege('authenticated',
      'public.creator_onboarding_drafts', 'revision', 'update')
      or has_column_privilege('authenticated',
      'public.brand_onboarding_drafts', 'owner_user_id', 'update') then
    raise exception 'client can rewrite draft version or owner';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
insert into public.creator_onboarding_drafts (
  profile_id, owner_user_id, current_screen, experience, campaign_types
)
select profile_id, user_id, 'CON-ONB-002', 'Getting started', array['ugc']
from public.creator_accounts
where user_id = '00000000-0000-0000-0000-000000000005';

do $$
declare
  v_profile_id uuid;
begin
  select profile_id into v_profile_id from public.creator_accounts
    where user_id = auth.uid();
  if (select revision from public.creator_onboarding_drafts
      where profile_id = v_profile_id) <> 1 then
    raise exception 'creator draft not created at revision 1';
  end if;
  update public.creator_onboarding_drafts
    set current_screen = 'CON-ONB-003', niches = array['beauty']
    where profile_id = v_profile_id and revision = 1;
  if (select revision from public.creator_onboarding_drafts
      where profile_id = v_profile_id) <> 2 then
    raise exception 'creator draft revision did not advance';
  end if;
  update public.creator_onboarding_drafts
    set niches = array['stale overwrite']
    where profile_id = v_profile_id and revision = 1;
  if (select niches from public.creator_onboarding_drafts
      where profile_id = v_profile_id) <> array['beauty'] then
    raise exception 'stale creator save overwrote the latest draft';
  end if;
  begin
    update public.creator_onboarding_drafts
      set creative_signature = array['a', 'b', 'c', 'd', 'e', 'f']
      where profile_id = v_profile_id;
    raise exception 'sixth Creative Signature trait was accepted';
  exception when check_violation then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.creator_onboarding_drafts) <> 0 then
    raise exception 'brand user can read creator draft';
  end if;
  update public.creator_onboarding_drafts set bio = 'cross-account write';
  if found then
    raise exception 'brand user changed creator draft';
  end if;
  begin
    insert into public.creator_onboarding_drafts (profile_id, owner_user_id)
      select profile_id, created_by_user_id
      from public.brand_workspaces
      where created_by_user_id = auth.uid();
    raise exception 'brand profile was accepted as creator draft';
  exception when foreign_key_violation then null;
  end;
end;
$$;

insert into public.brand_onboarding_drafts (
  profile_id, owner_user_id, current_screen, work_email, campaign_types
)
select profile_id, created_by_user_id, 'BR-ONB-002', 'team@example.com',
       array['tiktok_shop', 'meta_ads']
from public.brand_workspaces
where created_by_user_id = '00000000-0000-0000-0000-000000000006';

do $$
begin
  if (select count(*) from public.brand_onboarding_drafts) <> 2 then
    raise exception 'brand owner cannot resume drafts for both workspaces';
  end if;
  begin
    update public.brand_onboarding_drafts
      set current_screen = 'CON-ONB-001';
    raise exception 'creator screen accepted in brand flow';
  exception when check_violation then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.brand_onboarding_drafts) <> 0 then
    raise exception 'creator user can read brand draft';
  end if;
end;
$$;
reset role;

update public.profiles set published_at = now()
where id = (select profile_id from public.creator_accounts
            where user_id = '00000000-0000-0000-0000-000000000005');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  update public.creator_onboarding_drafts set bio = 'after completion';
  if found then
    raise exception 'published creator draft was edited';
  end if;
end;
$$;
reset role;

select 'onboarding_drafts PASS' as result;
