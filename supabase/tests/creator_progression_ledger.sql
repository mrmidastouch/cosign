-- Run after migrations through 20260926130000 in an empty local database.
insert into auth.users (id) values
  ('c0000000-0000-0000-0000-000000000061'),
  ('c0000000-0000-0000-0000-000000000062'),
  ('c0000000-0000-0000-0000-000000000063');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('c1000000-0000-0000-0000-000000000061','creator','grace_creator','Grace','c0000000-0000-0000-0000-000000000061'),
  ('c1000000-0000-0000-0000-000000000062','brand','brand_progression','Brand','c0000000-0000-0000-0000-000000000062'),
  ('c1000000-0000-0000-0000-000000000063','creator','unconfigured_creator','Unconfigured','c0000000-0000-0000-0000-000000000063');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('c0000000-0000-0000-0000-000000000061','c1000000-0000-0000-0000-000000000061','complete'),
  ('c0000000-0000-0000-0000-000000000063','c1000000-0000-0000-0000-000000000063','complete');

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class where oid = 'cosign_private.creator_credit_ledger_entries'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class where oid = 'cosign_private.creator_credit_ledger_events'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class where oid = 'cosign_private.creator_rank_milestones'::regclass)
      or has_table_privilege('authenticated','cosign_private.creator_credit_ledger_entries','select')
      or has_table_privilege('authenticated','cosign_private.creator_verified_progress_events','select')
      or has_function_privilege('anon','public.get_my_creator_progression()','execute')
      or not has_function_privilege('authenticated','public.get_my_creator_progression()','execute')
      or has_function_privilege('authenticated','cosign_private.award_configured_creator_progress_events()','execute')
      or has_function_privilege('authenticated','cosign_private.award_verified_creator_progress_event_internal(text,uuid)','execute')
      or has_function_privilege('authenticated','cosign_private.award_configured_creator_progress_events_internal(integer)','execute') then
    raise exception 'Creator progression grants or RLS are unsafe';
  end if;
end;
$$;

-- The service-role JWT must authorize reconciliation from an ordinary
-- database session; the postgres session-user bypass must not mask this path.
create role cosign_progression_operator_probe nologin;
grant service_role to cosign_progression_operator_probe;
set session authorization cosign_progression_operator_probe;
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $$
begin
  if session_user <> 'cosign_progression_operator_probe'
      or current_user <> 'service_role'
      or cosign_private.award_configured_creator_progress_events() <> 0 then
    raise exception 'service-role reconciliation did not run under its intended identity';
  end if;
end;
$$;
reset role;
reset session authorization;
select set_config('request.jwt.claim.role','',false);
revoke service_role from cosign_progression_operator_probe;
drop role cosign_progression_operator_probe;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000063',false);
set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_progression();
  if p.credits_balance <> 0 or p.rank_configured or p.current_rank_key is not null
      or p.private_campaign_access then
    raise exception 'unconfigured progression showed a fictional result';
  end if;
end;
$$;
reset role;

insert into cosign_private.creator_rank_milestones (
  rank_key, display_name, credits_required, sort_order, active
) values
  ('base','Base',0,1,true),
  ('builder','Builder',100,2,true),
  ('leader','Leader',250,3,true);
insert into cosign_private.creator_credit_award_rules (
  source_type, amount, reason_code, active
) values ('creator_profile_completed',25,'profile_complete',true);

-- A verified profile publication is recorded once by its database trigger.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000061',false);
update public.profiles set published_at = now()
  where id = 'c1000000-0000-0000-0000-000000000061';
update public.profiles set display_name = 'Grace Creator'
  where id = 'c1000000-0000-0000-0000-000000000061';

set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_progression();
  if p.credits_balance <> 25 or not p.rank_configured
      or p.current_rank_key <> 'base' or p.current_rank_name <> 'Base'
      or p.next_rank_key <> 'builder' or p.credits_to_next_rank <> 75
      or p.milestones_completed <> 0 or p.milestones_total <> 3
      or p.private_campaign_access then
    raise exception 'progression snapshot did not derive the configured balance and rank';
  end if;
end;
$$;
reset role;
do $$ begin
  if (select count(*) from cosign_private.creator_credit_ledger_entries) <> 1 then
    raise exception 'profile completion credit duplicated';
  end if;
end; $$;

-- A rule added later safely awards an earlier verified source exactly once.
insert into cosign_private.creator_verified_progress_events (
  source_type, source_event_id, creator_user_id
) values (
  'campaign_application_submitted',
  'd0000000-0000-0000-0000-000000000061',
  'c0000000-0000-0000-0000-000000000061'
);
insert into cosign_private.creator_credit_award_rules (
  source_type, amount, reason_code, active
) values ('campaign_application_submitted',100,'application_submitted',true);
select set_config('request.jwt.claim.role','service_role',false);
set role service_role;
do $$
declare
  v_first integer;
  v_second integer;
begin
  v_first := cosign_private.award_configured_creator_progress_events();
  v_second := cosign_private.award_configured_creator_progress_events();
  if v_first <> 1 or v_second <> 0 then
    raise exception 'award reconciliation was not exact-retry safe';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.role','',false);

