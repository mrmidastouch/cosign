#!/usr/bin/env bash
set -euo pipefail

: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to an empty, disposable PostgreSQL database}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

bash scripts/test-identity-migrations.sh
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v snapshot_only=off \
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
  -f supabase/migrations/20261023001600_brand_desk_application_activity.sql \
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
  -f supabase/migrations/20261017000700_brand_outreach_actor_binding.sql \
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

# Exercise the newer Creator streak/time-zone APIs after their ledger and
# progression dependencies are present, using only this disposable database.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261016000100_creator_login_streaks.sql \
  -f supabase/migrations/20261016000200_creator_progression_quests.sql \
  -f supabase/migrations/20261017000100_publish_campaign_updates.sql \
  -f supabase/migrations/20261025000100_meta_ads_campaign_goal_publication_guard.sql \
  -f supabase/tests/meta_ads_campaign_goal_publication.sql \
  -f supabase/migrations/20261017000200_creator_outreach_response.sql \
  -f supabase/tests/creator_outreach_response.sql \
  -f supabase/migrations/20261017000300_creator_timezone_preference.sql \
  -f supabase/tests/creator_login_streak_timezone_preference.sql

# Payment obligations are contract-derived and settlement reducers remain
# disabled until a verified provider adapter is deployed and enabled.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261017000400_deal_payment_obligations.sql \
  -f supabase/migrations/20261023001500_deal_payment_preflight_status_at.sql \
  -f supabase/tests/deal_payment_obligations.sql \
  -f supabase/migrations/20261017000500_brand_work_email_challenges.sql \
  -f supabase/migrations/20261017000600_deal_contract_lifecycle.sql

# Brand review is an authenticated one-way application transition. The same
# transaction writes its Creator in-app notification, with no push/email claim.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261020000100_brand_application_review_transition.sql \
  -f supabase/tests/mark_campaign_application_under_review.sql \
  -f supabase/migrations/20261021000050_reconcile_deal_completion_foundation.sql \
  -f supabase/migrations/20261021000100_deal_completion_notifications.sql \
  -f supabase/tests/deal_completion_notifications.sql \
  -f supabase/migrations/20261021000200_in_app_notification_realtime_broadcast.sql \
  -f supabase/tests/in_app_notification_realtime_broadcast.sql \
  -f supabase/tests/in_app_notification_loaded_window.sql \
  -f supabase/migrations/20261021000300_creator_application_status.sql \
  -f supabase/tests/creator_application_status.sql \
  -f supabase/migrations/20261021000400_creator_application_statuses.sql \
  -f supabase/tests/creator_application_statuses.sql
bash scripts/test-application-review-race.sh

# Account export is independent of deletion readiness. Confirmed deletion
# requests remain queued behind an explicit, fail-closed retention checklist.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261022000100_notification_delivery_outbox.sql \
  -f supabase/tests/notification_delivery_outbox.sql \
  -f supabase/migrations/20261022000200_first_party_product_analytics.sql \
  -f supabase/migrations/20261022000300_account_lifecycle_export_deletion.sql \
  -f supabase/tests/account_lifecycle.sql \
  -f supabase/migrations/20261022000400_apns_device_registration.sql \
  -f supabase/migrations/20261022000500_support_ticket_notifications.sql \
  -f supabase/tests/support_ticket_notifications.sql \
  -f supabase/migrations/20261022000600_apns_device_account_switch.sql \
  -f supabase/tests/apns_device_registration.sql \
  -f supabase/migrations/20261022000700_brand_contract_card_by_deal.sql \
  -f supabase/tests/brand_contract_card_by_deal.sql \
  -f supabase/migrations/20261023000100_apns_push_delivery_worker.sql \
  -f supabase/tests/apns_push_delivery.sql

# Creator withdrawals are owner/version scoped, retry-safe, audited, and notify
# the Brand workspace without sending email or push.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000200_creator_campaign_application_withdrawal.sql \
  -f supabase/tests/creator_campaign_application_withdrawal.sql

# Circle broadcasts carry no message content; authorized members refetch via
# the existing RPC after receiving a channel invalidation.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000300_creator_circle_message_realtime.sql \
  -f supabase/tests/creator_circle_message_realtime.sql

# A Brand's recorded Pass decision notifies only the application-owning Creator.
# The notice carries a version-pinned public brief route and no review content.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000400_creator_application_passed_notification.sql \
  -f supabase/tests/creator_application_passed_notification.sql

# Creator Circle message sends add a bounded analytics event only after the
# server confirms the message and only when that Creator has opted in.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000500_creator_circle_message_analytics.sql \
  -f supabase/tests/creator_circle_message_analytics.sql

# Close the preference owner-check race on notification settings mutations.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000600_notification_preference_owner_binding.sql \
  -f supabase/tests/notification_delivery_preferences.sql

# Deal and campaign-room broadcasts are private, empty invalidations. Clients
# refetch message bodies only through their existing party-authorized RPCs.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000700_private_message_realtime.sql \
  -f supabase/tests/private_message_realtime.sql

# Account settings page views and profile saves use explicit, privacy-safe
# aggregate routes instead of being dropped as unmapped pages.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000800_product_analytics_account_routes.sql \
  -f supabase/tests/product_analytics_account_routes.sql

# Brand completion approval creates one Creator-owned, private deal notice.
# The notice records approval only; payment movement remains provider-gated.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023000900_creator_completion_approved_notification.sql \
  -f supabase/tests/creator_completion_approved_notification.sql

# Brand application acceptance adds a payload-free product analytics event,
# only after the confirmed action and only for opted-in Brand owners.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023001000_product_analytics_application_acceptance.sql \
  -f supabase/tests/product_analytics_application_acceptance.sql

# Shared Creator analytics visits are measured as a separate bounded route,
# under the same owner opt-in and identifier-free event contract.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023001100_product_analytics_friend_shared_route.sql \
  -f supabase/tests/product_analytics_friend_shared_route.sql

# Contract lifecycle actions privately invalidate the exact Creator and Brand
# deal parties; the payload stays empty and clients refetch authorized status.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023001200_deal_contract_realtime_invalidation.sql \
  -f supabase/tests/deal_contract_realtime_invalidation.sql

# TikTok Login Kit connections are created only through verified server-side
# OAuth exchange; credentials stay private and are excluded from owner exports.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023001300_tiktok_connection_oauth.sql \
  -f supabase/tests/tiktok_connection_oauth.sql

