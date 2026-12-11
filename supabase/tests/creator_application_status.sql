-- Run after mark_campaign_application_under_review.sql in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.get_creator_application_status(uuid,integer)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_creator_application_status(uuid,integer)', 'execute')
      or has_table_privilege('authenticated',
        'public.campaign_applications', 'insert,update,delete') then
    raise exception 'Creator application status grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare
  v_status record;
begin
  select * into v_status from public.get_creator_application_status(
    current_setting('cosign.test.shop_id')::uuid, 1);
  if v_status.application_id <> 'ba200000-0000-4000-8000-000000000001'
      or v_status.application_state <> 'under_review'
      or (select count(*) from public.get_creator_application_status(
        current_setting('cosign.test.shop_id')::uuid, 1)) <> 1 then
    raise exception 'Creator cannot read their own application status';
  end if;

  begin
    perform * from public.get_creator_application_status(
      current_setting('cosign.test.shop_id')::uuid, 0);
    raise exception 'invalid application version was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;

  if exists (select 1 from public.get_creator_application_status(
      'ffffffff-ffff-4fff-8fff-ffffffffffff', 1)) then
    raise exception 'missing application returned a status';
  end if;
  if exists (select 1 from public.get_creator_application_status(
      current_setting('cosign.test.shop_id')::uuid, 2)) then
    raise exception 'another application version was disclosed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'ba000000-0000-4000-8000-000000000008', false);
set role authenticated;
do $$
declare
  v_status record;
begin
  select * into v_status from public.get_creator_application_status(
    current_setting('cosign.test.shop_id')::uuid, 1);
  if v_status.application_id <> 'ba200000-0000-4000-8000-000000000008'
      or v_status.application_state <> 'submitted' then
    raise exception 'Creator cannot read their own submitted application';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.get_creator_application_status(
      current_setting('cosign.test.shop_id')::uuid, 1)) then
    raise exception 'Brand member read Creator-only application status';
  end if;
end;
$$;
reset role;

select 'creator_application_status PASS' as result;
