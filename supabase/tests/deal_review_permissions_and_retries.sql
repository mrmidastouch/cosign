-- Isolated review fixtures. Completion and wallet evidence are supplied by
-- the test database so this suite never calls any payment provider.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e4c0000-0000-4000-8000-000000000001', 'review-both@example.test', now()),
  ('8e4c0000-0000-4000-8000-000000000002', 'review-lapsed@example.test', now()),
  ('8e4c0000-0000-4000-8000-000000000003', 'review-messaging-only@example.test', now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'paid_review_fixture_' || right(id::text, 1),
  'Disposable rated Creator', id, now()
from auth.users where email in ('review-both@example.test', 'review-lapsed@example.test');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'paid_review_fixture_%';

insert into public.creator_profile_details (profile_id, experience, campaign_types, niches, creative_signature, work_example_urls)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://studio.example/three}'
from public.profiles where handle like 'paid_review_fixture_%';

do $$
declare
  v_campaign public.campaigns%rowtype;
  v_owner uuid;
  v_teammate uuid := '8e4c0000-0000-4000-8000-000000000003';
  v_creator record;
  v_deal uuid;
  v_request uuid;
  v_other_request uuid;
  v_state record;
  v_summary record;
  v_brand_reviewer uuid;
begin
  select campaign.* into strict v_campaign from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand' and campaign.kind = 'ugc'
    and campaign.visibility = 'public' and campaign.state = 'published';
  select user_id into strict v_owner from public.brand_memberships
  where workspace_id = v_campaign.brand_workspace_id and role = 'owner' and revoked_at is null;
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_campaign.brand_workspace_id, v_teammate, 'member');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_message_creators, updated_by_user_id)
    values (v_campaign.brand_workspace_id, v_teammate, true, v_owner);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
    values (v_campaign.brand_workspace_id, v_teammate, v_campaign.id, v_owner);

  for v_creator in select owner_user_id as id, profiles.id as profile_id, right(handle, 1) as fixture
    from public.profiles where handle like 'paid_review_fixture_%' order by handle
  loop
    v_request := gen_random_uuid();
    v_other_request := gen_random_uuid();
    v_brand_reviewer := case when v_creator.fixture = '1' then v_teammate else v_owner end;
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    v_deal := public.send_campaign_outreach_offer(v_owner, v_campaign.brand_workspace_id,
      v_campaign.id, v_campaign.published_version, v_creator.profile_id, gen_random_uuid(),
      gen_random_uuid(), 'Disposable completed campaign review.');
    update public.deals set stage = 'completed' where id = v_deal;
    select * into strict v_state from public.get_my_deal_review_state(v_deal);
    if v_state.review_available or v_state.review_window_closes_at is not null then
      raise exception 'an unpaid deal was offered a rating';
    end if;
    begin
      perform public.submit_my_deal_review(v_deal, 4::smallint, v_request);
      raise exception 'an unpaid deal accepted a rating';
    exception when object_not_in_prerequisite_state then null;
    end;

    update cosign_private.deal_review_configuration set submission_window_seconds = 3600 where singleton;
    insert into cosign_private.creator_wallet_ledger_entries (
      owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
    ) values (v_creator.id, 'USD', 12500, 'creator_payment', 'disposable-rating:' || v_deal::text, v_deal);
    select * into strict v_state from public.get_my_deal_review_state(v_deal);
    if not v_state.review_available or v_state.review_window_closes_at is null then
      raise exception 'paid, completed deal has no rating window';
    end if;

    if v_creator.fixture = '1' then
      perform set_config('request.jwt.claim.sub', v_teammate::text, true);
      begin
        perform * from public.get_my_deal_review_state(v_deal);
        raise exception 'message permission exposed private review state';
      exception when insufficient_privilege then null;
      end;
      begin
        perform public.submit_my_deal_review(v_deal, 4::smallint, v_request);
        raise exception 'message permission allowed rating submission';
      exception when insufficient_privilege then null;
      end;
      update public.brand_workspace_member_access set can_approve_deliverables = true
      where workspace_id = v_campaign.brand_workspace_id and user_id = v_teammate;
    end if;
    perform set_config('request.jwt.claim.sub', v_brand_reviewer::text, true);
    perform public.submit_my_deal_review(v_deal, 4::smallint, v_request);
    perform public.submit_my_deal_review(v_deal, 4::smallint, v_request);
    begin
      perform public.submit_my_deal_review(v_deal, 2::smallint, v_request);
      raise exception 'a changed rating reused the original request';
    exception when unique_violation then null;
    end;
    if (select count(*) from public.audit_events where request_id = v_request
      and action = 'deal_review_submitted' and details = '{"side":"brand"}') <> 1 then
      raise exception 'rating audit was duplicated or contained the score';
    end if;
    select * into strict v_summary from public.get_published_creator_review_summary(v_creator.profile_id);
    if v_summary.rating_count <> 0 or v_summary.average_rating is not null then
      raise exception 'unrevealed rating leaked into public summary';
    end if;
    perform set_config('request.jwt.claim.sub', v_creator.id::text, true);
    select * into strict v_state from public.get_my_deal_review_state(v_deal);
    if v_state.review_published or not v_state.review_available or v_state.counterpart_rating is not null then
      raise exception 'Brand rating was revealed before the Creator reviewed';
    end if;

    if v_creator.fixture = '1' then
      perform public.submit_my_deal_review(v_deal, 2::smallint, v_other_request);
      select * into strict v_state from public.get_my_deal_review_state(v_deal);
      if not v_state.review_published or v_state.my_rating <> 2 or v_state.counterpart_rating <> 4 then
        raise exception 'mutual review did not reveal both ratings';
      end if;
      delete from public.brand_workspace_campaign_assignments where workspace_id = v_campaign.brand_workspace_id
        and user_id = v_teammate and campaign_id = v_campaign.id;
      perform set_config('request.jwt.claim.sub', v_teammate::text, true);
      begin
        perform public.submit_my_deal_review(v_deal, 4::smallint, v_request);
        raise exception 'a removed assignment replayed an old rating receipt';
      exception when insufficient_privilege then null;
      end;
    else
      update cosign_private.deal_review_windows
      set opened_at = now() - interval '2 hours', closes_at = now() - interval '1 hour'
      where deal_id = v_deal;
      select * into strict v_state from public.get_my_deal_review_state(v_deal);
      if not v_state.review_published or v_state.review_available or v_state.counterpart_rating <> 4 then
        raise exception 'closed window failed to reveal its one submitted rating';
      end if;
      begin
        perform public.submit_my_deal_review(v_deal, 5::smallint, v_other_request);
        raise exception 'the expired window accepted a counter-rating';
      exception when object_not_in_prerequisite_state then null;
      end;
    end if;
    select * into strict v_summary from public.get_published_creator_review_summary(v_creator.profile_id);
    if v_summary.rating_count <> 1 or v_summary.average_rating <> 4.0 then
      raise exception 'public aggregate did not count the revealed Brand rating exactly once';
    end if;
  end loop;
end;
$$;

rollback;
select 'deal_review_permissions_and_retries PASS' as result;
