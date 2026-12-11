-- Local/disposable workflow fixture cleanup only. The caller must run the
-- database safety guard in workflows.sh and this file inside a transaction.
-- Deletes exact fixture UUIDs and related rows; never truncates application data.

do $$
declare
  v_creator_one constant uuid := 'f0000000-0000-4000-8000-000000000001';
  v_creator_two constant uuid := 'f0000000-0000-4000-8000-000000000002';
  v_brand_user constant uuid := 'f0000000-0000-4000-8000-000000000003';
  v_creator_three constant uuid := 'f0000000-0000-4000-8000-000000000004';
  v_campaign constant uuid := 'f3000000-0000-4000-8000-000000000001';
  v_app_one constant uuid := 'f4000000-0000-4000-8000-000000000001';
  v_app_two constant uuid := 'f4000000-0000-4000-8000-000000000002';
  v_workspace constant uuid := 'f2000000-0000-4000-8000-000000000001';
  v_profile_one constant uuid := 'f1000000-0000-4000-8000-000000000001';
  v_profile_two constant uuid := 'f1000000-0000-4000-8000-000000000002';
  v_profile_brand constant uuid := 'f1000000-0000-4000-8000-000000000003';
  v_profile_three constant uuid := 'f1000000-0000-4000-8000-000000000004';
  v_missing text;
