-- Surface new applications on the Brand Desk's recent-activity campaign page.
-- Forward intent: a newly submitted application advances its campaign activity
-- timestamp, so the existing workspace summary order includes active review work.
-- Backfill: none; historical applications remain in the campaign's existing
-- activity order until a new application is submitted.
-- RLS: no new client grants; the trigger runs inside the server-owned submit
-- transaction and writes only the parent campaign timestamp.
-- Repair: forward-only. Keep the campaign and application records unchanged.
-- Test: brand_applicant_queue.sql verifies the new application advances its
-- campaign and brings it to the first Brand Desk summary page.

create function cosign_private.bump_campaign_activity_after_application_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.campaigns
    set updated_at = pg_catalog.statement_timestamp()
    where id = new.campaign_id;
  return new;
end;
$$;
revoke all on function
  cosign_private.bump_campaign_activity_after_application_insert()
  from public, anon, authenticated;

create trigger campaign_application_bump_activity
  after insert on public.campaign_applications
  for each row execute function
    cosign_private.bump_campaign_activity_after_application_insert();
