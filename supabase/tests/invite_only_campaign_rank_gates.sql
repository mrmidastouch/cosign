-- Run after rank-threshold, invite-only publication, outreach-notification,
-- and notification-category migrations in a disposable local database. The
-- final notice assertion covers the Creator /deals route and confirms no
-- email/push delivery category. Posted synthetic Credit rows below exist only
-- in this fixture; no Staging or release reward state is changed.
begin;

-- Test-only readback helper lets the authenticated RPC path assert that a
-- pending/successful receipt does not create offers, messages, audits, notices,
-- or message-notification outbox rows.
create function pg_temp.invite_outreach_write_counts()
returns jsonb
language sql stable security definer set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'offers', (select count(*) from public.campaign_outreach_offers),
    'messages', (select count(*) from public.deal_private_messages),
    'audits', (select count(*) from public.audit_events
      where action = 'campaign_outreach_offer_sent'),
    'message_outbox', (select count(*)
      from cosign_private.deal_message_notification_outbox),
    'notifications', (select count(*) from public.in_app_notifications
      where event_type = 'brand_outreach')
  );
$$;
grant execute on function pg_temp.invite_outreach_write_counts() to authenticated;

do $$
begin
  if has_function_privilege('authenticated',
      'cosign_private.creator_has_private_campaign_access(uuid)', 'execute')
      or has_function_privilege('anon',
        'public.get_brand_creator_invite_eligibility(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_brand_creator_invite_eligibility(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.publish_invite_only_campaign(uuid,integer,uuid)', 'execute') then
    raise exception 'private-campaign function grants are wrong';
  end if;
  if has_function_privilege('anon',
        'public.get_my_creator_outreach_response_receipt(uuid,uuid,public.cosign_outreach_offer_state,text,uuid)', 'execute')
      or has_function_privilege('service_role',
        'public.get_my_creator_outreach_response_receipt(uuid,uuid,public.cosign_outreach_offer_state,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_creator_outreach_response_receipt(uuid,uuid,public.cosign_outreach_offer_state,text,uuid)', 'execute') then
    raise exception 'Creator response receipt grants are wrong';
  end if;
  if has_function_privilege('anon',
        'public.get_my_brand_campaign_outreach_receipt(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)', 'execute')
      or has_function_privilege('service_role',
        'public.get_my_brand_campaign_outreach_receipt(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_my_brand_campaign_outreach_receipt(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)', 'execute') then
    raise exception 'Brand outreach receipt grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.private_rank_workspace', (
  select workspace.id::text
  from public.brand_workspaces workspace
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand'
), true);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', true);
update public.brand_memberships membership
  set role = 'owner', revoked_at = null
  where membership.workspace_id = current_setting(
    'cosign.test.private_rank_workspace')::uuid
    and membership.user_id = '00000000-0000-0000-0000-000000000025';

insert into auth.users (id) values
  ('f1000000-0000-4000-8000-000000000001'),
  ('f1000000-0000-4000-8000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('f1100000-0000-4000-8000-000000000001', 'creator', 'rank_gate_under',
    'Rank Gate Under', 'f1000000-0000-4000-8000-000000000001', now()),
  ('f1100000-0000-4000-8000-000000000002', 'creator', 'rank_gate_featured',
    'Rank Gate Featured', 'f1000000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f1000000-0000-4000-8000-000000000001',
   'f1100000-0000-4000-8000-000000000001', 'complete'),
  ('f1000000-0000-4000-8000-000000000002',
   'f1100000-0000-4000-8000-000000000002', 'complete');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values
  ('f1100000-0000-4000-8000-000000000001', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing}',
    '{https://rank-under.test/work,https://rank-under-portfolio.test/work,https://rank-under-video.test/work}'),
  ('f1100000-0000-4000-8000-000000000002', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing}',
    '{https://rank-featured.test/work,https://rank-featured-portfolio.test/work,https://rank-featured-video.test/work}');

