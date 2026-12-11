-- Optional mutual ratings become available only after a Creator payment is
-- credited to the internal Creator wallet. Ratings are hidden until both
-- parties submit or the configured window closes. No window duration is
-- selected by the founder yet; use a reversible 14-day source default until
-- the founder chooses otherwise. The setting is private and service-role
-- changeable. This migration does not backfill review windows for old deals.

create table cosign_private.deal_review_configuration (
  singleton boolean primary key default true check (singleton),
  submission_window_seconds integer not null check (
    submission_window_seconds between 60 and 31536000
  ),
  configured_at timestamptz not null default pg_catalog.now()
);
alter table cosign_private.deal_review_configuration enable row level security;
revoke all on cosign_private.deal_review_configuration from public, anon, authenticated;

insert into cosign_private.deal_review_configuration (
  singleton, submission_window_seconds
) values (true, 14 * 24 * 60 * 60);

create table cosign_private.deal_review_windows (
  deal_id uuid primary key references public.deals(id) on delete restrict,
  opened_at timestamptz not null,
  closes_at timestamptz not null check (closes_at > opened_at),
  created_at timestamptz not null default pg_catalog.now()
);
alter table cosign_private.deal_review_windows enable row level security;
revoke all on cosign_private.deal_review_windows from public, anon, authenticated;

create table cosign_private.deal_reviews (
  deal_id uuid not null references public.deals(id) on delete restrict,
  reviewer_side text not null check (reviewer_side in ('creator', 'brand')),
  submitted_by_user_id uuid references auth.users(id) on delete set null,
  rating smallint not null check (rating between 1 and 5),
  request_id uuid not null,
  submitted_at timestamptz not null default pg_catalog.now(),
  primary key (deal_id, reviewer_side),
  unique (submitted_by_user_id, request_id)
);
create index deal_reviews_creator_rating_idx
  on cosign_private.deal_reviews (rating, submitted_at desc)
  where reviewer_side = 'brand';
create index deal_reviews_brand_rating_idx
  on cosign_private.deal_reviews (deal_id, reviewer_side, submitted_at desc);
alter table cosign_private.deal_reviews enable row level security;
revoke all on cosign_private.deal_reviews from public, anon, authenticated;

create function cosign_private.guard_deal_review_immutability()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'deal_reviews_are_immutable' using errcode = '55000';
  end if;
  if new.deal_id is distinct from old.deal_id
      or new.reviewer_side is distinct from old.reviewer_side
      or new.rating is distinct from old.rating
      or new.request_id is distinct from old.request_id
      or new.submitted_at is distinct from old.submitted_at
      or (new.submitted_by_user_id is distinct from old.submitted_by_user_id
        and new.submitted_by_user_id is not null) then
    raise exception 'deal_reviews_are_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_deal_review_immutability()
  from public, anon, authenticated;
create trigger deal_reviews_immutable
  before update or delete on cosign_private.deal_reviews
  for each row execute function cosign_private.guard_deal_review_immutability();

