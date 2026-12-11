-- Forward intent: support short-lived, single-use Brand work-email links.
-- Challenges are issued and consumed only by the trusted Edge Function; the
-- existing proof table remains the only source used by onboarding completion.
-- Backfill: none. Never create a verification proof without consuming a link.

create table cosign_private.brand_work_email_challenges (
  challenge_id uuid not null default gen_random_uuid() unique,
  profile_id uuid primary key,
  profile_kind public.cosign_profile_kind not null default 'brand'
    check (profile_kind = 'brand'),
  owner_user_id uuid not null,
  challenge_email text not null
    check (
      challenge_email = pg_catalog.lower(pg_catalog.btrim(challenge_email))
      and challenge_email ~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    ),
  token_hash text not null unique
    check (token_hash ~ '^[a-f0-9]{64}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  last_sent_at timestamptz not null default now(),
  send_window_started_at timestamptz not null default now(),
  send_window_count smallint not null default 1
    check (send_window_count between 1 and 5),
  constraint brand_work_email_challenges_profile_fk
    foreign key (profile_id, profile_kind, owner_user_id)
    references public.profiles (id, kind, owner_user_id) on delete cascade,
  constraint brand_work_email_challenges_expiry_check
    check (expires_at > created_at and expires_at <= created_at + interval '30 minutes')
);
alter table cosign_private.brand_work_email_challenges enable row level security;
revoke all on cosign_private.brand_work_email_challenges
  from public, anon, authenticated;
grant usage on schema cosign_private to service_role;
grant select, insert, update, delete on cosign_private.brand_work_email_challenges
  to service_role;

create function public.issue_brand_work_email_challenge(
  p_profile_id uuid,
  p_owner_user_id uuid,
  p_token_hash text
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_profile public.profiles%rowtype;
  v_draft public.brand_onboarding_drafts%rowtype;
  v_challenge cosign_private.brand_work_email_challenges%rowtype;
  v_email text;
  v_now timestamptz := pg_catalog.now();
  v_window_started_at timestamptz;
  v_window_count smallint;
begin
  if p_profile_id is null or p_owner_user_id is null
      or p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$'
      then
    raise exception 'invalid_brand_work_email_challenge'
      using errcode = '22023';
  end if;

  select * into v_profile from public.profiles
    where id = p_profile_id and kind = 'brand'
      and owner_user_id = p_owner_user_id and published_at is null
    for update;
  if not found then
    raise exception 'brand_profile_unavailable' using errcode = '42501';
  end if;
  select * into v_draft from public.brand_onboarding_drafts
    where profile_id = p_profile_id and owner_user_id = p_owner_user_id
    for update;
  if not found or v_draft.work_email is null
      or pg_catalog.lower(pg_catalog.btrim(v_draft.work_email))
        !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'brand_work_email_changed' using errcode = '22023';
  end if;
  v_email := pg_catalog.lower(pg_catalog.btrim(v_draft.work_email));
  if exists (
    select 1 from cosign_private.brand_work_email_verifications proof
    where proof.profile_id = p_profile_id
      and proof.owner_user_id = p_owner_user_id
      and proof.verified_email = v_email
  ) then
    raise exception 'brand_work_email_already_verified' using errcode = '23505';
  end if;

  select * into v_challenge from cosign_private.brand_work_email_challenges
    where profile_id = p_profile_id for update;
  if found then
    if v_challenge.last_sent_at > v_now - interval '30 seconds' then
      raise exception 'brand_work_email_rate_limited' using errcode = 'P0001';
    end if;
    if v_challenge.send_window_started_at <= v_now - interval '1 hour' then
      v_window_started_at := v_now;
      v_window_count := 1;
    else
      if v_challenge.send_window_count >= 5 then
        raise exception 'brand_work_email_rate_limited' using errcode = 'P0001';
      end if;
      v_window_started_at := v_challenge.send_window_started_at;
      v_window_count := v_challenge.send_window_count + 1;
    end if;

    update cosign_private.brand_work_email_challenges set
      challenge_id = pg_catalog.gen_random_uuid(),
      owner_user_id = p_owner_user_id,
      challenge_email = v_email,
      token_hash = p_token_hash,
      created_at = v_now,
      expires_at = v_now + interval '30 minutes',
      last_sent_at = v_now,
      send_window_started_at = v_window_started_at,
      send_window_count = v_window_count
    where profile_id = p_profile_id;
  else
    insert into cosign_private.brand_work_email_challenges (
      profile_id, owner_user_id, challenge_email, token_hash, created_at, expires_at
    ) values (
      p_profile_id, p_owner_user_id, v_email, p_token_hash, v_now,
      v_now + interval '30 minutes'
    );
  end if;

  return v_email;
end;
$$;
revoke all on function public.issue_brand_work_email_challenge(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.issue_brand_work_email_challenge(uuid, uuid, text)
  to service_role;

create function public.consume_brand_work_email_challenge(
  p_token_hash text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_challenge cosign_private.brand_work_email_challenges%rowtype;
  v_profile public.profiles%rowtype;
  v_draft_email text;
begin
  if p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception 'brand_work_email_challenge_invalid'
      using errcode = '22023';
  end if;

  -- Read the profile key without locking first, then lock in the same
  -- profile -> challenge order used by issuance to avoid a send/verify
  -- deadlock. Re-read the challenge under lock after the profile is held.
  select * into v_challenge from cosign_private.brand_work_email_challenges
    where token_hash = p_token_hash;
  if not found then
    raise exception 'brand_work_email_challenge_invalid'
      using errcode = '22023';
  end if;
  select * into v_profile from public.profiles
    where id = v_challenge.profile_id and kind = 'brand'
      and owner_user_id = v_challenge.owner_user_id and published_at is null
    for update;
  if not found then
    raise exception 'brand_work_email_challenge_invalid'
      using errcode = '22023';
  end if;
  select * into v_challenge from cosign_private.brand_work_email_challenges
    where profile_id = v_profile.id and token_hash = p_token_hash for update;
  if not found or v_challenge.expires_at <= pg_catalog.now() then
    raise exception 'brand_work_email_challenge_invalid'
      using errcode = '22023';
  end if;
  select work_email into v_draft_email from public.brand_onboarding_drafts
    where profile_id = v_challenge.profile_id
      and owner_user_id = v_challenge.owner_user_id for update;
  if not found or v_draft_email is null
      or pg_catalog.lower(pg_catalog.btrim(v_draft_email)) <> v_challenge.challenge_email then
    raise exception 'brand_work_email_changed' using errcode = '22023';
  end if;

  delete from cosign_private.brand_work_email_challenges
    where profile_id = v_challenge.profile_id
      and token_hash = p_token_hash;
  if not found then
    raise exception 'brand_work_email_challenge_invalid'
      using errcode = '22023';
  end if;

  perform public.record_brand_work_email_verification(
    v_challenge.profile_id,
    v_challenge.challenge_email,
    v_challenge.challenge_id
  );
  return v_challenge.profile_id;
end;
$$;
revoke all on function public.consume_brand_work_email_challenge(text)
  from public, anon, authenticated;
grant execute on function public.consume_brand_work_email_challenge(text)
  to service_role;

comment on table cosign_private.brand_work_email_challenges is
  'Short-lived, single-use email challenges; raw tokens are never stored or exposed to app clients.';
comment on function public.issue_brand_work_email_challenge(uuid, uuid, text) is
  'Trusted email worker only. Rechecks the current unsent Brand draft and throttles link delivery.';
comment on function public.consume_brand_work_email_challenge(text) is
  'Trusted email worker only. Atomically consumes a live token and records proof for the current Brand draft email.';
