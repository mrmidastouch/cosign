-- Run after Creator discovery and all campaign/deal/chat migrations.
do $$
begin
  if has_function_privilege('anon',
      'public.send_campaign_outreach_offer(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.send_campaign_outreach_offer(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)',
        'execute')
      or to_regprocedure(
        'public.send_campaign_outreach_offer(uuid,uuid,integer,uuid,uuid,uuid,text)'
      ) is not null
      or has_table_privilege('authenticated',
        'public.campaign_outreach_offers', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.campaign_outreach_requests', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'public.deals', 'insert')
      or not (select rowsecurity from pg_catalog.pg_tables
        where schemaname = 'public' and tablename = 'campaign_outreach_offers') then
    raise exception 'outreach grants or RLS are wrong';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000090'),
  ('00000000-0000-0000-0000-000000000091'),
  ('00000000-0000-0000-0000-000000000092'),
  ('00000000-0000-0000-0000-000000000093'),
  ('00000000-0000-0000-0000-000000000094'),
  ('00000000-0000-0000-0000-000000000095'),
  ('00000000-0000-0000-0000-000000000096');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('10000000-0000-0000-0000-000000000090', 'creator', 'outreach_ninety',
    'Outreach Creator', '00000000-0000-0000-0000-000000000090', now()),
  ('10000000-0000-0000-0000-000000000091', 'creator', 'outreach_ninetyone',
    'Application Creator', '00000000-0000-0000-0000-000000000091', now()),
  ('10000000-0000-0000-0000-000000000092', 'creator', 'outreach_ninetytwo',
    'Capacity Creator', '00000000-0000-0000-0000-000000000092', now()),
  ('10000000-0000-0000-0000-000000000093', 'creator', 'outreach_ninetythree',
    'Incomplete Creator', '00000000-0000-0000-0000-000000000093', now()),
  ('10000000-0000-0000-0000-000000000094', 'creator', 'outreach_ninetyfour',
    'Capacity Offer Creator', '00000000-0000-0000-0000-000000000094', now()),
  ('10000000-0000-0000-0000-000000000095', 'creator', 'outreach_ninetyfive',
    'Decline Offer Creator', '00000000-0000-0000-0000-000000000095', now()),
  ('10000000-0000-0000-0000-000000000096', 'creator', 'outreach_ninetysix',
    'Expiry Offer Creator', '00000000-0000-0000-0000-000000000096', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('00000000-0000-0000-0000-000000000090',
   '10000000-0000-0000-0000-000000000090', 'complete'),
  ('00000000-0000-0000-0000-000000000091',
   '10000000-0000-0000-0000-000000000091', 'complete'),
  ('00000000-0000-0000-0000-000000000092',
   '10000000-0000-0000-0000-000000000092', 'complete'),
  ('00000000-0000-0000-0000-000000000093',
   '10000000-0000-0000-0000-000000000093', 'in_progress'),
  ('00000000-0000-0000-0000-000000000094',
   '10000000-0000-0000-0000-000000000094', 'complete'),
  ('00000000-0000-0000-0000-000000000095',
   '10000000-0000-0000-0000-000000000095', 'complete'),
  ('00000000-0000-0000-0000-000000000096',
   '10000000-0000-0000-0000-000000000096', 'complete');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values
  ('10000000-0000-0000-0000-000000000090', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/90}'),
  ('10000000-0000-0000-0000-000000000091', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/91}'),
  ('10000000-0000-0000-0000-000000000092', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/92}'),
  ('10000000-0000-0000-0000-000000000093', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/93}'),
  ('10000000-0000-0000-0000-000000000094', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/94}'),
  ('10000000-0000-0000-0000-000000000095', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/95}'),
  ('10000000-0000-0000-0000-000000000096', 'Experienced', '{ugc}',
    '{beauty}', '{storytelling,editing,product}', '{https://example.test/96}');

select set_config('cosign.test.outreach_ugc',
  current_setting('cosign.test.publish_ugc'), false);
select set_config('cosign.test.outreach_workspace', (
  select brand_workspace_id::text from public.campaigns
  where id = current_setting('cosign.test.outreach_ugc')::uuid
), false);
update public.campaigns set capacity = 1
  where id = current_setting('cosign.test.outreach_ugc')::uuid;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.outreach_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.outreach_ugc')::uuid;
  v_version integer;
  v_deal uuid;
  v_capacity_deal uuid;
begin
  select published_version into v_version from public.campaigns
    where id = v_campaign;
  begin
    perform public.send_campaign_outreach_offer(
      '00000000-0000-0000-0000-000000000090',
      v_workspace, v_campaign, v_version,
      '10000000-0000-0000-0000-000000000090',
      'a9000000-0000-0000-0000-000000000099',
      'a9100000-0000-0000-0000-000000000099',
      'Wrong expected actor'
    );
    raise exception 'outreach accepted an expected actor different from auth.uid()';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_actor_mismatch' then raise; end if;
  end;
  v_deal := public.send_campaign_outreach_offer(
    '00000000-0000-0000-0000-000000000026',
    v_workspace, v_campaign, v_version,
    '10000000-0000-0000-0000-000000000090',
    'a9000000-0000-0000-0000-000000000001',
    'a9100000-0000-0000-0000-000000000001',
    'We would like to work with you.'
  );
  if public.send_campaign_outreach_offer(
      '00000000-0000-0000-0000-000000000026',
      v_workspace, v_campaign, v_version,
      '10000000-0000-0000-0000-000000000090',
      'a9000000-0000-0000-0000-000000000001',
      'a9100000-0000-0000-0000-000000000001',
      '  We would like to work with you.  '
    ) <> v_deal then
    raise exception 'outreach retry did not return the canonical deal';
  end if;
  perform set_config('cosign.test.outreach_deal', v_deal::text, false);
  v_capacity_deal := public.send_campaign_outreach_offer(
    '00000000-0000-0000-0000-000000000026',
    v_workspace, v_campaign, v_version,
    '10000000-0000-0000-0000-000000000094',
    'a9000000-0000-0000-0000-000000000094',
    'a9100000-0000-0000-0000-000000000094',
    'We would like to work with you.'
  );
  perform set_config('cosign.test.outreach_capacity_deal', v_capacity_deal::text, false);
  perform public.send_campaign_outreach_offer(
    '00000000-0000-0000-0000-000000000026',
    v_workspace, v_campaign, v_version,
    '10000000-0000-0000-0000-000000000095',
    'a9000000-0000-0000-0000-000000000095',
    'a9100000-0000-0000-0000-000000000095',
    'We would like to work with you.'
  );
  perform public.send_campaign_outreach_offer(
    '00000000-0000-0000-0000-000000000026',
    v_workspace, v_campaign, v_version,
    '10000000-0000-0000-0000-000000000096',
    'a9000000-0000-0000-0000-000000000096',
    'a9100000-0000-0000-0000-000000000096',
    'We would like to work with you.'
  );
  begin
    perform public.send_campaign_outreach_offer(
      '00000000-0000-0000-0000-000000000026',
      v_workspace, v_campaign, v_version,
      '10000000-0000-0000-0000-000000000090',
      'a9000000-0000-0000-0000-000000000001',
      'a9100000-0000-0000-0000-000000000001', 'Changed body'
    );
    raise exception 'changed outreach retry reused request ID';
  exception when unique_violation then
    if sqlerrm <> 'campaign_outreach_request_conflict' then raise; end if;
  end;
  begin
    perform public.send_campaign_outreach_offer(
      '00000000-0000-0000-0000-000000000026',
      v_workspace, v_campaign, v_version,
      '10000000-0000-0000-0000-000000000093',
      'a9000000-0000-0000-0000-000000000003',
      'a9100000-0000-0000-0000-000000000003', 'Incomplete profile'
    );
    raise exception 'incomplete Creator received outreach';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Verify the service wrote the private canonical records as one operation.
do $$
declare v_deal uuid := current_setting('cosign.test.outreach_deal')::uuid;
begin
  if (select stage from public.deals where id = v_deal) <> 'accepted_or_outreach'
      or (select application_id from public.deals where id = v_deal) is not null
      or (select outreach_offer_id from public.deals where id = v_deal) is null
      or (select state from public.campaign_outreach_offers
        where id = (select outreach_offer_id from public.deals where id = v_deal)) <> 'sent'
      or (select state from public.contract_versions where deal_id = v_deal) <> 'draft_generated'
      or (select sent_at from public.contract_versions where deal_id = v_deal) is not null
      or (select count(*) from public.deal_private_messages
        where deal_id = v_deal and body = 'We would like to work with you.') <> 1
      or (select count(*) from public.in_app_notifications
        where deal_id = v_deal and recipient_user_id =
          '00000000-0000-0000-0000-000000000090'
          and target_path = '/deals/' || v_deal::text || '/messages') <> 1 then
    raise exception 'outreach failed to create a private offer and canonical thread';
  end if;
  if (select count(*) from public.deals deal
      where deal.campaign_id = current_setting('cosign.test.outreach_ugc')::uuid
        and (deal.application_id is not null or exists (
          select 1 from public.contract_versions contract
          where contract.deal_id = deal.id and contract.state = 'signed'
        ))) <> 0 then
    raise exception 'unsigned outreach reserved campaign capacity';
  end if;
end;
$$;

-- A Creator or unrelated user cannot initiate Brand outreach.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000093', false);
set role authenticated;
do $$
begin
  begin
    perform public.send_campaign_outreach_offer(
      '00000000-0000-0000-0000-000000000093',
      current_setting('cosign.test.outreach_workspace')::uuid,
      current_setting('cosign.test.outreach_ugc')::uuid, 1,
      '10000000-0000-0000-0000-000000000092',
      'a9000000-0000-0000-0000-000000000004',
      'a9100000-0000-0000-0000-000000000004', 'Outsider message'
    );
    raise exception 'non-member sent Brand outreach';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- An outstanding offer blocks a duplicate application for the same Creator.
do $$
begin
  begin
    insert into public.campaign_applications (
      id, campaign_id, campaign_version, creator_user_id, creator_profile_id,
      state, pitch
    ) values (
      'a9300000-0000-0000-0000-000000000090',
      current_setting('cosign.test.outreach_ugc')::uuid, 1,
      '00000000-0000-0000-0000-000000000090',
      '10000000-0000-0000-0000-000000000090', 'submitted', 'Duplicate work'
    );
    raise exception 'Creator applied after direct outreach';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_creator_has_outreach_offer' then raise; end if;
  end;
end;
$$;

-- Another Creator application remains eligible while the direct offer is unsigned.
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id,
  state, pitch
) values
  ('a9300000-0000-0000-0000-000000000091',
   current_setting('cosign.test.outreach_ugc')::uuid,
   (select published_version from public.campaigns
      where id = current_setting('cosign.test.outreach_ugc')::uuid),
   '00000000-0000-0000-0000-000000000091',
   '10000000-0000-0000-0000-000000000091', 'submitted', 'Application'),
  ('a9300000-0000-0000-0000-000000000092',
   current_setting('cosign.test.outreach_ugc')::uuid,
   (select published_version from public.campaigns
      where id = current_setting('cosign.test.outreach_ugc')::uuid),
   '00000000-0000-0000-0000-000000000092',
   '10000000-0000-0000-0000-000000000092', 'submitted', 'Capacity application');
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.outreach_ugc')::uuid;
begin
  if public.accept_campaign_application(
      'a9300000-0000-0000-0000-000000000091', 'submitted',
      'a9400000-0000-0000-0000-000000000091') is null then
    raise exception 'unsigned offer incorrectly blocked another acceptance';
  end if;
  if (select count(*) from public.deals where campaign_id = v_campaign) <> 5 then
    raise exception 'canonical outreach/application deals are missing';
  end if;
end;
$$;
reset role;

-- A signed outreach contract counts toward a configured campaign cap.
update public.contract_versions set state = 'signed',
  legal_template_version = 'test-only', signed_at = now()
  where deal_id = current_setting('cosign.test.outreach_capacity_deal')::uuid;
set role authenticated;
do $$
begin
  begin
    perform public.accept_campaign_application(
      'a9300000-0000-0000-0000-000000000092', 'submitted',
      'a9400000-0000-0000-0000-000000000092');
    raise exception 'signed outreach did not consume capacity';
exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_acceptance_capacity_reached' then raise; end if;
  end;
end;
$$;
reset role;

-- The Creator reader identifies direct outreach separately from applications.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000090', false);
set role authenticated;
do $$
declare v_card record;
begin
  select * into v_card from public.list_creator_deal_cards();
  if not found or v_card.deal_origin <> 'brand_outreach' then
    raise exception 'Creator Deals mislabeled direct Brand outreach';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare v_card record;
begin
  select * into v_card from public.list_creator_deal_cards();
  if not found or v_card.deal_origin <> 'campaign_application' then
    raise exception 'Creator Deals mislabeled accepted campaign application';
  end if;
end;
$$;
reset role;
