-- Confirm a sender's exact message after it leaves the latest history page.
-- Use the existing profile-bound conversation authorization on every read.
create function public.get_my_creator_friend_message_receipt(
  p_profile_id uuid,
  p_thread_id uuid,
  p_message_id uuid,
  p_body text
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if p_profile_id is null or p_thread_id is null or p_message_id is null
      or p_body is null or pg_catalog.char_length(p_body) not between 1 and 4000 then
    raise exception 'invalid_creator_friend_message' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.get_creator_friend_thread(p_profile_id) allowed
    where allowed.thread_id = p_thread_id
  ) then
    raise exception 'creator_friend_thread_unavailable' using errcode = '42501';
  end if;
  return exists (
    select 1 from public.creator_friend_messages message
    where message.thread_id = p_thread_id and message.id = p_message_id
      and message.sender_user_id = v_actor and message.body = p_body
  );
end;
$$;

revoke all on function public.get_my_creator_friend_message_receipt(uuid, uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.get_my_creator_friend_message_receipt(uuid, uuid, uuid, text)
  to authenticated;
