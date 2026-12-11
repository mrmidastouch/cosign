-- A stale campaign report needs a user refresh, not a serialization retry.
create function public.submit_content_safety_report_web(
  p_kind text, p_content_id uuid, p_context_id uuid, p_version integer,
  p_category text, p_details text, p_request_id uuid
) returns uuid language plpgsql security invoker set search_path = '' as $$
begin
  return public.submit_content_safety_report(
    p_kind, p_content_id, p_context_id, p_version, p_category, p_details, p_request_id
  );
exception when serialization_failure then
  if sqlerrm = 'content_report_campaign_changed' then
    raise exception 'content_report_campaign_changed' using errcode = 'P0001';
  end if;
  raise;
end;
$$;
revoke all on function public.submit_content_safety_report_web(text, uuid, uuid, integer, text, text, uuid) from public, anon;
grant execute on function public.submit_content_safety_report_web(text, uuid, uuid, integer, text, text, uuid) to authenticated;
