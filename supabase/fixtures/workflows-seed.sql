-- Synthetic, app-visible local-only Creator/Brand workflow fixture.
-- The wrapper rejects hosted/non-loopback PostgreSQL URLs before this file is
-- run. Passwords are read from COSIGN_FIXTURE_PASSWORD and never stored here.
\getenv cosign_fixture_password COSIGN_FIXTURE_PASSWORD
create temporary table cosign_fixture_credentials (password text not null);
insert into cosign_fixture_credentials values (:'cosign_fixture_password');
\unset cosign_fixture_password

do $$
declare
  v_db text := current_database();
  v_required_tables text[] := array[
    'public.profiles', 'public.creator_accounts', 'public.brand_workspaces',
    'public.brand_memberships', 'public.creator_profile_details',
    'public.brand_profile_details', 'public.creator_social_connections',
    'public.campaigns', 'public.campaign_versions',
    'public.campaign_ugc_details', 'public.campaign_meta_ads_details',
    'public.campaign_applications', 'public.application_account_selections',
    'public.deals', 'public.contract_versions', 'public.deal_deliverables',
    'cosign_private.brand_work_email_verifications', 'auth.users'
  ];
  v_missing text;
begin
  if v_db !~* '(test|fixture|disposable)' or v_db ~* '(prod|production)' then
    raise exception 'fixture_database_name_not_disposable: %', v_db;
  end if;
  select string_agg(table_name, ', ' order by table_name) into v_missing
    from unnest(v_required_tables) as required(table_name)
    where to_regclass(table_name) is null;
  if v_missing is not null then
    raise exception 'fixture_schema_incomplete; missing: %', v_missing;
  end if;
  if not exists (
      select 1 from information_schema.columns
      where table_schema = 'auth' and table_name = 'users' and column_name = 'id'
    ) then
    raise exception 'auth_users_schema_not_ready';
  end if;
end;
$$;

-- Preserve no production or provider identity: all IDs, handles, emails, and
-- provider_account_id values below are reserved synthetic fixture values.
-- No OAuth tokens or social metrics are inserted.

-- Create sign-in-capable identities when this is a local Supabase Auth schema;
-- migration-test auth stubs only have `id`, so they receive UUID-only rows.
do $$
declare
  v_user record;
  v_crypto_schema text;
  v_auth_has_email boolean;
  v_auth_has_password boolean;
  v_auth_has_confirmed boolean;
  v_auth_has_app_meta boolean;
  v_auth_has_user_meta boolean;
  v_identity_exists boolean;
  v_identity_has_required_columns boolean;
  v_password text;
  v_meta jsonb;
