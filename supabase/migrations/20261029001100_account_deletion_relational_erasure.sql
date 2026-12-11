begin;

-- Implement the relational half of the account-erasure pipeline. Retained
-- campaign, application, deal, and contract records are detached from Auth and
-- the public Creator profile is de-identified. The worker remains default-off
-- until the privacy/operations gates and full-erasure readiness are approved.

-- Keep the Creator profile/history identity stable while severing its login.
-- Re-key creator_accounts by profile_id so its Auth owner can become NULL.
do $$
declare
  v_user_attnum smallint;
  v_fk record;
  v_child_delete_action text;
begin
  select attribute.attnum into v_user_attnum
    from pg_catalog.pg_attribute attribute
    where attribute.attrelid = 'public.creator_accounts'::regclass
      and attribute.attname = 'user_id'
      and not attribute.attisdropped;

  create temporary table _cosign_creator_account_user_fks
    on commit drop as
    select constraint_row.conrelid as relation_oid,
      constraint_row.conname as constraint_name,
      child_attribute.attname as child_column,
      exists (
        select 1 from pg_catalog.pg_index index_row
        where index_row.indrelid = constraint_row.conrelid
          and index_row.indisprimary
          and child_attribute.attnum = any(index_row.indkey)
      ) as child_column_is_primary_key,
      constraint_row.condeferrable as is_deferrable,
      constraint_row.condeferred as initially_deferred
    from pg_catalog.pg_constraint constraint_row
    join lateral pg_catalog.unnest(constraint_row.conkey) key_column(attnum) on true
    join pg_catalog.pg_attribute child_attribute
      on child_attribute.attrelid = constraint_row.conrelid
      and child_attribute.attnum = key_column.attnum
      and not child_attribute.attisdropped
    where constraint_row.contype = 'f'
      and constraint_row.confrelid = 'public.creator_accounts'::regclass
      and pg_catalog.array_length(constraint_row.confkey, 1) = 1
      and constraint_row.confkey[1] = v_user_attnum;

  for v_fk in select * from _cosign_creator_account_user_fks loop
    execute pg_catalog.format(
      'alter table %s drop constraint %I',
      v_fk.relation_oid::regclass, v_fk.constraint_name
    );
    if not v_fk.child_column_is_primary_key then
      execute pg_catalog.format(
        'alter table %s alter column %I drop not null',
        v_fk.relation_oid::regclass, v_fk.child_column
      );
    end if;
  end loop;

  alter table public.creator_accounts
    drop constraint creator_accounts_pkey,
    drop constraint creator_accounts_profile_id_key,
    drop constraint creator_accounts_user_id_fkey,
    drop constraint creator_accounts_profile_owner_fk;
  alter table public.creator_accounts alter column user_id drop not null;
  alter table public.creator_accounts
    add constraint creator_accounts_pkey primary key (profile_id),
    add constraint creator_accounts_user_id_key unique (user_id),
    add constraint creator_accounts_user_id_fkey
      foreign key (user_id) references auth.users (id) on delete set null;
  alter table public.profiles
    add constraint profiles_id_kind_key unique (id, kind);
  alter table public.creator_accounts
    add constraint creator_accounts_profile_fk
      foreign key (profile_id, profile_kind)
      references public.profiles (id, kind) on delete restrict;

  for v_fk in select * from _cosign_creator_account_user_fks loop
    v_child_delete_action := case
      when v_fk.child_column_is_primary_key then 'cascade'
      else 'set null'
    end;
    execute pg_catalog.format(
      'alter table %s add constraint %I foreign key (%I) '
      'references public.creator_accounts (user_id) '
      'on update cascade on delete %s%s',
      v_fk.relation_oid::regclass,
      v_fk.constraint_name,
      v_fk.child_column,
      v_child_delete_action,
      case when v_fk.is_deferrable then
        case when v_fk.initially_deferred
          then ' deferrable initially deferred'
          else ' deferrable initially immediate' end
        else '' end
    );
  end loop;
end;
$$;

alter table public.profiles alter column owner_user_id drop not null;
alter table public.profiles drop constraint profiles_owner_user_id_fkey;
alter table public.profiles add constraint profiles_owner_user_id_fkey
  foreign key (owner_user_id) references auth.users (id) on delete set null;

-- A Brand workspace keeps its stable profile and campaign history after an
-- owner transfer; the authoring account pointer can be detached independently.
alter table public.brand_workspaces
  alter column created_by_user_id drop not null,
  drop constraint brand_workspaces_profile_owner_fk,
  drop constraint brand_workspaces_created_by_user_id_fkey,
  add constraint brand_workspaces_created_by_user_id_fkey
    foreign key (created_by_user_id) references auth.users (id) on delete set null,
  add constraint brand_workspaces_profile_fk
    foreign key (profile_id, profile_kind)
    references public.profiles (id, kind) on delete restrict;

