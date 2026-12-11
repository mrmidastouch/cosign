-- Run after the ordered Partner fixture. All additional changes roll back.
begin;

insert into auth.users (id, email, email_confirmed_at)
values ('8f500000-0000-0000-0000-000000000099','other-partner-manager@example.test', now());
insert into cosign_private.staff_accounts (user_id) values ('8f500000-0000-0000-0000-000000000099');
insert into cosign_private.staff_capabilities (user_id,capability)
values ('8f500000-0000-0000-0000-000000000099','staff_access:manage');

select set_config('request.jwt.claim.aal','aal2',true);
select set_config('request.jwt.claim.sub','8f500000-0000-0000-0000-000000000001',true);
set local role authenticated;
do $$
declare
  v_partner uuid := '8f500000-0000-0000-0000-000000000003';
  v_brand uuid := '8f500000-0000-0000-0000-000000000206';
  v_grant uuid := '8f500000-0000-0000-0000-000000000709';
  v_assign uuid := '8f500000-0000-0000-0000-000000000710';
  v_row uuid;
begin
  if not public.check_my_partner_management_access() then raise exception 'AAL2 manager could not verify access'; end if;
  perform public.set_cosign_partner_access(v_partner,true,v_grant);
  select assignment_id into v_row from public.set_cosign_partner_brand_assignment(v_partner,v_brand,'assigned',true,v_assign);
  if public.get_my_partner_management_receipt('access',v_grant) is distinct from jsonb_build_object('user_id',v_partner,'active',true)
    or public.get_my_partner_management_receipt('assignment',v_assign) is distinct from jsonb_build_object(
      'user_id',v_partner,'workspace_id',v_brand,'relationship_kind','assigned','assignment_id',v_row,'active',true)
    or public.get_my_partner_management_receipt('assignment',v_grant) is not null then
    raise exception 'Exact scoped receipts were not preserved';
  end if;
  perform set_config('request.jwt.claim.aal','aal1',true);
  begin
    perform public.get_my_partner_management_receipt('access',v_grant);
    raise exception 'Password-only Staff read an access receipt';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.aal','aal2',true);
  perform set_config('request.jwt.claim.sub','8f500000-0000-0000-0000-000000000099',true);
  if public.get_my_partner_management_receipt('access',v_grant) is not null
    or public.get_my_partner_management_receipt('assignment',v_assign) is not null then
    raise exception 'Another Staff manager read prior actor receipts';
  end if;
  perform set_config('request.jwt.claim.sub',v_partner::text,true);
  if public.get_my_partner_assignment_scope() is distinct from jsonb_build_array(jsonb_build_object(
    'workspace_id',v_brand,'relationship_kind','assigned')) then
    raise exception 'Partner scope returned extra or missing Brand assignments';
  end if;
  perform set_config('request.jwt.claim.sub','8f500000-0000-0000-0000-000000000001',true);
  perform * from public.set_cosign_partner_brand_assignment(v_partner,v_brand,'assigned',false,'8f500000-0000-0000-0000-000000000711');
  perform set_config('request.jwt.claim.sub',v_partner::text,true);
  if public.get_my_partner_assignment_scope() <> '[]'::jsonb then
    raise exception 'Removed Brand assignment stayed in the active scope';
  end if;
  perform set_config('request.jwt.claim.sub','8f500000-0000-0000-0000-000000000001',true);
  perform public.set_cosign_partner_access(v_partner,false,'8f500000-0000-0000-0000-000000000712');
  perform set_config('request.jwt.claim.sub',v_partner::text,true);
  begin
    perform public.get_my_partner_assignment_scope();
    raise exception 'Revoked Partner regained workspace scope';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub','8f500000-0000-0000-0000-000000000001',true);
  if public.get_my_partner_management_receipt('access',v_grant) is distinct from jsonb_build_object(
      'user_id',v_partner,'active',true)
    or public.get_my_partner_management_receipt('assignment',v_assign) is distinct from jsonb_build_object(
      'user_id',v_partner,'workspace_id',v_brand,'relationship_kind','assigned','assignment_id',v_row,'active',true) then
    raise exception 'A later revocation changed the exact saved receipts';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events where action='cosign_partner_summary_read'
      and subject_id='8f500000-0000-0000-0000-000000000003') <> 1 then
    raise exception 'Lightweight scope checks created summary audit events';
  end if;
end;
$$;
delete from cosign_private.staff_capabilities
where user_id = '8f500000-0000-0000-0000-000000000001' and capability = 'staff_access:manage';
set local role authenticated;
do $$
begin
  begin
    perform public.check_my_partner_management_access();
    raise exception 'An existing AAL2 session kept access after capability revocation';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_my_partner_management_receipt('access','8f500000-0000-0000-0000-000000000709');
    raise exception 'A revoked manager could still recover an old receipt';
  exception when insufficient_privilege then null;
  end;
end;
$$;
select 'web_partner_scope_and_management_receipts PASS' as result;
rollback;
