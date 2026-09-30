-- Same-platform multi-account applications are not supported until a campaign
-- brief can express that requirement structurally. Keep application writes
-- fail-closed instead of interpreting free-text requirements as authorization.
-- Historical selections are backfilled from their provider-owned connection.
-- RLS and existing client grants remain unchanged; only the owner RPC writes.
-- Test: application_account_platforms.sql covers backfill, derived platform,
-- same-platform RPC rejection, and distinct-platform submission acceptance.

alter table public.application_account_selections
  add column platform public.cosign_social_platform;

update public.application_account_selections selection
  set platform = connection.platform
  from public.creator_social_connections connection
  where connection.id = selection.connection_id
    and connection.creator_user_id = selection.creator_user_id;

alter table public.application_account_selections
  alter column platform set not null;

create function cosign_private.set_application_selection_platform()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  select connection.platform into new.platform
    from public.creator_social_connections connection
    where connection.id = new.connection_id
      and connection.creator_user_id = new.creator_user_id;
  if not found then
    raise exception 'application_account_unavailable' using errcode = '42501';
  end if;

  if exists (
    select 1
      from public.application_account_selections selection
      where selection.application_id = new.application_id
        and selection.platform = new.platform
        and (tg_op = 'INSERT' or
          (selection.application_id, selection.connection_id)
            <> (old.application_id, old.connection_id))
  ) then
    raise exception 'application_platform_already_selected'
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.set_application_selection_platform()
  from public, anon, authenticated;

create trigger application_account_selections_platform_guard
  before insert or update of connection_id, creator_user_id
  on public.application_account_selections
  for each row execute function cosign_private.set_application_selection_platform();

create unique index application_account_selections_one_per_platform_key
  on public.application_account_selections (application_id, platform);
