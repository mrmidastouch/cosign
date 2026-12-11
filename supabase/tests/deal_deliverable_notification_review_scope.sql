begin;
set constraints deals_current_contract_version_fk deferred;

do $$
declare
  v_creator constant uuid := 'b3100000-0000-4000-8000-000000000001';
  v_owner constant uuid := 'b3100000-0000-4000-8000-000000000002';
  v_reviewer constant uuid := 'b3100000-0000-4000-8000-000000000003';
  v_unassigned constant uuid := 'b3100000-0000-4000-8000-000000000004';
  v_read_only constant uuid := 'b3100000-0000-4000-8000-000000000005';
  v_creator_profile constant uuid := 'b3100000-0000-4000-8000-000000000006';
  v_brand_profile constant uuid := 'b3100000-0000-4000-8000-000000000007';
  v_workspace constant uuid := 'b3100000-0000-4000-8000-000000000008';
  v_campaign constant uuid := 'b3100000-0000-4000-8000-000000000009';
  v_application constant uuid := 'b3100000-0000-4000-8000-000000000010';
  v_deal constant uuid := 'b3100000-0000-4000-8000-000000000011';
  v_item constant uuid := 'b3100000-0000-4000-8000-000000000012';
begin
  insert into auth.users (id) values
    (v_creator), (v_owner), (v_reviewer), (v_unassigned), (v_read_only);
  insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
    (v_creator_profile, 'creator', 'submission_notice_creator', 'Notice QA Creator', v_creator),
    (v_brand_profile, 'brand', 'submission_notice_brand', 'Notice QA Brand', v_owner);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    values (v_creator, v_creator_profile, 'complete');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
    values (v_workspace, v_brand_profile, v_owner);
  insert into public.brand_memberships (workspace_id, user_id, role) values
    (v_workspace, v_owner, 'owner'), (v_workspace, v_reviewer, 'editor'),
    (v_workspace, v_unassigned, 'editor'), (v_workspace, v_read_only, 'editor');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, can_approve_deliverables, updated_by_user_id
  ) values
    (v_workspace, v_reviewer, true, true, v_owner),
    (v_workspace, v_unassigned, true, true, v_owner),
    (v_workspace, v_read_only, true, false, v_owner);
  insert into public.campaigns (
    id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id
  ) values (v_campaign, v_workspace, 'tiktok_shop', 'invite_only', 'draft', 'closed', v_owner, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind, title)
    values (v_campaign, 1, 'tiktok_shop', 'Submission notice QA');
  insert into public.campaign_shop_details (campaign_id, version) values (v_campaign, 1);
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values (v_workspace, v_reviewer, v_campaign, v_owner),
    (v_workspace, v_read_only, v_campaign, v_owner);
  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_creator, v_creator_profile, 'accepted');
  insert into public.deals (
    id, application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
  ) values (v_deal, v_application, v_campaign, 1, v_workspace, v_creator, v_creator_profile, 'in_progress', 1, v_owner);
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
  ) values (v_deal, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}', 'notice-qa-fixture', v_owner, now(), now());
  insert into public.deal_deliverables (id, deal_id, campaign_item_id, position, title)
    values (v_item, v_deal, gen_random_uuid(), 49, 'Local review-notice fixture');

  perform set_config('cosign.test.notice_creator', v_creator::text, true);
  perform set_config('cosign.test.notice_owner', v_owner::text, true);
  perform set_config('cosign.test.notice_reviewer', v_reviewer::text, true);
  perform set_config('cosign.test.notice_deal', v_deal::text, true);
  perform set_config('cosign.test.notice_workspace', v_workspace::text, true);
  perform set_config('cosign.test.notice_item', v_item::text, true);
  perform set_config('cosign.test.notice_request', gen_random_uuid()::text, true);
  perform set_config('cosign.test.notice_replacement', gen_random_uuid()::text, true);
end;
$$;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.notice_creator'), true);
set local role authenticated;
select * from public.submit_deal_deliverable_link(
  current_setting('cosign.test.notice_deal')::uuid, current_setting('cosign.test.notice_item')::uuid,
  0, current_setting('cosign.test.notice_request')::uuid, 'https://creator.example/notice-first'
);
select * from public.submit_deal_deliverable_link(
  current_setting('cosign.test.notice_deal')::uuid, current_setting('cosign.test.notice_item')::uuid,
  0, current_setting('cosign.test.notice_request')::uuid, 'https://creator.example/notice-first'
);
reset role;

do $$
declare
  v_owner uuid := current_setting('cosign.test.notice_owner')::uuid;
  v_reviewer uuid := current_setting('cosign.test.notice_reviewer')::uuid;
  v_deal uuid := current_setting('cosign.test.notice_deal')::uuid;
  v_workspace uuid := current_setting('cosign.test.notice_workspace')::uuid;
  v_item uuid := current_setting('cosign.test.notice_item')::uuid;
  v_request uuid := current_setting('cosign.test.notice_request')::uuid;