begin
  select password into v_password from pg_temp.cosign_fixture_credentials;
  if v_password is null or char_length(v_password) < 12 then
    raise exception 'COSIGN_FIXTURE_PASSWORD_must_be_at_least_12_characters';
  end if;
  select namespace.nspname into v_crypto_schema
    from pg_extension extension
    join pg_namespace namespace on namespace.oid = extension.extnamespace
    where extension.extname = 'pgcrypto';
  v_auth_has_email := exists (select 1 from information_schema.columns
    where table_schema = 'auth' and table_name = 'users' and column_name = 'email');
  v_auth_has_password := exists (select 1 from information_schema.columns
    where table_schema = 'auth' and table_name = 'users'
      and column_name = 'encrypted_password');
  v_auth_has_confirmed := exists (select 1 from information_schema.columns
    where table_schema = 'auth' and table_name = 'users'
      and column_name = 'email_confirmed_at');
  v_auth_has_app_meta := exists (select 1 from information_schema.columns
    where table_schema = 'auth' and table_name = 'users'
      and column_name = 'raw_app_meta_data');
  v_auth_has_user_meta := exists (select 1 from information_schema.columns
    where table_schema = 'auth' and table_name = 'users'
      and column_name = 'raw_user_meta_data');
  v_identity_exists := to_regclass('auth.identities') is not null;
  v_identity_has_required_columns := v_identity_exists
    and (select count(*) = 5 from information_schema.columns
      where table_schema = 'auth' and table_name = 'identities'
        and column_name in ('id', 'user_id', 'provider_id', 'provider', 'identity_data'));

  if (v_auth_has_email or v_auth_has_password or v_auth_has_confirmed
      or v_auth_has_app_meta or v_auth_has_user_meta)
      and not (v_auth_has_email and v_auth_has_password and v_auth_has_confirmed
        and v_auth_has_app_meta and v_auth_has_user_meta) then
    raise exception 'unsupported_auth_users_schema_for_local_password_fixture';
  end if;
  if v_auth_has_email and (v_crypto_schema is null
      or to_regprocedure(format('%I.crypt(text,text)', v_crypto_schema)) is null
      or to_regprocedure(format('%I.gen_salt(text)', v_crypto_schema)) is null) then
    raise exception 'pgcrypto_required_for_local_auth_fixture';
  end if;
  if v_identity_exists and not v_identity_has_required_columns then
    raise exception 'unsupported_auth_identities_schema_for_local_fixture';
  end if;

  for v_user in
    select * from (values
      ('f0000000-0000-4000-8000-000000000001'::uuid,
       'f8000000-0000-4000-8000-000000000001'::uuid,
       'creator.one@cosign-fixture.test'::text,
       'Fixture Creator One'::text),
      ('f0000000-0000-4000-8000-000000000002'::uuid,
       'f8000000-0000-4000-8000-000000000002'::uuid,
       'creator.two@cosign-fixture.test'::text,
       'Fixture Creator Two'::text),
      ('f0000000-0000-4000-8000-000000000003'::uuid,
       'f8000000-0000-4000-8000-000000000003'::uuid,
       'brand@cosign-fixture.test'::text,
       'Fixture Brand'::text),
      ('f0000000-0000-4000-8000-000000000004'::uuid,
       'f8000000-0000-4000-8000-000000000004'::uuid,
       'creator.three@cosign-fixture.test'::text,
       'Fixture Creator Three'::text)
    ) as fixture(user_id, identity_id, email, display_name)
  loop
    if v_auth_has_email then
      v_meta := jsonb_build_object(
        'provider', 'email', 'providers', jsonb_build_array('email')
      );
      execute format(
        'insert into auth.users (
           id, aud, role, email, encrypted_password, email_confirmed_at,
           raw_app_meta_data, raw_user_meta_data
         ) values (
           $1, ''authenticated'', ''authenticated'', $2,
           %I.crypt($3, %I.gen_salt(''bf'')), now(), $4, $5
         )', v_crypto_schema, v_crypto_schema
      ) using v_user.user_id, v_user.email, v_password, v_meta,
        jsonb_build_object('display_name', v_user.display_name,
          'cosign_fixture', true);
    else
      insert into auth.users (id) values (v_user.user_id);
    end if;

    if v_identity_exists then
      execute
        'insert into auth.identities (
           id, user_id, provider_id, identity_data, provider
         ) values ($1, $2, $3, $4, ''email'')'
      using v_user.identity_id, v_user.user_id, v_user.email,
        jsonb_build_object('sub', v_user.user_id::text,
          'email', v_user.email, 'email_verified', true,
          'phone_verified', false);
    end if;
  end loop;
end;
$$;

insert into public.profiles (
  id, kind, handle, display_name, bio, owner_user_id, published_at
) values
  ('f1000000-0000-4000-8000-000000000001', 'creator',
   'cosign_fixture_creator_one', 'Fixture Creator One',
   'Synthetic profile for local workflow testing.',
   'f0000000-0000-4000-8000-000000000001', now()),
  ('f1000000-0000-4000-8000-000000000002', 'creator',
   'cosign_fixture_creator_two', 'Fixture Creator Two',
   'Synthetic profile for local workflow testing.',
   'f0000000-0000-4000-8000-000000000002', now()),
  ('f1000000-0000-4000-8000-000000000003', 'brand',
   'cosign_fixture_brand', 'Cosign Fixture Brand',
   'Synthetic Brand profile for local workflow testing.',
   'f0000000-0000-4000-8000-000000000003', now()),
  ('f1000000-0000-4000-8000-000000000004', 'creator',
   'cosign_fixture_creator_three', 'Fixture Creator Three',
   'Synthetic profile reserved for submitting a local test application.',
   'f0000000-0000-4000-8000-000000000004', now());

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('f0000000-0000-4000-8000-000000000001',
   'f1000000-0000-4000-8000-000000000001', 'complete'),
  ('f0000000-0000-4000-8000-000000000002',
   'f1000000-0000-4000-8000-000000000002', 'complete'),
  ('f0000000-0000-4000-8000-000000000004',
   'f1000000-0000-4000-8000-000000000004', 'complete');

insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values
  ('f1000000-0000-4000-8000-000000000001', 'Experienced',
   '{ugc,meta_ads}', '{beauty,skincare}',
   '{storytelling,editing,product}',
   '{https://example.test/cosign-fixture/creator-one-1,https://example.test/cosign-fixture/creator-one-2,https://example.test/cosign-fixture/creator-one-3}'),
  ('f1000000-0000-4000-8000-000000000002', 'Experienced',
   '{ugc,meta_ads}', '{beauty,skincare}',
   '{storytelling,editing,product}',
   '{https://example.test/cosign-fixture/creator-two-1,https://example.test/cosign-fixture/creator-two-2,https://example.test/cosign-fixture/creator-two-3}'),
  ('f1000000-0000-4000-8000-000000000004', 'Experienced',
   '{ugc,meta_ads}', '{beauty,skincare}',
   '{storytelling,editing,product}',
   '{https://example.test/cosign-fixture/creator-three-1,https://example.test/cosign-fixture/creator-three-2,https://example.test/cosign-fixture/creator-three-3}');

insert into public.brand_workspaces (
  id, profile_id, created_by_user_id, contact_email
) values (
  'f2000000-0000-4000-8000-000000000001',
  'f1000000-0000-4000-8000-000000000003',
  'f0000000-0000-4000-8000-000000000003',
  'brand@cosign-fixture.test'
);
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  'f2000000-0000-4000-8000-000000000001',
  'f0000000-0000-4000-8000-000000000003', 'owner'
);
insert into public.brand_profile_details (
  profile_id, website, years_in_business, industry, about,
  campaign_types, partnership_goal
) values (
  'f1000000-0000-4000-8000-000000000003',
  'https://example.test/cosign-fixture', 4, 'Beauty',
  'Synthetic Brand profile used only in local workflow testing.',
  '{ugc,meta_ads}', 'Test creator campaign workflows'
);
insert into public.brand_onboarding_drafts (
  profile_id, owner_user_id, current_screen, work_email, website,
  years_in_business, industry, about, campaign_types, partnership_goal
) values (
  'f1000000-0000-4000-8000-000000000003',
  'f0000000-0000-4000-8000-000000000003', 'BR-ONB-003',
  'brand@cosign-fixture.test', 'https://example.test/cosign-fixture', 4,
  'Beauty', 'Synthetic Brand profile used only in local workflow testing.',
  '{ugc,meta_ads}', 'Test creator campaign workflows'
);
insert into cosign_private.brand_work_email_verifications (
  profile_id, owner_user_id, verified_email, verification_id
) values (
  'f1000000-0000-4000-8000-000000000003',
  'f0000000-0000-4000-8000-000000000003',
  'brand@cosign-fixture.test',
  'f9000000-0000-4000-8000-000000000003'
);

