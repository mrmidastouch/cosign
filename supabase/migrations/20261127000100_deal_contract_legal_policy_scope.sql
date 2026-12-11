-- An approved pilot policy can be pinned to one agreement version. Scope is
-- part of the immutable policy record and survives configuration changes.
begin;

alter table cosign_private.deal_contract_legal_policies
  add column scope_deal_id uuid,
  add column scope_contract_version integer,
  add constraint deal_contract_legal_policy_scope_fk
    foreign key (scope_deal_id, scope_contract_version)
    references public.contract_versions (deal_id, version) match full on delete restrict;

comment on constraint deal_contract_legal_policy_scope_fk
  on cosign_private.deal_contract_legal_policies is
  'Both scope fields are absent for a project-wide policy, or identify one existing agreement version.';

create function cosign_private.contract_policy_ready(
  p_deal_id uuid,
  p_contract_version integer
)
returns table (
  ready boolean,
  policy_version text,
  legal_template_version text,
  legal_template text,
  legal_template_sha256 text,
  consent_statement text,
  consent_statement_sha256 text,
  signature_kind text,
  retention_policy_version text,
  legal_review_reference text,
  approved_by_user_id uuid,
  approved_at timestamptz
)
language sql security definer set search_path = ''
as $$
  select coalesce(config.enabled, false) and policy.policy_version is not null,
    policy.policy_version, policy.legal_template_version, policy.legal_template,
    policy.legal_template_sha256, policy.consent_statement,
    policy.consent_statement_sha256, policy.signature_kind,
    policy.retention_policy_version, policy.legal_review_reference,
    policy.approved_by_user_id, policy.approved_at
  from (select true as singleton) slot
  left join cosign_private.deal_contract_lifecycle_config config
    on config.singleton = slot.singleton
  left join cosign_private.deal_contract_legal_policies policy
    on policy.policy_version = config.active_policy_version
      and (policy.scope_deal_id is null
        or (policy.scope_deal_id = p_deal_id
          and policy.scope_contract_version = p_contract_version))
  where slot.singleton
$$;
revoke all on function cosign_private.contract_policy_ready(uuid, integer)
  from public, anon, authenticated, service_role;

-- Legacy callers without a target may only see a project-wide policy.
create or replace function cosign_private.contract_policy_ready()
returns table (
  ready boolean,
  policy_version text,
  legal_template_version text,
  legal_template text,
  legal_template_sha256 text,
  consent_statement text,
  consent_statement_sha256 text,
  signature_kind text,
  retention_policy_version text,
  legal_review_reference text,
  approved_by_user_id uuid,
  approved_at timestamptz
)
language sql security definer set search_path = ''
as $$
  select * from cosign_private.contract_policy_ready(null::uuid, null::integer)
$$;
revoke all on function cosign_private.contract_policy_ready()
  from public, anon, authenticated, service_role;

-- Preserve the installed RPC definitions, including their later assignment,
-- withdrawal, and receipt checks. Refuse to patch a drifted definition.
do $$
declare
  v_handler record;
  v_definition text;
  v_call constant text := 'cosign_private.contract_policy_ready()';
begin
  for v_handler in select * from (values
    ('public.get_deal_contract_lifecycle_status(uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.send_deal_contract_for_creator_review(uuid,integer,text,text,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.send_and_sign_deal_contract_for_creator_review(uuid,integer,text,text,text,text,boolean,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.mark_creator_deal_contract_reviewed(uuid,integer,text,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.sign_current_deal_contract(uuid,integer,text,text,text,text,text,boolean,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.start_signed_deal(uuid,integer,text,public.cosign_deal_stage,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('public.file_deal_completion_dispute(uuid,public.cosign_deal_stage,uuid,integer,text,text,uuid)', 'v_deal.id, v_deal.current_contract_version'),
    ('cosign_private.deal_completion_dispute_contract_ready(uuid)', 'deal.id, contract.version')
  ) handlers(signature, context_args)
  loop
    v_definition := pg_catalog.pg_get_functiondef(v_handler.signature::pg_catalog.regprocedure);
    if pg_catalog.length(v_definition)
        - pg_catalog.length(pg_catalog.replace(v_definition, v_call, ''))
        <> pg_catalog.length(v_call) then
      raise exception 'contract policy scope could not match %', v_handler.signature;
    end if;
    execute pg_catalog.replace(v_definition, v_call,
      pg_catalog.format('cosign_private.contract_policy_ready(%s)', v_handler.context_args));
  end loop;
end;
$$;

commit;
