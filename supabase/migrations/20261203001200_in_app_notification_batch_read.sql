-- Mark only the current user's loaded notifications, without changing the
-- rest of the feed or rewriting notifications already marked read.
begin;

create function public.mark_my_in_app_notifications_read(p_role text, p_notification_ids uuid[])
returns table (notification_id uuid, read_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_locked_ids uuid[];
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_role is null or p_role not in ('creator', 'brand')
      or p_notification_ids is null or pg_catalog.array_ndims(p_notification_ids) is distinct from 1
      or pg_catalog.cardinality(p_notification_ids) not between 1 and 100
      or pg_catalog.cardinality(p_notification_ids) <> (
        select count(distinct requested.id) from pg_catalog.unnest(p_notification_ids) requested(id)
      ) then
    raise exception 'invalid_notification_batch' using errcode = '22023';
  end if;

  -- Use one lock order for overlapping batches, then recheck access in a
  -- fresh statement in case an assignment was revoked during the wait.
  select pg_catalog.array_agg(unread.id) into v_locked_ids from (
    select notice.id from public.in_app_notifications notice
      where notice.id = any(p_notification_ids) and notice.recipient_user_id = v_actor
        and notice.recipient_role = p_role and notice.read_at is null
        and cosign_private.can_read_in_app_notification(notice.id, v_actor)
      order by notice.id for update
  ) unread;
  update public.in_app_notifications notice set read_at = pg_catalog.now()
    where notice.id = any(v_locked_ids) and notice.read_at is null
      and cosign_private.can_read_in_app_notification(notice.id, v_actor);

  return query
    select notice.id, notice.read_at from public.in_app_notifications notice
      where notice.id = any(p_notification_ids) and notice.recipient_user_id = v_actor
        and notice.recipient_role = p_role and notice.read_at is not null
        and cosign_private.can_read_in_app_notification(notice.id, v_actor)
      order by notice.id;
end;
$$;

revoke all on function public.mark_my_in_app_notifications_read(text, uuid[])
  from public, anon, authenticated, service_role;
grant execute on function public.mark_my_in_app_notifications_read(text, uuid[])
  to authenticated;

commit;
