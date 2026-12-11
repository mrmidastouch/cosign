begin;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000086'),
  ('00000000-0000-0000-0000-000000000087');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000086', true);
set local role authenticated;
select public.begin_brand_signup('work_email_receipt_qa', 'Work Email Receipt QA');
select public.begin_brand_signup('work_email_receipt_second_draft', 'Second Work Email Draft');
insert into public.brand_onboarding_drafts (profile_id, owner_user_id, current_screen, work_email)
select id, auth.uid(), 'BR-ONB-003', 'team@receipt.example'
from public.profiles where handle in ('work_email_receipt_qa', 'work_email_receipt_second_draft');
select set_config('cosign.test_work_email_profile_id',
  (select id::text from public.profiles where handle = 'work_email_receipt_qa'), true);
select set_config('cosign.test_work_email_second_profile_id',
  (select id::text from public.profiles where handle = 'work_email_receipt_second_draft'), true);
do $$
begin
  if public.brand_work_email_is_verified(current_setting('cosign.test_work_email_profile_id')::uuid) is distinct from false
    or public.brand_work_email_is_verified(current_setting('cosign.test_work_email_second_profile_id')::uuid) is distinct from false then
    raise exception 'an unconsumed Brand draft was reported as verified';
  end if;
end;
$$;
reset role;

do $$
begin
  if has_function_privilege('anon', 'public.consume_brand_work_email_challenge(text)', 'execute')
    or has_function_privilege('authenticated', 'public.consume_brand_work_email_challenge(text)', 'execute')
    or has_table_privilege('authenticated', 'cosign_private.brand_work_email_challenges', 'select')
    or not has_function_privilege('service_role', 'public.consume_brand_work_email_challenge(text)', 'execute')
  then
    raise exception 'challenge receipts must remain private to the trusted worker';
  end if;
end;
$$;

set local role service_role;
do $$
declare
  v_profile_id uuid := current_setting('cosign.test_work_email_profile_id')::uuid;
  v_token_hash text := repeat('a', 64);
begin
  if public.issue_brand_work_email_challenge(
    v_profile_id, '00000000-0000-0000-0000-000000000086', v_token_hash
  ) is distinct from 'team@receipt.example' then
    raise exception 'challenge did not target the saved email';
  end if;
  begin
    perform public.issue_brand_work_email_challenge(
      v_profile_id, '00000000-0000-0000-0000-000000000086', repeat('c', 64));
    raise exception 'a pending challenge lost its resend cooldown';
  exception when raise_exception then
    if sqlerrm <> 'brand_work_email_rate_limited' then raise; end if;
  end;
  if public.consume_brand_work_email_challenge(v_token_hash) is distinct from v_profile_id then
    raise exception 'first consume did not verify the draft';
  end if;
  if public.consume_brand_work_email_challenge(v_token_hash) is distinct from v_profile_id then
    raise exception 'retry did not return the original verification';
  end if;
end;
$$;
reset role;

do $$
declare
  v_profile_id uuid := current_setting('cosign.test_work_email_profile_id')::uuid;
begin
  if (select count(*) from cosign_private.brand_work_email_verifications
      where profile_id = v_profile_id) <> 1
    or (select count(*) from public.audit_events
        where subject_id = v_profile_id and action = 'brand_work_email_verified') <> 1 then
    raise exception 'retry must leave exactly one proof and audit';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  v_profile uuid := current_setting('cosign.test_work_email_profile_id')::uuid;
  v_second_profile uuid := current_setting('cosign.test_work_email_second_profile_id')::uuid;
  v_other_profile uuid;
begin
  if public.brand_work_email_is_verified(v_profile) is distinct from true
    or public.brand_work_email_is_verified(v_second_profile) is distinct from false then
    raise exception 'the consumed proof did not remain limited to its exact draft with the shared email';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000087', true);
  perform public.begin_brand_signup('work_email_receipt_other_owner', 'Other Work Email Owner');
  foreach v_other_profile in array array[v_profile,v_second_profile] loop
    begin
      perform public.brand_work_email_is_verified(v_other_profile);
      raise exception 'an unrelated Brand account read another owner''s draft verification';
    exception when insufficient_privilege then
      if sqlerrm <> 'brand_profile_unavailable' then raise; end if;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000086', true);
end;
$$;
update public.brand_onboarding_drafts set work_email = 'new@receipt.example'
where profile_id in (current_setting('cosign.test_work_email_profile_id')::uuid,
  current_setting('cosign.test_work_email_second_profile_id')::uuid);
do $$
begin
  if public.brand_work_email_is_verified(current_setting('cosign.test_work_email_profile_id')::uuid) is distinct from false then
    raise exception 'the new draft email inherited the old proof before a new challenge';
  end if;
end;
$$;
reset role;

set local role service_role;
do $$
declare
  v_profile_id uuid := current_setting('cosign.test_work_email_profile_id')::uuid;
  v_old_hash text := repeat('a', 64);
  v_new_hash text := repeat('b', 64);
begin
  begin
    perform public.consume_brand_work_email_challenge(v_old_hash);
    raise exception 'receipt survived a change to the draft email';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_work_email_changed' then raise; end if;
  end;

  if public.issue_brand_work_email_challenge(
    v_profile_id, '00000000-0000-0000-0000-000000000086', v_new_hash
  ) is distinct from 'new@receipt.example' then
    raise exception 'replacement challenge did not target the changed email';
  end if;
  begin
    perform public.consume_brand_work_email_challenge(v_old_hash);
    raise exception 'receipt survived challenge rotation';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_work_email_challenge_invalid' then raise; end if;
  end;
end;
$$;
reset role;

set local role authenticated;
do $$
begin
  if public.brand_work_email_is_verified(current_setting('cosign.test_work_email_profile_id')::uuid) is distinct from false then
    raise exception 'issuing the replacement challenge made its email appear verified';
  end if;
end;
$$;
reset role;

set local role service_role;
do $$
declare
  v_profile_id uuid := current_setting('cosign.test_work_email_profile_id')::uuid;
  v_new_hash text := repeat('b', 64);
begin
  if public.consume_brand_work_email_challenge(v_new_hash) is distinct from v_profile_id then
    raise exception 'rotation prevented verification of the changed email';
  end if;
  if (select send_window_count from cosign_private.brand_work_email_challenges
      where profile_id = v_profile_id) is distinct from 1 then
    raise exception 'a completed challenge carried its resend window into a new email';
  end if;

  update cosign_private.brand_work_email_challenges
    set created_at = now() - interval '31 minutes', expires_at = now() - interval '1 minute'
    where profile_id = v_profile_id;
  begin
    perform public.consume_brand_work_email_challenge(v_new_hash);
    raise exception 'an expired verification link acknowledged a retry';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_work_email_challenge_invalid' then raise; end if;
  end;
end;
$$;
reset role;

set local role authenticated;
do $$
begin
  if public.brand_work_email_is_verified(current_setting('cosign.test_work_email_profile_id')::uuid) is distinct from true
    or public.brand_work_email_is_verified(current_setting('cosign.test_work_email_second_profile_id')::uuid) is distinct from false then
    raise exception 'the replacement proof was missing or crossed into the second draft';
  end if;
end;
$$;

rollback;

select 'brand_work_email_challenge_receipt PASS' as result;
