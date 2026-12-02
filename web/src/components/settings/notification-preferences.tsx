"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import styles from "./notification-preferences.module.css";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { AuthenticatedOwnerFence } from "@/lib/authenticated-owner-fence";
import { captureOwnerAccessToken, createOwnerAccessClient } from "@/lib/supabase/owner-access";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  CombinedNotificationSaveUnavailable,
  isValidNotificationCategoryPreferences,
  loadNotificationPreferencesForOwner,
  notificationPreferenceCategories,
  saveNotificationPreferencesForOwner,
  type NotificationCategoryPreferences,
  type NotificationPreferenceRole,
  type NotificationPreferenceSave,
  type NotificationPreferenceSnapshot,
} from "@/lib/supabase/notification-preferences";

type SaveAttempt = Omit<NotificationPreferenceSave, "role">;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function readAttempt(key: string, role: NotificationPreferenceRole): SaveAttempt | null {
  try {
    const saved = JSON.parse(window.sessionStorage.getItem(key) ?? "null") as Partial<SaveAttempt> | null;
    return saved && typeof saved.requestId === "string" && uuid.test(saved.requestId)
      && typeof saved.expectedVersion === "number" && Number.isSafeInteger(saved.expectedVersion)
      && saved.expectedVersion >= 0 && typeof saved.pushEnabled === "boolean"
      && typeof saved.emailEnabled === "boolean" && isValidNotificationCategoryPreferences(role, saved.categories)
      && (saved.legacyChange === "email" || saved.legacyChange === "other" || saved.legacyChange === "both")
      ? { requestId: saved.requestId, expectedVersion: saved.expectedVersion, pushEnabled: saved.pushEnabled,
        emailEnabled: saved.emailEnabled, categories: saved.categories, legacyChange: saved.legacyChange }
      : null;
  } catch { return null; }
}

function clearAttempt(key: string, role: NotificationPreferenceRole, requestId: string) {
  try {
    if (readAttempt(key, role)?.requestId === requestId) window.sessionStorage.removeItem(key);
  } catch { /* A retained attempt keeps its original request ID. */ }
}

function isStalePreferenceError(error: unknown): boolean {
  return !!error && typeof error === "object"
    && "message" in error
    && typeof error.message === "string"
    && error.message.includes("stale_notification_preferences");
}

function isRejectedPreferenceError(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && (error.code === "22023" || error.code === "42501");
}

function sameCategories(
  role: NotificationPreferenceRole,
  left: NotificationCategoryPreferences,
  right: NotificationCategoryPreferences,
): boolean {
  return notificationPreferenceCategories[role].every(({ key }) =>
    left[key] === right[key]);
}

