-- Invitation cards need the custom focus selected for Circles whose focus is
-- `other`. Keep the same authenticated-Creator and friend-block boundary.
drop function public.list_my_creator_circle_invitations();

create function public.list_my_creator_circle_invitations()
returns table (
  invitation_id uuid, circle_id uuid, circle_name text, focus text,
  other_focus text, purpose text, inviter_handle text, created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);
  return query
    select invitation.id, circle.id, circle.name, circle.focus,
      circle.other_focus, circle.purpose, profile.handle, invitation.created_at
    from cosign_private.creator_circle_invitations invitation
    join public.creator_circles circle on circle.id = invitation.circle_id
    join public.profiles profile on profile.owner_user_id = invitation.invited_by_user_id
      and profile.kind = 'creator'
    where invitation.invited_user_id = v_actor and invitation.status = 'pending'
      and circle.state = 'active'
      and not exists (select 1 from public.creator_friend_blocks block
        where (block.blocker_user_id = v_actor and block.blocked_user_id = invitation.invited_by_user_id)
           or (block.blocked_user_id = v_actor and block.blocker_user_id = invitation.invited_by_user_id))
    order by invitation.created_at desc, invitation.id desc
    limit 50;
end;
$$;

revoke all on function public.list_my_creator_circle_invitations()
  from public, anon, authenticated;
grant execute on function public.list_my_creator_circle_invitations()
  to authenticated;
comment on function public.list_my_creator_circle_invitations() is
  'Lists a Creator’s pending Circle invitations with custom focus context, excluding invitations across friend blocks.';
