-- One private 1:1 conversation belongs to each canonical accepted deal.
-- Forward intent: both sides read the same messages; server mutations verify
-- current membership, preserve client IDs on retry, audit metadata, and queue
-- notifications only after a successful insert. Campaign-wide announcements
-- remain separate and are not represented by these rows.
-- Backfill: create one empty thread for every preexisting deal.
-- RLS: all new public tables have RLS and no client table grants. Narrow
-- SECURITY DEFINER reads/writes check the deal's Creator or active Brand team.
-- Repair: forward migrations preserve message and audit history.
-- Test: deal_private_messages.sql covers parties, retries, archive, privacy,
-- audit/outbox deduplication, and future Accept thread creation.

create table public.deal_private_threads (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null unique references public.deals (id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint deal_private_threads_pair_key unique (id, deal_id)
);
alter table public.deal_private_threads enable row level security;
revoke all on public.deal_private_threads from public, anon, authenticated;

create function cosign_private.create_deal_private_thread()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.deal_private_threads (deal_id) values (new.id);
  return new;
end;
$$;
revoke all on function cosign_private.create_deal_private_thread()
  from public, anon, authenticated;
create trigger deals_create_private_thread
  after insert on public.deals
  for each row execute function cosign_private.create_deal_private_thread();
insert into public.deal_private_threads (deal_id)
  select id from public.deals on conflict (deal_id) do nothing;

create table public.deal_private_messages (
  id uuid primary key,
  deal_id uuid not null references public.deals (id) on delete restrict,
  thread_id uuid not null,
  sender_user_id uuid not null references auth.users (id) on delete restrict,
  body text not null
    check (body = pg_catalog.regexp_replace(
        body, '^[[:space:]]+|[[:space:]]+$', '', 'g')
      and pg_catalog.char_length(body) between 1 and 4000),
  sent_at timestamptz not null default now(),
  constraint deal_private_messages_thread_fk
    foreign key (thread_id, deal_id)
    references public.deal_private_threads (id, deal_id) on delete restrict
);
create index deal_private_messages_page_idx
  on public.deal_private_messages (deal_id, sent_at desc, id desc);
alter table public.deal_private_messages enable row level security;
revoke all on public.deal_private_messages from public, anon, authenticated;

create table cosign_private.deal_message_notification_outbox (
  message_id uuid not null
    references public.deal_private_messages (id) on delete restrict,
  recipient_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0),
  primary key (message_id, recipient_user_id)
);
create index deal_message_outbox_pending_idx
  on cosign_private.deal_message_notification_outbox (created_at)
  where delivered_at is null;
alter table cosign_private.deal_message_notification_outbox
  enable row level security;
revoke all on cosign_private.deal_message_notification_outbox
  from public, anon, authenticated;

create function public.send_deal_private_message(
  p_deal_id uuid, p_message_id uuid, p_body text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_thread_id uuid;
  v_body text := pg_catalog.regexp_replace(
    p_body, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_existing public.deal_private_messages%rowtype;
  v_inserted_id uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_message_id is null or p_body is null
      or pg_catalog.char_length(p_body) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    raise exception 'invalid_deal_message' using errcode = '22023';
  end if;

  -- Serialize sends with any future deal-stage transition that updates this row.
  select * into v_deal from public.deals deal
    where deal.id = p_deal_id for update;
  if v_deal.id is null or not (
      v_deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_deal.brand_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      )
    ) then
    raise exception 'deal_thread_unavailable' using errcode = '42501';
  end if;
  select id into v_thread_id from public.deal_private_threads
    where deal_id = v_deal.id;
  if v_thread_id is null then
    raise exception 'deal_thread_unavailable' using errcode = '42501';
  end if;

  -- An exact retry can confirm a committed send, even after archiving.
  select * into v_existing from public.deal_private_messages message
    where message.id = p_message_id;
  if v_existing.id is not null then
    if v_existing.deal_id <> v_deal.id
        or v_existing.sender_user_id <> v_actor
        or v_existing.body <> v_body then
      raise exception 'deal_message_request_conflict' using errcode = '23505';
    end if;
    return v_existing.id;
  end if;
  if v_deal.stage in ('completed', 'read_only_archive') then
    raise exception 'deal_thread_read_only' using errcode = '55000';
  end if;

  insert into public.deal_private_messages (
    id, deal_id, thread_id, sender_user_id, body
  ) values (p_message_id, v_deal.id, v_thread_id, v_actor, v_body)
  on conflict (id) do nothing returning id into v_inserted_id;
  if v_inserted_id is null then
    select * into v_existing from public.deal_private_messages message
      where message.id = p_message_id;
    if v_existing.id is null or v_existing.deal_id <> v_deal.id
        or v_existing.sender_user_id <> v_actor
        or v_existing.body <> v_body then
      raise exception 'deal_message_request_conflict' using errcode = '23505';
    end if;
    return v_existing.id;
  end if;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_private_message_sent', 'deal_message', p_message_id,
    p_message_id, pg_catalog.jsonb_build_object('deal_id', v_deal.id)
  );
  if v_actor = v_deal.creator_user_id then
    insert into cosign_private.deal_message_notification_outbox (
      message_id, recipient_user_id
    )
      select p_message_id, membership.user_id
      from public.brand_memberships membership
      where membership.workspace_id = v_deal.brand_workspace_id
        and membership.revoked_at is null
        and membership.user_id <> v_actor;
  else
    insert into cosign_private.deal_message_notification_outbox (
      message_id, recipient_user_id
    ) values (p_message_id, v_deal.creator_user_id);
  end if;
  return p_message_id;
end;
$$;
revoke all on function public.send_deal_private_message(
  uuid, uuid, text
) from public, anon, authenticated;
grant execute on function public.send_deal_private_message(
  uuid, uuid, text
) to authenticated;

create function public.list_deal_private_messages(
  p_deal_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  message_id uuid,
  body text,
  sent_at timestamptz,
  sender_role text,
  sent_by_me boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_deal_message_query' using errcode = '22023';
  end if;
  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null or not (
      v_deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_deal.brand_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      )
    ) then
    raise exception 'deal_thread_unavailable' using errcode = '42501';
  end if;

  return query
    select message.id, message.body, message.sent_at,
      case when message.sender_user_id = v_deal.creator_user_id
        then 'creator'::text else 'brand'::text end,
      message.sender_user_id = v_actor
    from public.deal_private_messages message
    where message.deal_id = v_deal.id
      and (p_before_at is null
        or (message.sent_at, message.id) < (p_before_at, p_before_id))
    order by message.sent_at desc, message.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_deal_private_messages(
  uuid, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_deal_private_messages(
  uuid, timestamptz, uuid, integer
) to authenticated;