# Confirmed Brand deliverable review outcomes are opt-in aggregate events and
# reuse the review attempt ID so uncertain retries cannot double count.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261023001400_product_analytics_deliverable_review_outcomes.sql \
  -f supabase/tests/product_analytics_deliverable_review_outcomes.sql

# Brand workspace invites use a verified one-time token; all owner membership
# mutations share a workspace row lock to preserve at least one owner.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261024000100_brand_workspace_team_members.sql \
  -f supabase/tests/brand_workspace_team_members.sql
bash scripts/test-brand-team-members-race.sh

# Instagram Business Login keeps OAuth attempts and encrypted credentials
# private. Apply the web completion extension on top of the native schema and
# exercise owner binding, state replay, disconnect, Meta callbacks, and safe
# settings reads using this disposable database only.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261024000200_instagram_business_login.sql \
  -f supabase/migrations/20261024000300_instagram_data_deletion_callback.sql \
  -f supabase/migrations/20261024000400_instagram_web_login.sql \
  -f supabase/tests/instagram_business_login.sql

# Expose the append-only payment ledger through a bounded safe projection for
# the deal Creator and active Brand owner only. Verify on this disposable DB.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261025000200_deal_payment_event_history.sql \
  -f supabase/tests/deal_payment_event_history.sql

# Install the opt-in Creator discovery schema; its rotation regression is
# delayed until the forward fairness migration near the end of this pass.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261028000100_daily_featured_creator_rotation.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261028000200_instagram_token_validation_compatibility.sql \
  -f supabase/tests/instagram_token_validation_compatibility.sql

# TikTok performance reporting requires explicit video-list consent, stores
# provider snapshots behind owner-only reads, and purges data on disconnect.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261028000300_creator_performance_analytics.sql

# PaymentIntent creation is restricted to explicitly enabled Staging Test mode.
# The fixture verifies signed-obligation pricing, owner authorization, durable
# idempotency/reference binding, and exact webhook matching; no Stripe calls or
# hosted writes occur in this SQL regression.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261028000400_stripe_test_payment_intent_binding.sql \
  -f supabase/tests/stripe_test_payment_intent_binding.sql

# The latest Creator-facing changes extend social notifications and owner data
# export. Exercise them after every schema dependency on this disposable DB.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261028000500_orphan_media_cleanup.sql \
  -f supabase/migrations/20261028000600_youtube_creator_analytics.sql \
  -f supabase/migrations/20261029000100_creator_friend_request_notifications.sql \
  -f supabase/migrations/20261029000200_creator_circle_mention_notifications.sql \
  -f supabase/tests/creator_circle_mention_notifications.sql \
  -f supabase/migrations/20261029000300_account_export_performance_data.sql \
  -f supabase/migrations/20261029000400_daily_featured_rotation_fairness.sql \
  -f supabase/migrations/20261029000500_account_export_creator_outreach.sql \
  -f supabase/migrations/20261029000600_product_analytics_preference_realtime.sql \
  -f supabase/tests/daily_featured_creator_rotation.sql \
  -f supabase/tests/account_export_performance_data.sql \
  -f supabase/tests/product_analytics_preference_realtime.sql

# Account-deletion scheduling is exercised only in this disposable database.
# The regression uses a test-only explicit deadline, then rolls every
# synthetic row and policy edit back.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261029000700_account_deletion_preflight.sql \
  -f supabase/migrations/20261029000800_brand_workspace_ownership_transfer.sql \
  -f supabase/migrations/20261029000900_account_deletion_schedule.sql \
  -f supabase/migrations/20261029001000_account_deletion_storage_worker.sql \
  -f supabase/migrations/20261029001100_account_deletion_relational_erasure.sql \
  -f supabase/migrations/20261029001200_account_deletion_founder_policy_version.sql \
  -f supabase/migrations/20261029001300_account_deletion_storage_manifest_refresh.sql

# Keep the disposable migration chain current through the latest app-owned
# requirements and lock the Founder-delegated Creator rank thresholds.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261029001400_ugc_creator_account_requirements.sql \
  -f supabase/migrations/20261110000400_ugc_creator_campaign_save_version_check.sql \
  -f supabase/tests/ugc_creator_campaign_save_version_check.sql \
  -f supabase/migrations/20261030000100_instagram_creator_profile_metrics.sql \
  -f supabase/migrations/20261030000200_creator_top_rank_thresholds.sql \
  -f supabase/migrations/20261030000300_invite_only_rank_gated_campaigns.sql \
  -f supabase/migrations/20261030000400_youtube_web_oauth_return.sql \
  -f supabase/tests/creator_rank_thresholds.sql

# Fresh deletion confirmation is derived from a verified Supabase AMR method
# timestamp. A recent auth_time claim or token refresh alone must not qualify.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261101000100_account_deletion_recent_auth_amr.sql \
  -f supabase/migrations/20261101000200_account_deletion_confirmation_idempotency.sql \
  -f supabase/migrations/20261101000300_brand_payment_obligation_summary.sql \
  -f supabase/tests/brand_payment_obligation_summary.sql \
  -f supabase/migrations/20261101000400_account_deletion_staff_review_queue.sql \
  -f supabase/migrations/20261101000500_account_deletion_support_ticket_hold.sql \
  -f supabase/tests/account_deletion_support_ticket_hold.sql \
  -f supabase/migrations/20261102000100_creator_circle_five_active_channel_limit.sql \
  -f supabase/migrations/20261102000200_creator_circle_join_approval.sql \
  -f supabase/tests/creator_circle_join_approval.sql

# Install referral claim/reversal and Creator wallet read support before the
# bilateral contract signature extension that depends on payment obligations.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261102000300_referral_program.sql \
  -f supabase/migrations/20261102000400_referral_rewards_and_claims.sql \
  -f supabase/migrations/20261102000500_account_export_referral_wallet.sql \
  -f supabase/migrations/20261102000600_referral_payment_reversals.sql \
  -f supabase/migrations/20261102000700_creator_wallet_ledger_read.sql

# The bilateral signature evidence has a narrow redaction hook into the
# account-deletion context, so exercise it after those dependencies and the
# current notification constraints are installed.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261102000800_brand_contract_countersign.sql \
  -f supabase/tests/deal_contract_lifecycle.sql

