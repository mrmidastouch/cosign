-- Run after 20261122000200. The pending invitations remain synthetic and
-- transaction-scoped; this verifies custom focus without sending a notice.
begin;

do $$
begin
  if has_function_privilege('anon',
      'public.list_my_creator_circle_invitations()', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_my_creator_circle_invitations()', 'execute') then
    raise exception 'Circle invitation reader grant boundary changed';
  end if;
end;
$$;

insert into auth.users (id) values
  ('f0000000-0000-4000-8000-000000000110'),
  ('f0000000-0000-4000-8000-000000000111');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f1000000-0000-4000-8000-000000000110','creator','circle_focus_owner',
   'Circle Focus Owner','f0000000-0000-4000-8000-000000000110'),
  ('f1000000-0000-4000-8000-000000000111','creator','circle_focus_recipient',
   'Circle Focus Recipient','f0000000-0000-4000-8000-000000000111');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f0000000-0000-4000-8000-000000000110',
   'f1000000-0000-4000-8000-000000000110','complete'),
  ('f0000000-0000-4000-8000-000000000111',
   'f1000000-0000-4000-8000-000000000111','complete');

insert into public.creator_circles (
  id, owner_user_id, name, focus, other_focus, purpose, visibility, invite_policy
) values
  ('f6000000-0000-4000-8000-000000000110',
   'f0000000-0000-4000-8000-000000000110','Live creators','other','Live video',
   'Share production tips.','private','managers_only'),
  ('f6000000-0000-4000-8000-000000000111',
   'f0000000-0000-4000-8000-000000000110','UGC creators','ugc',null,
   'Share production tips.','private','managers_only');
insert into public.creator_circle_memberships (circle_id, user_id, role, state, joined_at)
values
  ('f6000000-0000-4000-8000-000000000110',
   'f0000000-0000-4000-8000-000000000110','owner','member',now()),
  ('f6000000-0000-4000-8000-000000000111',
   'f0000000-0000-4000-8000-000000000110','owner','member',now());
insert into cosign_private.creator_circle_invitations (
  id, circle_id, invited_user_id, invited_by_user_id, request_id
) values
  ('f7000000-0000-4000-8000-000000000110',
   'f6000000-0000-4000-8000-000000000110',
   'f0000000-0000-4000-8000-000000000111',
   'f0000000-0000-4000-8000-000000000110',
   'f8000000-0000-4000-8000-000000000110'),
  ('f7000000-0000-4000-8000-000000000111',
   'f6000000-0000-4000-8000-000000000111',
   'f0000000-0000-4000-8000-000000000111',
   'f0000000-0000-4000-8000-000000000110',
   'f8000000-0000-4000-8000-000000000111');

-- The replacement reader must retain both directions of the prior block
-- exclusion. The rows and assertions are contained by this transaction.
insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
values ('f0000000-0000-4000-8000-000000000110',
        'f0000000-0000-4000-8000-000000000111');

select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000111', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_creator_circle_invitations()) <> 0 then
    raise exception 'invitation reader exposed an invite across an inviter-owned block';
  end if;
end;
$$;
reset role;

delete from public.creator_friend_blocks
where blocker_user_id = 'f0000000-0000-4000-8000-000000000110'
  and blocked_user_id = 'f0000000-0000-4000-8000-000000000111';
insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id)
values ('f0000000-0000-4000-8000-000000000111',
        'f0000000-0000-4000-8000-000000000110');
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_creator_circle_invitations()) <> 0 then
    raise exception 'invitation reader exposed an invite across a recipient-owned block';
  end if;
end;
$$;
reset role;

delete from public.creator_friend_blocks
where blocker_user_id = 'f0000000-0000-4000-8000-000000000111'
  and blocked_user_id = 'f0000000-0000-4000-8000-000000000110';
set local role authenticated;
do $$
declare
  v_custom record;
  v_standard record;
begin
  if (select count(*) from public.list_my_creator_circle_invitations()) <> 2 then
    raise exception 'pending invitation list lost a Circle';
  end if;
  select * into strict v_custom
  from public.list_my_creator_circle_invitations()
  where circle_id = 'f6000000-0000-4000-8000-000000000110';
  if v_custom.focus <> 'other' or v_custom.other_focus <> 'Live video' then
    raise exception 'custom Circle focus was omitted from invitation details';
  end if;
  select * into strict v_standard
  from public.list_my_creator_circle_invitations()
  where circle_id = 'f6000000-0000-4000-8000-000000000111';
  if v_standard.focus <> 'ugc' or v_standard.other_focus is not null then
    raise exception 'standard Circle focus returned inconsistent custom focus';
  end if;
end;
$$;
reset role;

rollback;
select 'creator_circle_invitation_focus_context PASS' as result;
