-- Keep a mounted Circle room aligned with the current member's role and channels.
create function public.get_my_creator_circle_room_access(p_circle_id uuid)
returns table (room jsonb, viewer_role text, channels jsonb)
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.to_jsonb(room),
    (select membership.role from public.creator_circle_memberships membership
      where membership.circle_id = room.circle_id and membership.user_id = auth.uid()
        and membership.state = 'member'),
    (select coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('channel_id', channel.channel_id, 'name', channel.name,
          'kind', channel.kind, 'state', channel.state) order by channel.ordinality
      ), '[]'::jsonb)
      from public.list_creator_circle_channels(room.circle_id) with ordinality channel)
  from public.get_creator_circle_room(p_circle_id) room;
$$;

revoke all on function public.get_my_creator_circle_room_access(uuid) from public, anon, authenticated;
grant execute on function public.get_my_creator_circle_room_access(uuid) to authenticated;
