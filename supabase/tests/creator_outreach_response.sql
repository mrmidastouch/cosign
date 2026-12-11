-- Run after campaign_outreach_offers.sql and
-- 20261017000200_creator_outreach_response.sql.
do $$
begin
  if has_function_privilege('anon',
      'public.respond_to_campaign_outreach_offer(uuid,public.cosign_outreach_offer_state,text,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.respond_to_campaign_outreach_offer(uuid,public.cosign_outreach_offer_state,text,uuid)',
        'execute')
      or has_table_privilege('authenticated',
        'public.campaign_outreach_offers', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.campaign_outreach_response_requests',
        'select,insert,update,delete') then
    raise exception 'Creator outreach response grants are wrong';
  end if;
  if not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'campaign_outreach_response_requests') then
    raise exception 'Creator response requests must have RLS enabled';
  end if;
end;
$$;

-- Capture these fixture IDs as the migration owner before switching to the
-- restricted authenticated role. Client grants intentionally hide the
-- outreach_offer_id column from direct deal-table reads.
select set_config('cosign.test.outreach_response_deal_90', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000090'
    and outreach_offer_id is not null
), false);
select set_config('cosign.test.outreach_response_deal_95', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000095'
    and outreach_offer_id is not null
), false);
select set_config('cosign.test.outreach_response_deal_96', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000096'
    and outreach_offer_id is not null
), false);

-- Brand members and unrelated Creators receive the same unavailable result.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_actor uuid;
begin
  foreach v_actor in array array[
    '00000000-0000-0000-0000-000000000026'::uuid,
    '00000000-0000-0000-0000-000000000093'::uuid
  ] loop
    perform pg_catalog.set_config('request.jwt.claim.sub', v_actor::text, false);
    begin
      perform * from public.respond_to_campaign_outreach_offer(
        current_setting('cosign.test.outreach_response_deal_90')::uuid,
        'sent', 'accept', 'a9200000-0000-0000-0000-000000000026'
      );
      raise exception 'A non-owner responded to a Creator offer';
    exception when insufficient_privilege then
      if sqlerrm <> 'campaign_outreach_offer_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

-- Accept records interest only and exact request retries return that outcome.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000090', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.outreach_response_deal_90')::uuid;
  v_response text;
begin
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', 'a9200000-0000-0000-0000-000000000090'
    );
  if v_response <> 'accepted' then
    raise exception 'Creator acceptance was not confirmed';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', 'a9200000-0000-0000-0000-000000000090'
    );
  if v_response <> 'accepted' then
    raise exception 'Exact Creator response retry did not replay';
  end if;
  begin
    perform * from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'decline', 'a9200000-0000-0000-0000-000000000090'
    );
    raise exception 'Changed request input reused the same key';
  exception when unique_violation then
    if sqlerrm <> 'campaign_outreach_response_request_conflict' then raise; end if;
  end;
  begin
    perform * from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'decline', 'a9200000-0000-0000-0000-000000000190'
    );
    raise exception 'Resolved offer accepted a second response';
  exception when raise_exception then
    if sqlerrm <> 'campaign_outreach_response_state_conflict' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare
  v_deal uuid := (select id from public.deals
    where creator_user_id = '00000000-0000-0000-0000-000000000090'
      and outreach_offer_id is not null);
  v_offer uuid;
begin
  select outreach_offer_id into v_offer from public.deals where id = v_deal;
  if (select creator_response from public.campaign_outreach_offers
      where id = v_offer) <> 'accepted'
      or (select creator_response_by_user_id
          from public.campaign_outreach_offers where id = v_offer)
        <> '00000000-0000-0000-0000-000000000090'
      or (select stage from public.deals where id = v_deal) <> 'accepted_or_outreach'
      or (select state from public.contract_versions
          where deal_id = v_deal and version = 1) <> 'draft_generated'
      or (select count(*) from cosign_private.campaign_outreach_response_requests
          where actor_user_id = '00000000-0000-0000-0000-000000000090'
            and request_id = 'a9200000-0000-0000-0000-000000000090') <> 1 then
    raise exception 'Creator acceptance changed terms or did not persist once';
  end if;
  if (select count(*) from public.audit_events
      where actor_user_id = '00000000-0000-0000-0000-000000000090'
        and action = 'campaign_outreach_offer_creator_accepted'
        and subject_id = v_offer) <> 1
      or (select count(*) from public.in_app_notifications
        where deal_id = v_deal and event_type = 'campaign_outreach_response'
          and recipient_user_id = '00000000-0000-0000-0000-000000000026') <> 1 then
    raise exception 'Creator acceptance did not write one audit and Brand notification';
  end if;
