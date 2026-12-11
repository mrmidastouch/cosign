begin;

create function public.list_my_joined_creator_circle_page(
  p_before_at timestamptz default null, p_before_id uuid default null, p_limit integer default 21
)
returns table (
  circle_id uuid, name text, focus text, other_focus text, purpose text,
  visibility text, invite_policy text, member_count integer,
  my_state text, my_role text, can_join boolean, state text, joined_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_creator uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_creator);
  if p_limit is null or p_limit not between 1 and 51 or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_circle_page' using errcode = '22023';
  end if;
  return query
    select circle.id, circle.name, circle.focus, circle.other_focus, circle.purpose,
      circle.visibility, circle.invite_policy,
      (select count(*)::integer from public.creator_circle_memberships m
        where m.circle_id = circle.id and m.state = 'member'),
      membership.state, membership.role, false, circle.state, coalesce(membership.joined_at, circle.created_at)
    from public.creator_circle_memberships membership
    join public.creator_circles circle on circle.id = membership.circle_id
    where membership.user_id = v_creator and membership.state = 'member'
      and (p_before_at is null or
        (coalesce(membership.joined_at, circle.created_at), circle.id) < (p_before_at, p_before_id))
    order by coalesce(membership.joined_at, circle.created_at) desc, circle.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_my_joined_creator_circle_page(timestamptz,uuid,integer) from public, anon;
grant execute on function public.list_my_joined_creator_circle_page(timestamptz,uuid,integer) to authenticated;

commit;