-- Synthetic social identity metadata only. The fixture_account IDs and handles
-- cannot authenticate to TikTok, Instagram, or any other provider.
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('f5000000-0000-4000-8000-000000000001',
   'f0000000-0000-4000-8000-000000000001', 'instagram',
   'fixture:cosign:creator-one:instagram', '@fixture_creator_one',
   'connected', now()),
  ('f5000000-0000-4000-8000-000000000002',
   'f0000000-0000-4000-8000-000000000002', 'instagram',
   'fixture:cosign:creator-two:instagram', '@fixture_creator_two',
   'connected', now()),
  ('f5000000-0000-4000-8000-000000000003',
   'f0000000-0000-4000-8000-000000000004', 'instagram',
   'fixture:cosign:creator-three:instagram', '@fixture_creator_three',
   'connected', now());

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  capacity, latest_version, created_by_user_id, create_request_id
) values (
  'f3000000-0000-4000-8000-000000000001',
  'f2000000-0000-4000-8000-000000000001', 'ugc', 'public', 'draft', 'open',
  3, 1, 'f0000000-0000-4000-8000-000000000003',
  'fa000000-0000-4000-8000-000000000001'
);
insert into public.campaign_versions (
  campaign_id, version, kind, title, brief, requirements,
  deliverables_summary, rights_summary, account_requirements,
  flat_pay_minor, currency_code, due_at, deliverable_items
) values (
  'f3000000-0000-4000-8000-000000000001', 1, 'ugc',
  'Fixture UGC campaign',
  'A synthetic brief for exercising Creator applications, Brand review, and deal workspace screens.',
  'Use the provided product concept and submit original short-form content.',
  'One short-form video and one caption.',
  'No external usage rights are included in this fixture.',
  'Verified Instagram account metadata is required.',
  12500, 'USD', now() + interval '30 days',
  '[
    {"id":"f7000000-0000-4000-8000-000000000001","title":"Short-form video","instructions":"Submit one private review link for the draft video."},
    {"id":"f7000000-0000-4000-8000-000000000002","title":"Caption","instructions":"Include the proposed caption text in your submission."}
  ]'::jsonb
);
insert into public.campaign_ugc_details (
  campaign_id, version, posting_model, required_platform,
  usage_terms, revision_rounds
) values (
  'f3000000-0000-4000-8000-000000000001', 1,
  'creator drafts for Brand review', 'instagram',
  'No usage rights are granted by this local test fixture.', 1
);
update public.campaigns set state = 'published',
    published_version = 1, published_at = now()
  where id = 'f3000000-0000-4000-8000-000000000001';

-- Brand queue contains one open applicant and one accepted Creator with a
-- draft-only deal. The deal's contract is not sent/signed and cannot authorize
-- work or payment. A third Creator can submit a fresh application. The contract
-- safety gate remains in production and local fixtures.
-- These rows are synthetic already-completed state, not earned XP. Prevent the
-- application's normal progression trigger from minting fixture Credits.
alter table public.campaign_applications
  disable trigger creator_application_submission_credit;
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
) values
  ('f4000000-0000-4000-8000-000000000001',
   'f3000000-0000-4000-8000-000000000001', 1,
   'f0000000-0000-4000-8000-000000000001',
   'f1000000-0000-4000-8000-000000000001', 'accepted',
   'Synthetic application associated with the local draft-deal fixture.'),
  ('f4000000-0000-4000-8000-000000000002',
   'f3000000-0000-4000-8000-000000000001', 1,
   'f0000000-0000-4000-8000-000000000002',
   'f1000000-0000-4000-8000-000000000002', 'submitted',
   'Synthetic application for exercising the Brand applicant review queue.');
-- Flush the table's deferred FK/constraint events before changing trigger state.
set constraints all immediate;
alter table public.campaign_applications
  enable trigger creator_application_submission_credit;
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values
  ('f4000000-0000-4000-8000-000000000001',
   'f0000000-0000-4000-8000-000000000001',
   'f5000000-0000-4000-8000-000000000001', 1),
  ('f4000000-0000-4000-8000-000000000002',
   'f0000000-0000-4000-8000-000000000002',
   'f5000000-0000-4000-8000-000000000002', 1);