-- Pending awards can be voided, and posted awards can only be corrected with
-- a separate negative ledger entry. Neither path edits the original award.
insert into cosign_private.creator_verified_progress_events (
  source_type, source_event_id, creator_user_id
) values (
  'deal_deliverable_approved',
  'd0000000-0000-0000-0000-000000000062',
  'c0000000-0000-0000-0000-000000000061'
);
insert into cosign_private.creator_credit_ledger_entries (
  creator_user_id, entry_type, source_type, source_event_id, amount, reason_code
) values (
  'c0000000-0000-0000-0000-000000000061','award','deal_deliverable_approved',
  'd0000000-0000-0000-0000-000000000062',40,'pending_test'
);
select set_config('cosign.test.pending_credit_entry', (
  select entry_id::text from cosign_private.creator_credit_ledger_entries
    where source_event_id = 'd0000000-0000-0000-0000-000000000062'
), false);
select set_config('cosign.test.award_entry', (
  select entry_id::text from cosign_private.creator_credit_ledger_entries
    where source_type = 'creator_profile_completed'
), false);
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
  values (current_setting('cosign.test.pending_credit_entry')::uuid,'pending','pending_test');
select set_config('request.jwt.claim.role','service_role',false);
set role service_role;
select cosign_private.transition_creator_credit_entry(
  current_setting('cosign.test.pending_credit_entry')::uuid,'voided','void_test'
);
select cosign_private.reverse_creator_credit_entry(
  current_setting('cosign.test.award_entry')::uuid,
  'e0000000-0000-0000-0000-000000000061','verified_correction'
);
select cosign_private.reverse_creator_credit_entry(
  current_setting('cosign.test.award_entry')::uuid,
  'e0000000-0000-0000-0000-000000000061','verified_correction'
);
reset role;
select set_config('request.jwt.claim.role','',false);

set role authenticated;
do $$
declare p record;
begin
  select * into p from public.get_my_creator_progression();
  if p.credits_balance <> 100 or p.current_rank_key <> 'builder'
      or p.milestones_completed <> 1 or p.credits_to_next_rank <> 150 then
    raise exception 'void or reversal changed the wrong amount or rank';
  end if;
  begin
    perform cosign_private.transition_creator_credit_entry(
      current_setting('cosign.test.pending_credit_entry')::uuid,'posted','retry_test'
    );
    raise exception 'authenticated user transitioned a credit entry';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
do $$ begin
  if (select count(*) from cosign_private.creator_credit_ledger_entries) <> 4 then
    raise exception 'pending void and reversal did not preserve ledger history';
  end if;
end; $$;

do $$
declare v_entry_id uuid := current_setting('cosign.test.award_entry')::uuid;
begin
  begin
    update cosign_private.creator_credit_ledger_entries set amount = 999
      where creator_credit_ledger_entries.entry_id = v_entry_id;
    raise exception 'credit ledger amount was mutable';
  exception when sqlstate '55000' then
    if sqlerrm <> 'creator_credit_history_is_immutable' then raise; end if;
  end;
  begin
    delete from cosign_private.creator_credit_ledger_events
      where cosign_private.creator_credit_ledger_events.entry_id = v_entry_id;
    raise exception 'credit ledger state history was mutable';
  exception when sqlstate '55000' then
    if sqlerrm <> 'creator_credit_history_is_immutable' then raise; end if;
  end;
end;
$$;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000062',false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_my_creator_progression();
    raise exception 'Brand account used Creator progression';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_account_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- A new verified write must not reconcile unrelated historical events in the
-- request transaction. The explicit operator reconciler processes a bounded
-- batch, and repeated calls eventually cover the entire backlog.
insert into cosign_private.creator_verified_progress_events (
  source_type, source_event_id, creator_user_id
)
select 'campaign_application_submitted', pg_catalog.gen_random_uuid(),
  'c0000000-0000-0000-0000-000000000063'::uuid
from pg_catalog.generate_series(1, 101);
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000063',false);
update public.profiles set published_at = now()
  where id = 'c1000000-0000-0000-0000-000000000063';
do $$
begin
  if (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000063'
        and source_type = 'creator_profile_completed') <> 1
      or (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000063'
        and source_type = 'campaign_application_submitted') <> 0 then
    raise exception 'ordinary profile publication reconciled an unrelated backlog';
  end if;
end;
$$;
select set_config('request.jwt.claim.role','service_role',false);
set role service_role;
do $$
declare
  v_first integer;
  v_second integer;
  v_third integer;
begin
  v_first := cosign_private.award_configured_creator_progress_events();
  v_second := cosign_private.award_configured_creator_progress_events();
  v_third := cosign_private.award_configured_creator_progress_events();
  if v_first <> 100 or v_second <> 1 or v_third <> 0 then
    raise exception 'operator reconciliation did not honor its 100-event batch';
  end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.role','',false);
do $$
begin
  if (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000063'
        and source_type = 'campaign_application_submitted') <> 101 then
    raise exception 'bounded reconciliation missed or duplicated a verified event';
  end if;
end;
$$;
