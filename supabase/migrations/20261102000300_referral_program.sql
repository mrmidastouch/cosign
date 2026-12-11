-- Referral attribution and reward source model. The program remains disabled
-- until launch and the refund/dispute window are deliberately configured.
-- Nothing in this migration performs an external payment or withdrawal.

create table cosign_private.referral_program_configuration (
  singleton boolean primary key default true check (singleton),
  program_enabled boolean not null default false,
  launch_at timestamptz,
  refund_dispute_window_days integer check (
    refund_dispute_window_days is null
    or refund_dispute_window_days between 1 and 365
  ),
  subscription_rewards_enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by_user_id uuid references auth.users(id) on delete set null,
  check (not program_enabled or (launch_at is not null and refund_dispute_window_days is not null))
);
alter table cosign_private.referral_program_configuration enable row level security;
revoke all on cosign_private.referral_program_configuration from public, anon, authenticated;
insert into cosign_private.referral_program_configuration(singleton)
values (true) on conflict (singleton) do nothing;

create table cosign_private.referral_codes (
  owner_user_id uuid primary key references auth.users(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z0-9]{10}$'),
  created_at timestamptz not null default now(),
  disabled_at timestamptz
);
alter table cosign_private.referral_codes enable row level security;
revoke all on cosign_private.referral_codes from public, anon, authenticated;

create table cosign_private.referral_attributions (
  id uuid primary key default gen_random_uuid(),
  referrer_user_id uuid references auth.users(id) on delete set null,
  referred_user_id uuid unique references auth.users(id) on delete set null,
  referral_code text not null check (referral_code ~ '^[A-Z0-9]{10}$'),
  attributed_at timestamptz not null default now(),
  qualified_at timestamptz,
  check (referrer_user_id is null or referred_user_id is null
    or referrer_user_id <> referred_user_id)
);
create index referral_attributions_referrer_idx
  on cosign_private.referral_attributions (referrer_user_id, attributed_at desc);
alter table cosign_private.referral_attributions enable row level security;
revoke all on cosign_private.referral_attributions from public, anon, authenticated;

create function cosign_private.guard_referral_attribution()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then return old; end if;
  if new.id is distinct from old.id
      or new.referrer_user_id is distinct from old.referrer_user_id
      or new.referred_user_id is distinct from old.referred_user_id
      or new.referral_code is distinct from old.referral_code
      or new.attributed_at is distinct from old.attributed_at
      or (old.qualified_at is not null and new.qualified_at is distinct from old.qualified_at)
      or (old.qualified_at is null and new.qualified_at is null) then
    raise exception 'referral_attribution_is_locked' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_referral_attribution() from public, anon, authenticated;
create trigger referral_attribution_locked
  before update or delete on cosign_private.referral_attributions
  for each row execute function cosign_private.guard_referral_attribution();

create function cosign_private.capture_referral_signup()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_code text := pg_catalog.upper(pg_catalog.btrim(
    coalesce(new.raw_user_meta_data ->> 'cosign_referral_code', '')
  ));
  v_referrer uuid;
  v_enabled boolean;
  v_launch_at timestamptz;
begin
  if v_code !~ '^[A-Z0-9]{10}$' then return new; end if;
  select configuration.program_enabled, configuration.launch_at
    into v_enabled, v_launch_at
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not coalesce(v_enabled, false) or v_launch_at is null
      or new.created_at < v_launch_at then return new; end if;
  select code.owner_user_id into v_referrer
  from cosign_private.referral_codes code
  join auth.users referrer on referrer.id = code.owner_user_id
  where code.code = v_code and code.disabled_at is null
    and code.owner_user_id <> new.id
    and (new.email is null or referrer.email is null
      or pg_catalog.lower(referrer.email) <> pg_catalog.lower(new.email));
  if v_referrer is null then return new; end if;
  insert into cosign_private.referral_attributions (
    referrer_user_id, referred_user_id, referral_code
  ) values (v_referrer, new.id, v_code)
  on conflict (referred_user_id) do nothing;
  return new;
end;
$$;
revoke all on function cosign_private.capture_referral_signup() from public, anon, authenticated;
create trigger referral_signup_attribution
  after insert on auth.users
  for each row execute function cosign_private.capture_referral_signup();