-- A deletion request is its own durable completion record. The account UUID
-- is temporarily retained only while the staged worker needs to retry Auth
-- deletion, then erased when the request is marked completed.
alter table cosign_private.account_deletion_requests
  alter column owner_user_id drop not null;
alter table cosign_private.account_deletion_requests
  drop constraint account_deletion_requests_owner_user_id_fkey;
alter table cosign_private.account_deletion_requests
  add constraint account_deletion_requests_owner_user_id_fkey
    foreign key (owner_user_id) references auth.users (id) on delete set null;

alter table cosign_private.account_deletion_storage_manifest
  alter column owner_user_id drop not null;
alter table cosign_private.account_deletion_storage_manifest
  drop constraint account_deletion_storage_manifest_owner_user_id_fkey,
  drop constraint account_deletion_storage_manifest_owner_user_id_request_id_fkey;
alter table cosign_private.account_deletion_storage_manifest
  add constraint account_deletion_storage_manifest_owner_user_id_fkey
    foreign key (owner_user_id) references auth.users (id) on delete set null;

-- Every non-primary-key Auth reference can be removed without deleting its
-- containing history row. Primary-key references are removed by the worker.
do $$
declare
  v_reference record;
begin
  for v_reference in
    select constraint_row.conrelid as relation_oid,
      child_attribute.attname as child_column
    from pg_catalog.pg_constraint constraint_row
    join lateral pg_catalog.unnest(constraint_row.conkey) key_column(attnum) on true
    join pg_catalog.pg_attribute child_attribute
      on child_attribute.attrelid = constraint_row.conrelid
      and child_attribute.attnum = key_column.attnum
      and not child_attribute.attisdropped
    join pg_catalog.pg_class relation_row
      on relation_row.oid = constraint_row.conrelid
    join pg_catalog.pg_namespace namespace_row
      on namespace_row.oid = relation_row.relnamespace
    where constraint_row.contype = 'f'
      and constraint_row.confrelid = 'auth.users'::regclass
      and namespace_row.nspname in ('public', 'cosign_private')
      and pg_catalog.array_length(constraint_row.conkey, 1) = 1
      and not exists (
        select 1 from pg_catalog.pg_index index_row
        where index_row.indrelid = constraint_row.conrelid
          and index_row.indisprimary
          and child_attribute.attnum = any(index_row.indkey)
      )
  loop
    execute pg_catalog.format(
      'alter table %s alter column %I drop not null',
      v_reference.relation_oid::regclass, v_reference.child_column
    );
  end loop;
end;
$$;

-- Permit the erasure worker to remove only account-identifying attribution
-- from immutable contract evidence. Commercial terms, signatures' evidence
-- hashes, template versions, consent hashes, and timestamps remain intact.
create or replace function cosign_private.account_deletion_redaction_context()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.role() = 'service_role'
    and nullif(pg_catalog.current_setting(
      'cosign.account_deletion_request_id', true
    ), '') is not null
    and nullif(pg_catalog.current_setting(
      'cosign.account_deletion_owner_user_id', true
    ), '') is not null
    and exists (
      select 1 from cosign_private.account_deletion_requests request
      where request.request_id = nullif(pg_catalog.current_setting(
          'cosign.account_deletion_request_id', true
        ), '')::uuid
        and request.owner_user_id = nullif(pg_catalog.current_setting(
          'cosign.account_deletion_owner_user_id', true
        ), '')::uuid
        and request.status = 'processing'
        and request.erasure_phase = 'relational'
    );
$$;
revoke all on function cosign_private.account_deletion_redaction_context()
  from public, anon, authenticated;

create or replace function cosign_private.guard_deal_contract_legal_policy_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.approved_by_user_id is not null
      and new.approved_by_user_id is null
      and (pg_catalog.to_jsonb(new) - 'approved_by_user_id')
          = (pg_catalog.to_jsonb(old) - 'approved_by_user_id') then
    return new;
  end if;
  raise exception 'deal_contract_legal_policy_is_immutable'
    using errcode = '55000';
end;
$$;

create or replace function cosign_private.guard_deal_contract_lifecycle_artifact_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.approved_by_user_id is not null
      and new.approved_by_user_id is null
      and (pg_catalog.to_jsonb(new) - 'approved_by_user_id')
          = (pg_catalog.to_jsonb(old) - 'approved_by_user_id') then
    return new;
  end if;
  raise exception 'deal_contract_lifecycle_artifacts_are_immutable'
    using errcode = '55000';
end;
$$;

