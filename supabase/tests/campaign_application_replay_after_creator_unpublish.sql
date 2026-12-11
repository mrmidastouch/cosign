-- Exact retries confirm a previously committed application even if its
-- Creator profile is unpublished before the client receives the response.
-- New submissions remain blocked until the Creator profile is published.
begin;

select set_config('cosign.test.shop_id', id::text, true)
  from public.campaigns
  where create_request_id = 'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.application_id', application_id::text, true)
  from cosign_private.application_submit_requests
  where actor_user_id = '00000000-0000-0000-0000-000000000001'
    and request_id = 'd0000000-0000-0000-0000-000000000007';

update public.profiles
set published_at = null
where id = (
  select profile_id from public.creator_accounts
  where user_id = '00000000-0000-0000-0000-000000000001'
);

select set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true
);
set local role authenticated;
do $$
declare
  v_application_id uuid;
  v_shop_id uuid := current_setting('cosign.test.shop_id')::uuid;
  v_expected_application_id uuid := current_setting('cosign.test.application_id')::uuid;
begin
  v_application_id := public.submit_campaign_application(
    v_shop_id,
    1,
    array['30000000-0000-0000-0000-000000000001'::uuid],
    'I can make a Shop demo.',
    'd0000000-0000-0000-0000-000000000007'
  );
  if v_application_id <> v_expected_application_id then
    raise exception 'exact retry did not return the committed application';
  end if;

  begin
    perform public.submit_campaign_application(
      v_shop_id,
      1,
      array['30000000-0000-0000-0000-000000000001'::uuid],
      'A new request while unpublished.',
      'd0000000-0000-0000-0000-000000009999'
    );
    raise exception 'new application was accepted from an unpublished profile'
      using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_not_ready' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if exists (
    select 1 from cosign_private.application_submit_requests
    where actor_user_id = '00000000-0000-0000-0000-000000000001'
      and request_id = 'd0000000-0000-0000-0000-000000009999'
  ) then
    raise exception 'ineligible new request was recorded';
  end if;
end;
$$;
rollback;
