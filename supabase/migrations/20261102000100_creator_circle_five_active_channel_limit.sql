-- Enforce the approved five-active-channel Circle limit at the database
-- boundary. The two system channels count toward the same limit.
-- Test: creator_circles.sql and iOS Circle channel-management acceptance.

create or replace function cosign_private.enforce_creator_circle_active_channel_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_active_count integer;
begin
  if new.state <> 'active' then
    return new;
  end if;

  -- Serialize concurrent channel creation/reactivation for this Circle.
  perform 1
  from public.creator_circles circle
  where circle.id = new.circle_id
  for update;

  if not found then
    raise exception 'creator_circle_unavailable' using errcode = '42501';
  end if;

  select count(*)::integer into v_active_count
  from public.creator_circle_channels channel
  where channel.circle_id = new.circle_id
    and channel.state = 'active'
    and channel.id <> new.id;

  if v_active_count >= 5 then
    raise exception 'creator_circle_channel_limit' using errcode = '54000';
  end if;

  return new;
end;
$$;

revoke all on function cosign_private.enforce_creator_circle_active_channel_limit()
  from public, anon, authenticated, service_role;

drop trigger if exists creator_circle_active_channel_limit
  on public.creator_circle_channels;
create trigger creator_circle_active_channel_limit
  before insert or update on public.creator_circle_channels
  for each row execute function cosign_private.enforce_creator_circle_active_channel_limit();

comment on function cosign_private.enforce_creator_circle_active_channel_limit() is
  'Serializes Circle channel creation/reactivation and limits each Circle to five active channels, including its two system channels.';