create or replace function cosign_private.guard_deal_contract_signature_evidence_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.signer_user_id is not null
      and new.signer_user_id is null
      and new.signature_value = '[redacted after account deletion]'
      and (pg_catalog.to_jsonb(new) - array['signer_user_id', 'signature_value'])
          = (pg_catalog.to_jsonb(old) - array['signer_user_id', 'signature_value']) then
    return new;
  end if;
  raise exception 'deal_contract_signature_evidence_is_immutable'
    using errcode = '55000';
end;
$$;

create or replace function cosign_private.guard_deal_contract_lifecycle_record_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE'
      and tg_table_name = 'deal_contract_lifecycle_events'
      and cosign_private.account_deletion_redaction_context()
      and old.actor_user_id is not null
      and new.actor_user_id is null
      and (pg_catalog.to_jsonb(new) - 'actor_user_id')
          = (pg_catalog.to_jsonb(old) - 'actor_user_id') then
    return new;
  end if;
  if tg_op = 'DELETE'
      and tg_table_name = 'deal_contract_lifecycle_requests'
      and cosign_private.account_deletion_redaction_context()
      and old.actor_user_id = nullif(pg_catalog.current_setting(
        'cosign.account_deletion_owner_user_id', true
      ), '')::uuid then
    return old;
  end if;
  raise exception 'deal_contract_lifecycle_records_are_immutable'
    using errcode = '55000';
end;
$$;

-- Credit, streak, and circle audit tables are immutable during normal app
-- operation. Account deletion may remove the subject's private balances and
-- idempotency receipts, or remove just the Auth attribution from shared audit
-- history. These narrow exceptions require the same leased deletion context.
create or replace function cosign_private.reject_creator_credit_history_mutation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner_user_id uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if cosign_private.account_deletion_redaction_context() then
    if tg_op = 'DELETE' then
      if tg_table_name in (
          'creator_credit_ledger_entries',
          'creator_verified_progress_events',
          'creator_login_streak_checkins'
        ) and old.creator_user_id = v_owner_user_id then
        return old;
      end if;
      if tg_table_name = 'creator_credit_ledger_events'
          and exists (
            select 1 from cosign_private.creator_credit_ledger_entries entry
            where entry.entry_id = old.entry_id
              and entry.creator_user_id = v_owner_user_id
          ) then
        return old;
      end if;
    elsif tg_op = 'UPDATE'
        and tg_table_name = 'creator_credit_ledger_events'
        and old.actor_user_id = v_owner_user_id
        and new.actor_user_id is null
        and (pg_catalog.to_jsonb(new) - 'actor_user_id')
            = (pg_catalog.to_jsonb(old) - 'actor_user_id') then
      return new;
    end if;
  end if;
  raise exception 'creator_credit_history_is_immutable' using errcode = '55000';
end;
$$;

create or replace function cosign_private.reject_creator_circle_history_mutation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner_user_id uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
  v_redacted_details jsonb;
begin
  if cosign_private.account_deletion_redaction_context() then
    if tg_op = 'DELETE'
        and tg_table_name = 'creator_circle_command_receipts'
        and old.actor_user_id = v_owner_user_id then
      return old;
    end if;
    if tg_op = 'UPDATE'
        and tg_table_name = 'creator_circle_membership_events' then
      v_redacted_details := pg_catalog.replace(
        old.details::text,
        pg_catalog.to_jsonb(v_owner_user_id::text)::text,
        '"[redacted]"'
      )::jsonb;
      if (old.actor_user_id = v_owner_user_id and new.actor_user_id is null
          or old.actor_user_id is not distinct from new.actor_user_id)
          and (old.target_user_id = v_owner_user_id and new.target_user_id is null
            or old.target_user_id is not distinct from new.target_user_id)
          and new.details = v_redacted_details
          and (pg_catalog.to_jsonb(new) - array[
            'actor_user_id', 'target_user_id', 'details'
          ]) = (pg_catalog.to_jsonb(old) - array[
            'actor_user_id', 'target_user_id', 'details'
          ]) then
        return new;
      end if;
    end if;
  end if;
  raise exception 'creator_circle_history_is_immutable' using errcode = '55000';
end;
$$;

create or replace function cosign_private.reject_deal_payment_event_mutation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner_user_id uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.actor_user_id = v_owner_user_id
      and new.actor_user_id is null
      and old.actor_redacted_at is null
      and new.actor_redacted_at is not null
      and (pg_catalog.to_jsonb(new) - array[
        'actor_user_id', 'actor_redacted_at'
      ]) = (pg_catalog.to_jsonb(old) - array[
        'actor_user_id', 'actor_redacted_at'
      ]) then
    return new;
  end if;
  raise exception 'deal_payment_history_is_immutable' using errcode = '55000';
end;
$$;

