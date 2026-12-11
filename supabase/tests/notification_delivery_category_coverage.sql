-- Keep channel eligibility aligned with the notification event matrix and
-- the generic APNs payload allowlist. This fixture performs no delivery or
-- persistent writes.
begin;

do $$
declare
  v_case record;
  v_push_category text;
  v_email_category text;
begin
  for v_case in
    select * from (values
      ('private_message', 'creator', 'deals', 'deals'),
      ('private_message', 'brand', 'deals', 'deals'),
      ('application_accepted', 'creator', 'deals', 'deals'),
      ('application_under_review', 'creator', 'campaigns', null::text),
      ('application_passed', 'creator', 'campaigns', null::text),
      ('campaign_announcement', 'creator', 'campaigns', null::text),
      ('campaign_room_message', 'creator', 'campaigns', null::text),
      ('campaign_room_message', 'brand', 'campaigns', null::text),
      ('campaign_outreach_response', 'brand', 'campaigns', null::text),
      ('new_application', 'brand', 'campaigns', 'campaigns'),
      ('completion_submitted', 'brand', 'deals', 'deals'),
      ('completion_approved', 'creator', 'deals', null::text),
      ('deliverable_submitted', 'brand', 'deals', 'deals'),
      ('revision_requested', 'creator', 'deals', 'deals'),
      ('deliverable_approved', 'creator', 'deals', null::text),
      ('contract_for_review', 'creator', 'deals', 'deals'),
      ('creator_friend_message', 'creator', 'community', null::text),
      ('circle_invite', 'creator', 'community', null::text),
      ('friend_request', 'creator', 'community', null::text),
      ('friend_accepted', 'creator', 'community', null::text),
      ('circle_mention', 'creator', 'community', null::text),
      ('support_ticket_reply', 'brand', 'support', 'support'),
      ('support_ticket_reply', 'creator', 'support', 'support'),
      ('campaign_due_soon', 'creator', null::text, null::text),
      ('campaign_deadline', 'brand', null::text, null::text),
      ('creator_payout_paid', 'creator', null::text, null::text),
      ('creator_payout_failed', 'creator', null::text, null::text),
      ('payment_available', 'creator', null::text, null::text),
      ('completion_disputed', 'creator', null::text, null::text),
      ('dispute_response_received', 'brand', null::text, null::text),
      ('dispute_resolved', 'brand', null::text, null::text),
      ('brand_outreach', 'creator', null::text, null::text),
      ('creator_contract_signed', 'brand', null::text, null::text),
      ('campaign_post_linked', 'brand', null::text, null::text),
      ('application_withdrawn', 'brand', null::text, null::text),
      ('circle_join_request', 'creator', null::text, null::text),
      ('circle_join_approved', 'creator', null::text, null::text),
      ('circle_join_declined', 'creator', null::text, null::text),
      ('future_unknown_event', 'creator', null::text, null::text),
      ('friend_request', 'brand', null::text, null::text),
      ('payment_available', 'brand', null::text, null::text)
    ) as expected(event_type, recipient_role, push_category, email_category)
  loop
    v_push_category := cosign_private.notification_category(
      v_case.event_type, v_case.recipient_role
    );
    v_email_category := cosign_private.notification_email_category(
      v_case.event_type, v_case.recipient_role
    );
    if v_push_category is distinct from v_case.push_category
        or v_email_category is distinct from v_case.email_category then
      raise exception
        'notification event % for % mapped push %, email %; expected push %, email %',
        v_case.event_type, v_case.recipient_role,
        v_push_category, v_email_category,
        v_case.push_category, v_case.email_category;
    end if;
  end loop;
end;
$$;

rollback;