# Carry the disposable schema through the current native Creator feature
# migrations. Seed a pre-coverage TikTok sync before the final migration so
# its conservative backfill is exercised, then verify that incomplete or
# legacy snapshots cannot claim a fully covered feed.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261102000900_creator_campaign_deadlines.sql \
  -f supabase/migrations/20261102001000_optional_double_blind_deal_reviews.sql \
  -f supabase/migrations/20261102001100_signed_contract_copy_read.sql \
  -f supabase/migrations/20261102001200_brand_member_scoped_access.sql \
  -f supabase/migrations/20261102001300_creator_campaign_post_tracking.sql \
  -f supabase/tests/account_export_campaign_post_links.sql \
  -f supabase/migrations/20261102001400_brand_campaign_post_links_read.sql \
  -f supabase/migrations/20261102001500_campaign_post_link_notifications.sql \
  -f supabase/migrations/20261102001600_stripe_test_creator_connect_onboarding.sql \
  -f supabase/migrations/20261102001700_creator_payment_wallet_release.sql \
  -f supabase/tests/tiktok_performance_feed_coverage_seed.sql \
  -f supabase/migrations/20261102001800_tiktok_feed_coverage.sql \
  -f supabase/tests/tiktok_performance_feed_coverage.sql \
  -f supabase/tests/tiktok_performance_feed_coverage_cleanup.sql

# Apply the latest Creator feed and wallet migrations in the same timestamp
# order used by Supabase. The withdrawal feature remains default-off and Test-
# only; its fixture uses synthetic users and a synthetic verified fee schedule
# to verify quotes, ownership, stale quote rejection, idempotency, reservation,
# and cancellation without a Stripe API call or provider money movement.
# The Nov 4 Test fee snapshot and APNs owner cleanup stay in this regression chain.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261103000100_tiktok_scheduled_performance_sync.sql \
  -f supabase/migrations/20261103000200_instagram_campaign_post_tracking.sql \
  -f supabase/tests/account_export_instagram_post_data.sql \
  -f supabase/migrations/20261103000300_creator_wallet_withdrawal_requests.sql \
  -f supabase/tests/creator_wallet_withdrawal_requests.sql \
  -f supabase/migrations/20261103000400_scoped_staff_support_access.sql \
  -f supabase/tests/scoped_staff_support_access.sql \
  -f supabase/migrations/20261103000500_partner_scoped_summaries.sql \
  -f supabase/tests/partner_scoped_summaries.sql \
  -f supabase/migrations/20261103000600_creator_wallet_payout_execution.sql \
  -f supabase/migrations/20261103000700_creator_payment_adjustment_reconciliation.sql \
  -f supabase/tests/creator_payment_adjustment_reconciliation.sql \
  -f supabase/migrations/20261103000800_disable_direct_campaign_transfers.sql \
  -f supabase/tests/direct_campaign_transfer_reporting_disabled.sql \
  -f supabase/migrations/20261104000100_brand_payment_fee_quote_snapshot.sql \
  -f supabase/migrations/20261104000200_apns_foreign_installation_cleanup.sql \
  -f supabase/tests/apns_foreign_installation_cleanup.sql \
  -f supabase/migrations/20261104000300_product_analytics_campaign_room_messages.sql \
  -f supabase/tests/product_analytics_campaign_room_messages.sql \
  -f supabase/migrations/20261104000400_brand_business_verification_gate.sql \
  -f supabase/tests/brand_business_verification_gate.sql \
  -f supabase/migrations/20261104000500_payment_obligation_spend_permission.sql \
  -f supabase/tests/payment_obligation_spend_permission.sql \
  -f supabase/migrations/20261104000600_persona_business_verification_intake.sql \
  -f supabase/tests/persona_business_verification_events.sql

# Payment installments are validated on an empty disposable database before
# they are considered for Staging. Keep the older single-payment guard in the
# ordered chain, then exercise immutable draft allocations and cycle resolution.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261104000700_contract_payment_schedule_send_gate.sql \
  -f supabase/migrations/20261104000800_brand_contract_draft_payment_installments.sql \
  -f supabase/migrations/20261104000900_deal_payment_installment_cycles.sql \
  -f supabase/migrations/20261104001000_installment_referral_reconciliation.sql \
  -f supabase/tests/brand_contract_payment_installments.sql

# The private Staff audit view returns a bounded, details-free event projection
# and requires its own AAL2 capability. Its SQL fixture uses only synthetic
# users/events in this disposable database.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261105000100_staff_audit_trail_read.sql \
  -f supabase/tests/staff_audit_trail.sql \
  -f supabase/migrations/20261105000200_staff_account_lookup.sql \
  -f supabase/tests/staff_account_lookup.sql \
  -f supabase/migrations/20261106000100_staff_campaign_deal_investigation.sql \
  -f supabase/tests/staff_campaign_deal_investigation.sql \
  -f supabase/migrations/20261106000200_staff_notification_delivery_health.sql \
  -f supabase/tests/staff_notification_delivery_health.sql \
  -f supabase/migrations/20261106000300_staff_integration_job_health.sql \
  -f supabase/tests/staff_integration_job_health.sql

# Retry recovery on iOS confirms Brand reviews by the exact request UUID.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261106000400_deal_deliverable_review_request_confirmation.sql \
  -f supabase/tests/deal_deliverable_review_request_confirmation.sql \
  -f supabase/migrations/20261107000100_support_moderation_appeal_category.sql \
  -f supabase/migrations/20261107000200_staff_referral_program_configuration.sql \
  -f supabase/migrations/20261107000300_application_submit_replay_before_eligibility.sql \
  -f supabase/tests/campaign_application_replay_after_creator_unpublish.sql \
  -f supabase/migrations/20261107000400_account_export_brand_business_verification.sql \
  -f supabase/tests/account_export_brand_business_verification.sql \
  -f supabase/migrations/20261107000500_account_export_installment_cycles.sql \
  -f supabase/tests/account_export_installment_cycles.sql \
  -f supabase/migrations/20261107000600_account_deletion_retained_record_redaction.sql \
  -f supabase/tests/account_deletion_retained_record_redaction.sql \
  -f supabase/migrations/20261107000700_account_deletion_duration_owner_decision_pending.sql \
  -f supabase/tests/account_deletion_schedule.sql \
  -f supabase/tests/account_deletion_recent_auth_amr.sql \
  -f supabase/tests/account_deletion_duration_pending.sql \
  -f supabase/migrations/20261107000800_referral_hold_window_owner_approved.sql \
  -f supabase/migrations/20261108000100_brand_installment_due_date_utc.sql \
  -f supabase/tests/brand_installment_utc_due_date.sql \
  -f supabase/migrations/20261108000200_account_deletion_owner_approved_30_day_window.sql \
  -f supabase/tests/account_deletion_owner_approved_30_day_window.sql \
  -f supabase/migrations/20261109000100_account_deletion_duration_pending_owner_correction.sql \
  -f supabase/tests/account_deletion_duration_pending.sql

