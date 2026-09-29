-- Creator Credits foundation. Verified source events are recorded by database
-- triggers; award values and rank milestones stay empty until founder-approved.
-- RLS: ledger, source events, and configuration are server-only; clients read a
-- small owner-scoped snapshot through one authenticated RPC.
-- Audit: award, reversal, posting, and void events omit source content.
-- Tests: creator_progression_ledger.sql covers event provenance, idempotency,
-- immutable history, rank derivation, authorization, and unavailable config.

grant usage on schema cosign_private to service_role;

create table cosign_private.creator_rank_milestones (
  rank_key text primary key check (rank_key ~ '^[a-z][a-z0-9_]{0,39}$'),
  display_name text not null check (
    display_name = pg_catalog.btrim(display_name)
    and pg_catalog.char_length(display_name) between 1 and 40
  ),
  credits_required integer not null check (credits_required >= 0),
  sort_order smallint not null unique check (sort_order > 0),
  private_campaign_access boolean not null default false,
  active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (credits_required)
);
alter table cosign_private.creator_rank_milestones enable row level security;
revoke all on cosign_private.creator_rank_milestones from public, anon, authenticated;
create trigger creator_rank_milestones_updated_at
  before update on cosign_private.creator_rank_milestones
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.creator_credit_award_rules (
  source_type text primary key check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved'
  )),
  amount integer not null check (amount > 0 and amount <= 10000),
  reason_code text not null check (
    reason_code = pg_catalog.btrim(reason_code)
    and reason_code ~ '^[a-z][a-z0-9_]{0,59}$'
  ),
  active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table cosign_private.creator_credit_award_rules enable row level security;
revoke all on cosign_private.creator_credit_award_rules from public, anon, authenticated;
create trigger creator_credit_award_rules_updated_at
  before update on cosign_private.creator_credit_award_rules
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.creator_verified_progress_events (
  source_type text not null check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved'
  )),
  source_event_id uuid not null,
  creator_user_id uuid not null references auth.users (id) on delete restrict,
  occurred_at timestamptz not null default now(),
  primary key (source_type, source_event_id),
  unique (source_type, source_event_id, creator_user_id)
);
create index creator_verified_progress_events_reconcile_idx
  on cosign_private.creator_verified_progress_events
    (occurred_at, source_type, source_event_id);
create index creator_verified_progress_events_owner_idx
  on cosign_private.creator_verified_progress_events
    (creator_user_id, occurred_at desc, source_type, source_event_id);
alter table cosign_private.creator_verified_progress_events enable row level security;
revoke all on cosign_private.creator_verified_progress_events
  from public, anon, authenticated;

create table cosign_private.creator_credit_ledger_entries (
  entry_id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null references auth.users (id) on delete restrict,
  entry_type text not null check (entry_type in ('award', 'reversal')),
  source_type text not null check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved', 'reversal'
  )),
  source_event_id uuid not null,
  amount integer not null,
  reason_code text not null check (
    reason_code = pg_catalog.btrim(reason_code)
    and reason_code ~ '^[a-z][a-z0-9_]{0,59}$'
  ),
  related_entry_id uuid references cosign_private.creator_credit_ledger_entries (entry_id)
    on delete restrict,
  created_at timestamptz not null default now(),
  constraint creator_credit_entry_kind_check check (
    (entry_type = 'award' and source_type <> 'reversal' and amount > 0
      and related_entry_id is null)
    or (entry_type = 'reversal' and source_type = 'reversal' and amount < 0
      and related_entry_id is not null)
  ),
  unique (source_type, source_event_id, entry_type),
  unique (related_entry_id)
);
create index creator_credit_ledger_owner_page_idx
  on cosign_private.creator_credit_ledger_entries
    (creator_user_id, created_at desc, entry_id desc);
alter table cosign_private.creator_credit_ledger_entries enable row level security;
revoke all on cosign_private.creator_credit_ledger_entries
  from public, anon, authenticated;

