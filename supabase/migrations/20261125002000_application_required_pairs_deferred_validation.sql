-- The deferred check can run after submit_campaign_application has returned
-- to the Creator's role. That role cannot read private selection rows.
-- Keep the trigger's table access independent of the app caller's RLS grants.
alter function cosign_private.validate_campaign_application_account_requirements()
  security definer;

comment on function cosign_private.validate_campaign_application_account_requirements() is
  'At constraint-check time, verify the application selections against the pinned brief without exposing those rows to the calling role.';
