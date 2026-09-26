"use client";

import { useEffect, useMemo, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadMyNotificationPreferences,
  notificationPreferenceCategories,
  saveMyNotificationPreferences,
  type NotificationCategoryPreferences,
  type NotificationPreferenceRole,
  type NotificationPreferenceSnapshot,
} from "@/lib/supabase/notification-preferences";

type SaveAttempt = {
  requestId: string;
  expectedVersion: number;
  pushEnabled: boolean;
  categories: NotificationCategoryPreferences;
};

function isStalePreferenceError(error: unknown): boolean {
  return !!error && typeof error === "object"
    && "message" in error
    && typeof error.message === "string"
    && error.message.includes("stale_notification_preferences");
}

function sameCategories(
  role: NotificationPreferenceRole,
  left: NotificationCategoryPreferences,
  right: NotificationCategoryPreferences,
): boolean {
  return notificationPreferenceCategories[role].every(({ key }) =>
    left[key] === right[key]);
}

export function NotificationPreferencesSettings({ role }: {
  role: NotificationPreferenceRole;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [saved, setSaved] = useState<NotificationPreferenceSnapshot | null>(null);
  const [pushEnabled, setPushEnabled] = useState(false);
  const [categories, setCategories] = useState<NotificationCategoryPreferences>({});
  const [attempt, setAttempt] = useState<SaveAttempt | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadingError, setLoadingError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  async function load(resetDraft: boolean) {
    setLoading(true);
    setLoadingError(false);
    try {
      const next = await loadMyNotificationPreferences(client, role);
      setSaved(next);
      if (resetDraft) {
        setPushEnabled(next.pushEnabled);
        setCategories(next.categories);
        setAttempt(null);
      }
      setMessage(null);
    } catch {
      setLoadingError(true);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    void load(true);
    // The role is fixed by this server-authenticated route.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [client, role]);

  const changed = saved !== null && (
    pushEnabled !== saved.pushEnabled
    || notificationPreferenceCategories[role].some(({ key }) =>
      categories[key] !== saved.categories[key])
  );
  const editingDisabled = saving || attempt !== null || loading;

  async function performSave(saveAttempt: SaveAttempt) {
    setSaving(true);
    setMessage(null);
    try {
      const confirmed = await saveMyNotificationPreferences(client, {
        role,
        pushEnabled: saveAttempt.pushEnabled,
        categories: saveAttempt.categories,
        expectedVersion: saveAttempt.expectedVersion,
        requestId: saveAttempt.requestId,
      });
      setSaved(confirmed);
      setPushEnabled(confirmed.pushEnabled);
      setCategories(confirmed.categories);
      setAttempt(null);
      setMessage("Your notification preferences are saved.");
    } catch (error) {
      if (isStalePreferenceError(error)) {
        setAttempt(null);
        try {
          const latest = await loadMyNotificationPreferences(client, role);
          setSaved(latest);
          setPushEnabled(latest.pushEnabled);
          setCategories(latest.categories);
          setMessage("These settings changed on another device. The latest saved choices are loaded.");
        } catch {
          setLoadingError(true);
          setMessage("These settings changed on another device. Reload before saving again.");
        }
      } else {
        setAttempt(saveAttempt);
        setMessage("We couldn’t confirm the save. Retry this same change or reload the latest settings.");
      }
    } finally {
      setSaving(false);
    }
  }

  function save() {
    if (!saved || saving || (!changed && !attempt)) return;
    const nextAttempt = attempt ?? {
      requestId: crypto.randomUUID(),
      expectedVersion: saved.version,
      pushEnabled,
      categories: { ...categories },
    };
    setAttempt(nextAttempt);
    void performSave(nextAttempt);
  }

  return <section className="notification-preferences">
    <div className="notification-preferences__heading">
      <p className="role-desk__eyebrow">{role === "creator" ? "Creator" : "Brand"} settings</p>
      <h1>Notification preferences</h1>
      <p>Choose which optional push updates you would like for this workspace.</p>
    </div>

    <aside className="notification-preferences__notice" role="note">
      Push delivery is not connected yet. These settings save your choices for when it is available;
      they do not send a push today. In-app notifications remain available.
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
            <h2>Allow push notifications</h2>
            <p>Turn optional push updates on or off for {role === "creator" ? "Creator" : "Brand"} activity.</p>
          </div>
          <button type="button" role="switch" aria-checked={pushEnabled}
            aria-label="Allow push notifications" disabled={editingDisabled}
            className={pushEnabled ? "notification-preferences__switch is-on" : "notification-preferences__switch"}
            onClick={() => setPushEnabled((value) => !value)}>
            <span aria-hidden="true"/>
          </button>
        </div>
        <p className="notification-preferences__hint">
          Your category choices are used only when push is enabled. They never hide in-app notifications.
        </p>
      </div>

      <div className="notification-preferences__card">
        <h2>Push categories</h2>
        <ul className="notification-preferences__categories">
          {notificationPreferenceCategories[role].map(({ key, title, description }) => (
            <li key={key} className="notification-preferences__row">
              <div>
                <h3>{title}</h3>
                <p>{description}</p>
              </div>
              <button type="button" role="switch"
                aria-checked={categories[key] === true}
                aria-label={`${title} push notifications`}
                disabled={editingDisabled}
                className={categories[key] ? "notification-preferences__switch is-on" : "notification-preferences__switch"}
                onClick={() => setCategories((current) => ({
                  ...current, [key]: !current[key],
                }))}>
                <span aria-hidden="true"/>
              </button>
            </li>
          ))}
        </ul>
        <p className="notification-preferences__hint">
          Account and security messages use their separate delivery rules.
        </p>
      </div>

      {message && <p className="notification-preferences__message" role="status" aria-live="polite">
        {message}
      </p>}
      <div className="notification-preferences__actions">
        <button type="button" className="notification-preferences__save"
          disabled={saving || loading || (!changed && !attempt)} onClick={save}>
          {saving ? "Saving…" : attempt ? "Retry save" : "Save preferences"}
        </button>
        {attempt && <button type="button" className="notification-preferences__reload"
          disabled={saving} onClick={() => void load(true)}>
          Reload latest settings
        </button>}
      </div>
    </>}
  </section>;
}