begin
  if (select array_agg(recipient_user_id order by recipient_user_id) from public.in_app_notifications
      where source_kind = 'deliverable' and source_message_id = v_request) is distinct from array[v_owner, v_reviewer]
      or (select count(*) from public.in_app_notifications
          where source_kind = 'deliverable' and source_message_id = v_request
            and target_path = '/brand/inbox/' || v_deal::text || '?workspace=' || v_workspace::text
              || '#deliverable-' || v_item::text) <> 2 then
    raise exception 'submission or retry emitted the wrong reviewer alerts';
  end if;
  if (select array_agg(topic order by topic) from realtime.messages
        where topic like 'user:b3100000-%:notifications'
          and payload = '{"event":"notifications_changed","payload":{}}'::jsonb)
      is distinct from array['user:' || v_owner::text || ':notifications', 'user:' || v_reviewer::text || ':notifications'] then
    raise exception 'owner-scoped submission invalidations were missing, duplicated or sent outside review scope';
  end if;
  perform set_config('cosign.test.notice_reviewer_alert', id::text, true)
    from public.in_app_notifications where source_kind = 'deliverable'
      and source_message_id = v_request and recipient_user_id = v_reviewer;
end;
$$;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.notice_reviewer'), true);
set local role authenticated;
do $$
declare
  v_alert uuid := current_setting('cosign.test.notice_reviewer_alert')::uuid;
  v_workspace uuid := current_setting('cosign.test.notice_workspace')::uuid;
  v_deal uuid := current_setting('cosign.test.notice_deal')::uuid;
  v_item uuid := current_setting('cosign.test.notice_item')::uuid;
begin
  if not exists (select 1 from public.list_my_in_app_notifications_for_role('brand')
      where notification_id = current_setting('cosign.test.notice_reviewer_alert')::uuid)
      or public.count_my_unread_in_app_notifications_for_role('brand') <> 1 then
    raise exception 'assigned reviewer could not see one unread submission alert';
  end if;
  if not public.can_open_my_brand_deliverable_notice(v_alert, v_workspace, v_deal, v_item)
      or not exists (select 1 from public.list_deal_deliverables(v_deal) where deliverable_id = v_item) then
    raise exception 'assigned reviewer without budget access could not open exact submitted work';
  end if;
  if exists (select 1 from public.get_brand_contract_card(v_workspace, v_deal)) then
    raise exception 'assigned reviewer unexpectedly received the commercial agreement';
  end if;
  if public.can_open_my_brand_deliverable_notice(gen_random_uuid(), v_workspace, v_deal, v_item)
      or public.can_open_my_brand_deliverable_notice(v_alert, gen_random_uuid(), v_deal, v_item)
      or public.can_open_my_brand_deliverable_notice(v_alert, v_workspace, gen_random_uuid(), v_item)
      or public.can_open_my_brand_deliverable_notice(v_alert, v_workspace, v_deal, gen_random_uuid()) then
    raise exception 'deliverable route accepted a mismatched notice, workspace, deal, or item';
  end if;
  if public.count_my_unread_in_app_notifications_for_role('brand') <> 1 then
    raise exception 'deliverable route lookup changed notification read state';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('cosign.test.notice_owner'), true);
  if public.can_open_my_brand_deliverable_notice(v_alert, v_workspace, v_deal, v_item) then
    raise exception 'workspace owner opened another recipient’s notification';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('cosign.test.notice_reviewer'), true);
end;
$$;
reset role;

update public.brand_workspace_member_access set can_approve_deliverables = false
where workspace_id = current_setting('cosign.test.notice_workspace')::uuid
  and user_id = current_setting('cosign.test.notice_reviewer')::uuid;
set local role authenticated;
do $$
begin
  if exists (select 1 from public.list_my_in_app_notifications_for_role('brand')
      where notification_id = current_setting('cosign.test.notice_reviewer_alert')::uuid)
      or public.count_my_unread_in_app_notifications_for_role('brand') <> 0 then
    raise exception 'revoked reviewer retained the submission alert';
  end if;
  if public.can_open_my_brand_deliverable_notice(
      current_setting('cosign.test.notice_reviewer_alert')::uuid,
      current_setting('cosign.test.notice_workspace')::uuid,
      current_setting('cosign.test.notice_deal')::uuid,
      current_setting('cosign.test.notice_item')::uuid
  ) then
    raise exception 'revoked reviewer opened the saved deliverable notification';
  end if;
  begin
    perform public.mark_my_in_app_notification_read(current_setting('cosign.test.notice_reviewer_alert')::uuid);
    raise exception 'revoked reviewer marked a hidden submission alert read';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.notice_creator'), true);
set local role authenticated;
select * from public.submit_deal_deliverable_link(
  current_setting('cosign.test.notice_deal')::uuid, current_setting('cosign.test.notice_item')::uuid,
  1, current_setting('cosign.test.notice_replacement')::uuid, 'https://creator.example/notice-replacement'
);
reset role;

do $$
begin
  if (select array_agg(recipient_user_id) from public.in_app_notifications
      where source_kind = 'deliverable' and source_message_id = current_setting('cosign.test.notice_replacement')::uuid)
      is distinct from array[current_setting('cosign.test.notice_owner')::uuid]
      or (select count(*) from realtime.messages
          where topic = 'user:' || current_setting('cosign.test.notice_reviewer') || ':notifications'
            and payload ->> 'event' = 'notifications_changed') <> 1 then
    raise exception 'replacement notified a reviewer after access was revoked';
  end if;
end;
$$;

rollback;
select 'deal_deliverable_notification_review_scope PASS' as result;
