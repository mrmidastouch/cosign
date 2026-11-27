-- Disposable database only; all fixtures and configuration changes roll back.
begin;
-- Earlier ordered fixtures replace the production ladder with six positive
-- thresholds. Supply a zero-credit starting rank for this regression.
insert into cosign_private.creator_rank_milestones
  (rank_key, display_name, credits_required, sort_order, active)
values ('milestone_test_base', 'Starting rank', 0, 100, true);
insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('61000000-0000-4000-8000-000000000201', 'milestone-count@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('62000000-0000-4000-8000-000000000201', 'creator', 'milestone-count', 'Milestone Count', '61000000-0000-4000-8000-000000000201', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('61000000-0000-4000-8000-000000000201', '62000000-0000-4000-8000-000000000201', 'complete');
select set_config('request.jwt.claim.sub', '61000000-0000-4000-8000-000000000201', true);

set local role authenticated;
do $$ declare p record; c record; begin
  select * into p from public.get_my_creator_progression();
  select * into c from public.get_my_creator_circle_access();
  if not p.rank_configured or p.milestones_completed <> c.milestones_completed
      or p.milestones_total <> c.milestones_total or p.milestones_total <> 6 then
    raise exception 'starting rank milestone count differs from Circle access';
  end if;
end $$;
reset role;

insert into cosign_private.creator_credit_ledger_entries
  (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code)
values ('63000000-0000-4000-8000-000000000201', '61000000-0000-4000-8000-000000000201',
  'award', 'campaign_application_submitted', '64000000-0000-4000-8000-000000000201', 250, 'milestone_test');
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
values ('63000000-0000-4000-8000-000000000201', 'posted', 'milestone_test');
set local role authenticated;
do $$ declare p record; c record; begin
  select * into p from public.get_my_creator_progression();
  select * into c from public.get_my_creator_circle_access();
  if p.milestones_completed <> c.milestones_completed or p.milestones_total <> c.milestones_total
      or p.milestones_completed = 0 or p.milestones_completed >= p.milestones_total then
    raise exception 'intermediate rank count differs from Circle access';
  end if;
end $$;
reset role;
insert into cosign_private.creator_credit_ledger_entries
  (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code)
values ('63000000-0000-4000-8000-000000000202', '61000000-0000-4000-8000-000000000201',
  'award', 'campaign_application_submitted', '64000000-0000-4000-8000-000000000202', 4750, 'milestone_test');
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
values ('63000000-0000-4000-8000-000000000202', 'posted', 'milestone_test');
set local role authenticated;
do $$ declare p record; c record; begin
  select * into p from public.get_my_creator_progression();
  select * into c from public.get_my_creator_circle_access();
  if p.current_rank_key <> 'icon' or p.milestones_completed <> 6 or p.milestones_total <> 6
      or p.milestones_completed <> c.milestones_completed or p.milestones_total <> c.milestones_total then
    raise exception 'completed rank path does not reach its milestone total';
  end if;
end $$;
reset role;

update cosign_private.creator_rank_milestones set active = false where credits_required > 0;
set local role authenticated;
do $$ declare p record; begin
  select * into p from public.get_my_creator_progression();
  if not p.rank_configured or p.current_rank_key is null or p.current_rank_credits <> 0
      or p.milestones_completed <> 0 or p.milestones_total <> 0 then
    raise exception 'starting-only configuration did not retain its rank';
  end if;
end $$;
reset role;
do $$ begin
  if has_function_privilege('anon', 'public.get_my_creator_progression()', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_creator_progression()', 'execute') then
    raise exception 'progression reader grants changed';
  end if;
end $$;
rollback;