end;
$$;

-- Decline archives the canonical deal and voids only its unsigned draft.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000095', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.outreach_response_deal_95')::uuid;
  v_response text;
begin
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'decline', 'a9200000-0000-0000-0000-000000000095'
    );
  if v_response <> 'declined' then
    raise exception 'Creator decline was not confirmed';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'decline', 'a9200000-0000-0000-0000-000000000095'
    );
  if v_response <> 'declined' then
    raise exception 'Exact decline retry did not replay';
  end if;
end;
$$;
reset role;

do $$
declare
  v_deal uuid := (select id from public.deals
    where creator_user_id = '00000000-0000-0000-0000-000000000095'
      and outreach_offer_id is not null);
  v_offer uuid;
begin
  select outreach_offer_id into v_offer from public.deals where id = v_deal;
  if (select creator_response from public.campaign_outreach_offers
      where id = v_offer) <> 'declined'
      or (select state from public.campaign_outreach_offers where id = v_offer)
        <> 'withdrawn_pre_start'
      or (select stage from public.deals where id = v_deal) <> 'read_only_archive'
      or (select state from public.contract_versions
          where deal_id = v_deal and version = 1) <> 'voided'
      or (select count(*) from public.audit_events
        where action = 'campaign_outreach_offer_creator_declined'
          and subject_id = v_offer) <> 1 then
    raise exception 'Creator decline did not close the unsigned deal and draft once';
  end if;
end;
$$;

-- The Creator reader uses database time to show an elapsed deadline as expired
-- even before a response request persists the terminal state.
update public.campaign_outreach_offers offer
  set created_at = pg_catalog.statement_timestamp() - interval '1 day',
      expires_at = pg_catalog.statement_timestamp() - interval '1 second'
  from public.deals deal
  where deal.outreach_offer_id = offer.id
    and deal.creator_user_id = '00000000-0000-0000-0000-000000000096';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000096', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.outreach_response_deal_96')::uuid;
  v_card record;
  v_response text;
begin
  select * into v_card from public.list_creator_deal_cards()
    where deal_id = v_deal;
  if not found or v_card.creator_response <> 'expired'
      or v_card.deal_stage <> 'accepted_or_outreach' then
    raise exception 'Expired invitation status was not projected accurately';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', 'a9200000-0000-0000-0000-000000000096'
    );
  if v_response <> 'expired' then
    raise exception 'Late Creator acceptance did not return expired';
  end if;
  select creator_response into v_response
    from public.respond_to_campaign_outreach_offer(
      v_deal, 'sent', 'accept', 'a9200000-0000-0000-0000-000000000096'
    );
  if v_response <> 'expired' then
    raise exception 'Exact expired response retry did not replay';
  end if;
end;
$$;
reset role;

do $$
declare
  v_deal uuid := (select id from public.deals
    where creator_user_id = '00000000-0000-0000-0000-000000000096'
      and outreach_offer_id is not null);
  v_offer uuid;
begin
  select outreach_offer_id into v_offer from public.deals where id = v_deal;
  if (select creator_response from public.campaign_outreach_offers
      where id = v_offer) <> 'expired'
      or (select creator_response_by_user_id
          from public.campaign_outreach_offers where id = v_offer) is not null
      or (select state from public.campaign_outreach_offers where id = v_offer)
        <> 'withdrawn_pre_start'
      or (select stage from public.deals where id = v_deal) <> 'read_only_archive'
      or (select state from public.contract_versions
          where deal_id = v_deal and version = 1) <> 'voided' then
    raise exception 'Expired invitation did not close with truthful metadata';
  end if;
end;
$$;

select 'creator_outreach_response PASS' as result;
