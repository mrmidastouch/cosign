-- Run after creator_progression_ledger.sql and the Creator rank-path migration.
begin;
insert into auth.users (id) values
  ('c0000000-0000-0000-0000-000000000064'),
  ('c0000000-0000-0000-0000-000000000065');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('c1000000-0000-0000-0000-000000000064','creator','rank_path_creator','Rank Path','c0000000-0000-0000-0000-000000000064'),
  ('c1000000-0000-0000-0000-000000000065','brand','rank_path_brand','Brand','c0000000-0000-0000-0000-000000000065');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('c0000000-0000-0000-0000-000000000064','c1000000-0000-0000-0000-000000000064','complete');

do $$ begin
  if has_function_privilege('anon','public.get_my_creator_rank_path()','execute')
      or not has_function_privilege('authenticated','public.get_my_creator_rank_path()','execute')
      or has_table_privilege('authenticated','cosign_private.creator_rank_milestones','select') then
    raise exception 'rank path grants expose private configuration';
  end if;
end; $$;

-- A fresh account sees an explicit empty path while no milestones are active.
-- Seed this test's own ladder because the preceding Circle suite leaves a
-- different test ladder in the shared disposable database.
delete from cosign_private.creator_rank_milestones;
insert into cosign_private.creator_rank_milestones (
  rank_key, display_name, credits_required, sort_order, private_campaign_access, active
) values
  ('base','Base',0,1,false,true),
  ('builder','Builder',100,2,false,true),
  ('leader','Leader',250,3,false,true);
update cosign_private.creator_rank_milestones set active = false;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000064',false);
set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_rank_path();
  if p.credits_balance <> 0 or p.private_campaign_access
      or p.rank_path <> '[]'::jsonb then
    raise exception 'unconfigured rank path showed an invented rank or unlock';
  end if;
end;
$$;
reset role;

update cosign_private.creator_rank_milestones set active = true;

-- The full ladder is ordered by the configured thresholds and shows only this
-- Creator’s verified balance. Existing test fixtures give user 061 100 credits.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000061',false);
set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_rank_path();
  if p.credits_balance <> 100 or p.private_campaign_access
      or jsonb_array_length(p.rank_path) <> 3
      or p.rank_path -> 0 ->> 'rank_key' <> 'base'
      or p.rank_path -> 1 ->> 'rank_key' <> 'builder'
      or (p.rank_path -> 1 ->> 'credits_required')::integer <> 100
      or p.rank_path -> 2 ->> 'rank_key' <> 'leader' then
    raise exception 'rank path did not return the active configured ladder';
  end if;
end;
$$;
reset role;

-- Another Creator sees the same public-to-Creators configuration, but only
-- their own balance and access state.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000064',false);
set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_rank_path();
  if p.credits_balance <> 0 or p.private_campaign_access
      or jsonb_array_length(p.rank_path) <> 3 then
    raise exception 'rank path leaked another Creator’s balance or access';
  end if;
end;
$$;
reset role;

-- The RPC has no caller-supplied user ID and the Creator-only helper rejects a
-- completed Brand account.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000065',false);
set role authenticated;
do $$ begin
  begin
    perform * from public.get_my_creator_rank_path();
    raise exception 'Brand account read Creator rank path';
  exception when insufficient_privilege then null;
  end;
end; $$;
reset role;

rollback;