# Terminal Creator payout events notify the withdrawal owner in-app only.
# The payout lifecycle test runs after this additive notification migration so
# it covers idempotency, retry history, and the absence of email/push jobs.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261110000100_creator_wallet_payout_notifications.sql \
  -f supabase/migrations/20261110000200_restore_creator_wallet_payout_guard.sql \
  -f supabase/migrations/20261110000300_creator_payment_available_notification.sql \
  -f supabase/tests/account_deletion_retained_record_redaction.sql \
  -f supabase/tests/creator_wallet_payout_execution.sql \
  -f supabase/tests/creator_payment_available_notification.sql

# A Brand owner can retire a listing while preserving applications and deals;
# the forward lifecycle test reuses the public UGC slot only in this disposable DB.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261110000500_close_campaign_listing.sql \
  -f supabase/migrations/20261110000600_brand_campaign_all_version_counts.sql

# Creator countersigning produces a Brand-only in-app alert. The synthetic
# event fixture is rolled back; it sends no agreement, email, or push.
# The following source migrations add deadline reminders and assignment-scoped
# campaign summaries, inbox previews, and applicant details; keep them ordered.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261111000100_creator_contract_signed_brand_notification.sql \
  -f supabase/migrations/20261111000200_product_analytics_creator_workspace_routes.sql \
  -f supabase/migrations/20261111000300_creator_campaign_due_soon_notifications.sql \
  -f supabase/migrations/20261111000400_brand_campaign_summary_assignment_scope.sql \
  -f supabase/migrations/20261111000500_brand_private_inbox_assignment_scope.sql \
  -f supabase/migrations/20261111000600_brand_applicant_detail_assignment_scope.sql \
  -f supabase/migrations/20261111000700_brand_contract_budget_scope.sql \
  -f supabase/tests/creator_contract_signed_brand_notification.sql

# Run the listing tests after migrations and the independent notification
# fixture, so a listing fixture failure does not skip later migration coverage.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/tests/close_campaign_listing.sql \
  -f supabase/tests/brand_campaign_all_version_counts.sql \
  -f supabase/tests/brand_campaign_summary_assignment_scope.sql \
  -f supabase/tests/brand_private_inbox_assignment_scope.sql \
  -f supabase/tests/brand_member_campaign_scope_routes.sql

# Carry the ordered disposable schema through the latest app-owned migrations:
# exact Brand contract identity reads, deletion-review acknowledgements,
# fail-closed deal-completion dispute/mediation support, and owner data-export
# coverage for disputes, finalized signed contracts, Brand team access,
# Creator withdrawal history, Partner access, Creator Circle history, and
# Brand ownership-transfer history. The final reader supports exact Creator
# deal deep links without walking every keyset page.
# These migrations add no Production or outbound delivery behavior; acceptance
# and release gates remain separate from this local schema chain.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261111000800_brand_contract_campaign_identity.sql \
  -f supabase/migrations/20261111000900_account_deletion_review_acknowledgement.sql \
  -f supabase/migrations/20261112000100_deal_completion_dispute_mediation.sql \
  -f supabase/migrations/20261112000200_account_export_completion_disputes.sql \
  -f supabase/migrations/20261112000300_account_export_signed_contract_records.sql \
  -f supabase/tests/account_export_signed_contract_records.sql \
  -f supabase/migrations/20261112000400_account_export_brand_team_access.sql \
  -f supabase/tests/account_export_brand_team_access.sql \
  -f supabase/migrations/20261112000500_account_export_creator_withdrawals.sql \
  -f supabase/migrations/20261112000600_account_export_partner_access.sql \
  -f supabase/migrations/20261112000700_account_export_creator_circle_history.sql \
  -f supabase/migrations/20261112000800_account_export_brand_ownership_transfers.sql \
  -f supabase/migrations/20261112000900_creator_brand_outreach_notifications.sql \
  -f supabase/migrations/20261112001000_creator_deal_card_by_id.sql \
  -f supabase/tests/account_export_circle_and_ownership_transfer_history.sql \
  -f supabase/tests/account_export_wallet_partner_access.sql \
  -f supabase/migrations/20261113000100_youtube_campaign_post_tracking.sql \
  -f supabase/migrations/20261113000200_notification_delivery_category_coverage.sql \
  -f supabase/migrations/20261113000300_creator_circle_invite_policy_update.sql \
  -f supabase/tests/creator_circle_invite_policy_update.sql \
  -f supabase/migrations/20261113000400_brand_creator_discovery_brief_ranking.sql \
  -f supabase/tests/brand_creator_discovery_brief_ranking.sql \
  -f supabase/migrations/20261113000500_brand_creator_discovery_member_scope.sql \
  -f supabase/tests/brand_creator_discovery_member_scope.sql \
  -f supabase/migrations/20261113000600_youtube_channel_selection.sql \
  -f supabase/migrations/20261113000700_brand_scoped_private_message_realtime.sql \
  -f supabase/migrations/20261113000800_brand_scoped_message_notifications.sql \
  -f supabase/migrations/20261113000900_referral_release_window_owner_decision_pending.sql \
  -f supabase/migrations/20261113001000_deal_review_window_owner_decision_pending.sql \
  -f supabase/migrations/20261113001100_youtube_exact_reporting_period.sql \
  -f supabase/migrations/20261113001200_creator_wallet_lifetime_campaign_earnings.sql \
  -f supabase/tests/referral_hold_configuration.sql \
  -f supabase/tests/private_message_realtime_member_scope.sql \
  -f supabase/tests/youtube_channel_selection.sql \
  -f supabase/tests/notification_delivery_category_coverage.sql \
  -f supabase/tests/notification_delivery_outbox.sql \
  -f supabase/tests/deal_review_window_owner_decision_pending.sql \
  -f supabase/tests/youtube_exact_reporting_period.sql \
  -f supabase/tests/creator_wallet_lifetime_campaign_earnings.sql

