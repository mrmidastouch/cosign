begin;

-- Preserve the recipient and campaign permission checks in the existing
-- reader, and bind the mobile route to the deal's workspace before returning
-- the original provider and content identity.
create function public.get_my_scoped_brand_campaign_post_notice_target(
  p_notification_id uuid, p_deal_id uuid, p_workspace_id uuid
)
returns table (platform text, provider_content_id text)
language sql stable security definer set search_path = ''
as $$
  select target.platform, target.provider_content_id
  from public.get_my_brand_campaign_post_notice_target(p_notification_id, p_deal_id) target
  where exists (
    select 1 from public.deals deal
    where deal.id = p_deal_id and deal.brand_workspace_id = p_workspace_id
  )
$$;

revoke all on function public.get_my_scoped_brand_campaign_post_notice_target(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_scoped_brand_campaign_post_notice_target(uuid, uuid, uuid)
  to authenticated;

commit;
