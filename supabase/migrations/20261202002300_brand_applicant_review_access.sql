-- Active applicant queues can recheck the same permission without reading profiles.
create function public.can_my_brand_review_campaign_applications(
  p_workspace_id uuid,
  p_campaign_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.campaigns campaign
    where campaign.id = p_campaign_id
      and campaign.brand_workspace_id = p_workspace_id
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, auth.uid(), 'review_applications', p_campaign_id
      )
  );
$$;

revoke all on function public.can_my_brand_review_campaign_applications(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.can_my_brand_review_campaign_applications(uuid, uuid)
  to authenticated;
