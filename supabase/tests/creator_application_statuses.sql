-- Run after creator_application_status.sql on the disposable campaign fixture.
do $$
begin
  if has_function_privilege('anon',
      'public.get_creator_application_statuses(uuid[],integer[])', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_creator_application_statuses(uuid[],integer[])', 'execute')
      or has_table_privilege('authenticated',
        'public.campaign_applications', 'insert,update,delete') then
    raise exception 'Creator application status batch grants are wrong';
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
  select * into v_status from public.get_creator_application_statuses(
    array[current_setting('cosign.test.shop_id')::uuid,
          'ffffffff-ffff-4fff-8fff-ffffffffffff'::uuid],
    array[1, 1]
  );
  if v_status.campaign_id <> current_setting('cosign.test.shop_id')::uuid
      or v_status.campaign_version <> 1
      or v_status.application_id <> 'ba200000-0000-4000-8000-000000000001'
      or v_status.application_state <> 'under_review'
      or (select count(*) from public.get_creator_application_statuses(
        array[current_setting('cosign.test.shop_id')::uuid,
              'ffffffff-ffff-4fff-8fff-ffffffffffff'::uuid],
        array[1, 1]
      )) <> 1 then
    raise exception 'Creator batch query did not return only their own status';
  end if;

  if exists (select 1 from public.get_creator_application_statuses(
      array[current_setting('cosign.test.shop_id')::uuid], array[2])) then
    raise exception 'Creator batch query disclosed another campaign version';
  end if;

  begin
    perform * from public.get_creator_application_statuses(
      array[current_setting('cosign.test.shop_id')::uuid], array[]::integer[]);
    raise exception 'mismatched arrays were accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;

  begin
    perform * from public.get_creator_application_statuses(
      array[current_setting('cosign.test.shop_id')::uuid,
            current_setting('cosign.test.shop_id')::uuid], array[1, 1]);
    raise exception 'duplicate campaign versions were accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.get_creator_application_statuses(
      array[current_setting('cosign.test.shop_id')::uuid], array[1])) then
    raise exception 'Brand member read Creator-only application statuses';
  end if;
end;
$$;
reset role;

select 'creator_application_statuses PASS' as result;
