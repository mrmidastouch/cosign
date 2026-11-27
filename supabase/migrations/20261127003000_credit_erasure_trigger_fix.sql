begin;

-- Ledger event rows do not have creator_user_id. Branch on the table first so
-- PL/pgSQL never resolves that field on the event row during account erasure.
create or replace function cosign_private.reject_creator_credit_history_mutation()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_owner_user_id uuid := nullif(pg_catalog.current_setting('cosign.account_deletion_owner_user_id', true), '')::uuid;
begin
  if cosign_private.account_deletion_redaction_context() then
    if tg_op = 'DELETE' then
      if tg_table_name in ('creator_credit_ledger_entries', 'creator_verified_progress_events', 'creator_login_streak_checkins') then
        if old.creator_user_id = v_owner_user_id then return old; end if;
      elsif tg_table_name = 'creator_credit_ledger_events' then
        if exists (select 1 from cosign_private.creator_credit_ledger_entries entry
          where entry.entry_id = old.entry_id and entry.creator_user_id = v_owner_user_id) then return old; end if;
      end if;
    elsif tg_op = 'UPDATE' and tg_table_name = 'creator_credit_ledger_events' then
      if old.actor_user_id = v_owner_user_id and new.actor_user_id is null
          and (pg_catalog.to_jsonb(new) - 'actor_user_id') = (pg_catalog.to_jsonb(old) - 'actor_user_id') then
        return new;
      end if;
    end if;
  end if;
  raise exception 'creator_credit_history_is_immutable' using errcode = '55000';
end;
$$;
commit;