# The YouTube wrapper should preserve all prior export allowlist keys. Re-run
# the same rollback-scoped Circle/safety and ownership-transfer fixture against
# its new export version; the earlier v7 assertion remains in the pre-wrapper run.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -c "select pg_catalog.set_config('cosign.test.account_export_expected_version', '2026-11-13.v1', false)" \
  -f supabase/tests/account_export_circle_and_ownership_transfer_history.sql

# Requesters can ask for senior support review, and assigned AAL2 staff can
# complete it. This verifies owner fencing, case assignment, exact retry,
# version checks, audit redaction, and the default-off delivery boundary.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261113001300_support_ticket_owner_review.sql \
  -f supabase/tests/support_ticket_owner_review.sql

# Keep optional support screenshots private and fail-closed until a retention
# schedule is approved and its cleanup worker is ready.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261113001400_support_ticket_private_attachments.sql \
  -f supabase/tests/support_ticket_private_attachments.sql \
  -f supabase/migrations/20261113001500_support_attachment_retention_cleanup.sql \
  -f supabase/migrations/20261113001600_account_deletion_support_attachments.sql \
  -f supabase/tests/account_deletion_support_attachments.sql \
  -f supabase/migrations/20261113001700_tiktok_oauth_scope_binding.sql \
  -f supabase/tests/creator_performance_analytics.sql

# Unified Login replaces Instagram Login tokens with BISU tokens and permits
# only the `instagram_basic` read scope for the selected account assets.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261118000100_instagram_unified_login.sql \
  -f supabase/tests/instagram_unified_login.sql

# The signed-contract readback verifies Creator and campaign-scoped Brand
# access, then recomputes both parties' canonical digests. Reuse the rolled-back
# signed fixture to prove unscoped access and tampered evidence fail closed.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261122000100_signed_contract_signature_hash_readback.sql \
  -f supabase/tests/signed_contract_signature_hash_readback.sql

# The Circle invitation RPC carries custom focus through the existing private
# invitation boundary without exposing it through the public directory.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261122000200_creator_circle_invitation_focus_context.sql \
  -f supabase/tests/creator_circle_invitation_focus_context.sql

# Payment preflight is bound to the current signed contract and selects the
# authoritative due installment when present. Verify both installment and
# legacy single-obligation fixtures on the disposable database.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261122000300_deal_payment_preflight_current_cycle.sql \
  -f supabase/tests/deal_payment_preflight_current_cycle.sql

# Performance OAuth scope upgrades are pinned to the selected owner-scoped
# TikTok connection, with first-time linking allowed only when no account is active.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261123000100_tiktok_performance_connection_target.sql \
  -f supabase/tests/tiktok_oauth_scope_binding.sql \
  -f supabase/tests/tiktok_oauth_target_binding.sql

# Deliverable links are campaign-assigned Brand review data. Verify read scope,
# role revocation before exact retries, and owner access on the seeded deal.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261123000200_brand_scoped_deal_deliverables.sql \
  -f supabase/tests/deal_deliverable_member_scope.sql

# The final application acceptance guard matches applicant queue/detail scope.
# Re-run the snapshot fixture after all migrations to prove unassigned review
# members are denied while an assigned reviewer can accept the exact campaign.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v snapshot_only=on \
  -f supabase/migrations/20261118000200_creator_deal_workspace_full_snapshot.sql \
  -f supabase/migrations/20261124000100_brand_accept_application_review_permission.sql \
  -f supabase/tests/accept_application_deal_draft.sql

# Creator portfolio samples use the same canonical duplicate and reserved-host
# boundary in onboarding completion and published profile edits.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261124000200_creator_work_sample_integrity.sql \
  -f supabase/tests/creator_work_sample_integrity.sql

# An OAuth callback claim outage should close a pending attempt with a safe
# stage, while a lost claim receipt must not disturb processing/completed work.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000100_instagram_oauth_claim_failure_state.sql \
  -f supabase/tests/instagram_oauth_claim_failure_state.sql

# YouTube public-upload refresh is bound to the eligible deal's selected channel.
# Re-run its rollback-scoped end-to-end fixture after the forward binding RPC exists.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000200_youtube_campaign_post_sync_deal_binding.sql \
  -f supabase/tests/youtube_campaign_post_tracking.sql

# Instagram campaign media refresh must use only the account selected for its
# eligible deal; the test fixture is synthetic and rolls back completely.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000300_instagram_campaign_post_sync_deal_binding.sql \
  -f supabase/tests/instagram_campaign_post_sync_deal_binding.sql

# Assigned UGC edits require the campaign grant. Version receipts keep both
# empty and filled account selection rules stable across exact retries.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/tests/assigned_ugc_guard_format_fixture.sql \
  -f supabase/migrations/20261125000400_assigned_ugc_campaign_drafts.sql \
  -f supabase/migrations/20261125000500_campaign_account_requirement_retries.sql \
  -f supabase/tests/assigned_ugc_campaign_drafts.sql

# Requester notification links open an exact owner-scoped case past page one.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000600_requester_support_ticket_lookup.sql \
  -f supabase/tests/requester_support_ticket_lookup.sql \
  -f supabase/tests/requester_support_transcript_window.sql

# Decline and expiry must still work with the current contract lifecycle guard.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000700_outreach_unsigned_contract_void.sql \
  -f supabase/tests/outreach_unsigned_contract_void.sql

# Billing lists only budget-authorized records and pages deterministically.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000800_brand_billing_deals.sql \
  -f supabase/tests/brand_billing_deals.sql

# Pre-start withdrawal preserves exact signed and chat evidence and sends one
# Creator-owned in-app alert. A stale confirmation cannot withdraw started work.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125000900_brand_pre_start_withdrawal.sql \
  -f supabase/tests/brand_pre_start_withdrawal.sql

# Reviews remain blind until reveal, with one immutable rating per side.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001000_deal_review_permissions_and_retries.sql \
  -f supabase/tests/deal_review_permissions_and_retries.sql

# Content reports bind the exact public brief or authorized message.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001100_contextual_content_safety_reports.sql \
  -f supabase/tests/contextual_content_safety_reports.sql

# Test a recent-auth workspace and profile handover and the former owner's
# exact receipt after access changes.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001200_brand_workspace_ownership_receipts.sql \
  -f supabase/tests/brand_workspace_ownership_receipts.sql