-- These synthetic, immutable ledger entries model the exact boundary around
-- Featured (3,500 Credits) without activating a reward rule or touching a
-- persistent environment.
insert into cosign_private.creator_credit_ledger_entries (
  creator_user_id, entry_type, source_type, source_event_id, amount, reason_code
)
select fixture.user_id, 'award', 'campaign_application_submitted',
  fixture.source_event_id, fixture.target_credits - coalesce(balance.credits, 0),
  'private_rank_gate_test'
from (values
  ('f1000000-0000-4000-8000-000000000001'::uuid,
   'b9300000-0000-4000-8000-000000000097'::uuid, 3499),
  ('f1000000-0000-4000-8000-000000000002'::uuid,
   'b9300000-0000-4000-8000-000000000098'::uuid, 3500)
) as fixture(user_id, source_event_id, target_credits)
left join lateral (
  select coalesce(sum(entry.amount), 0)::integer as credits
  from cosign_private.creator_credit_ledger_entries entry
  join lateral (
    select event.state
    from cosign_private.creator_credit_ledger_events event
    where event.entry_id = entry.entry_id
    order by event.event_id desc limit 1
  ) latest on latest.state = 'posted'
  where entry.creator_user_id = fixture.user_id
) balance on true;
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
select entry.entry_id, 'posted', 'private_rank_gate_test'
from cosign_private.creator_credit_ledger_entries entry
where entry.source_event_id in (
  'b9300000-0000-4000-8000-000000000097',
  'b9300000-0000-4000-8000-000000000098'
);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', true);
set role authenticated;
do $$
declare
  v_workspace uuid;
  v_campaign uuid;
  v_deal uuid;
  v_version integer;
  v_eligibility jsonb;
  v_counts jsonb;
  v_receipt uuid;
  v_message constant text := 'This Featured Creator can receive a private invitation.';
