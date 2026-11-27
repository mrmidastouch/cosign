#!/usr/bin/env bash
set -euo pipefail

: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to an empty, disposable PostgreSQL database}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

bash scripts/test-identity-migrations.sh
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260925063720_campaign_foundation.sql \
  -f supabase/tests/campaign_foundation.sql \
  -f supabase/migrations/20260925063724_save_campaign_drafts.sql \
  -f supabase/tests/save_campaign_drafts.sql \
  -f supabase/migrations/20260925063732_campaign_application_intake.sql \
  -f supabase/tests/campaign_application_intake.sql \
  -f supabase/migrations/20260925063736_social_connection_records.sql \
  -f supabase/tests/social_connection_records.sql \
  -f supabase/migrations/20260925063742_campaign_applications.sql \
  -f supabase/tests/campaign_applications.sql \
  -f supabase/migrations/20260925063750_complete_onboarding.sql \
  -f supabase/tests/complete_onboarding.sql \
  -f supabase/migrations/20260925063756_profile_media_storage.sql \
  -f supabase/tests/profile_media_storage.sql \
  -f supabase/migrations/20260925093000_brand_about_optional.sql \
  -f supabase/tests/brand_optional_about.sql \
  -f supabase/migrations/20260925094500_brand_goal_optional.sql \
  -f supabase/tests/brand_optional_goal.sql \
  -f supabase/migrations/20260925103000_brand_work_email_verification.sql \
  -f supabase/tests/brand_work_email_verification.sql \
  -f supabase/migrations/20260925120000_campaign_shop_media_storage.sql \
  -f supabase/tests/campaign_shop_media_storage.sql \
  -f supabase/migrations/20260925123000_public_campaign_cards.sql \
  -f supabase/tests/public_campaign_cards.sql \
  -f supabase/migrations/20260925130000_public_campaign_detail.sql \
  -f supabase/tests/public_campaign_detail.sql \
  -f supabase/migrations/20260925133000_campaign_public_read_requires_published_brand.sql \
  -f supabase/tests/campaign_public_brand_visibility.sql \
  -f supabase/migrations/20260925140000_brand_campaign_summaries.sql \
  -f supabase/tests/brand_campaign_summaries.sql \
  -f supabase/migrations/20260925143000_publish_public_campaign.sql \
  -f supabase/tests/publish_public_campaign.sql \
  -f supabase/migrations/20260925150000_brand_applicant_queue.sql \
  -f supabase/tests/brand_applicant_queue.sql \
  -f supabase/migrations/20260925153000_hide_provider_account_ids.sql \
  -f supabase/tests/social_connection_column_privacy.sql \
  -f supabase/migrations/20260925160000_pass_campaign_application.sql \
  -f supabase/tests/pass_campaign_application.sql \
  -f supabase/migrations/20260925163000_accept_application_deal_draft.sql \
  -f supabase/tests/accept_application_deal_draft.sql \
  -f supabase/migrations/20260925170000_creator_deal_cards.sql \
  -f supabase/tests/creator_deal_cards.sql \
  -f supabase/migrations/20260925173000_deal_private_messages.sql \
  -f supabase/tests/deal_private_messages.sql \
  -f supabase/migrations/20260925180000_brand_private_inbox.sql \
  -f supabase/tests/brand_private_inbox.sql \
  -f supabase/migrations/20260925183000_campaign_rooms.sql \
  -f supabase/tests/campaign_rooms.sql \
  -f supabase/migrations/20260925190000_campaign_room_context.sql \
  -f supabase/tests/campaign_room_context.sql \
  -f supabase/migrations/20260925193000_in_app_message_notifications.sql \
  -f supabase/tests/in_app_message_notifications.sql \
  -f supabase/migrations/20260925194500_role_scoped_message_notifications.sql \
  -f supabase/tests/role_scoped_message_notifications.sql \
  -f supabase/migrations/20260925200000_application_accept_notifications.sql \
  -f supabase/tests/application_accept_notifications.sql \
  -f supabase/migrations/20260925203000_brand_applicant_detail.sql \
  -f supabase/tests/brand_applicant_detail.sql \
  -f supabase/migrations/20260925210000_new_application_notifications.sql \
  -f supabase/tests/new_application_notifications.sql \
  -f supabase/migrations/20260925213000_brand_creator_discovery.sql \
  -f supabase/tests/brand_creator_discovery.sql \
  -f supabase/migrations/20260926000000_campaign_outreach_offers.sql \
  -f supabase/tests/campaign_outreach_offers.sql \
  -f supabase/migrations/20260926010000_brand_outreach_inbox_origin.sql \
  -f supabase/tests/brand_outreach_inbox_origin.sql \
  -f supabase/migrations/20260926020000_creator_deal_workspace.sql \
  -f supabase/tests/creator_deal_workspace.sql \
  -f supabase/migrations/20260926030000_campaign_deliverable_definitions.sql \
  -f supabase/tests/campaign_deliverable_definitions.sql \
  -f supabase/migrations/20260926040000_deal_deliverable_submissions.sql \
  -f supabase/tests/deal_deliverable_submissions.sql \
  -f supabase/migrations/20260929061529_creator_friend_connections.sql \
  -f supabase/tests/creator_friend_connections.sql \
  -f supabase/migrations/20260929061535_creator_friend_private_messages.sql \
  -f supabase/tests/creator_friend_private_messages.sql \
  -f supabase/migrations/20260929061541_profile_editing.sql \
  -f supabase/tests/profile_editing.sql \
  -f supabase/migrations/20261128000100_web_profile_conflict_response.sql \
  -f supabase/tests/web_profile_conflict_response.sql \
  -f supabase/migrations/20260929061545_creator_featured_accounts.sql \
  -f supabase/tests/creator_featured_accounts.sql \
  -f supabase/migrations/20260929061551_creator_safety_report_review.sql \
  -f supabase/tests/creator_safety_report_review.sql \
  -f supabase/migrations/20260929061555_support_tickets.sql \
  -f supabase/tests/support_tickets.sql \
  -f supabase/migrations/20260929061608_public_brand_campaign_cards.sql \
  -f supabase/tests/public_brand_campaign_cards.sql \
  -f supabase/migrations/20260929061616_brand_contract_draft_terms.sql \
  -f supabase/tests/brand_contract_draft_terms.sql \
  -f supabase/migrations/20260929061622_creator_progression_ledger.sql \
  -f supabase/tests/creator_progression_ledger.sql \
  -f supabase/migrations/20260929061627_notification_delivery_preferences.sql \
  -f supabase/tests/notification_delivery_preferences.sql \
  -f supabase/migrations/20260929061635_creator_circles.sql \
  -f supabase/tests/creator_circles.sql \
  -f supabase/migrations/20260929061640_creator_circle_invite_notifications.sql \
  -f supabase/tests/creator_circle_invite_notifications.sql \
  -f supabase/migrations/20260929061654_creator_rank_path.sql \
  -f supabase/tests/creator_rank_path.sql \
  -f supabase/migrations/20260929061658_creator_friend_analytics_sharing.sql \
  -f supabase/tests/creator_friend_analytics_sharing.sql \
  -f supabase/migrations/20260929061704_brand_contract_templates.sql \
  -f supabase/tests/brand_contract_templates.sql \
  -f supabase/tests/security_definer_configuration.sql

# Migrations 57–60 are timestamped after migrations 1–56. Apply them only
# after the full preceding schema chain so CI exercises the same order as Supabase.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260929061710_prevent_cross_role_signup.sql \
  -f supabase/tests/begin_signup_role_guard.sql \
  -f supabase/migrations/20260929061716_staff_workspace_access.sql \
  -f supabase/tests/staff_workspace_access.sql \
  -f supabase/migrations/20260929061721_require_active_staff_account.sql \
  -f supabase/tests/staff_capability_requires_account.sql \
  -f supabase/tests/security_definer_configuration.sql \
  -f supabase/migrations/20260930000556_merge_permissive_read_policies.sql \
  -f supabase/tests/merged_permissive_read_policies.sql

# Apply the safe single-account default, verify it, then add the versioned
# structured requirement and test the permitted account pair.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260930091307_campaign_application_one_account_per_platform.sql \
  -f supabase/tests/application_account_platforms.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260930093702_campaign_required_multi_account_briefs.sql \
  -f supabase/tests/campaign_required_multi_account_briefs.sql

bash scripts/test-accept-capacity-race.sh
bash scripts/test-signup-role-race.sh
