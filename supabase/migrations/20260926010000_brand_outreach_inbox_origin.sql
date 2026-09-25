-- The Brand Inbox labels direct campaign outreach separately from an
-- application acceptance while returning no private offer or Creator IDs.
-- Forward intent: preserve the same active-member and stable activity cursor.
-- Backfill: none; origin is derived from the canonical deal row.
-- RLS: the existing definer rechecks active Brand membership.
-- Repair: replace the reader in a forward migration.
-- Test: brand_outreach_inbox_origin.sql covers both deal origins and privacy.

drop function public.list_brand_private_inbox(
  uuid, timestamptz, uuid, integer
);
create function public.list_brand_private_inbox(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  campaign_type public.cosign_campaign_type,
  campaign_title text,
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  deal_stage public.cosign_deal_stage,
  accepted_at timestamptz,
  activity_at timestamptz,
  last_message_at timestamptz,
  last_message_preview text,
  last_message_sender_role text,
  deal_origin text
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_workspace_id is null or p_limit is null or p_limit < 1
      or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_brand_private_inbox_query' using errcode = '22023';
  end if;
  if auth.uid() is null or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = auth.uid()
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_unavailable' using errcode = '42501';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      version.kind, version.title, creator.id, creator.handle,
      creator.display_name, deal.stage, deal.accepted_at,
      coalesce(latest.sent_at, deal.accepted_at),
      latest.sent_at, pg_catalog.left(latest.body, 160),
      case when latest.id is null then null
        when latest.sender_user_id = deal.creator_user_id
          then 'creator'::text else 'brand'::text end,
      case when deal.outreach_offer_id is null
        then 'campaign_application' else 'brand_outreach' end
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.profiles creator on creator.id = deal.creator_profile_id
    left join lateral (
      select message.id, message.body, message.sent_at,
        message.sender_user_id
      from public.deal_private_messages message
      where message.deal_id = deal.id
      order by message.sent_at desc, message.id desc
      limit 1
    ) latest on true
    where deal.brand_workspace_id = p_workspace_id
      and (p_before_at is null or
        (coalesce(latest.sent_at, deal.accepted_at), deal.id)
          < (p_before_at, p_before_id))
    order by coalesce(latest.sent_at, deal.accepted_at) desc,
      deal.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_brand_private_inbox(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_private_inbox(
  uuid, timestamptz, uuid, integer
) to authenticated;