begin
  v_workspace := current_setting('cosign.test.private_rank_workspace')::uuid;
  if v_workspace is null then
    raise exception 'verified Brand fixture missing for private campaign';
  end if;

  v_campaign := public.create_campaign_draft(
    v_workspace, 'ugc', 'invite_only',
    'b9100000-0000-4000-8000-000000000001'
  );
  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id => v_campaign,
      p_expected_version => 1,
      p_request_id => 'b9200000-0000-4000-8000-000000000001',
      p_title => 'QA Rank Gate Private UGC',
      p_brief => 'Invite-only rank boundary regression.',
      p_deliverables_summary => 'One short-form video',
      p_flat_pay_minor => 12500, p_currency_code => 'USD',
      p_posting_model => 'Creator posts', p_usage_terms => 'Staging test terms',
      p_creator_account_setup => 'new_account'
    ) <> 2 then
    raise exception 'private UGC draft did not advance to version 2';
  end if;
  if public.publish_invite_only_campaign(
      v_campaign, 2, 'b9400000-0000-4000-8000-000000000001'
    ) <> 2
      or public.publish_invite_only_campaign(
        v_campaign, 2, 'b9400000-0000-4000-8000-000000000001'
      ) <> 2 then
    raise exception 'private campaign publication was not retry safe';
  end if;
  perform set_config('cosign.test.private_rank_campaign', v_campaign::text, true);

  if (select visibility from public.campaigns where id = v_campaign) <> 'invite_only'
      or (select application_intake from public.campaigns where id = v_campaign) <> 'closed'
      or (select published_version from public.campaigns where id = v_campaign) <> 2 then
    raise exception 'private publication opened public application intake';
  end if;

  v_eligibility := public.get_brand_creator_invite_eligibility(
    v_workspace, 'f1100000-0000-4000-8000-000000000001'
  );
  if v_eligibility ->> 'rank_name' is null
      or v_eligibility ->> 'rank_name' in ('Featured', 'Icon')
      or (v_eligibility ->> 'private_campaign_access')::boolean then
    raise exception 'Creator below Featured was incorrectly marked eligible: %',
      v_eligibility;
  end if;
  v_eligibility := public.get_brand_creator_invite_eligibility(
    v_workspace, 'f1100000-0000-4000-8000-000000000002'
  );
  if v_eligibility ->> 'rank_name' <> 'Featured'
      or not (v_eligibility ->> 'private_campaign_access')::boolean then
    raise exception 'Featured Creator was not marked eligible at 3,500 Credits';
  end if;

  v_version := (select published_version from public.campaigns where id = v_campaign);
  v_counts := pg_temp.invite_outreach_write_counts();
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), v_workspace, v_campaign, v_version,
      'f1100000-0000-4000-8000-000000000002',
      'b9500000-0000-4000-8000-000000000098',
      'b9600000-0000-4000-8000-000000000098',
      '  ' || v_message || E'\n'
    ) is not null then
    raise exception 'pending invitation unexpectedly returned a Deal receipt';
  end if;
  if pg_temp.invite_outreach_write_counts() is distinct from v_counts then
    raise exception 'pending receipt read changed offer/message/audit/outbox counts';
  end if;

  begin
    perform public.send_campaign_outreach_offer(
      auth.uid(), v_workspace, v_campaign, v_version,
      'f1100000-0000-4000-8000-000000000001',
      'b9500000-0000-4000-8000-000000000097',
      'b9600000-0000-4000-8000-000000000097',
      'This under-rank invitation must be denied.'
    );
    raise exception 'under-rank Creator received a private invitation';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_not_eligible_for_private_campaign' then raise; end if;
  end;

  v_deal := public.send_campaign_outreach_offer(
      auth.uid(), v_workspace, v_campaign, v_version,
      'f1100000-0000-4000-8000-000000000002',
      'b9500000-0000-4000-8000-000000000098',
      'b9600000-0000-4000-8000-000000000098',
      '  ' || v_message || E'\n'
    );
  if v_deal is null then
    raise exception 'Featured Creator private invitation was not created';
  end if;
  v_counts := pg_temp.invite_outreach_write_counts();
  v_receipt := public.get_my_brand_campaign_outreach_receipt(
    auth.uid(), v_workspace, v_campaign, v_version,
    'f1100000-0000-4000-8000-000000000002',
    'b9500000-0000-4000-8000-000000000098',
    'b9600000-0000-4000-8000-000000000098', v_message
  );
  if v_receipt is distinct from v_deal then
    raise exception 'exact normalized invitation receipt did not recover the saved Deal';
  end if;
  if pg_temp.invite_outreach_write_counts() is distinct from v_counts then
    raise exception 'successful receipt read changed offer/message/audit/outbox counts';
  end if;

  if public.get_my_brand_campaign_outreach_receipt(
      'f1000000-0000-4000-8000-000000000001', v_workspace, v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message
    ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), 'b0000000-0000-4000-8000-000000000000', v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, 'b0000000-0000-4000-8000-000000000000', v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, v_campaign, v_version + 1,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000001',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000099',
        'b9600000-0000-4000-8000-000000000098', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000099', v_message
      ) is not null
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, v_campaign, v_version,
        'f1100000-0000-4000-8000-000000000002',
        'b9500000-0000-4000-8000-000000000098',
        'b9600000-0000-4000-8000-000000000098', v_message || ' changed'
      ) is not null then
    raise exception 'receipt accepted wrong actor, permission, or mismatched input';
  end if;

  perform set_config('request.jwt.claim.sub',
    'f1000000-0000-4000-8000-000000000001', true);
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), v_workspace, v_campaign, v_version,
      'f1100000-0000-4000-8000-000000000002',
      'b9500000-0000-4000-8000-000000000098',
      'b9600000-0000-4000-8000-000000000098', v_message
    ) is not null then
    raise exception 'receipt was visible to an unrelated authenticated Creator';
  end if;
  perform set_config('request.jwt.claim.sub',
    '00000000-0000-0000-0000-000000000025', true);

  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id => v_campaign,
      p_expected_version => v_version,
      p_request_id => 'b9200000-0000-4000-8000-000000000002',
      p_title => 'QA Rank Gate Private UGC v3',
      p_brief => 'Historical invitation version regression.',
      p_deliverables_summary => 'One short-form video',
      p_flat_pay_minor => 12500, p_currency_code => 'USD',
      p_posting_model => 'Creator posts', p_usage_terms => 'Staging test terms',
      p_creator_account_setup => 'new_account'
    ) <> 3
      or public.publish_invite_only_campaign(
        v_campaign, 3, 'b9400000-0000-4000-8000-000000000002'
      ) <> 3 then
    raise exception 'publishing a newer campaign version after outreach failed';
  end if;

  perform set_config('cosign.test.private_rank_deal', v_deal::text, true);

