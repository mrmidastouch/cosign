-- Disposable-only regression for private Circle mention delivery and routing.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_circle_message_mentions'::regclass)
      or has_table_privilege('anon',
        'cosign_private.creator_circle_message_mentions', 'select')
      or has_table_privilege('authenticated',
        'cosign_private.creator_circle_message_mentions', 'select')
      or not has_function_privilege('authenticated',
        'public.list_creator_circle_messages_around(uuid,uuid,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.list_creator_circle_messages_around(uuid,uuid,uuid)', 'execute') then
    raise exception 'Circle mention storage or exact-message RPC grants are unsafe';
  end if;
end;
$$;

insert into auth.users (id) values
  ('f7000000-0000-4000-8000-000000000001'),
  ('f7000000-0000-4000-8000-000000000002'),
  ('f7000000-0000-4000-8000-000000000003');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('f7100000-0000-4000-8000-000000000001', 'creator', 'mention_sender',
    'Mention Sender', 'f7000000-0000-4000-8000-000000000001', now()),
  ('f7100000-0000-4000-8000-000000000002', 'creator', 'MentionTarget',
    'Mention Target', 'f7000000-0000-4000-8000-000000000002', now()),
  ('f7100000-0000-4000-8000-000000000003', 'creator', 'outside_circle',
    'Outside Circle', 'f7000000-0000-4000-8000-000000000003', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('f7000000-0000-4000-8000-000000000001', 'f7100000-0000-4000-8000-000000000001', 'complete'),
  ('f7000000-0000-4000-8000-000000000002', 'f7100000-0000-4000-8000-000000000002', 'complete'),
  ('f7000000-0000-4000-8000-000000000003', 'f7100000-0000-4000-8000-000000000003', 'complete');
insert into public.creator_circles (
  id, owner_user_id, name, focus, purpose, visibility, invite_policy
) values (
  'f7200000-0000-4000-8000-000000000001',
  'f7000000-0000-4000-8000-000000000001',
  'Mention test circle', 'ugc', 'A private disposable mention-routing fixture.',
  'private', 'members'
);
insert into public.creator_circle_memberships (
  circle_id, user_id, role, state, joined_at
) values
  ('f7200000-0000-4000-8000-000000000001',
    'f7000000-0000-4000-8000-000000000001', 'owner', 'member', now()),
  ('f7200000-0000-4000-8000-000000000001',
    'f7000000-0000-4000-8000-000000000002', 'member', 'member', now());
insert into public.creator_circle_channels (
  id, circle_id, name, kind, created_by_user_id
) values (
  'f7300000-0000-4000-8000-000000000001',
  'f7200000-0000-4000-8000-000000000001', 'Main chat', 'main',
  'f7000000-0000-4000-8000-000000000001'
);
insert into public.creator_circle_messages (
  id, circle_id, channel_id, sender_user_id, body
) values
  ('f7400000-0000-4000-8000-000000000001',
    'f7200000-0000-4000-8000-000000000001',
    'f7300000-0000-4000-8000-000000000001',
    'f7000000-0000-4000-8000-000000000001',
    'Hello @MentionTarget, and @mentiontarget!'),
  ('f7400000-0000-4000-8000-000000000002',
    'f7200000-0000-4000-8000-000000000001',
    'f7300000-0000-4000-8000-000000000001',
    'f7000000-0000-4000-8000-000000000001',
    'Do not match embedded@MentionTarget or @outside_circle.');

\if :{?web_notice_checks}
savepoint hyphenated_mention_fixture;
update public.profiles set handle = 'Mention-Target'
where id = 'f7100000-0000-4000-8000-000000000002';
insert into public.creator_circle_messages (id, circle_id, channel_id, sender_user_id, body)
values ('f7400000-0000-4000-8000-000000000003',
  'f7200000-0000-4000-8000-000000000001', 'f7300000-0000-4000-8000-000000000001',
  'f7000000-0000-4000-8000-000000000001', 'Hello @Mention-Target.');
do $$
begin
  if not exists (select 1 from public.in_app_notifications
    where event_type = 'circle_mention' and source_message_id = 'f7400000-0000-4000-8000-000000000003'
      and recipient_user_id = 'f7000000-0000-4000-8000-000000000002') then
    raise exception 'hyphenated Creator handle did not receive its own mention';
  end if;
end;
$$;
rollback to savepoint hyphenated_mention_fixture;
release savepoint hyphenated_mention_fixture;
insert into public.creator_circle_messages (circle_id, channel_id, sender_user_id, body, sent_at)
select 'f7200000-0000-4000-8000-000000000001'::uuid,
  'f7300000-0000-4000-8000-000000000001'::uuid,
  'f7000000-0000-4000-8000-000000000001'::uuid, 'Newer message ' || message_number,
  now() + message_number * interval '1 second'
from generate_series(1, 52) message_number;
select id as notice_id from public.in_app_notifications
  where event_type = 'circle_mention' and source_message_id = 'f7400000-0000-4000-8000-000000000001' \gset
select set_config('cosign.test.web_mention_notice', :'notice_id', true);
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_notice uuid := current_setting('cosign.test.web_mention_notice')::uuid;
  v_circle uuid := 'f7200000-0000-4000-8000-000000000001';
  v_channel uuid := 'f7300000-0000-4000-8000-000000000001';
  v_cursor record;
begin
  if exists (select 1 from public.list_creator_circle_messages(v_circle,v_channel,null,null,50)
    where message_id = 'f7400000-0000-4000-8000-000000000001') then
    raise exception 'the mention is still inside the latest page';
  end if;
  select * into strict v_cursor from public.list_creator_circle_messages(v_circle,v_channel,null,null,50)
    offset 49 limit 1;
  if not exists (select 1 from public.list_creator_circle_messages(
      v_circle,v_channel,v_cursor.sent_at,v_cursor.message_id,50)
    where message_id = 'f7400000-0000-4000-8000-000000000001') then
    raise exception 'normal timeline pagination could not reach the older mention';
  end if;
  if not exists (select 1 from public.get_my_creator_circle_mention(
    v_notice, v_circle, v_channel, 'f7400000-0000-4000-8000-000000000001')
    where body = 'Hello @MentionTarget, and @mentiontarget!') then
    raise exception 'recipient could not read the exact mentioned message';
  end if;
  if exists (select 1 from public.get_my_creator_circle_mention(
    v_notice, v_circle, v_channel, 'f7400000-0000-4000-8000-000000000002')) then
    raise exception 'mention notification allowed a substituted message';
  end if;
  perform set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
  if exists (select 1 from public.get_my_creator_circle_mention(
    v_notice, v_circle, v_channel, 'f7400000-0000-4000-8000-000000000001')) then
    raise exception 'other Circle member read the recipient-only notice';
  end if;
end;
$$;
reset role;

savepoint hidden_mention_fixture;
insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
  values ('f7000000-0000-4000-8000-000000000002','f7000000-0000-4000-8000-000000000001');
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.get_my_creator_circle_mention(
    current_setting('cosign.test.web_mention_notice')::uuid,
    'f7200000-0000-4000-8000-000000000001','f7300000-0000-4000-8000-000000000001',
    'f7400000-0000-4000-8000-000000000001')) then
    raise exception 'a blocked sender still appeared in the exact mention';
  end if;
