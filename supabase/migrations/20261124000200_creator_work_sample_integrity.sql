-- Keep Creator portfolio samples unique and shareable at the finalized-profile
-- boundary. Drafts remain permissive so partial onboarding can be saved.
-- Backfill: none; existing published profiles are preserved.
-- RLS: unchanged. The trigger guards the existing SECURITY DEFINER RPC writes
-- and any future privileged writes without granting clients table access.
-- Repair: submit a corrected work-sample array through the Creator profile RPC.
-- Test: creator_work_sample_integrity.sql exercises completion, profile edits,
-- canonical duplicates, reserved example.com hosts, and partial drafts.

create function cosign_private.creator_work_example_identity(p_url text)
returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  v_parts text[];
  v_scheme text;
  v_host text;
  v_port text;
  v_path text;
begin
  if not cosign_private.valid_onboarding_url(p_url) then
    return null;
  end if;
  v_parts := pg_catalog.regexp_match(
    p_url,
    '^(https?)://([a-z0-9.-]+)(:[0-9]{1,5})?(/[^[:space:]]*)?$',
    'i'
  );
  if v_parts is null then
    return null;
  end if;

  v_scheme := pg_catalog.lower(v_parts[1]);
  v_host := pg_catalog.lower(v_parts[2]);
  if pg_catalog.right(v_host, 1) = '.' then
    v_host := pg_catalog.left(v_host, pg_catalog.length(v_host) - 1);
  end if;
  v_port := v_parts[3];
  if (v_scheme = 'https' and v_port is not null
        and pg_catalog.substr(v_port, 2)::integer = 443)
      or (v_scheme = 'http' and v_port is not null
        and pg_catalog.substr(v_port, 2)::integer = 80) then
    v_port := null;
  end if;
  v_path := coalesce(nullif(v_parts[4], ''), '/');

  return v_scheme || '://' || v_host || coalesce(v_port, '') || v_path;
end;
$$;
revoke all on function cosign_private.creator_work_example_identity(text)
  from public, anon, authenticated;

create function cosign_private.creator_work_example_urls_are_valid(p_urls text[])
returns boolean
language sql immutable
set search_path = ''
as $$
  select p_urls is not null
    and pg_catalog.cardinality(p_urls) between 3 and 6
    and not exists (
      select 1
      from pg_catalog.unnest(p_urls) as item(url)
      where not cosign_private.valid_onboarding_url(item.url)
        or item.url is null
        or cosign_private.creator_work_example_identity(item.url)
          ~* '^https?://([a-z0-9.-]+\.)?example\.com(:[0-9]{1,5})?/'
    )
    and (
      select pg_catalog.count(distinct
        cosign_private.creator_work_example_identity(item.url))
      from pg_catalog.unnest(p_urls) as item(url)
    ) = pg_catalog.cardinality(p_urls);
$$;
revoke all on function cosign_private.creator_work_example_urls_are_valid(text[])
  from public, anon, authenticated;

create function cosign_private.guard_creator_work_example_urls()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Preserve unrelated edits to any legacy row that already has its samples.
  if tg_op = 'UPDATE'
      and new.work_example_urls is not distinct from old.work_example_urls then
    return new;
  end if;

  if not cosign_private.creator_work_example_urls_are_valid(new.work_example_urls) then
    raise exception 'creator_work_examples_invalid' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_creator_work_example_urls()
  from public, anon, authenticated;

create trigger creator_work_example_urls_integrity
  before insert or update on public.creator_profile_details
  for each row execute function cosign_private.guard_creator_work_example_urls();
