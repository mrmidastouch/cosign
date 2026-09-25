do $$
begin
  if has_function_privilege('anon',
      'public.get_brand_applicant(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_brand_applicant(uuid,uuid)', 'execute') then
    raise exception 'exact applicant reader grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := current_setting('cosign.test.shop_application_id')::uuid;
  v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
  v_detail record;
  v_list record;
begin
  select * into v_detail
    from public.get_brand_applicant(v_application, v_campaign);
  select * into v_list
    from public.list_brand_applicants(v_campaign)
    where application_id = v_application;
  if v_detail.application_id is null or v_list.application_id is null
      or to_jsonb(v_detail) <> to_jsonb(v_list) then
    raise exception 'exact applicant differs from the scoped queue';
  end if;
  begin
    perform * from public.get_brand_applicant(
      v_application, 'ffffffff-ffff-ffff-ffff-ffffffffffff');
    raise exception 'cross-campaign applicant detail was returned';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_application_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_brand_applicant(null, v_campaign);
    raise exception 'null applicant ID was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_applicant_detail' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  perform * from public.get_brand_applicant(
    current_setting('cosign.test.shop_application_id')::uuid,
    current_setting('cosign.test.shop_id')::uuid);
  raise exception 'Creator read a Brand applicant detail';
exception when insufficient_privilege then
  if sqlerrm <> 'brand_application_unavailable' then raise; end if;
end;
$$;
reset role;

begin;
update public.brand_memberships set revoked_at = now()
  where user_id = '00000000-0000-0000-0000-000000000006';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
begin
  perform * from public.get_brand_applicant(
    current_setting('cosign.test.shop_application_id')::uuid,
    current_setting('cosign.test.shop_id')::uuid);
  raise exception 'revoked Brand member read applicant detail';
exception when insufficient_privilege then
  if sqlerrm <> 'brand_application_unavailable' then raise; end if;
end;
$$;
rollback;

select 'brand_applicant_detail PASS' as result;