begin
  select string_agg(required.table_name, ', ' order by required.table_name)
    into v_missing
    from unnest(array[
      'public.profiles', 'public.creator_accounts', 'public.creator_profile_details',
      'public.brand_workspaces', 'public.brand_memberships',
      'public.brand_profile_details', 'public.creator_onboarding_drafts',
      'public.brand_onboarding_drafts', 'public.creator_social_connections',
      'public.creator_featured_social_accounts', 'public.campaigns',
      'public.campaign_versions', 'public.campaign_ugc_details',
      'public.campaign_meta_ads_details', 'public.campaign_examples',
      'public.campaign_applications', 'public.application_account_selections',
      'public.deals',
      'public.contract_versions', 'public.deal_deliverables',
      'public.deal_deliverable_review_events',
      'public.deal_deliverable_submissions', 'public.campaign_rooms',
      'public.campaign_room_messages', 'public.deal_private_messages',
      'public.deal_private_threads', 'public.in_app_notifications',
      'public.deal_payment_obligations', 'public.campaign_outreach_offers',
      'public.audit_events', 'auth.users',
      'cosign_private.brand_work_email_challenges',
      'cosign_private.brand_work_email_verifications',
      'cosign_private.creator_featured_account_requests',
      'cosign_private.application_decision_requests',
      'cosign_private.application_notification_outbox',
      'cosign_private.application_submit_requests',
      'cosign_private.deal_deliverable_requests',
      'cosign_private.deal_accept_notification_outbox',
      'cosign_private.deal_completion_requests',
      'cosign_private.deal_payment_requests',
      'cosign_private.brand_contract_draft_requests',
      'cosign_private.campaign_outreach_response_requests',
      'cosign_private.campaign_intake_requests',
      'cosign_private.campaign_publish_requests',
      'cosign_private.campaign_draft_save_requests',
      'cosign_private.deal_message_notification_outbox',
      'cosign_private.campaign_room_notification_outbox',
      'cosign_private.deal_contract_signature_evidence',
      'cosign_private.deal_contract_lifecycle_events',
      'cosign_private.deal_contract_lifecycle_artifacts',
      'cosign_private.creator_login_streak_checkins',
      'cosign_private.creator_verified_progress_events',
      'cosign_private.creator_credit_ledger_entries',
      'cosign_private.campaign_outreach_requests'
    ]) as required(table_name)
    where to_regclass(required.table_name) is null;
  if v_missing is not null then
    raise exception 'fixture_schema_incomplete; missing: %', v_missing;
  end if;

  -- The UUIDs are reserved for these fixtures. Before deleting anything,
  -- verify that any matching root rows carry our synthetic identity markers.
  -- This prevents an unlikely UUID collision from deleting unrelated local data.
  if exists (
    select 1
    from public.profiles profile
    join (values
      (v_profile_one, v_creator_one, 'creator'::public.cosign_profile_kind,
        'cosign_fixture_creator_one'::text),
      (v_profile_two, v_creator_two, 'creator'::public.cosign_profile_kind,
        'cosign_fixture_creator_two'::text),
      (v_profile_brand, v_brand_user, 'brand'::public.cosign_profile_kind,
        'cosign_fixture_brand'::text),
      (v_profile_three, v_creator_three, 'creator'::public.cosign_profile_kind,
        'cosign_fixture_creator_three'::text)
    ) as expected(profile_id, owner_id, profile_kind, expected_handle)
      on profile.id = expected.profile_id
    where profile.owner_user_id <> expected.owner_id
       or profile.kind <> expected.profile_kind
       or profile.handle <> expected.expected_handle
  ) then
    raise exception 'fixture_reset_refused_reserved_profile_id_collision';
  end if;

  if exists (
    select 1 from public.campaigns campaign
    where campaign.id = v_campaign
      and campaign.brand_workspace_id <> v_workspace
  ) or exists (
    select 1 from public.brand_workspaces workspace
    where workspace.id = v_workspace
      and workspace.profile_id <> v_profile_brand
  ) then
    raise exception 'fixture_reset_refused_reserved_workflow_id_collision';
  end if;

  if exists (
    select 1 from public.campaign_applications application
    where application.id in (v_app_one, v_app_two)
      and (application.campaign_id <> v_campaign
        or (application.id = v_app_one
          and application.creator_user_id <> v_creator_one)
        or (application.id = v_app_two
          and application.creator_user_id <> v_creator_two))
  ) then
    raise exception 'fixture_reset_refused_reserved_application_id_collision';
  end if;

  -- Do not erase append-only financial, signature, streak, or Credits history.
  -- If a user tests a feature that creates such history, recreate the local
  -- disposable database to return to a clean state.
  if exists (select 1 from public.deal_payment_obligations payment
      join public.deals deal on deal.id = payment.deal_id
      where deal.campaign_id = v_campaign
        and deal.creator_user_id in (v_creator_one, v_creator_two, v_creator_three))
      or exists (select 1 from cosign_private.deal_contract_signature_evidence
        where deal_id in (select id from public.deals
          where campaign_id = v_campaign
            and creator_user_id in (v_creator_one, v_creator_two, v_creator_three)))
      or exists (select 1 from cosign_private.deal_contract_lifecycle_events
        where deal_id in (select id from public.deals
          where campaign_id = v_campaign
            and creator_user_id in (v_creator_one, v_creator_two, v_creator_three)))
      or exists (select 1 from cosign_private.deal_contract_lifecycle_artifacts
        where deal_id in (select id from public.deals
          where campaign_id = v_campaign
            and creator_user_id in (v_creator_one, v_creator_two, v_creator_three)))
      or exists (select 1 from cosign_private.creator_login_streak_checkins
        where creator_user_id in (v_creator_one, v_creator_two, v_creator_three))
      or exists (select 1 from cosign_private.creator_verified_progress_events
        where creator_user_id in (v_creator_one, v_creator_two, v_creator_three))
      or exists (select 1 from cosign_private.creator_credit_ledger_entries
        where creator_user_id in (v_creator_one, v_creator_two, v_creator_three)) then
    raise exception 'fixture_reset_refused_for_immutable_history_recreate_disposable_database';
  end if;

  -- Outreach uses a message/deal/offer FK cycle. Refuse reset instead of
  -- weakening those constraints; drop and recreate this disposable DB then.
  if exists (select 1 from public.campaign_outreach_offers
      where campaign_id = v_campaign)
      or exists (select 1 from cosign_private.campaign_outreach_requests
        where campaign_id = v_campaign) then
    raise exception 'fixture_reset_refused_after_outreach_recreate_disposable_database';
  end if;

  delete from public.in_app_notifications
    where recipient_user_id in (
      v_creator_one, v_creator_two, v_creator_three, v_brand_user
    ) or campaign_id = v_campaign or brand_workspace_id = v_workspace
      or deal_id in (select id from public.deals
        where campaign_id = v_campaign
          and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.deal_message_notification_outbox
    where recipient_user_id in (
      v_creator_one, v_creator_two, v_creator_three, v_brand_user
    ) or message_id in (select id from public.deal_private_messages
      where deal_id in (select id from public.deals
        where campaign_id = v_campaign
          and creator_user_id in (v_creator_one, v_creator_two, v_creator_three)));
  delete from cosign_private.campaign_room_notification_outbox
    where recipient_user_id in (
      v_creator_one, v_creator_two, v_creator_three, v_brand_user
    ) or message_id in (select id from public.campaign_room_messages
      where campaign_id = v_campaign);

  delete from cosign_private.application_decision_requests
    where application_id in (
      select application.id from public.campaign_applications application
      where application.campaign_id = v_campaign
        and application.creator_user_id in (
          v_creator_one, v_creator_two, v_creator_three
        )
    );
  delete from cosign_private.application_notification_outbox
    where application_id in (
      select application.id from public.campaign_applications application
      where application.campaign_id = v_campaign
        and application.creator_user_id in (
          v_creator_one, v_creator_two, v_creator_three
        )
    );
  delete from cosign_private.application_submit_requests
    where application_id in (
      select application.id from public.campaign_applications application
      where application.campaign_id = v_campaign
        and application.creator_user_id in (
          v_creator_one, v_creator_two, v_creator_three
        )
    );

  delete from public.deal_deliverable_review_events
    where deliverable_id in (select item.id from public.deal_deliverables item
      join public.deals deal on deal.id = item.deal_id
      where deal.campaign_id = v_campaign
        and deal.creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.deal_deliverable_submissions
    where deliverable_id in (select item.id from public.deal_deliverables item
      join public.deals deal on deal.id = item.deal_id
      where deal.campaign_id = v_campaign
        and deal.creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.deal_deliverable_requests
    where deliverable_id in (select item.id from public.deal_deliverables item
      join public.deals deal on deal.id = item.deal_id
      where deal.campaign_id = v_campaign
        and deal.creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.deal_deliverables where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));

  delete from cosign_private.deal_accept_notification_outbox where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.deal_completion_requests where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.deal_payment_requests where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.brand_contract_draft_requests where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from cosign_private.campaign_outreach_response_requests where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.deal_private_messages where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.deal_private_threads where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.contract_versions where deal_id in (
    select id from public.deals where campaign_id = v_campaign
      and creator_user_id in (v_creator_one, v_creator_two, v_creator_three));
  delete from public.deals where campaign_id = v_campaign
    and creator_user_id in (v_creator_one, v_creator_two, v_creator_three);

  delete from public.application_account_selections
    where application_id in (
      select application.id from public.campaign_applications application
      where application.campaign_id = v_campaign
        and application.creator_user_id in (
          v_creator_one, v_creator_two, v_creator_three
        )
    );
  delete from public.campaign_applications application
    where application.campaign_id = v_campaign
      and application.creator_user_id in (
        v_creator_one, v_creator_two, v_creator_three
      );

  delete from public.campaign_room_messages where campaign_id = v_campaign;
  delete from public.campaign_rooms where campaign_id = v_campaign;
  delete from cosign_private.campaign_intake_requests where campaign_id = v_campaign;
  delete from cosign_private.campaign_publish_requests where campaign_id = v_campaign;
  delete from cosign_private.campaign_draft_save_requests where campaign_id = v_campaign;
  delete from public.campaign_ugc_details where campaign_id = v_campaign;
  delete from public.campaign_meta_ads_details where campaign_id = v_campaign;
  delete from public.campaign_examples where campaign_id = v_campaign;
  delete from public.campaign_versions where campaign_id = v_campaign;
  delete from public.campaigns where id = v_campaign;

  delete from cosign_private.creator_featured_account_requests
    where actor_user_id in (v_creator_one, v_creator_two, v_creator_three)
       or profile_id in (v_profile_one, v_profile_two, v_profile_three);
  delete from public.creator_featured_social_accounts
    where creator_user_id in (v_creator_one, v_creator_two, v_creator_three);
  delete from public.creator_social_connections
    where creator_user_id in (v_creator_one, v_creator_two, v_creator_three);
  delete from public.creator_profile_details
    where profile_id in (v_profile_one, v_profile_two, v_profile_three);
  delete from public.brand_profile_details where profile_id = v_profile_brand;
  delete from public.creator_onboarding_drafts
    where profile_id in (v_profile_one, v_profile_two, v_profile_three);
  delete from public.brand_onboarding_drafts where profile_id = v_profile_brand;
  delete from cosign_private.brand_work_email_challenges
    where profile_id = v_profile_brand;
  delete from cosign_private.brand_work_email_verifications
    where profile_id = v_profile_brand;
  delete from public.brand_memberships where workspace_id = v_workspace;
  delete from public.brand_workspaces where id = v_workspace;
  delete from public.creator_accounts
    where user_id in (v_creator_one, v_creator_two, v_creator_three);
  delete from public.audit_events
    where actor_user_id in (v_creator_one, v_creator_two, v_creator_three, v_brand_user)
       or subject_id in (v_profile_one, v_profile_two, v_profile_three,
         v_profile_brand, v_workspace, v_campaign, v_app_one, v_app_two);
  delete from public.profiles
    where id in (v_profile_one, v_profile_two, v_profile_three, v_profile_brand);

  if to_regclass('auth.identities') is not null then
    execute 'delete from auth.identities where user_id in ($1, $2, $3, $4)'
      using v_creator_one, v_creator_two, v_brand_user, v_creator_three;
  end if;
  delete from auth.users
    where id in (v_creator_one, v_creator_two, v_creator_three, v_brand_user);
end;
$$;