insert into cosign_private.application_submit_requests (
  actor_user_id, request_id, application_id, input
) values (
  'f0000000-0000-4000-8000-000000000002',
  'fa000000-0000-4000-8000-000000000002',
  'f4000000-0000-4000-8000-000000000002',
  jsonb_build_object(
    'campaign_id', 'f3000000-0000-4000-8000-000000000001'::uuid,
    'expected_published_version', 1,
    'selected_connection_ids', array[
      'f5000000-0000-4000-8000-000000000002'::uuid
    ],
    'pitch', 'Synthetic application for exercising the Brand applicant review queue.'
  )
);
insert into public.audit_events (
  actor_user_id, action, subject_type, subject_id, request_id, details
) values (
  'f0000000-0000-4000-8000-000000000002',
  'campaign_application_submitted', 'application',
  'f4000000-0000-4000-8000-000000000002',
  'fa000000-0000-4000-8000-000000000002',
  jsonb_build_object(
    'campaign_id', 'f3000000-0000-4000-8000-000000000001',
    'campaign_version', 1
  )
);
insert into cosign_private.application_notification_outbox (
  application_id, brand_workspace_id
) values (
  'f4000000-0000-4000-8000-000000000002',
  'f2000000-0000-4000-8000-000000000001'
);

set constraints all deferred;
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
) values (
  'f6000000-0000-4000-8000-000000000001',
  'f4000000-0000-4000-8000-000000000001',
  'f3000000-0000-4000-8000-000000000001', 1,
  'f2000000-0000-4000-8000-000000000001',
  'f0000000-0000-4000-8000-000000000001',
  'f1000000-0000-4000-8000-000000000001', 'contract_pending', 1,
  'f0000000-0000-4000-8000-000000000003'
);
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, created_by_user_id
) values (
  'f6000000-0000-4000-8000-000000000001', 1, 'draft_generated',
  '{
    "title":"Fixture UGC campaign",
    "flat_pay_minor":12500,
    "currency_code":"USD",
    "deliverables_summary":"One short-form video and one caption.",
    "rights_summary":"No external usage rights are included in this fixture.",
    "draft_terms":{"payment_schedule":"on_completion","additional_terms":"Local testing only. This draft is not an agreement."}
  }'::jsonb,
  'f0000000-0000-4000-8000-000000000003'
);
insert into cosign_private.deal_accept_notification_outbox (
  deal_id, creator_user_id
) values (
  'f6000000-0000-4000-8000-000000000001',
  'f0000000-0000-4000-8000-000000000001'
);
insert into cosign_private.application_decision_requests (
  actor_user_id, request_id, application_id, operation,
  expected_state, resulting_state, deal_id
) values (
  'f0000000-0000-4000-8000-000000000003',
  'fa000000-0000-4000-8000-000000000003',
  'f4000000-0000-4000-8000-000000000001', 'accept',
  'submitted', 'accepted',
  'f6000000-0000-4000-8000-000000000001'
);
insert into public.audit_events (
  actor_user_id, action, subject_type, subject_id, request_id, details
) values (
  'f0000000-0000-4000-8000-000000000003',
  'campaign_application_accepted', 'application',
  'f4000000-0000-4000-8000-000000000001',
  'fa000000-0000-4000-8000-000000000003',
  jsonb_build_object(
    'deal_id', 'f6000000-0000-4000-8000-000000000001',
    'campaign_id', 'f3000000-0000-4000-8000-000000000001',
    'campaign_version', 1,
    'prior_state', 'submitted'
  )
);

do $$
begin
  if (select count(*) from public.profiles where id in (
        'f1000000-0000-4000-8000-000000000001',
        'f1000000-0000-4000-8000-000000000002',
      'f1000000-0000-4000-8000-000000000003',
      'f1000000-0000-4000-8000-000000000004'
      )) <> 4
      or (select count(*) from public.campaign_applications where id in (
        'f4000000-0000-4000-8000-000000000001',
        'f4000000-0000-4000-8000-000000000002'
      )) <> 2
      or (select count(*) from public.deals where id =
        'f6000000-0000-4000-8000-000000000001'
        and stage = 'contract_pending') <> 1
      or (select count(*) from public.deal_deliverables where deal_id =
        'f6000000-0000-4000-8000-000000000001') <> 2
      or (select count(*) from public.in_app_notifications where
        source_kind = 'application'
        and source_message_id = 'f4000000-0000-4000-8000-000000000002') <> 1
      or (select count(*) from public.in_app_notifications where
        source_kind = 'accept'
        and source_message_id = 'f6000000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'workflow_fixture_verification_failed';
  end if;
end;
$$;