-- A payment obligation may outlive its creator account. Permit only removal
-- of the creating account's Auth pointer; amount, currency, status, timestamps,
-- and provider evidence stay byte-for-byte unchanged.
create or replace function cosign_private.guard_deal_payment_obligation_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner_user_id uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.created_by_user_id = v_owner_user_id
      and new.created_by_user_id is null
      and (pg_catalog.to_jsonb(new) - 'created_by_user_id')
          = (pg_catalog.to_jsonb(old) - 'created_by_user_id') then
    return new;
  end if;
  if tg_op = 'DELETE' then
    raise exception 'deal_payment_history_is_immutable' using errcode = '55000';
  end if;
  if new.id <> old.id or new.deal_id <> old.deal_id
      or new.contract_version <> old.contract_version
      or new.amount_minor <> old.amount_minor
      or new.currency_code <> old.currency_code
      or new.created_by_user_id <> old.created_by_user_id
      or new.created_at <> old.created_at
      or new.version <> old.version + 1 then
    raise exception 'deal_payment_obligation_is_immutable'
      using errcode = '55000';
  end if;

  if new.submission_status = old.submission_status then
    if new.brand_submitted_at is distinct from old.brand_submitted_at
        or new.brand_submission_cancelled_at is distinct from
          old.brand_submission_cancelled_at then
      raise exception 'deal_payment_submission_history_is_immutable'
        using errcode = '55000';
    end if;
  elsif old.submission_status = 'not_reported'
      and new.submission_status = 'brand_reported_sent' then
    if old.brand_submitted_at is not null
        or new.brand_submitted_at is null
        or new.brand_submission_cancelled_at is not null then
      raise exception 'invalid_deal_payment_submission_transition'
        using errcode = '55000';
    end if;
  elsif old.submission_status = 'brand_reported_sent'
      and new.submission_status = 'brand_reported_cancelled' then
    if new.brand_submitted_at is distinct from old.brand_submitted_at
        or old.brand_submission_cancelled_at is not null
        or new.brand_submission_cancelled_at is null then
      raise exception 'invalid_deal_payment_submission_transition'
        using errcode = '55000';
    end if;
  else
    raise exception 'invalid_deal_payment_submission_transition'
      using errcode = '55000';
  end if;

  if new.funding_status = old.funding_status then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or new.processor_funds_cleared_at is distinct from old.processor_funds_cleared_at
        or new.processor_funds_returned_at is distinct from old.processor_funds_returned_at then
      raise exception 'deal_payment_funding_evidence_is_immutable'
        using errcode = '55000';
    end if;
  elsif old.funding_status = 'not_received'
      and new.funding_status = 'received' then
    if old.processor_funds_received_at is not null
        or new.processor_funds_received_at is null
        or new.processor_funds_cleared_at is not null
        or new.processor_funds_returned_at is not null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  elsif old.funding_status = 'received'
      and new.funding_status = 'cleared' then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or old.processor_funds_cleared_at is not null
        or new.processor_funds_cleared_at is null
        or new.processor_funds_returned_at is not null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  elsif (old.funding_status = 'not_received'
        and new.funding_status = 'returned')
      or (old.funding_status = 'received'
        and new.funding_status = 'returned') then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or new.processor_funds_cleared_at is not null
        or old.processor_funds_returned_at is not null
        or new.processor_funds_returned_at is null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  else
    raise exception 'invalid_deal_payment_funding_transition'
      using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Payment events retain their amounts and provider hashes while removing the
-- identity of the human who initiated the non-provider event.
alter table cosign_private.deal_payment_events
  add column actor_redacted_at timestamptz;
alter table cosign_private.deal_payment_events
  drop constraint deal_payment_event_actor_source_check;
alter table cosign_private.deal_payment_events
  add constraint deal_payment_event_actor_source_check check (
    (event_type in (
      'obligation_created', 'brand_submission_reported',
      'brand_submission_cancellation_reported'
    ) and request_id is not null
      and ((actor_user_id is not null and actor_redacted_at is null)
        or (actor_user_id is null and actor_redacted_at is not null))
      and provider_code is null and provider_event_id is null
      and provider_object_id is null and amount_minor is null
      and currency_code is null and payload_sha256 is null)
    or (event_type in (
      'funds_received', 'funds_cleared', 'funding_returned_to_brand'
    ) and actor_user_id is null and actor_redacted_at is null
      and request_id is null and provider_code is not null
      and provider_event_id is not null
      and amount_minor is not null and currency_code is not null
      and amount_minor > 0 and amount_minor <= 9007199254740991
      and currency_code ~ '^[A-Z]{3}$'
      and payload_sha256 is not null
      and payload_sha256 ~ '^[0-9a-f]{64}$'
      and ((provider_code = 'stripe_test'
          and provider_object_id is not null
          and provider_object_id ~ '^pi_[A-Za-z0-9]+$')
        or (provider_code <> 'stripe_test' and provider_object_id is null)))
  );