create table cosign_private.creator_credit_ledger_events (
  event_id bigint generated always as identity primary key,
  entry_id uuid not null references cosign_private.creator_credit_ledger_entries (entry_id)
    on delete restrict,
  state text not null check (state in ('pending', 'posted', 'voided')),
  actor_user_id uuid references auth.users (id) on delete set null,
  reason_code text not null check (
    reason_code = pg_catalog.btrim(reason_code)
    and reason_code ~ '^[a-z][a-z0-9_]{0,59}$'
  ),
  occurred_at timestamptz not null default now(),
  unique (entry_id, state)
);
create index creator_credit_ledger_events_page_idx
  on cosign_private.creator_credit_ledger_events (entry_id, event_id desc);
alter table cosign_private.creator_credit_ledger_events enable row level security;
revoke all on cosign_private.creator_credit_ledger_events
  from public, anon, authenticated;

create function cosign_private.reject_creator_credit_history_mutation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'creator_credit_history_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.reject_creator_credit_history_mutation()
  from public, anon, authenticated;
create trigger creator_credit_ledger_entries_immutable
  before update or delete on cosign_private.creator_credit_ledger_entries
  for each row execute function cosign_private.reject_creator_credit_history_mutation();
create trigger creator_credit_ledger_events_immutable
  before update or delete on cosign_private.creator_credit_ledger_events
  for each row execute function cosign_private.reject_creator_credit_history_mutation();
create trigger creator_verified_progress_events_immutable
  before update or delete on cosign_private.creator_verified_progress_events
  for each row execute function cosign_private.reject_creator_credit_history_mutation();

create function cosign_private.transition_creator_credit_entry_internal(
  p_entry_id uuid,
  p_next_state text,
  p_reason_code text,
  p_actor_user_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_prior text;
begin
  if p_entry_id is null or p_next_state is null
      or p_next_state not in ('posted', 'voided')
      or p_reason_code is null
      or p_reason_code !~ '^[a-z][a-z0-9_]{0,59}$' then
    raise exception 'invalid_creator_credit_transition' using errcode = '22023';
  end if;

  perform 1 from cosign_private.creator_credit_ledger_entries entry
    where entry.entry_id = p_entry_id for update;
  if not found then
    raise exception 'creator_credit_entry_unavailable' using errcode = 'P0002';
  end if;

  select event.state into v_prior
    from cosign_private.creator_credit_ledger_events event
    where event.entry_id = p_entry_id
    order by event.event_id desc
    limit 1;
  if v_prior is distinct from 'pending' then
    raise exception 'creator_credit_state_conflict' using errcode = 'P0001';
  end if;

  insert into cosign_private.creator_credit_ledger_events (
    entry_id, state, actor_user_id, reason_code
  ) values (p_entry_id, p_next_state, p_actor_user_id, p_reason_code);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    p_actor_user_id, 'creator_credit_' || p_next_state, 'creator_credit_entry',
    p_entry_id, pg_catalog.jsonb_build_object('reason_code', p_reason_code)
  );
end;
$$;
revoke all on function cosign_private.transition_creator_credit_entry_internal(uuid, text, text, uuid)
  from public, anon, authenticated;

create function cosign_private.transition_creator_credit_entry(
  p_entry_id uuid, p_next_state text, p_reason_code text
)
returns void language plpgsql security definer set search_path = ''
as $$ begin
  if not (coalesce(auth.jwt() ->> 'role', '') = 'service_role'
      or session_user in ('postgres', 'supabase_admin')) then
    raise exception 'creator_credit_transition_unavailable' using errcode = '42501';
  end if;
  perform cosign_private.transition_creator_credit_entry_internal(
    p_entry_id, p_next_state, p_reason_code, auth.uid()
  );
end; $$;
revoke all on function cosign_private.transition_creator_credit_entry(uuid, text, text)
  from public, anon, authenticated;