end;
$$;
reset role;

-- A legitimate post-send Credit reversal drops the Creator below Featured.
-- The invite remains historically recoverable even though rank access changed.
do $$
declare
  v_original_entry uuid;
  v_reversal_entry uuid;
begin
  select entry.entry_id into strict v_original_entry
  from cosign_private.creator_credit_ledger_entries entry
  where entry.source_event_id = 'b9300000-0000-4000-8000-000000000098'
    and entry.entry_type = 'award';
  insert into cosign_private.creator_credit_ledger_entries (
    creator_user_id, entry_type, source_type, source_event_id, amount,
    reason_code, related_entry_id
  ) values (
    'f1000000-0000-4000-8000-000000000002', 'reversal', 'reversal',
    'b9300000-0000-4000-8000-000000000099', -3500,
    'private_rank_gate_test', v_original_entry
  ) returning entry_id into v_reversal_entry;
  insert into cosign_private.creator_credit_ledger_events (
    entry_id, state, actor_user_id, reason_code
  ) values (
    v_reversal_entry, 'pending', '00000000-0000-0000-0000-000000000025',
    'verified_reversal_pending'
  );
  perform cosign_private.transition_creator_credit_entry_internal(
    v_reversal_entry, 'posted', 'private_rank_gate_test',
    '00000000-0000-0000-0000-000000000025'
  );
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', true);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.private_rank_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.private_rank_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.private_rank_deal')::uuid;
  v_eligibility jsonb;
begin
  v_eligibility := public.get_brand_creator_invite_eligibility(
    v_workspace, 'f1100000-0000-4000-8000-000000000002'
  );
  if v_eligibility ->> 'rank_name' in ('Featured', 'Icon')
      or (v_eligibility ->> 'private_campaign_access')::boolean then
    raise exception 'test reversal did not remove current private rank access';
  end if;
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), v_workspace, v_campaign, 2,
      'f1100000-0000-4000-8000-000000000002',
      'b9500000-0000-4000-8000-000000000098',
      'b9600000-0000-4000-8000-000000000098',
      'This Featured Creator can receive a private invitation.'
    ) is distinct from v_deal then
    raise exception 'rank or newer published version blocked historical receipt';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f1000000-0000-4000-8000-000000000001', true);
set role authenticated;
do $$
begin
  begin
    perform public.submit_campaign_application(
      current_setting('cosign.test.private_rank_campaign')::uuid,
      2, '{}'::uuid[], 'Try the public path',
      'b9700000-0000-4000-8000-000000000097'
    );
    raise exception 'private campaign accepted a public application';
  exception when object_not_in_prerequisite_state then null;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'QA Rank Gate Private UGC'
    )) <> 0 then
    raise exception 'invite-only campaign appeared on the public Board';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f1000000-0000-4000-8000-000000000002', true);
set role authenticated;
do $$
declare
  v_card record;
  v_deal uuid := current_setting('cosign.test.private_rank_deal')::uuid;
  v_response text;
  v_request constant uuid := 'b9800000-0000-4000-8000-000000000098';
  v_receipt record;