# Check website dispute reads and scoped Brand notice fanout.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001300_web_completion_dispute_workflow.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v web_notice_checks=true \
  -f supabase/migrations/20261125001400_web_notification_destinations.sql \
  -f supabase/tests/completion_dispute_notice_access.sql \
  -f supabase/tests/creator_circle_mention_notifications.sql \
  -f supabase/tests/creator_circle_join_approval.sql \
  -f supabase/tests/creator_payment_available_notification.sql \
  -f supabase/tests/youtube_campaign_post_tracking.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v web_wallet_circle_checks=true \
  -f supabase/migrations/20261125001500_web_wallet_and_circle_management.sql \
  -f supabase/migrations/20261125001600_web_joined_creator_circles.sql \
  -f supabase/tests/creator_wallet_lifetime_campaign_earnings.sql \
  -f supabase/tests/creator_joined_circle_access.sql \
  -f supabase/tests/creator_circle_join_approval.sql \
  -f supabase/tests/creator_circle_invite_policy_update.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v web_withdrawal_preview_checks=true \
  -f supabase/migrations/20261125001700_web_creator_withdrawal_preview.sql \
  -f supabase/tests/creator_wallet_withdrawal_requests.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001800_web_partner_scope_and_receipts.sql \
  -f supabase/tests/web_partner_scope_and_receipts.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125001900_support_attachment_idempotency.sql
bash scripts/test-support-attachment-retries.sh

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v check_pairs_as_creator=true \
  -f supabase/migrations/20261125002000_application_required_pairs_deferred_validation.sql \
  -f supabase/tests/campaign_required_multi_account_briefs.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002100_campaign_room_send_receipt.sql \
  -f supabase/tests/campaign_room_send_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002200_creator_friend_notice_exact_target.sql \
  -f supabase/tests/creator_friend_notice_connection.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002250_atomic_notification_settings.sql \
  -f supabase/tests/atomic_notification_settings.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002350_brand_work_email_challenge_receipt.sql \
  -f supabase/tests/brand_work_email_challenge_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002450_creator_deal_pinned_shop_photos.sql \
  -f supabase/tests/creator_deal_pinned_shop_photos.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002550_campaign_financial_read_contract.sql \
  -f supabase/migrations/20261125002650_restrict_raw_campaign_financial_columns.sql \
  -f supabase/tests/campaign_financial_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002750_deal_private_send_receipt.sql \
  -f supabase/tests/deal_private_send_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125002850_deal_message_notice_exact_target.sql \
  -f supabase/tests/deal_message_notice_exact_target.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v check_exact_post_link_receipt=true \
  -f supabase/migrations/20261125002950_creator_campaign_post_link_receipt.sql \
  -f supabase/tests/youtube_campaign_post_tracking.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125003050_brand_application_decision_review_scope.sql \
  -f supabase/tests/brand_application_decision_review_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125003150_creator_deliverable_submission_receipt.sql \
  -f supabase/tests/deal_deliverable_submission_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125003250_brand_campaign_room_inbox_scope.sql \
  -f supabase/tests/brand_campaign_room_inbox_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125003350_brand_outreach_messaging_scope.sql \
  -f supabase/tests/brand_outreach_messaging_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261125003450_brand_campaign_activity_report.sql \
  -f supabase/tests/brand_campaign_activity_report.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000100_deal_contract_legal_policy_scope.sql \
  -f supabase/tests/deal_contract_legal_policy_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000200_deal_contract_lifecycle_receipt.sql \
  -f supabase/tests/deal_contract_lifecycle_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000300_creator_friend_message_receipt.sql \
  -f supabase/tests/creator_friend_message_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000450_staff_audit_access_check.sql \
  -f supabase/tests/staff_audit_access_check.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000500_creator_friend_message_notice.sql \
  -f supabase/tests/creator_friend_message_notice.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000600_tiktok_campaign_post_sync_deal_binding.sql \
  -f supabase/tests/tiktok_campaign_post_sync_deal_binding.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000700_campaign_room_message_notice.sql \
  -f supabase/tests/campaign_room_message_notice.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000800_deal_deliverable_notification_review_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127000900_deal_payment_cycle_budget_scope.sql \
  -f supabase/tests/deal_payment_cycle_budget_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001000_brand_contract_draft_payment_plan_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001100_creator_circle_room_access.sql \
  -f supabase/tests/creator_circle_room_access.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001200_staff_account_deletion_review_access_check.sql \
  -f supabase/tests/staff_account_deletion_review_access_check.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001300_tiktok_oauth_completion_receipt.sql \
  -f supabase/tests/tiktok_oauth_completion_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001400_brand_deliverable_review_receipt.sql \
  -f supabase/tests/deal_deliverable_review_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001500_stripe_test_checkout_status.sql \
  -f supabase/tests/stripe_test_checkout_status.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001600_creator_circle_join_decision_notice.sql \
  -f supabase/tests/creator_circle_join_decision_notice.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001700_brand_application_acceptance_receipt.sql \
  -f supabase/tests/brand_application_acceptance_receipt.sql

# Scoped invitation receipts use the same exact historical request.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001800_brand_outreach_receipt.sql

# Reuse the scoped-member fixture after the receipt exists to verify the same
# sender loses recovery when their campaign assignment is removed.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -v test_outreach_receipt=1 \
  -f supabase/tests/brand_outreach_messaging_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127001900_instagram_performance_connection_state_type.sql \
  -f supabase/tests/instagram_performance_connection_state_type.sql

# Exact Creator withdrawal reads match the final payout-history DTO while
# retrieving settled rows older than the bounded recent-history page.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -v wallet_receipt_v2_checks=1 \
  -f supabase/migrations/20261127002000_creator_wallet_withdrawal_receipt.sql \
  -f supabase/tests/creator_wallet_withdrawal_requests.sql

# Friend access loss broadcasts only empty participant-scoped invalidations.
# The fixture checks unfriend/block, exact retries, pending/no-op cases, RLS,
# delivery silence, and that publication failure cannot block a safety action.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002100_creator_friend_access_invalidation.sql \
  -f supabase/tests/creator_friend_access_invalidation.sql

# Calendar post-matcher reads must project saved history while hiding current
# unlinked feed rows once the selected provider connection is revoked.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -v creator_post_candidate_projection_checks=1 \
  -f supabase/migrations/20261127002200_creator_instagram_post_candidates_projection.sql \
  -f supabase/migrations/20261127002300_creator_post_link_conflict_targets.sql \
  -f supabase/tests/tiktok_campaign_post_sync_deal_binding.sql \
  -f supabase/tests/instagram_campaign_post_sync_deal_binding.sql

