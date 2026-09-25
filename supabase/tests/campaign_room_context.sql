do $$
begin
  if has_function_privilege('anon',
      'public.get_campaign_room_context(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_campaign_room_context(uuid)', 'execute') then
    raise exception 'room context grants are wrong';
  end if;
end;
$$;

-- A Brand member may read the current campaign brief.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_context record;
begin
  select * into v_context from public.get_campaign_room_context(
    current_setting('cosign.test.shop_id')::uuid);
  if v_context.campaign_id <> current_setting('cosign.test.shop_id')::uuid
      or v_context.campaign_type <> 'tiktok_shop'
      or v_context.archived then
    raise exception 'Brand room context is wrong';
  end if;
end;
$$;
reset role;

-- An accepted Creator can read the same room, even after the public
-- listing is archived, while a passed applicant cannot.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select campaign_type from public.get_campaign_room_context(
    current_setting('cosign.test.shop_id')::uuid)) <> 'tiktok_shop' then
    raise exception 'accepted Creator room context missing';
  end if;
  begin
    perform * from public.get_campaign_room_context(
      current_setting('cosign.test.ugc_id')::uuid);
    raise exception 'Creator read unrelated room context';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_campaign_room_context(
      current_setting('cosign.test.shop_id')::uuid);
    raise exception 'passed applicant read room context';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_campaign_room_context(
      current_setting('cosign.test.shop_id')::uuid);
    raise exception 'revoked Brand member read room context';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

begin;
update public.campaigns set state = 'archived',
  application_intake = 'closed'
  where id = current_setting('cosign.test.shop_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
begin
  if (select archived from public.get_campaign_room_context(
    current_setting('cosign.test.shop_id')::uuid)) is not true then
    raise exception 'Creator archived room context missing';
  end if;
end;
$$;
rollback;
