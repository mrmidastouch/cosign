-- An opaque owner-scoped revision lets native Circle caches revalidate after
-- block changes without exposing the other Creator or the direction of a block.
begin;

create table cosign_private.creator_circle_visibility_revisions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  revision uuid not null
);
alter table cosign_private.creator_circle_visibility_revisions enable row level security;
revoke all on table cosign_private.creator_circle_visibility_revisions
  from public, anon, authenticated, service_role;

create function cosign_private.advance_creator_circle_visibility_revision()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_blocker uuid;
  v_blocked uuid;
begin
  if tg_op = 'INSERT' then
    v_blocker := new.blocker_user_id;
    v_blocked := new.blocked_user_id;
  else
    v_blocker := old.blocker_user_id;
    v_blocked := old.blocked_user_id;
  end if;

  insert into cosign_private.creator_circle_visibility_revisions (user_id, revision)
    select actor.id, pg_catalog.gen_random_uuid() from auth.users actor
    where actor.id in (v_blocker, v_blocked)
    order by actor.id
  on conflict (user_id) do update set revision = excluded.revision;
  return null;
end;
$$;
revoke all on function cosign_private.advance_creator_circle_visibility_revision()
  from public, anon, authenticated, service_role;

create trigger creator_circle_visibility_revision
  after insert or delete on public.creator_friend_blocks
  for each row execute function cosign_private.advance_creator_circle_visibility_revision();

create or replace function public.get_my_creator_circle_room_access(p_circle_id uuid)
returns table (room jsonb, viewer_role text, channels jsonb)
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.to_jsonb(room) || pg_catalog.jsonb_build_object(
      'visibility_revision', coalesce(visibility.revision, '00000000-0000-0000-0000-000000000000'::uuid)
    ),
    (select membership.role from public.creator_circle_memberships membership
      where membership.circle_id = room.circle_id and membership.user_id = auth.uid()
        and membership.state = 'member'),
    (select coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('channel_id', channel.channel_id, 'name', channel.name,
          'kind', channel.kind, 'state', channel.state) order by channel.ordinality
      ), '[]'::jsonb)
      from public.list_creator_circle_channels(room.circle_id) with ordinality channel)
  from public.get_creator_circle_room(p_circle_id) room
  left join cosign_private.creator_circle_visibility_revisions visibility
    on visibility.user_id = auth.uid();
$$;

commit;