create function cosign_private.ensure_deal_review_window(p_deal_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_window_seconds integer;
  v_wallet_credit_at timestamptz;
begin
  select configuration.submission_window_seconds into v_window_seconds
  from cosign_private.deal_review_configuration configuration
  where configuration.singleton;
  if v_window_seconds is null then return; end if;

  select entry.created_at into v_wallet_credit_at
  from cosign_private.creator_wallet_ledger_entries entry
  join public.deals deal on deal.id = entry.deal_id
  where entry.deal_id = p_deal_id
    and entry.entry_type = 'creator_payment'
    and entry.amount_minor > 0
    and deal.stage = 'completed'
  order by entry.created_at asc
  limit 1;
  if v_wallet_credit_at is null then return; end if;

  insert into cosign_private.deal_review_windows(deal_id, opened_at, closes_at)
  values (
    p_deal_id,
    v_wallet_credit_at,
    v_wallet_credit_at + pg_catalog.make_interval(secs => v_window_seconds)
  )
  on conflict (deal_id) do nothing;
end;
$$;
revoke all on function cosign_private.ensure_deal_review_window(uuid)
  from public, anon, authenticated;

create function cosign_private.open_deal_review_window_after_wallet_credit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.entry_type = 'creator_payment' and new.deal_id is not null then
    perform cosign_private.ensure_deal_review_window(new.deal_id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.open_deal_review_window_after_wallet_credit()
  from public, anon, authenticated;
create trigger deal_review_window_after_wallet_credit
  after insert on cosign_private.creator_wallet_ledger_entries
  for each row when (new.entry_type = 'creator_payment' and new.amount_minor > 0)
  execute function cosign_private.open_deal_review_window_after_wallet_credit();

create function cosign_private.open_deal_review_window_after_completion()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.stage = 'completed' then
    perform cosign_private.ensure_deal_review_window(new.id);
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.open_deal_review_window_after_completion()
  from public, anon, authenticated;
create trigger deal_review_window_after_completion
  after update of stage on public.deals
  for each row when (new.stage = 'completed')
  execute function cosign_private.open_deal_review_window_after_completion();

create function public.set_deal_review_submission_window(p_seconds integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_seconds is null or p_seconds < 60 or p_seconds > 31536000 then
    raise exception 'invalid_review_window' using errcode = '22023';
  end if;
  insert into cosign_private.deal_review_configuration(
    singleton, submission_window_seconds, configured_at
  ) values (true, p_seconds, pg_catalog.clock_timestamp())
  on conflict (singleton) do update set
    submission_window_seconds = excluded.submission_window_seconds,
    configured_at = excluded.configured_at;

  perform cosign_private.ensure_deal_review_window(eligible.deal_id)
  from (
    select distinct entry.deal_id
    from cosign_private.creator_wallet_ledger_entries entry
    join public.deals deal on deal.id = entry.deal_id
    where entry.entry_type = 'creator_payment'
      and entry.amount_minor > 0
      and deal.stage = 'completed'
  ) eligible;
end;
$$;
revoke all on function public.set_deal_review_submission_window(integer)
  from public, anon, authenticated;
grant execute on function public.set_deal_review_submission_window(integer)
  to service_role;
comment on function public.set_deal_review_submission_window(integer) is
  'Sets the optional double-blind deal review window. Source default is 14 days; only the service role can change it.';

create function public.get_my_deal_review_state(p_deal_id uuid)
returns table (
  review_available boolean,
  review_submitted boolean,
  review_published boolean,
  my_rating smallint,
  counterpart_rating smallint,
  review_window_closes_at timestamptz
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_side text;
  v_counterpart_side text;
  v_window cosign_private.deal_review_windows%rowtype;
  v_has_paid_wallet_credit boolean := false;
  v_mine smallint;
  v_theirs smallint;
  v_any_review boolean := false;
  v_published boolean := false;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select deal.* into v_deal
  from public.deals deal
  where deal.id = p_deal_id;
  if not found then
    raise exception 'deal_unavailable' using errcode = 'P0002';
  end if;

  if v_actor = v_deal.creator_user_id then
    v_side := 'creator';
    v_counterpart_side := 'brand';
  elsif exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  ) then
    v_side := 'brand';
    v_counterpart_side := 'creator';
  else
    raise exception 'deal_unavailable' using errcode = '42501';
  end if;

  select review_window.* into v_window
  from cosign_private.deal_review_windows review_window
  where review_window.deal_id = p_deal_id;
  select exists (
    select 1
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.deal_id = p_deal_id
      and entry.entry_type = 'creator_payment'
      and entry.amount_minor > 0
  ) and v_deal.stage = 'completed'
  into v_has_paid_wallet_credit;

  select review.rating into v_mine
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_side;
  select review.rating into v_theirs
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_counterpart_side;
  v_any_review := v_mine is not null or v_theirs is not null;
  v_published := (v_mine is not null and v_theirs is not null)
    or (v_window.deal_id is not null and v_window.closes_at <= pg_catalog.clock_timestamp()
      and v_any_review);

  review_available := v_has_paid_wallet_credit
    and v_window.deal_id is not null
    and v_window.closes_at > pg_catalog.clock_timestamp()
    and v_mine is null;
  review_submitted := v_mine is not null;
  review_published := v_published;
  my_rating := v_mine;
  counterpart_rating := case when v_published then v_theirs else null end;
  review_window_closes_at := v_window.closes_at;
  return next;
end;
$$;
revoke all on function public.get_my_deal_review_state(uuid)
  from public, anon, authenticated;
grant execute on function public.get_my_deal_review_state(uuid)
  to authenticated;
comment on function public.get_my_deal_review_state(uuid) is
  'Returns only the caller-side review state. Counterpart ratings remain hidden until both sides submit or the configured window closes.';

create function public.get_published_creator_review_summary(p_creator_profile_id uuid)
returns table (rating_count bigint, average_rating numeric)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_is_published_creator boolean := false;
begin
  select profile.kind = 'creator' and profile.published_at is not null
  into v_is_published_creator
  from public.profiles profile
  where profile.id = p_creator_profile_id;
  if not coalesce(v_is_published_creator, false) then
    raise exception 'profile_unavailable' using errcode = 'P0002';
  end if;

  return query
  select
    count(review.rating),
    round(avg(review.rating)::numeric, 1)
  from public.deals deal
  join cosign_private.deal_review_windows review_window
    on review_window.deal_id = deal.id
  left join cosign_private.deal_reviews review
    on review.deal_id = deal.id
    and review.reviewer_side = 'brand'
    and (
      exists (
        select 1
        from cosign_private.deal_reviews creator_review
        where creator_review.deal_id = deal.id
          and creator_review.reviewer_side = 'creator'
      )
      or review_window.closes_at <= pg_catalog.clock_timestamp()
    )
  where deal.creator_profile_id = p_creator_profile_id
    and deal.stage = 'completed';
end;
$$;
revoke all on function public.get_published_creator_review_summary(uuid)
  from public, anon, authenticated;
grant execute on function public.get_published_creator_review_summary(uuid)
  to anon, authenticated;
comment on function public.get_published_creator_review_summary(uuid) is
  'Returns only an aggregate of published Creator ratings from Brands, after both reviews arrive or the review window closes. It returns no per-deal ratings.';

create function public.submit_my_deal_review(
  p_deal_id uuid,
  p_rating smallint,
  p_request_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_side text;
  v_window cosign_private.deal_review_windows%rowtype;
  v_existing cosign_private.deal_reviews%rowtype;
  v_prior cosign_private.deal_reviews%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_rating is null or p_rating < 1 or p_rating > 5 or p_request_id is null then
    raise exception 'invalid_review' using errcode = '22023';
  end if;

  select review.* into v_prior
  from cosign_private.deal_reviews review
  where review.submitted_by_user_id = v_actor and review.request_id = p_request_id;
  if found then
    if v_prior.deal_id = p_deal_id and v_prior.rating = p_rating then return; end if;
    raise exception 'review_request_conflict' using errcode = '23505';
  end if;

  select deal.* into v_deal
  from public.deals deal where deal.id = p_deal_id
  for update;
  if not found or v_deal.stage <> 'completed' then
    raise exception 'review_unavailable' using errcode = '55000';
  end if;
  if v_actor = v_deal.creator_user_id then
    v_side := 'creator';
  elsif exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  ) then
    v_side := 'brand';
  else
    raise exception 'review_unavailable' using errcode = '42501';
  end if;

  perform cosign_private.ensure_deal_review_window(p_deal_id);
  select review_window.* into v_window
  from cosign_private.deal_review_windows review_window
  where review_window.deal_id = p_deal_id
  for update;
  if not found then
    raise exception 'review_window_not_configured' using errcode = '55000';
  end if;
  if v_window.closes_at <= pg_catalog.clock_timestamp() then
    raise exception 'review_window_closed' using errcode = '55000';
  end if;

  select review.* into v_existing
  from cosign_private.deal_reviews review
  where review.deal_id = p_deal_id and review.reviewer_side = v_side;
  if found then
    raise exception 'review_already_submitted' using errcode = '23505';
  end if;

  insert into cosign_private.deal_reviews(
    deal_id, reviewer_side, submitted_by_user_id, rating, request_id
  ) values (p_deal_id, v_side, v_actor, p_rating, p_request_id);
end;
$$;
revoke all on function public.submit_my_deal_review(uuid, smallint, uuid)
  from public, anon, authenticated;
grant execute on function public.submit_my_deal_review(uuid, smallint, uuid)
  to authenticated;
comment on function public.submit_my_deal_review(uuid, smallint, uuid) is
  'Accepts one immutable 1–5 rating per deal side after a Creator payment is credited to the wallet. It never exposes a counterpart rating early.';