export function NotificationPreferencesSettings({ role, expectedUserId }: {
  role: NotificationPreferenceRole;
  expectedUserId: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const services = useMemo(() => {
    const ownerClient = async () => createOwnerAccessClient(
      await captureOwnerAccessToken(client, expectedUserId),
    );
    return {
      load: async () => loadNotificationPreferencesForOwner(
        await ownerClient(), role, expectedUserId,
      ),
      save: async (input: NotificationPreferenceSave) => saveNotificationPreferencesForOwner(
        await ownerClient(), input, expectedUserId,
      ),
    };
  }, [client, expectedUserId, role]);
  const [saved, setSaved] = useState<NotificationPreferenceSnapshot | null>(null);
  const [pushEnabled, setPushEnabled] = useState(false);
  const [emailEnabled, setEmailEnabled] = useState(false);
  const [categories, setCategories] = useState<NotificationCategoryPreferences>({});
  const [attempt, setAttempt] = useState<SaveAttempt | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadingError, setLoadingError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const ownerFence = useMemo(() => new AuthenticatedOwnerFence(), []);
  const authMatchesRef = useRef(false);
  const redirectingRef = useRef(false);
  const saveInFlight = useRef(false);
  const attemptKey = `cosign:notification-settings:v1:${expectedUserId.toLowerCase()}:${role}`;

  const showDraft = useCallback((draft: Pick<SaveAttempt, "pushEnabled" | "emailEnabled" | "categories">) => {
    setPushEnabled(draft.pushEnabled);
    setEmailEnabled(draft.emailEnabled);
    setCategories(draft.categories);
  }, []);

  const load = useCallback(async (restoreAttempt: boolean) => {
    const read = ownerFence.begin(expectedUserId);
    if (!read || !authMatchesRef.current) return;
    setLoading(true);
    setLoadingError(false);
    try {
      const next = await services.load();
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setSaved(next);
      const stored = readAttempt(attemptKey, role);
      if (!restoreAttempt && stored) clearAttempt(attemptKey, role, stored.requestId);
      const pending = restoreAttempt ? stored : null;
      showDraft(pending ?? next);
      setAttempt(pending);
      setMessage(pending ? "A save is still unconfirmed. Retry the same change or reload the saved settings." : null);
    } catch {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setLoadingError(true);
    } finally {
      if (ownerFence.isCurrent(read, expectedUserId)) setLoading(false);
    }
  }, [attemptKey, expectedUserId, ownerFence, role, services, showDraft]);

  useEffect(() => {
    const { data: listener } = client.auth.onAuthStateChange((_event, session) => {
      const userId = session?.user.id ?? null;
      const matchesOwner = userId?.toLowerCase() === expectedUserId.toLowerCase();
      if (!matchesOwner) {
        authMatchesRef.current = false;
        ownerFence.setOwner(null);
        setSaved(null);
        setPushEnabled(false);
        setEmailEnabled(false);
        setCategories({});
        setAttempt(null);
        setMessage(null);
        setLoading(true);
        setLoadingError(false);
        setSaving(false);
        if (!redirectingRef.current) {
          redirectingRef.current = true;
          const next = `${window.location.pathname}${window.location.search}`;
          window.location.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
        }
        return;
      }

      if (!authMatchesRef.current) {
        ownerFence.setOwner(userId);
        authMatchesRef.current = true;
        queueMicrotask(() => { void load(true); });
      }
    });
    return () => {
      authMatchesRef.current = false;
      ownerFence.setOwner(null);
      listener.subscription.unsubscribe();
    };
  }, [client, expectedUserId, load, ownerFence]);

  const changedEmail = saved !== null && emailEnabled !== saved.emailEnabled;
  const changedOther = saved !== null &&
    (pushEnabled !== saved.pushEnabled || !sameCategories(role, categories, saved.categories));
  const changed = changedEmail || changedOther;
  const editingDisabled = saving || attempt !== null || loading;

  async function performSave(saveAttempt: SaveAttempt, retrying: boolean) {
    const read = ownerFence.begin(expectedUserId);
    if (!read || !authMatchesRef.current || saveInFlight.current) return;
    saveInFlight.current = true;
    setAttempt(saveAttempt);
    try { window.sessionStorage.setItem(attemptKey, JSON.stringify(saveAttempt)); }
    catch { /* The mounted form can still retry in memory. */ }
    setSaving(true);
    setMessage(null);
    try {
      const confirmed = await services.save({ ...saveAttempt, role });
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      const latest = retrying ? await services.load().catch(() => null) : null;
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      const newestKnown = latest && (!saved || latest.version >= saved.version) ? latest : saved;
      const next = newestKnown && newestKnown.version > confirmed.version ? newestKnown : confirmed;
      setSaved(next);
      showDraft(next);
      clearAttempt(attemptKey, role, saveAttempt.requestId);
      setAttempt(null);
      setMessage(next.version > confirmed.version
        ? "Your earlier save was confirmed. The latest saved choices are shown."
        : "Your notification preferences are saved.");
    } catch (error) {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      if (error instanceof CombinedNotificationSaveUnavailable) {
        clearAttempt(attemptKey, role, saveAttempt.requestId);
        setAttempt(null);
        setMessage(error.message);
      } else if (isStalePreferenceError(error) || isRejectedPreferenceError(error)) {
        clearAttempt(attemptKey, role, saveAttempt.requestId);
        setAttempt(null);
        const stale = isStalePreferenceError(error);
        try {
          const latest = await services.load();
          if (!ownerFence.isCurrent(read, expectedUserId)) return;
          setSaved(latest);
          showDraft(latest);
          setMessage(stale ? "These settings changed on another device. The latest saved choices are loaded."
            : "This change could not be saved. The latest saved choices are shown.");
        } catch {
          if (!ownerFence.isCurrent(read, expectedUserId)) return;
          setLoadingError(true);
          setMessage("Reload the saved preferences before trying again.");
        }
      } else {
        setAttempt(saveAttempt);
        setMessage("We couldn’t confirm the save. Retry this same change or reload the latest settings.");
      }
    } finally {
      saveInFlight.current = false;
      if (ownerFence.isCurrent(read, expectedUserId)) setSaving(false);
    }
  }

  function save() {
    if (!authMatchesRef.current || !ownerFence.begin(expectedUserId)
        || !saved || saving || loading || loadingError || (!changed && !attempt)) return;
    const nextAttempt: SaveAttempt = attempt ?? {
      requestId: crypto.randomUUID(),
      expectedVersion: saved.version,
      pushEnabled,
      emailEnabled,
      categories: { ...categories },
      legacyChange: changedEmail ? changedOther ? "both" : "email" : "other",
    };
    void performSave(nextAttempt, attempt !== null);
  }

  return <section className={`notification-preferences ${styles.preferences}`}>
    <WorkspacePageHeading className="notification-preferences__heading workspace-page-heading--flush"
      eyebrow={`${role === "creator" ? "Creator" : "Brand"} settings`}
      title="Notification preferences" description="Choose where Cosign can send account updates."/>

    <aside className="notification-preferences__notice" role="note">
      <strong>In-app notifications are available.</strong> Email and push delivery aren’t set up yet. You can save your choices now for when each channel is ready.
    </aside>

    {loading && <p className="notification-preferences__status" role="status">
      Loading your saved preferences…
    </p>}
    {!loading && loadingError && <div className="notification-preferences__status" role="alert">
      <p>Saved preferences are unavailable right now.</p>
      <button type="button" onClick={() => void load(true)}>Reload preferences</button>
    </div>}
    {!loading && saved && <>
      <div className="notification-preferences__card">
        <div className="notification-preferences__row">
          <div>
            <h2>Email updates</h2>
            <p>Opt in to email about {role === "creator" ? "Creator" : "Brand"} activity. You can turn this off any time.</p>
          </div>
          <button type="button" role="switch" aria-checked={emailEnabled}
            aria-label="Email updates" disabled={editingDisabled}
            className={emailEnabled ? "notification-preferences__switch is-on" : "notification-preferences__switch"}
            onClick={() => { setMessage(null); setEmailEnabled((value) => !value); }}>
            <span aria-hidden="true"/>
          </button>
        </div>
        <p className="notification-preferences__hint">
          Email won’t be sent until the sender and delivery worker are configured.
        </p>
      </div>

      <div className="notification-preferences__card">
        <div className="notification-preferences__row">
          <div>
            <h2>Push alerts</h2>
            <p>Save your push preference for {role === "creator" ? "Creator" : "Brand"} activity.</p>
          </div>
          <button type="button" role="switch" aria-checked={pushEnabled}
            aria-label="Push alerts" disabled={editingDisabled}
            className={pushEnabled ? "notification-preferences__switch is-on" : "notification-preferences__switch"}
            onClick={() => { setMessage(null); setPushEnabled((value) => !value); }}>
            <span aria-hidden="true"/>
          </button>
        </div>
        <p className="notification-preferences__hint">
          Push won’t be delivered until APNs is configured and this device is registered. Saving your preference doesn’t enable delivery yet.
        </p>
      </div>

      <div className="notification-preferences__card">
        <h2>Update categories</h2>
        <p className="notification-preferences__hint">
          These categories control optional email and push alerts. In-app notifications remain available.
        </p>
        <ul className="notification-preferences__categories">
          {notificationPreferenceCategories[role].map(({ key, title, description }) => (
            <li key={key} className="notification-preferences__row">
              <div>
                <h3>{title}</h3>
                <p>{description}</p>
              </div>
              <button type="button" role="switch"
                aria-checked={categories[key] === true}
                aria-label={`${title} notifications`}
                disabled={editingDisabled}
                className={categories[key] ? "notification-preferences__switch is-on" : "notification-preferences__switch"}
                onClick={() => {
                  setMessage(null);
                  setCategories((current) => ({ ...current, [key]: !current[key] }));
                }}>
                <span aria-hidden="true"/>
              </button>
            </li>
          ))}
        </ul>
      </div>

      {message && <p className="notification-preferences__message" role="status" aria-live="polite">
        {message}
      </p>}
      <div className="notification-preferences__actions">
        <button type="button" className="notification-preferences__save"
          disabled={saving || loading || loadingError || (!changed && !attempt)} onClick={save}>
          {saving ? "Saving…" : attempt ? "Retry save" : "Save preferences"}
        </button>
        {attempt && <button type="button" className="notification-preferences__reload"
          disabled={saving} onClick={() => void load(false)}>
          Reload latest settings
        </button>}
      </div>
    </>}
  </section>;
}
