-- Require a saved Campaign goal before any Meta Ads version becomes public.
-- The editor already blocks publication without campaign_versions.requirements,
-- but the publication RPC is callable directly and must enforce the same rule.
-- Backfill: none; existing published versions are immutable and untouched.
-- RLS: the trigger runs only inside an already-authorized campaign write; no
-- additional table or function grants are introduced.
-- Retry: failed publication rolls back before its idempotency record is stored.
-- Repair: forward-only; save a new draft version with a goal, then publish it.
-- Test: supabase/tests/meta_ads_campaign_goal_publication.sql.

create function cosign_private.require_meta_campaign_goal_on_publish()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.kind = 'meta_ads'
      and new.published_version is not null
      and new.published_version is distinct from old.published_version
      and not exists (
        select 1 from public.campaign_versions version
        where version.campaign_id = new.id
          and version.version = new.published_version
          and version.kind = 'meta_ads'
          and nullif(pg_catalog.btrim(version.requirements), '') is not null
      ) then
    raise exception 'meta_campaign_goal_missing' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.require_meta_campaign_goal_on_publish()
  from public, anon, authenticated;

create trigger campaigns_require_meta_goal_before_publish
  before insert or update of kind, published_version on public.campaigns
  for each row execute function cosign_private.require_meta_campaign_goal_on_publish();
