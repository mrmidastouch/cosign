"use client";

import Link from "next/link";
import { useMemo, useRef, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { runWithStaffSession, type StaffSession } from "@/lib/supabase/staff-session";
import {
  setStaffReferralProgramConfiguration,
  StaffReferralProgramConfigurationError,
  type StaffReferralProgramConfiguration as Configuration,
} from "@/lib/supabase/staff-referral-program-configuration";
import styles from "./staff-workspace.module.css";

function localDateTime(value: string | null) {
  if (!value) return "";
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return "";
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
  return local.toISOString().slice(0, 16);
}

function readableDate(value: string) {
  return new Intl.DateTimeFormat("en", { dateStyle: "long", timeStyle: "short" }).format(new Date(value));
}

export function StaffReferralProgramConfigurationPanel({
  appearance,
  session = null,
  initialConfiguration,
  state,
}: {
  appearance: "light" | "dark" | "system";
  session?: StaffSession | null;
  initialConfiguration: Configuration | null;
  state: "ready" | "unavailable";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const requestIdRef = useRef<string | null>(null);
  const [configuration, setConfiguration] = useState(initialConfiguration);
  const [enabled, setEnabled] = useState(initialConfiguration?.programEnabled ?? false);
  const [launchAt, setLaunchAt] = useState(localDateTime(initialConfiguration?.launchAt ?? null));
  const [windowDays, setWindowDays] = useState(
    initialConfiguration?.refundDisputeWindowDays?.toString() ?? "",
  );
  const [changeNote, setChangeNote] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<{ kind: "success" | "error"; text: string } | null>(null);

  const isEverEnabled = configuration?.hasEverBeenEnabled ?? false;
  const isCurrentlyEnabled = configuration?.programEnabled ?? false;
  const fieldsLocked = isEverEnabled;
  const scheduledAt = isCurrentlyEnabled && configuration?.launchAt
    ? new Date(configuration.launchAt).getTime() > Date.now() ? configuration.launchAt : null
    : null;

  function invalidateRequest() {
    requestIdRef.current = null;
    setMessage(null);
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!configuration || pending || (fieldsLocked && !isCurrentlyEnabled)) return;
    const note = changeNote.trim();
    const launch = launchAt ? new Date(launchAt) : null;
    const days = windowDays.trim() ? Number(windowDays) : null;
    if (note.length < 10 || note.length > 500) {
      setMessage({ kind: "error", text: "Add a change note between 10 and 500 characters." });
      return;
    }
    if (launchAt && (!launch || !Number.isFinite(launch.getTime()))) {
      setMessage({ kind: "error", text: "Enter a valid launch date and time." });
      return;
    }
    if (days !== null && (!Number.isInteger(days) || days < 1 || days > 365)) {
      setMessage({ kind: "error", text: "The refund and dispute hold must be from 1 to 365 days." });
      return;
    }
    if (enabled && (!launch || days === null)) {
      setMessage({ kind: "error", text: "Set both a launch date and a refund/dispute hold before enabling referrals." });
      return;
    }
    if (enabled && confirmation !== "ENABLE REFERRALS") {
      setMessage({ kind: "error", text: "Type ENABLE REFERRALS exactly to confirm activation." });
      return;
    }

    setPending(true);
    setMessage(null);
    const requestId = requestIdRef.current ??= crypto.randomUUID();
    try {
      const next = await runWithStaffSession(client, session, (staffClient) => setStaffReferralProgramConfiguration(staffClient, {
        expectedVersion: configuration.configurationVersion,
        programEnabled: enabled,
        launchAt: launch?.toISOString() ?? null,
        refundDisputeWindowDays: days,
        changeNote: note,
        confirmation: enabled ? confirmation : "SAVE REFERRAL SETTINGS",
        requestId,
      }));
      setConfiguration(next);
      setEnabled(next.programEnabled);
      setLaunchAt(localDateTime(next.launchAt));
      setWindowDays(next.refundDisputeWindowDays?.toString() ?? "");
      setChangeNote("");
      setConfirmation("");
      requestIdRef.current = null;
      setMessage({ kind: "success", text: next.changed
        ? "Referral settings saved and recorded in the audit log."
        : "No settings changed." });
    } catch (cause) {
      const operation = cause instanceof StaffReferralProgramConfigurationError
        ? cause.operation : "retryable";
      setMessage({ kind: "error", text: cause instanceof OwnerSessionMismatchError || operation === "denied"
        ? "This action needs an active Staff account, referral-program permission, and recent MFA."
        : operation === "stale"
          ? "Settings changed in another session. Reload this page before trying again."
          : "The change could not be confirmed. No success was reported; retry the same values safely." });
    } finally {
      setPending(false);
    }
  }

  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/staff" aria-label="Back to Staff console">
        <img src="/cosign-wordmark-aligned.png" alt="Cosign"/>
      </Link>
      <nav className="staff-workspace__switch" aria-label="Staff navigation">
        <Link href="/staff">Staff tools</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>

    <main className="role-desk__main staff-console__main">
      <Link href="/staff" className={styles.backLink}>‹&nbsp; Staff tools</Link>
      <h1>Referral program settings</h1>
      <p className="staff-console__intro">
        Configure referral-code launch timing and the refund/dispute release window. Every read and change requires the referral-review permission and recent MFA, and is recorded in the audit log.
      </p>

      {state === "unavailable" || !configuration
        ? <section className={styles.analyticsNotice} role="status">
            <h2>Settings unavailable</h2>
            <p>This view needs an active Staff account, recent MFA, and referral-program permission. Retry later if you already have access.</p>
          </section>
        : <>
            <section className={styles.analyticsNotice} aria-labelledby="referral-current-state">
              <h2 id="referral-current-state">Current state</h2>
              <p><strong>Status:</strong> {isCurrentlyEnabled
                ? scheduledAt ? `Scheduled for ${readableDate(scheduledAt)}` : "Enabled"
                : isEverEnabled ? "Paused; cannot be re-enabled here" : "Not launched"}</p>
              <p><strong>Refund/dispute hold:</strong> {configuration.refundDisputeWindowDays === null
                ? "Not configured" : `${configuration.refundDisputeWindowDays} days`}</p>
              <p><strong>Subscription rewards:</strong> Off</p>
              <p>Configuration version {configuration.configurationVersion}. Last updated {readableDate(configuration.updatedAt)}.</p>
            </section>

            <form className={styles.referralConfigForm} onSubmit={submit}>
              <fieldset disabled={pending || (fieldsLocked && !isCurrentlyEnabled)}>
                <legend>Launch controls</legend>
                {isEverEnabled && <p className={styles.referralLockNotice}>
                  After first activation, launch terms are locked. You can pause referral access once; it cannot be re-enabled from this screen.
                </p>}

                <label className={styles.referralEnableOption}>
                  <input
                    type="checkbox"
                    checked={enabled}
                    disabled={fieldsLocked && !isCurrentlyEnabled}
                    onChange={(event) => { invalidateRequest(); setEnabled(event.target.checked); }}
                  />
                  <span>
                    <strong>Enable referral code access</strong>
                    <small>Creators can share codes and eligible signups can be attributed when the launch date arrives.</small>
                  </span>
                </label>

                <div className={styles.referralConfigFields}>
                  <label>
                    <span>Launch date and time</span>
                    <input type="datetime-local" value={launchAt} disabled={fieldsLocked}
                      onChange={(event) => { invalidateRequest(); setLaunchAt(event.target.value); }}/>
                  </label>
                  <label>
                    <span>Refund/dispute release window</span>
                    <span className={styles.referralInputSuffix}>
                      <input type="number" min={1} max={365} step={1} inputMode="numeric"
                        value={windowDays} disabled={fieldsLocked}
                        onChange={(event) => { invalidateRequest(); setWindowDays(event.target.value); }}/>
                      <span>days</span>
                    </span>
                  </label>
                </div>

                <label className={styles.referralNoteField}>
                  <span>Reason for this change</span>
                  <textarea value={changeNote} minLength={10} maxLength={500} required rows={3}
                    onChange={(event) => { invalidateRequest(); setChangeNote(event.target.value); }}
                    placeholder="Record the operational reason. Do not include personal or payment details."/>
                </label>

                {enabled && !isEverEnabled && <label className={styles.referralNoteField}>
                  <span>Type ENABLE REFERRALS to confirm</span>
                  <input type="text" value={confirmation} autoComplete="off" spellCheck={false}
                    onChange={(event) => { invalidateRequest(); setConfirmation(event.target.value); }}/>
                </label>}

                <button className={styles.referralSubmit} type="submit"
                  disabled={pending || (fieldsLocked && enabled)
                    || (enabled && !isEverEnabled && confirmation !== "ENABLE REFERRALS")}>
                  {pending ? "Saving…" : isCurrentlyEnabled && !enabled
                    ? "Pause referral access"
                    : enabled ? scheduledAt ? "Save scheduled activation" : "Enable referrals"
                      : "Save settings"}
                </button>
              </fieldset>

              {message && <p className={message.kind === "error" ? styles.referralError : styles.referralSuccess}
                role={message.kind === "error" ? "alert" : "status"} aria-live="polite">{message.text}</p>}
            </form>
          </>}

      <p className="staff-console__security-note">
        Enabling referrals affects code sharing and attribution. Confirm that launch terms, the refund/dispute hold, support handling, and the related policies have been approved before using this control. This screen does not constitute legal approval. Reward subscriptions and payment operations stay off.
      </p>
    </main>
  </div>;
}