# Account owners can recover one exact cancellation after a newer deletion
# request starts; other requests and actors receive the same unavailable result.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002400_account_deletion_cancellation_receipt.sql \
  -f supabase/tests/account_deletion_cancellation_receipt.sql

# The rank-path denominator excludes the zero-credit starting rank, matching
# both earned milestones and the existing Circle eligibility calculation.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002500_creator_progression_milestone_total.sql \
  -f supabase/tests/creator_progression_milestone_total.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002600_daily_quest_verified_progress.sql \
  -f supabase/tests/daily_quest_verified_progress.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002700_daily_quest_public_youtube_evidence.sql \
  -f supabase/tests/daily_quest_public_youtube_evidence.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002800_daily_quest_assignment_foundation.sql \
  -f supabase/tests/daily_quest_assignment_foundation.sql

# Disabled daily quest completion receipts and exact-once Credit posting.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127002900_daily_quest_completion_awards.sql \
  -f supabase/tests/daily_quest_completion_awards.sql

# Verify real relational account erasure removes quest receipts and Credit history.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003000_credit_erasure_trigger_fix.sql \
  -f supabase/tests/daily_quest_account_erasure.sql

# The separately versioned daily snapshot preserves the legacy shared RPC.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003100_daily_quest_owner_snapshot.sql \
  -f supabase/tests/daily_quest_owner_snapshot.sql

# Evidence hooks stay inert by default and isolate award failures from source writes.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003200_daily_quest_evidence_hooks.sql \
  -f supabase/tests/daily_quest_evidence_hooks.sql \
  -f supabase/tests/daily_quest_account_erasure.sql

# Frozen proof survives source-snapshot removal and an expired local day.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003300_daily_quest_retry_evidence.sql \
  -f supabase/tests/daily_quest_retry_evidence.sql \
  -f supabase/tests/daily_quest_retry_capture.sql \
  -f supabase/tests/daily_quest_account_erasure.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003400_daily_quest_reconciliation_health.sql \
  -f supabase/tests/daily_quest_reconciliation_health.sql

# Revalidate exact live Staff support IDs without returning ticket contents or
# adding queue-read audit events; the receipt reflects current AAL2 authority.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003500_staff_support_scope_revalidation.sql \
  -f supabase/tests/staff_support_scope_revalidation.sql

# Reconciliation drains at most 100 frozen receipts per call.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/tests/daily_quest_reconciliation_batch.sql

# Creator submission recovery confirms only the exact committed request input
# and current saved state, without changing applications, audit, or notifications.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127003600_creator_application_submission_receipt.sql \
  -f supabase/tests/creator_application_submission_receipt.sql

# Retry uncaptured failures only for a still-current, frozen assignment.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005000_daily_quest_uncaptured_recovery.sql \
  -f supabase/tests/daily_quest_uncaptured_recovery.sql

# Combined public-post proof is internal and does not assign or award quests.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005100_daily_quest_public_post_evidence.sql \
  -f supabase/tests/daily_quest_public_post_evidence.sql

# Combined public-post quest uses one assignment and a single target award.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005200_daily_quest_public_posts.sql \
  -f supabase/tests/daily_quest_public_posts.sql

# The deal-independent daily YouTube sync remains owner-bound and service-only.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/tests/youtube_daily_sync_owner.sql

# Manual YouTube metrics evidence is service-only and never awards a quest.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005300_daily_quest_youtube_metric_refresh_evidence.sql \
  -f supabase/tests/daily_quest_youtube_metric_refresh_evidence.sql

# Manual Instagram and TikTok metrics evidence is service-only and non-awarding.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005400_daily_quest_social_metric_refresh_evidence.sql \
  -f supabase/tests/daily_quest_social_metric_refresh_evidence.sql

# Manual metric-refresh evidence is private, owner-scoped and capped per day.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005500_daily_quest_metric_refresh_evidence.sql \
  -f supabase/tests/daily_quest_metric_refresh_evidence.sql

# Dated recovery markers cannot be swallowed by an older undated failure.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261127005600_daily_quest_uncaptured_day_isolation.sql \
  -f supabase/tests/daily_quest_uncaptured_day_isolation.sql \
  -f supabase/tests/daily_quest_uncaptured_recovery.sql \
  -f supabase/tests/daily_quest_rollover_reconciliation.sql

# The native Instagram callback reads a private exact-attempt completion
# receipt; the public service-role store remains the shared web/iOS writer.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000200_instagram_ios_oauth_completion_receipt.sql \
  -f supabase/tests/instagram_ios_oauth_completion_receipt.sql

# A deadline requires consent to the exact approved cancellation policy.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000300_account_deletion_versioned_cancellation_policy.sql \
  -f supabase/tests/account_deletion_duration_pending.sql \
  -f supabase/tests/account_deletion_versioned_cancellation_policy.sql

# Completion consent stays bound to the displayed signed contract version.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000400_deal_completion_receipts_and_version.sql

# Direct obligation recording restores actor-scoped receipts for retries.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000500_deal_obligation_request_receipts.sql \
  -f supabase/tests/deal_obligation_request_receipts.sql