begin
  select * into v_card from public.list_creator_deal_cards()
    where deal_id = v_deal;
  if not found or v_card.deal_id <> v_deal
      or v_card.deal_origin <> 'brand_outreach'
      or v_card.campaign_id <> current_setting('cosign.test.private_rank_campaign')::uuid
      or v_card.creator_response <> 'pending'
      or v_card.outreach_offer_state <> 'sent' then
    raise exception 'eligible Creator did not receive the exact private deal invitation';
  end if;

  if exists (select 1 from public.get_my_creator_outreach_response_receipt(
      auth.uid(), v_deal, 'sent', 'accept', v_request)) then
    raise exception 'pending response returned a receipt';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', v_request
    );
  if v_response <> 'accepted' then
    raise exception 'Featured Creator could not accept the private invitation';
  end if;
  select * into strict v_receipt from public.get_my_creator_outreach_response_receipt(
    auth.uid(), v_deal, 'sent', 'accept', v_request
  );
  if v_receipt.request_id is distinct from v_request or v_receipt.deal_id is distinct from v_deal
      or v_receipt.expected_state is distinct from 'sent'::public.cosign_outreach_offer_state
      or v_receipt.action is distinct from 'accept' or v_receipt.creator_response is distinct from 'accepted' then
    raise exception 'Creator did not receive the exact historical acceptance';
  end if;
  if exists (select 1 from public.get_my_creator_outreach_response_receipt(
      auth.uid(), v_deal, 'sent', 'accept', 'b9800000-0000-4000-8000-000000000099'))
      or exists (select 1 from public.get_my_creator_outreach_response_receipt(
        auth.uid(), v_deal, 'opened', 'accept', v_request))
      or exists (select 1 from public.get_my_creator_outreach_response_receipt(
        auth.uid(), v_deal, 'sent', 'decline', v_request)) then
    raise exception 'Creator receipt accepted a mismatched request, previous state, or action';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', v_request
    );
  if v_response <> 'accepted' then
    raise exception 'exact acceptance retry did not confirm the same invitation';
  end if;
  begin
    perform public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', 'b9800000-0000-4000-8000-000000000099'
    );
    raise exception 'closed invitation accepted a different request ID';
  exception when raise_exception then
    if sqlerrm <> 'campaign_outreach_response_state_conflict' then
      raise;
    end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f1000000-0000-4000-8000-000000000001', true);
set role authenticated;
do $$
begin
  if exists (select 1 from public.get_my_creator_outreach_response_receipt(
      auth.uid(), current_setting('cosign.test.private_rank_deal')::uuid,
      'sent', 'accept', 'b9800000-0000-4000-8000-000000000098')) then
    raise exception 'unrelated Creator read the original response';
  end if;
end;
$$;
reset role;

-- The Brand recovers the exact original offer after Creator acceptance and
-- publication of version 3. The receipt is still bound to the original v2
-- campaign snapshot, but does not depend on current reply/version state.
do $$
declare
  v_campaign uuid := current_setting('cosign.test.private_rank_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.private_rank_deal')::uuid;
begin
  if (select published_version from public.campaigns where id = v_campaign) <> 3
      or (select creator_response from public.campaign_outreach_offers offer
        join public.deals deal on deal.outreach_offer_id = offer.id
        where deal.id = v_deal) <> 'accepted' then
    raise exception 'historical receipt fixture did not change campaign version and Creator reply';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', true);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.private_rank_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.private_rank_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.private_rank_deal')::uuid;
  v_counts jsonb;
begin
  v_counts := pg_temp.invite_outreach_write_counts();
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), v_workspace, v_campaign, 2,
      'f1100000-0000-4000-8000-000000000002',
      'b9500000-0000-4000-8000-000000000098',
      'b9600000-0000-4000-8000-000000000098',
      'This Featured Creator can receive a private invitation.'
    ) is distinct from v_deal then
    raise exception 'historical exact receipt failed after Creator response/version/rank changes';
  end if;
  if pg_temp.invite_outreach_write_counts() is distinct from v_counts then
    raise exception 'historical receipt changed offer/message/audit/outbox counts';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'f1000000-0000-4000-8000-000000000002', true);
