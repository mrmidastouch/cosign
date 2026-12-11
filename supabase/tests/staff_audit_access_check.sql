begin;

insert into auth.users (id) values
  ('7f950000-0000-4000-8000-000000000001'),
  ('7f950000-0000-4000-8000-000000000002');
insert into cosign_private.staff_accounts (user_id) values
  ('7f950000-0000-4000-8000-000000000001'),
  ('7f950000-0000-4000-8000-000000000002');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('7f950000-0000-4000-8000-000000000001', 'audit_trail:read');

do $$
declare
  v_reader uuid := '7f950000-0000-4000-8000-000000000001';
  v_audit_count bigint;
begin
  if has_function_privilege('anon', 'public.can_read_staff_audit_events()', 'execute') then
    raise exception 'anon can execute Staff audit capability checks';
  end if;
  select count(*) into v_audit_count from public.audit_events where action = 'staff_audit_trail_read';

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_reader::text, true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
  perform set_config('request.jwt.claims', '{"aal":"aal1"}', true);
  if public.can_read_staff_audit_events() then
    raise exception 'password-only Staff passed the audit capability check';
  end if;
  perform set_config('request.jwt.claim.aal', 'aal2', true);
  perform set_config('request.jwt.claims', '{"aal":"aal2"}', true);
  if not public.can_read_staff_audit_events() then
    raise exception 'authorized AAL2 reader failed the audit capability check';
  end if;
  perform set_config('request.jwt.claim.sub', '7f950000-0000-4000-8000-000000000002', true);
  if public.can_read_staff_audit_events() then
    raise exception 'Staff without audit capability passed the audit capability check';
  end if;

  reset role;
  delete from cosign_private.staff_capabilities where user_id = v_reader and capability = 'audit_trail:read';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_reader::text, true);
  if public.can_read_staff_audit_events() then
    raise exception 'the same AAL2 session retained removed audit capability';
  end if;
  reset role;
  if (select count(*) from public.audit_events where action = 'staff_audit_trail_read') <> v_audit_count then
    raise exception 'capability checks recorded an audit page read';
  end if;
end;
$$;

rollback;
select 'staff_audit_access_check PASS' as result;