# Private Circle room caches receive opaque owner-scoped revisions on block changes.
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000600_creator_circle_visibility_revision.sql \
  -f supabase/tests/creator_circle_visibility_revision.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000700_brand_deliverable_notice_access.sql \
  -f supabase/tests/deal_deliverable_notification_review_scope.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128000800_deal_completion_status.sql \
  -f supabase/tests/deal_completion_receipts_and_version.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v web_notice_checks=true \
  -f supabase/migrations/20261128000900_brand_campaign_post_notice_workspace.sql \
  -f supabase/tests/youtube_campaign_post_tracking.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001000_referral_claim_receipts.sql \
  -f supabase/tests/referral_claim_owner_retry.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001100_brand_draft_spend_blocker_order.sql \
  -f supabase/tests/brand_contract_draft_payment_plan_receipt.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001200_creator_outreach_response_receipt.sql \
  -f supabase/tests/invite_only_campaign_rank_gates.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001300_staff_safety_report_campaign_evidence.sql \
  -f supabase/tests/staff_safety_report_campaign_evidence.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001400_persona_brand_verification_creation_anchor.sql \
  -f supabase/tests/persona_brand_verification_creation_anchor.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001500_staff_safety_report_message_evidence.sql \
  -f supabase/tests/staff_safety_report_message_evidence.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001600_account_deletion_deal_hold_details.sql \
  -f supabase/tests/account_deletion_deal_hold_details.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001700_creator_circle_message_filter.sql \
  -f supabase/tests/creator_circle_message_filter.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001800_account_deletion_withdrawal_holds.sql \
  -f supabase/tests/account_deletion_withdrawal_holds.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128001900_creator_deliverable_installment_assignments.sql \
  -f supabase/tests/creator_deliverable_installment_assignments.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261128002000_staff_support_assignment_recovery.sql \
  -f supabase/tests/staff_support_assignment_recovery.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000100_web_onboarding_conflict_response.sql \
  -f supabase/tests/web_onboarding_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000200_web_featured_account_conflict_response.sql \
  -f supabase/tests/web_featured_account_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000300_web_notification_settings_conflict_response.sql \
  -f supabase/tests/web_notification_settings_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000400_web_product_analytics_conflict_response.sql \
  -f supabase/tests/web_product_analytics_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v web_wallet_circle_checks=1 -v web_notice_checks=1 \
  -f supabase/migrations/20261202000500_web_circle_conflict_response.sql \
  -f supabase/tests/web_circle_join_conflict_response.sql \
  -f supabase/tests/web_circle_invite_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000600_web_content_report_conflict_response.sql \
  -f supabase/tests/web_content_report_conflict_response.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000700_web_brand_team_conflict_response.sql \
  -f supabase/tests/web_brand_team_access_conflict.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000800_partner_summary_revision.sql \
  -f supabase/tests/partner_summary_revision.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202000900_creator_friend_message_filter.sql \
  -f supabase/tests/creator_friend_message_filter.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001000_campaign_message_filters.sql \
  -f supabase/tests/campaign_message_filters.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001100_signed_deal_contract_copy_assignments.sql \
  -f supabase/tests/signed_deal_contract_copy_assignments.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001200_youtube_signed_period_likes.sql \
  -f supabase/tests/youtube_signed_period_likes.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v test_signed_cycle_work=1 \
  -f supabase/migrations/20261202001300_deal_payment_cycle_work.sql \
  -f supabase/tests/signed_deal_contract_copy_assignments.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v test_stripe_receipt_isolation=1 \
  -f supabase/migrations/20261202001400_stripe_test_receipt_isolation.sql \
  -f supabase/tests/stripe_test_checkout_status.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v test_stripe_jwt_claims=1 \
  -f supabase/migrations/20261202001500_verified_payment_service_role_claim.sql \
  -f supabase/tests/stripe_test_checkout_status.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001600_account_deletion_auth_completion_check.sql \
  -f supabase/tests/account_deletion_auth_completion.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001700_push_target_before_send.sql \
  -f supabase/tests/apns_push_target_before_send.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001800_apple_sign_in_revocation_credentials.sql \
  -f supabase/tests/apple_sign_in_revocation_credentials.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -v test_completion_dispute_receipt=1 \
  -f supabase/tests/signed_deal_contract_copy_assignments.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202001900_campaign_brief_publication_filter.sql \
  -f supabase/tests/campaign_brief_publication_filter.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202002000_public_profile_text_filter.sql \
  -f supabase/tests/public_profile_text_filter.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202002100_staff_safety_report_profile_evidence.sql \
  -f supabase/tests/staff_safety_report_profile_evidence.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202002200_apple_revocation_owner_readiness.sql \
  -f supabase/tests/apple_revocation_owner_readiness.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261202002300_brand_applicant_review_access.sql \
  -f supabase/tests/brand_applicant_review_access.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000100_stripe_live_payment_intent_reservation.sql \
  -f supabase/tests/stripe_live_payment_intent_reservation.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000200_stripe_live_payment_capture.sql \
  -f supabase/tests/stripe_live_payment_capture.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000300_stripe_live_payment_clearance.sql \
  -f supabase/tests/stripe_live_payment_clearance.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000400_stripe_live_payment_reversals.sql \
  -f supabase/tests/stripe_live_payment_reversals.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000500_stripe_live_connect_onboarding.sql \
  -f supabase/tests/stripe_live_connect_onboarding.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000600_stripe_live_withdrawal_reservation.sql \
  -f supabase/tests/stripe_live_withdrawal_reservation.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000700_stripe_live_creator_payout_execution.sql \
  -f supabase/tests/stripe_live_creator_payout_execution.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000800_persona_production_brand_verification.sql \
  -f supabase/tests/persona_production_brand_verification.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203000900_stripe_live_checkout_status.sql \
  -f supabase/tests/stripe_live_checkout_status.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203001000_account_export_production_brand_verification.sql \
  -f supabase/tests/account_export_production_brand_verification.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203001100_stripe_live_partial_refund_clearance.sql \
  -f supabase/tests/stripe_live_partial_refund_clearance.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203001200_in_app_notification_batch_read.sql \
  -f supabase/tests/in_app_notification_batch_read.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203001300_stripe_live_dispute_payout_holds.sql \
  -f supabase/tests/stripe_live_dispute_payout_holds.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261203001400_youtube_sync_lease_guards.sql \
  -f supabase/tests/youtube_sync_lease_guards.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261204000100_instagram_sync_lease_guards.sql \
  -f supabase/tests/instagram_sync_lease_guards.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261204000200_stripe_test_wallet_isolation.sql \
  -f supabase/tests/stripe_test_wallet_zone.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261204000300_stripe_test_installment_adjustment_records.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261204000400_tiktok_sync_lease_guards.sql \
  -f supabase/tests/tiktok_sync_lease_guards.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261204000500_referral_reward_release_gate.sql \
  -f supabase/tests/referral_reward_release_gate.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000100_wallet_deal_test_payment_record.sql \
  -f supabase/tests/stripe_test_installment_adjustment_records.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000200_youtube_exact_account_reconnect.sql \
  -f supabase/tests/youtube_exact_account_reconnect.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000300_creator_completion_approval_notice_record.sql \
  -f supabase/tests/creator_completion_approval_notice_record.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000400_creator_deadline_widget_record.sql \
  -f supabase/tests/creator_deadline_widget_record.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000500_account_deletion_owner_review_acknowledgement.sql \
  -f supabase/tests/account_deletion_owner_review_acknowledgement.sql

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20261211000600_creator_circle_visibility_realtime.sql \
  -f supabase/tests/creator_circle_visibility_realtime.sql