set role authenticated;
do $$
begin
  if not exists (
    select 1 from public.get_my_creator_outreach_response_receipt(
      auth.uid(), current_setting('cosign.test.private_rank_deal')::uuid,
      'sent', 'accept', 'b9800000-0000-4000-8000-000000000098'
    ) receipt where receipt.creator_response = 'accepted'
  ) then
    raise exception 'new published brief displaced the exact Creator response receipt';
  end if;
end;
$$;
reset role;

do $$
begin
  if exists (
    select 1 from public.campaign_outreach_offers offer
    join public.profiles creator on creator.id = offer.creator_profile_id
    where offer.campaign_id = current_setting('cosign.test.private_rank_campaign')::uuid
      and creator.handle = 'rank_gate_under'
  ) then
    raise exception 'under-rank Creator has a private outreach offer';
  end if;
  if (select count(*) from public.campaign_outreach_offers offer
      where offer.campaign_id = current_setting('cosign.test.private_rank_campaign')::uuid
        and offer.creator_profile_id = 'f1100000-0000-4000-8000-000000000002') <> 1
      or (select count(*) from public.in_app_notifications notification
        join public.deals deal on deal.id = notification.deal_id
        join public.campaign_outreach_offers offer
          on offer.id = deal.outreach_offer_id
        where notification.recipient_user_id = 'f1000000-0000-4000-8000-000000000002'
          and notification.recipient_role = 'creator'
          and notification.event_type = 'brand_outreach'
          and notification.source_kind = 'brand_outreach'
          and notification.source_message_id = offer.id
          and notification.campaign_id = deal.campaign_id
          and notification.deal_id = deal.id
          and notification.brand_workspace_id = deal.brand_workspace_id
          and notification.target_path = '/deals'
          and deal.campaign_id = current_setting('cosign.test.private_rank_campaign')::uuid
          and deal.creator_user_id = 'f1000000-0000-4000-8000-000000000002'
          and offer.creator_user_id = 'f1000000-0000-4000-8000-000000000002') <> 1 then
    raise exception 'eligible private invitation did not create one exact in-app invitation notice';
  end if;
  if (select creator_response from public.campaign_outreach_offers
      where id = (select outreach_offer_id from public.deals
        where id = current_setting('cosign.test.private_rank_deal')::uuid)) <> 'accepted'
      or (select stage from public.deals
        where id = current_setting('cosign.test.private_rank_deal')::uuid)
        <> 'accepted_or_outreach'
      or (select state from public.contract_versions
        where deal_id = current_setting('cosign.test.private_rank_deal')::uuid
          and version = 1) <> 'draft_generated'
      or (select count(*) from cosign_private.campaign_outreach_response_requests
        where actor_user_id = 'f1000000-0000-4000-8000-000000000002'
          and request_id = 'b9800000-0000-4000-8000-000000000098') <> 1
      or (select count(*) from public.audit_events
        where actor_user_id = 'f1000000-0000-4000-8000-000000000002'
          and action = 'campaign_outreach_offer_creator_accepted'
          and subject_id = (select outreach_offer_id from public.deals
            where id = current_setting('cosign.test.private_rank_deal')::uuid)) <> 1
      or (select count(*) from public.in_app_notifications notification
        where notification.recipient_user_id = '00000000-0000-0000-0000-000000000025'
          and notification.recipient_role = 'brand'
          and notification.event_type = 'campaign_outreach_response'
          and notification.source_kind = 'outreach_response'
          and notification.deal_id = current_setting('cosign.test.private_rank_deal')::uuid
          and notification.target_path = '/brand/inbox/'
            || current_setting('cosign.test.private_rank_deal')
            || '?workspace='
            || current_setting('cosign.test.private_rank_workspace')) <> 1 then
    raise exception 'Creator acceptance changed the unsigned deal or did not persist once';
  end if;
  if cosign_private.notification_category('brand_outreach', 'creator') is not null
      or cosign_private.notification_email_category(
        'brand_outreach', 'creator'
      ) is not null then
    raise exception 'Brand invitation unexpectedly has an email or push delivery category';
  end if;
end;
$$;

select 'invite_only_campaign_rank_gates PASS' as result;
rollback;
