-- Run after 20260928190000_require_active_staff_account.sql in the disposable
-- database migration suite. A capability alone must never confer Staff access.
insert into auth.users (id) values
  ('fa000000-0000-0000-0000-000000000003'),
  ('fa000000-0000-0000-0000-000000000004');

select set_config('request.jwt.claim.sub', '', false);
insert into cosign_private.staff_capabilities (user_id, capability)
values ('fa000000-0000-0000-0000-000000000003', 'creator_safety_reports:review');

select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'capability without a Staff account opened the private queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- An active Staff identity plus its specific capability permits the operation.
select set_config('request.jwt.claim.sub', '', false);
insert into cosign_private.staff_accounts (user_id)
values ('fa000000-0000-0000-0000-000000000003');
select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  perform * from public.list_creator_safety_reports('all');
end;
$$;
reset role;

-- Staff-account revocation takes effect even if its capability row remains.
select set_config('request.jwt.claim.sub', '', false);
update cosign_private.staff_accounts
set revoked_at = now()
where user_id = 'fa000000-0000-0000-0000-000000000003';
select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000003', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'revoked Staff account retained access through a capability';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- An active Staff account with no matching capability still has no access.
select set_config('request.jwt.claim.sub', '', false);
insert into cosign_private.staff_accounts (user_id)
values ('fa000000-0000-0000-0000-000000000004');
select set_config('request.jwt.claim.sub', 'fa000000-0000-0000-0000-000000000004', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_creator_safety_reports('all');
    raise exception 'Staff account without the requested capability opened the queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'staff_capability_requires_account PASS' as result;
