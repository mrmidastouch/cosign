-- Retain a receipt on the current challenge until its original expiry.
-- Issuance rotates challenge_id and token_hash, superseding the receipt.
alter table cosign_private.brand_work_email_challenges
  add column consumed_at timestamptz;

create or replace function public.issue_brand_work_email_challenge(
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
  v_window_started_at timestamptz := v_now;
  v_window_count smallint := 1;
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
    if v_challenge.consumed_at is null then
      if v_challenge.last_sent_at > v_now - interval '30 seconds' then
        raise exception 'brand_work_email_rate_limited' using errcode = 'P0001';
      end if;
      if v_challenge.send_window_started_at > v_now - interval '1 hour' then
        if v_challenge.send_window_count >= 5 then
          raise exception 'brand_work_email_rate_limited' using errcode = 'P0001';
        end if;
        v_window_started_at := v_challenge.send_window_started_at;
        v_window_count := v_challenge.send_window_count + 1;
      end if;
    end if;

    update cosign_private.brand_work_email_challenges set
      challenge_id = pg_catalog.gen_random_uuid(),
      owner_user_id = p_owner_user_id,
      challenge_email = v_email,
      token_hash = p_token_hash,
      consumed_at = null,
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

create or replace function public.consume_brand_work_email_challenge(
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
    raise exception 'brand_work_email_challenge_invalid' using errcode = '22023';
  end if;

  -- Serialize issuance, consumption, and retries on the same Brand profile.
  select * into v_challenge from cosign_private.brand_work_email_challenges
    where token_hash = p_token_hash;
  if not found then
    raise exception 'brand_work_email_challenge_invalid' using errcode = '22023';
  end if;
  select * into v_profile from public.profiles
    where id = v_challenge.profile_id and kind = 'brand'
      and owner_user_id = v_challenge.owner_user_id and published_at is null
    for update;
  if not found then
    raise exception 'brand_work_email_challenge_invalid' using errcode = '22023';
  end if;
  select * into v_challenge from cosign_private.brand_work_email_challenges
    where profile_id = v_profile.id and token_hash = p_token_hash for update;
  if not found or v_challenge.expires_at <= pg_catalog.now() then
    raise exception 'brand_work_email_challenge_invalid' using errcode = '22023';
  end if;
  select work_email into v_draft_email from public.brand_onboarding_drafts
    where profile_id = v_challenge.profile_id
      and owner_user_id = v_challenge.owner_user_id for update;
  if not found or v_draft_email is null
      or pg_catalog.lower(pg_catalog.btrim(v_draft_email)) <> v_challenge.challenge_email then
    raise exception 'brand_work_email_changed' using errcode = '22023';
  end if;

  if v_challenge.consumed_at is not null then
    if not exists (
      select 1 from cosign_private.brand_work_email_verifications proof
      where proof.profile_id = v_challenge.profile_id
        and proof.owner_user_id = v_challenge.owner_user_id
        and proof.verified_email = v_challenge.challenge_email
    ) then
      raise exception 'brand_work_email_challenge_invalid' using errcode = '22023';
    end if;
    return v_challenge.profile_id;
  end if;

  perform public.record_brand_work_email_verification(
    v_challenge.profile_id,
    v_challenge.challenge_email,
    v_challenge.challenge_id
  );
  update cosign_private.brand_work_email_challenges
    set consumed_at = pg_catalog.now()
    where profile_id = v_challenge.profile_id;
  return v_challenge.profile_id;
end;
$$;

comment on function public.consume_brand_work_email_challenge(text) is
  'Trusted email worker only. Records proof once and acknowledges retries of the same live challenge while its Brand draft and proof still match.';
