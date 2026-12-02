-- Preserve the native RPC while giving the web a non-retryable stale conflict.
create function public.set_my_creator_featured_accounts_web(
  p_profile_id uuid, p_expected_revision bigint, p_request_id uuid, p_connection_ids uuid[]
) returns bigint language plpgsql security invoker set search_path = '' as $$
begin
  return public.set_my_creator_featured_accounts(
    p_profile_id, p_expected_revision, p_request_id, p_connection_ids
  );
exception when serialization_failure then
  if sqlerrm = 'profile_changed' then
    raise exception 'profile_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;

revoke all on function public.set_my_creator_featured_accounts_web(uuid,bigint,uuid,uuid[]) from public, anon;
grant execute on function public.set_my_creator_featured_accounts_web(uuid,bigint,uuid,uuid[]) to authenticated;