alter table public.creator_circle_messages
  drop constraint creator_circle_message_redaction_check;
alter table public.creator_circle_messages
  add constraint creator_circle_message_redaction_check check (
    (redacted_at is null and redacted_by_user_id is null and redaction_reason is null)
    or (redacted_at is not null and redaction_reason is not null
      and ((redaction_reason = 'account_deleted' and redacted_by_user_id is null)
        or (redaction_reason <> 'account_deleted' and redacted_by_user_id is not null)))
  );

create function public.prepare_account_deletion_relational_erasure(
  p_request_id uuid,
  p_lease_token uuid,
  p_owner_user_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_policy_approved boolean;
  v_preflight jsonb;
  v_email text;
  v_reference record;
  v_filter text;
  v_update text;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null or p_owner_user_id is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;

  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
    for update;
  if not found or v_request.status <> 'processing'
      or v_request.worker_lease_token <> p_lease_token
      or v_request.worker_lease_until <= v_now then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;

  select control.deletion_execution_enabled
      and control.deletion_worker_ready
      and control.deletion_erasure_ready
      and control.policy_version <> 'pending-founder-and-privacy-review'
      and not exists (
        select 1 from cosign_private.account_lifecycle_policy_gates gate
        where gate.disposition = 'pending'
      )
    into v_policy_approved
    from cosign_private.account_lifecycle_policy_control control
    where control.singleton;
  if coalesce(v_policy_approved, false) is not true then
    raise exception 'account_deletion_policy_not_approved' using errcode = '55000';
  end if;

  if v_request.erasure_phase = 'auth'
      and v_request.relational_redaction_completed_at is not null
      and v_request.erasure_subject_user_id = p_owner_user_id then
    update cosign_private.account_deletion_requests request
      set worker_lease_until = v_now + interval '5 minutes'
      where request.request_id = p_request_id;
    return p_owner_user_id;
  end if;
  if v_request.erasure_phase <> 'relational'
      or coalesce(v_request.owner_user_id, v_request.erasure_subject_user_id)
        <> p_owner_user_id then
    raise exception 'account_deletion_relational_phase_unavailable'
      using errcode = '55000';
  end if;

  if v_request.storage_cleanup_completed_at is null or exists (
    select 1 from cosign_private.account_deletion_storage_manifest manifest
    where manifest.request_id = p_request_id
      and manifest.storage_removed_at is null
  ) then
    raise exception 'account_deletion_storage_cleanup_incomplete'
      using errcode = '55000';
  end if;

  v_preflight := cosign_private.account_deletion_preflight_for(p_owner_user_id);
  if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
    raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
  end if;
  select account.email into v_email
    from auth.users account where account.id = p_owner_user_id;
  if not found then
    raise exception 'account_deletion_auth_user_unavailable' using errcode = '55000';
  end if;

  perform pg_catalog.set_config(
    'cosign.account_deletion_request_id', p_request_id::text, true
  );
  perform pg_catalog.set_config(
    'cosign.account_deletion_owner_user_id', p_owner_user_id::text, true
  );

  -- Remove provider secrets and account-specific snapshots after the preflight
  -- has confirmed every integration was disconnected/revoked by its adapter.
  delete from cosign_private.instagram_oauth_attempts
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.instagram_connection_credentials
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.tiktok_oauth_attempts
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.tiktok_connection_credentials
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.youtube_oauth_attempts
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.youtube_connection_credentials
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.creator_performance_sync_state
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.creator_performance_snapshots
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.youtube_performance_sync_state
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.youtube_performance_snapshots
    where creator_user_id = p_owner_user_id;

  delete from public.application_account_selections
    where creator_user_id = p_owner_user_id;
  delete from public.creator_featured_social_accounts
    where creator_user_id = p_owner_user_id;
  delete from public.creator_social_connections
    where creator_user_id = p_owner_user_id;

  -- Remove unfinished role drafts and verification proofs before the profile
  -- owner pointer is detached from their composite identity keys.
  delete from public.creator_onboarding_drafts where owner_user_id = p_owner_user_id;
  delete from public.brand_onboarding_drafts where owner_user_id = p_owner_user_id;
  delete from cosign_private.brand_work_email_verifications
    where owner_user_id = p_owner_user_id;
  delete from cosign_private.brand_work_email_challenges
    where owner_user_id = p_owner_user_id;
  delete from public.profile_media_records where owner_user_id = p_owner_user_id;
  delete from public.campaign_shop_media_records where owner_user_id = p_owner_user_id;

  -- Private Creator-to-Creator relationships and inboxes are not part of the
  -- retained campaign/deal record. Remove both sides' private thread content,
  -- consent edges, and unsent notification jobs before deleting the graph.
  delete from cosign_private.creator_friend_message_notification_outbox outbox
    where outbox.recipient_user_id = p_owner_user_id
      or exists (
        select 1 from public.creator_friend_messages message
        join public.creator_friend_threads thread on thread.id = message.thread_id
        join public.creator_friend_connections connection
          on connection.id = thread.connection_id
        where message.id = outbox.message_id
          and (message.sender_user_id = p_owner_user_id
            or connection.user_low_id = p_owner_user_id
            or connection.user_high_id = p_owner_user_id)
      );
  delete from public.creator_friend_messages message
    where message.sender_user_id = p_owner_user_id
      or exists (
        select 1 from public.creator_friend_threads thread
        join public.creator_friend_connections connection
          on connection.id = thread.connection_id
        where thread.id = message.thread_id
          and (connection.user_low_id = p_owner_user_id
            or connection.user_high_id = p_owner_user_id)
      );
  delete from public.creator_friend_threads thread
    where exists (
      select 1 from public.creator_friend_connections connection
      where connection.id = thread.connection_id
        and (connection.user_low_id = p_owner_user_id
          or connection.user_high_id = p_owner_user_id)
    );
  delete from cosign_private.creator_friend_action_requests action_request
    where action_request.actor_user_id = p_owner_user_id
      or action_request.target_user_id = p_owner_user_id
      or action_request.connection_id in (
        select connection.id from public.creator_friend_connections connection
        where connection.user_low_id = p_owner_user_id
          or connection.user_high_id = p_owner_user_id
      );
  delete from cosign_private.creator_friend_request_events request_event
    where request_event.actor_user_id = p_owner_user_id
      or request_event.target_user_id = p_owner_user_id;
  delete from public.creator_friend_connections connection
    where connection.user_low_id = p_owner_user_id
      or connection.user_high_id = p_owner_user_id;
  delete from public.creator_friend_blocks block
    where block.blocker_user_id = p_owner_user_id
      or block.blocked_user_id = p_owner_user_id;
  delete from public.creator_friend_analytics_share_state share_state
    where share_state.creator_user_id = p_owner_user_id
      or share_state.friend_user_id = p_owner_user_id;
  delete from cosign_private.creator_circle_invitations invitation
    where invitation.invited_user_id = p_owner_user_id
      or invitation.invited_by_user_id = p_owner_user_id;

  -- The account's selected profile is no longer public. Shared application and
  -- deal rows keep their profile UUID and history, with an anonymous profile.
  update public.brand_workspaces workspace
    set contact_email = null
    where exists (
      select 1 from public.profiles profile
      where profile.id = workspace.profile_id
        and profile.owner_user_id = p_owner_user_id
    );
  update public.profiles profile
    set handle = 'former-member-' || pg_catalog.substr(
          pg_catalog.replace(profile.id::text, '-', ''), 1, 16
        ),
        display_name = 'Former member',
        avatar_path = null,
        bio = null,
        published_at = null,
        completion_request_id = null
    where profile.owner_user_id = p_owner_user_id;
  delete from public.creator_profile_details details
    where exists (
      select 1 from public.profiles profile
      where profile.id = details.profile_id
        and profile.owner_user_id = p_owner_user_id
    );
  delete from public.brand_profile_details details
    where exists (
      select 1 from public.profiles profile
      where profile.id = details.profile_id
        and profile.owner_user_id = p_owner_user_id
    );

  -- Make ownerless Creator Circles unavailable, preserve shared rooms, and
  -- replace messages written by the deleted account with a neutral marker.
  update public.creator_circles circle
    set state = 'closed'
    where circle.owner_user_id = p_owner_user_id;
  update cosign_private.creator_circle_membership_events event
    set actor_user_id = null,
        target_user_id = null,
        details = pg_catalog.replace(
          event.details::text,
          pg_catalog.to_jsonb(p_owner_user_id::text)::text,
          '"[redacted]"'
        )::jsonb
    where event.actor_user_id = p_owner_user_id
      or event.target_user_id = p_owner_user_id
      or event.details::text like '%' || p_owner_user_id::text || '%';
  update public.deal_private_messages message
    set body = '[Message removed after account deletion]'
    where message.sender_user_id = p_owner_user_id;
  update public.campaign_room_messages message
    set body = '[Message removed after account deletion]'
    where message.sender_user_id = p_owner_user_id;
  update public.creator_circle_messages message
    set body = '[Message removed after account deletion]',
        redacted_at = coalesce(message.redacted_at, v_now),
        redacted_by_user_id = null,
        redaction_reason = 'account_deleted'
    where message.sender_user_id = p_owner_user_id;
  update public.creator_circle_messages message
    set redacted_at = coalesce(message.redacted_at, v_now),
        redacted_by_user_id = null,
        redaction_reason = 'account_deleted'
    where message.redacted_by_user_id = p_owner_user_id
      and message.sender_user_id <> p_owner_user_id;
  update cosign_private.creator_safety_reports report
    set details = 'Details removed after account deletion.'
    where report.reporter_user_id = p_owner_user_id
      or report.target_user_id = p_owner_user_id;

  delete from cosign_private.brand_workspace_ownership_transfer_requests transfer
    where transfer.previous_owner_user_id = p_owner_user_id
      or transfer.new_owner_user_id = p_owner_user_id;

  -- At this point every staged object has been removed. Drop path-bearing
  -- manifests and prior export jobs so the durable receipt keeps no private
  -- object names or download-job references.
  delete from cosign_private.account_deletion_storage_manifest manifest
    where manifest.owner_user_id = p_owner_user_id;
  delete from cosign_private.account_data_export_requests export_request
    where export_request.owner_user_id = p_owner_user_id;
  delete from cosign_private.creator_credit_ledger_events ledger_event
    where ledger_event.entry_id in (
      select entry.entry_id from cosign_private.creator_credit_ledger_entries entry
      where entry.creator_user_id = p_owner_user_id
    );
  delete from cosign_private.creator_login_streak_checkins checkin
    where checkin.creator_user_id = p_owner_user_id;
  -- Reversal rows reference the original award with ON DELETE RESTRICT, so
  -- remove reversals first, then the awards they reference.
  delete from cosign_private.creator_credit_ledger_entries entry
    where entry.creator_user_id = p_owner_user_id
      and entry.entry_type = 'reversal';
  delete from cosign_private.creator_credit_ledger_entries entry
    where entry.creator_user_id = p_owner_user_id;
  delete from cosign_private.creator_verified_progress_events progress_event
    where progress_event.creator_user_id = p_owner_user_id;

  -- Keep payment amounts and event times while removing actor attribution.
  -- The Auth identity is no longer needed to reconcile a completed obligation.
  update cosign_private.deal_payment_events payment_event
    set actor_user_id = null,
        actor_redacted_at = v_now
    where payment_event.actor_user_id = p_owner_user_id;

  -- App-authored pitches are no longer needed to understand the retained
  -- accepted deal. The application state and counterpart-visible deal remain.
  update public.campaign_applications application
    set pitch = null
    where application.creator_user_id = p_owner_user_id;

  -- Preserve immutable contract artifacts while removing their direct Auth
  -- attribution through the narrowly scoped trigger exceptions above.
  update cosign_private.deal_contract_signature_evidence evidence
    set signer_user_id = null,
        signature_value = '[redacted after account deletion]'
    where evidence.signer_user_id = p_owner_user_id;

  -- Account identity UUIDs embedded in audit JSON are replaced as scalars;
  -- action types, request IDs, event times, and non-identifying evidence stay.
  update public.audit_events event
    set details = pg_catalog.replace(
          event.details::text,
          pg_catalog.to_jsonb(p_owner_user_id::text)::text,
          '"[redacted]"'
        )::jsonb
    where event.details::text like '%' || p_owner_user_id::text || '%';
  if v_email is not null and pg_catalog.length(v_email) > 0 then
    update public.audit_events event
      set details = pg_catalog.replace(
            event.details::text,
            pg_catalog.to_jsonb(v_email)::text,
            '"[redacted]"'
          )::jsonb
      where event.details::text like '%' || v_email || '%';
  end if;
  update public.audit_events event
    set subject_type = 'account_deletion_subject',
        subject_id = p_request_id
    where event.subject_id = p_owner_user_id;

  -- Detach the app identity first. ON UPDATE CASCADE moves retained creator
  -- applications/deals/offers to a NULL Auth owner while keeping profile IDs.
  update public.creator_accounts account
    set user_id = null
    where account.user_id = p_owner_user_id;

  -- Remove personal notifications and direct-message retry state. Retained
  -- public/shared history is handled by the redaction rules above.
  delete from public.in_app_notifications
    where recipient_user_id = p_owner_user_id;
  delete from cosign_private.deal_accept_notification_outbox
    where creator_user_id = p_owner_user_id;
  delete from cosign_private.notification_delivery_outbox
    where recipient_user_id = p_owner_user_id;
  delete from cosign_private.support_tickets
    where requester_user_id = p_owner_user_id;

  -- Delete rows whose Auth reference is part of their primary key. For all
  -- other references, remove just the user UUID and keep the business record.
  for v_reference in
    select constraint_row.conrelid as relation_oid,
      pg_catalog.pg_namespace.nspname as relation_schema,
      child_attribute.attname as child_column,
      exists (
        select 1 from pg_catalog.pg_index index_row
        where index_row.indrelid = constraint_row.conrelid
          and index_row.indisprimary
          and child_attribute.attnum = any(index_row.indkey)
      ) as child_column_is_primary_key
    from pg_catalog.pg_constraint constraint_row
    join pg_catalog.pg_class relation_row
      on relation_row.oid = constraint_row.conrelid
    join pg_catalog.pg_namespace
      on pg_catalog.pg_namespace.oid = relation_row.relnamespace
    join lateral pg_catalog.unnest(constraint_row.conkey) key_column(attnum) on true
    join pg_catalog.pg_attribute child_attribute
      on child_attribute.attrelid = constraint_row.conrelid
      and child_attribute.attnum = key_column.attnum
      and not child_attribute.attisdropped
    where constraint_row.contype = 'f'
      and constraint_row.confrelid = 'auth.users'::regclass
      and pg_catalog.pg_namespace.nspname in ('public', 'cosign_private')
      and pg_catalog.array_length(constraint_row.conkey, 1) = 1
      -- Keep the request owner pointer until every narrowly scoped immutable
      -- history trigger has completed its redaction in this transaction.
      and not (
        constraint_row.conrelid = 'cosign_private.account_deletion_requests'::regclass
        and child_attribute.attname = 'owner_user_id'
      )
    order by (pg_catalog.pg_namespace.nspname = 'cosign_private') desc,
      relation_row.relname, child_attribute.attnum
  loop
    if v_reference.child_column_is_primary_key then
      v_filter := pg_catalog.format('%I = $1', v_reference.child_column);
      execute pg_catalog.format(
        'delete from %s where %s', v_reference.relation_oid::regclass, v_filter
      ) using p_owner_user_id;
    else
      v_update := pg_catalog.format('%I = null', v_reference.child_column);
      v_filter := pg_catalog.format('%I = $1', v_reference.child_column);
      execute pg_catalog.format(
        'update %s set %s where %s',
        v_reference.relation_oid::regclass, v_update, v_filter
      ) using p_owner_user_id;
    end if;
  end loop;

  -- The manifest contains storage paths which may encode profile identity.
  -- Keep the request receipt, but remove those paths after successful cleanup.
  delete from cosign_private.account_deletion_storage_manifest manifest
    where manifest.request_id = p_request_id;

  update cosign_private.account_deletion_requests request
    set erasure_subject_user_id = p_owner_user_id,
        owner_user_id = null,
        erasure_phase = 'auth',
        relational_redaction_completed_at = v_now,
        worker_lease_until = v_now + interval '5 minutes',
        last_error_code = null
    where request.request_id = p_request_id
      and request.worker_lease_token = p_lease_token;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    null, 'account_deletion_relational_erasure_completed',
    'account_deletion_request', p_request_id, p_request_id,
    pg_catalog.jsonb_build_object('phase', 'auth')
  );
  return p_owner_user_id;