grant execute on function cosign_private.transition_creator_credit_entry(uuid, text, text)
  to service_role;

create function cosign_private.reverse_creator_credit_entry(
  p_original_entry_id uuid,
  p_request_id uuid,
  p_reason_code text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_original cosign_private.creator_credit_ledger_entries%rowtype;
  v_prior cosign_private.creator_credit_ledger_entries%rowtype;
  v_reversal_id uuid;
begin
  if not (coalesce(auth.jwt() ->> 'role', '') = 'service_role'
      or session_user in ('postgres', 'supabase_admin'))
      or p_original_entry_id is null or p_request_id is null
      or p_reason_code is null or p_reason_code !~ '^[a-z][a-z0-9_]{0,59}$' then
    raise exception 'creator_credit_reversal_unavailable' using errcode = '42501';
  end if;

  select * into v_original
    from cosign_private.creator_credit_ledger_entries entry
    where entry.entry_id = p_original_entry_id and entry.entry_type = 'award';
  if not found then
    raise exception 'creator_credit_entry_unavailable' using errcode = 'P0002';
  end if;
  if not exists (
    select 1 from cosign_private.creator_credit_ledger_events event
      where event.entry_id = v_original.entry_id and event.state = 'posted'
  ) then
    raise exception 'creator_credit_entry_not_posted' using errcode = '55000';
  end if;

  select * into v_prior from cosign_private.creator_credit_ledger_entries entry
    where entry.source_type = 'reversal' and entry.source_event_id = p_request_id
      and entry.entry_type = 'reversal';
  if found then
    if v_prior.related_entry_id <> p_original_entry_id
        or v_prior.amount <> -v_original.amount
        or v_prior.reason_code <> p_reason_code then
      raise exception 'creator_credit_reversal_request_conflict' using errcode = '23505';
    end if;
    return v_prior.entry_id;
  end if;
  if exists (
    select 1 from cosign_private.creator_credit_ledger_entries entry
      where entry.related_entry_id = p_original_entry_id
  ) then
    raise exception 'creator_credit_entry_already_reversed' using errcode = '23505';
  end if;

  insert into cosign_private.creator_credit_ledger_entries (
    creator_user_id, entry_type, source_type, source_event_id, amount,
    reason_code, related_entry_id
  ) values (
    v_original.creator_user_id, 'reversal', 'reversal', p_request_id,
    -v_original.amount, p_reason_code, p_original_entry_id
  ) returning entry_id into v_reversal_id;
  insert into cosign_private.creator_credit_ledger_events (
    entry_id, state, actor_user_id, reason_code
  ) values (v_reversal_id, 'pending', auth.uid(), 'verified_reversal_pending');
  perform cosign_private.transition_creator_credit_entry_internal(
    v_reversal_id, 'posted', p_reason_code, auth.uid()
  );
  return v_reversal_id;
end;
$$;
revoke all on function cosign_private.reverse_creator_credit_entry(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function cosign_private.reverse_creator_credit_entry(uuid, uuid, text)
  to service_role;

create function cosign_private.record_verified_creator_progress_event(
  p_source_type text,
  p_source_event_id uuid,
  p_creator_user_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_source_type is null or p_source_type not in (
      'creator_profile_completed', 'campaign_application_submitted',
      'deal_deliverable_approved'
    ) or p_source_event_id is null or p_creator_user_id is null then
    raise exception 'invalid_creator_progress_event' using errcode = '22023';
  end if;

  insert into cosign_private.creator_verified_progress_events (
    source_type, source_event_id, creator_user_id
  ) values (p_source_type, p_source_event_id, p_creator_user_id)
  on conflict (source_type, source_event_id) do nothing;
end;
$$;
revoke all on function cosign_private.record_verified_creator_progress_event(text, uuid, uuid)
  from public, anon, authenticated;

-- Ordinary writes award only the source event they just verified. Historical
-- events are reconciled separately in bounded operator batches.
create function cosign_private.award_verified_creator_progress_event_internal(
  p_source_type text,
  p_source_event_id uuid
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_event record;
  v_rule cosign_private.creator_credit_award_rules%rowtype;
  v_entry_id uuid;
begin
  select event.source_type, event.source_event_id, event.creator_user_id
    into v_event
    from cosign_private.creator_verified_progress_events event
    where event.source_type = p_source_type
      and event.source_event_id = p_source_event_id
    for update of event skip locked;
  if not found then return 0; end if;

  select * into v_rule from cosign_private.creator_credit_award_rules rule
    where rule.source_type = v_event.source_type and rule.active;
  if not found then return 0; end if;

  insert into cosign_private.creator_credit_ledger_entries (
    creator_user_id, entry_type, source_type, source_event_id, amount, reason_code
  ) values (
    v_event.creator_user_id, 'award', v_event.source_type,
    v_event.source_event_id, v_rule.amount, v_rule.reason_code
  ) on conflict (source_type, source_event_id, entry_type) do nothing
  returning entry_id into v_entry_id;
  if v_entry_id is null then return 0; end if;

  insert into cosign_private.creator_credit_ledger_events (
    entry_id, state, actor_user_id, reason_code
  ) values (v_entry_id, 'pending', auth.uid(), 'verified_event_award_pending');
  perform cosign_private.transition_creator_credit_entry_internal(
    v_entry_id, 'posted', v_rule.reason_code, auth.uid()
  );
  return 1;
end;
$$;
revoke all on function cosign_private.award_verified_creator_progress_event_internal(text, uuid)
  from public, anon, authenticated;

create function cosign_private.award_configured_creator_progress_events_internal(
  p_limit integer
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_event record;
  v_created integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'invalid_creator_credit_batch_limit' using errcode = '22023';
  end if;

  for v_event in
    select event.source_type, event.source_event_id
      from cosign_private.creator_verified_progress_events event
      join cosign_private.creator_credit_award_rules rule
        on rule.source_type = event.source_type and rule.active
      left join cosign_private.creator_credit_ledger_entries existing
        on existing.source_type = event.source_type
          and existing.source_event_id = event.source_event_id
          and existing.entry_type = 'award'
      where existing.entry_id is null
      order by event.occurred_at, event.source_type, event.source_event_id
      limit p_limit
      for update of event skip locked
  loop
    v_created := v_created +
      cosign_private.award_verified_creator_progress_event_internal(
        v_event.source_type, v_event.source_event_id
      );
  end loop;
  return v_created;
end;
$$;
revoke all on function cosign_private.award_configured_creator_progress_events_internal(integer)
  from public, anon, authenticated;
create function cosign_private.award_configured_creator_progress_events()
returns integer language plpgsql security definer set search_path = ''
as $$ begin
  if not (coalesce(auth.jwt() ->> 'role', '') = 'service_role'
      or session_user in ('postgres', 'supabase_admin')) then
    raise exception 'creator_credit_award_unavailable' using errcode = '42501';
  end if;
  return cosign_private.award_configured_creator_progress_events_internal(100);
end; $$;
revoke all on function cosign_private.award_configured_creator_progress_events()
  from public, anon, authenticated;
grant execute on function cosign_private.award_configured_creator_progress_events()
  to service_role;
comment on function cosign_private.award_configured_creator_progress_events() is
  'Operator reconciliation awards at most 100 previously verified events per call. Repeat until the returned count is zero.';

create function cosign_private.record_creator_profile_completion_credit()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.published_at is null and new.published_at is not null
      and new.kind = 'creator' then
    perform cosign_private.record_verified_creator_progress_event(
      'creator_profile_completed', new.id, new.owner_user_id
    );
    perform cosign_private.award_verified_creator_progress_event_internal(
      'creator_profile_completed', new.id
    );
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_profile_completion_credit()
  from public, anon, authenticated;
create trigger creator_profile_completion_credit
  after update of published_at on public.profiles
  for each row execute function cosign_private.record_creator_profile_completion_credit();

create function cosign_private.record_creator_application_credit()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.state = 'submitted' then
    perform cosign_private.record_verified_creator_progress_event(
      'campaign_application_submitted', new.id, new.creator_user_id
    );
    perform cosign_private.award_verified_creator_progress_event_internal(
      'campaign_application_submitted', new.id
    );
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_application_credit()
  from public, anon, authenticated;
create trigger creator_application_submission_credit
  after insert on public.campaign_applications
  for each row execute function cosign_private.record_creator_application_credit();

create function cosign_private.record_creator_deliverable_approval_credit()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_creator_user_id uuid;
begin
  if new.event_type = 'approved' then
    select deal.creator_user_id into v_creator_user_id
      from public.deal_deliverables item
      join public.deals deal on deal.id = item.deal_id
      where item.id = new.deliverable_id;
    if v_creator_user_id is not null then
      perform cosign_private.record_verified_creator_progress_event(
        'deal_deliverable_approved', new.id, v_creator_user_id
      );
      perform cosign_private.award_verified_creator_progress_event_internal(
        'deal_deliverable_approved', new.id
      );
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.record_creator_deliverable_approval_credit()
  from public, anon, authenticated;
create trigger creator_deliverable_approval_credit
  after insert on public.deal_deliverable_review_events
  for each row execute function cosign_private.record_creator_deliverable_approval_credit();

create function public.get_my_creator_progression()
returns table (
  credits_balance bigint,
  rank_configured boolean,
  current_rank_key text,
  current_rank_name text,
  current_rank_credits integer,
  next_rank_key text,
  next_rank_name text,
  next_rank_credits integer,
  credits_to_next_rank bigint,
  milestones_completed integer,
  milestones_total integer,
  private_campaign_access boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_balance bigint;
  v_total integer;
  v_current cosign_private.creator_rank_milestones%rowtype;
  v_next cosign_private.creator_rank_milestones%rowtype;
begin
  perform cosign_private.require_complete_creator(v_actor);

  select coalesce(sum(entry.amount), 0)::bigint into v_balance
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state from cosign_private.creator_credit_ledger_events event
        where event.entry_id = entry.entry_id
        order by event.event_id desc limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = v_actor;

  select count(*)::integer into v_total
    from cosign_private.creator_rank_milestones milestone where milestone.active;
  select * into v_current
    from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.credits_required <= v_balance
    order by milestone.credits_required desc, milestone.sort_order desc limit 1;
  select * into v_next
    from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.credits_required > v_balance
    order by milestone.credits_required, milestone.sort_order limit 1;

  credits_balance := v_balance;
  rank_configured := v_total > 0;
  current_rank_key := v_current.rank_key;
  current_rank_name := v_current.display_name;
  current_rank_credits := v_current.credits_required;
  next_rank_key := v_next.rank_key;
  next_rank_name := v_next.display_name;
  next_rank_credits := v_next.credits_required;
  credits_to_next_rank := case when v_next.rank_key is null then null
    else greatest(v_next.credits_required::bigint - v_balance, 0) end;
  milestones_total := v_total;
  milestones_completed := (
    select count(*)::integer from cosign_private.creator_rank_milestones milestone
      where milestone.active and milestone.credits_required > 0
        and milestone.credits_required <= v_balance
  );
  private_campaign_access := coalesce(v_current.private_campaign_access, false);
  return next;
end;
$$;
revoke all on function public.get_my_creator_progression()
  from public, anon, authenticated;
grant execute on function public.get_my_creator_progression() to authenticated;
comment on function public.get_my_creator_progression() is
  'Returns only the signed-in Creator’s derived Credits balance and configured rank path; rank and award configuration is intentionally empty until founder approval.';