end;
$$;
reset role;
rollback to savepoint hidden_mention_fixture;
release savepoint hidden_mention_fixture;

savepoint redacted_mention_fixture;
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
set local role authenticated;
select public.redact_creator_circle_message('f7200000-0000-4000-8000-000000000001',
  'f7400000-0000-4000-8000-000000000001', 'Disposable redaction check', gen_random_uuid());
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
do $$
begin
  if exists (select 1 from public.get_my_creator_circle_mention(
    current_setting('cosign.test.web_mention_notice')::uuid,
    'f7200000-0000-4000-8000-000000000001','f7300000-0000-4000-8000-000000000001',
    'f7400000-0000-4000-8000-000000000001')) then
    raise exception 'a redacted message still appeared in its exact mention';
  end if;
end;
$$;
reset role;
rollback to savepoint redacted_mention_fixture;
release savepoint redacted_mention_fixture;
\endif

do $$
declare
  v_notification public.in_app_notifications%rowtype;
begin
  if (select count(*) from cosign_private.creator_circle_message_mentions
      where recipient_user_id = 'f7000000-0000-4000-8000-000000000002') <> 1
      or exists (
        select 1 from cosign_private.creator_circle_message_mentions
        where message_id = 'f7400000-0000-4000-8000-000000000002'
      ) then
    raise exception 'Circle mention parsing, case folding, or deduplication failed';
  end if;

  select * into strict v_notification from public.in_app_notifications notification
    where notification.recipient_user_id = 'f7000000-0000-4000-8000-000000000002'
      and notification.source_message_id = 'f7400000-0000-4000-8000-000000000001';
  if v_notification.event_type <> 'circle_mention'
      or v_notification.source_kind <> 'circle_mention'
      or v_notification.target_path <>
        '/app/creator/community?circle=f7200000-0000-4000-8000-000000000001'
        || '&channel=f7300000-0000-4000-8000-000000000001'
        || '&message=f7400000-0000-4000-8000-000000000001'
      or v_notification.email_state <> 'not_configured'
      or exists (
        select 1 from cosign_private.notification_delivery_outbox outbox
        where outbox.notification_id = v_notification.id
      ) then
    raise exception 'Circle mention notice leaked content or queued email';
  end if;
  if not cosign_private.can_read_in_app_notification(
      v_notification.id, 'f7000000-0000-4000-8000-000000000002') then
    raise exception 'current Circle member could not authorize the exact mention';
  end if;
  if cosign_private.can_read_in_app_notification(
      v_notification.id, 'f7000000-0000-4000-8000-000000000003') then
    raise exception 'non-member could authorize the Circle mention';
  end if;

  update public.creator_circle_memberships
    set state = 'left', joined_at = null
    where circle_id = 'f7200000-0000-4000-8000-000000000001'
      and user_id = 'f7000000-0000-4000-8000-000000000002';
  if cosign_private.can_read_in_app_notification(
      v_notification.id, 'f7000000-0000-4000-8000-000000000002') then
    raise exception 'former Circle member could still authorize the mention';
  end if;
end;
$$;

\if :{?web_notice_checks}
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.get_my_creator_circle_mention(
    current_setting('cosign.test.web_mention_notice')::uuid,
    'f7200000-0000-4000-8000-000000000001', 'f7300000-0000-4000-8000-000000000001',
    'f7400000-0000-4000-8000-000000000001')) then
    raise exception 'former Circle member read the exact web notice';
  end if;
end;
$$;
reset role;
select 'web_circle_mention_destination PASS' as result;
\endif

rollback;
select 'creator_circle_mention_notifications PASS' as result;