end;
$$;
revoke all on function public.prepare_account_deletion_relational_erasure(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.prepare_account_deletion_relational_erasure(uuid, uuid, uuid)
  to service_role;

create function public.complete_account_deletion_erasure(
  p_request_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;
  update cosign_private.account_deletion_requests request
    set status = 'completed',
        erasure_phase = 'complete',
        erasure_subject_user_id = null,
        completed_at = v_now,
        worker_lease_until = null,
        worker_lease_token = null,
        last_error_code = null
    where request.request_id = p_request_id
      and request.status = 'processing'
      and request.erasure_phase = 'auth'
      and request.relational_redaction_completed_at is not null
      and request.owner_user_id is null
      and request.worker_lease_token = p_lease_token
      and request.worker_lease_until > v_now;
  if not found then
    if exists (
      select 1 from cosign_private.account_deletion_requests request
      where request.request_id = p_request_id
        and request.status = 'completed'
        and request.erasure_phase = 'complete'
    ) then
      return true;
    end if;
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    null, 'account_deletion_completed', 'account_deletion_request',
    p_request_id, p_request_id,
    pg_catalog.jsonb_build_object('status', 'completed')
  );
  return true;
end;
$$;
revoke all on function public.complete_account_deletion_erasure(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.complete_account_deletion_erasure(uuid, uuid)
  to service_role;

comment on function public.prepare_account_deletion_relational_erasure(uuid, uuid, uuid) is
  'Redacts or detaches the approved account data after the 30-day window and successful Storage cleanup; preserves counterpart-visible campaign/deal/contract history and leaves Auth deletion as a separate retryable phase.';

commit;
