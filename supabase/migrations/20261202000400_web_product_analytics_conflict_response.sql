-- Keep deterministic stale preference writes from being retried as serialization failures.
create function public.save_my_product_analytics_preference_web(
  p_enabled boolean, p_expected_version integer, p_request_id uuid
) returns table (enabled boolean, version integer, updated_at timestamptz)
language plpgsql security invoker set search_path = '' as $$
begin
  return query select * from public.save_my_product_analytics_preference(
    p_enabled, p_expected_version, p_request_id
  );
exception when serialization_failure then
  if sqlerrm = 'stale_product_analytics_preference' then
    raise exception 'stale_product_analytics_preference' using errcode = 'P0001';
  end if;
  raise;
end;
$$;
revoke all on function public.save_my_product_analytics_preference_web(boolean, integer, uuid) from public, anon;
grant execute on function public.save_my_product_analytics_preference_web(boolean, integer, uuid) to authenticated;
