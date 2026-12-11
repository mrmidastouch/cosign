"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  browserIanaTimeZone,
  captureCreatorStreakAccessToken,
  creatorTimeZoneOptions,
  resolveMyCreatorTimeZone,
  setMyCreatorTimeZone,
  type CreatorTimeZonePreference,
} from "@/lib/creator-streak";
import { createCreatorStreakOwnerClient } from "@/lib/supabase/creator-streak-owner-client";
import styles from "./creator-time-zone-setting.module.css";

type LoadState = "loading" | "ready" | "error";

function saveErrorMessage(error: unknown): string {
  const code = error instanceof Error ? error.message : "";
  if (code === "creator_time_zone_change_wait") {
    return "Wait 24 hours after your last check-in before changing this.";
  }
  if (code === "creator_time_zone_change_date_wait") {
    return "Wait until the new time zone reaches the date of your last check-in.";
  }
  if (code === "creator_time_zone_invalid") return "Enter a valid IANA time zone.";
  if (code === "creator_streak_owner_mismatch") return "Your sign-in changed. Reload to edit this setting.";
  return "Your time zone couldn’t be saved. Try again.";
}

export function CreatorTimeZoneSetting({ userId, identityName, appearance }: {
  userId: string;
  identityName: string;
  appearance: "light" | "dark" | "system";
}) {
  return <CreatorTimeZoneSettingInstance key={userId.toLowerCase()}
    userId={userId} identityName={identityName} appearance={appearance}/>;
}

function CreatorTimeZoneSettingInstance({ userId, identityName, appearance }: {
  userId: string;
  identityName: string;
  appearance: "light" | "dark" | "system";
}) {
  const [status, setStatus] = useState<LoadState>("loading");
  const [preference, setPreference] = useState<CreatorTimeZonePreference | null>(null);
  const [selected, setSelected] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const [sessionChanged, setSessionChanged] = useState(false);
  const [retry, setRetry] = useState(0);
  const ownerGeneration = useRef(0);
  const authMatchesRef = useRef(false);
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const detectedZone = useMemo(() => {
    try { return browserIanaTimeZone(); } catch { return "Etc/UTC"; }
  }, []);
  const options = useMemo(() => creatorTimeZoneOptions(
    preference?.time_zone ?? detectedZone, detectedZone,
  ), [detectedZone, preference?.time_zone]);

  useEffect(() => {
    let active = true;
    authMatchesRef.current = false;
    const generation = ++ownerGeneration.current;
    let ownerInvalidated = false;
    setStatus("loading");
    setSessionChanged(false);
    const invalidateOwner = () => {
      if (ownerInvalidated) return;
      ownerInvalidated = true;
      authMatchesRef.current = false;
      ownerGeneration.current += 1;
      setPreference(null);
      setSelected("");
      setBusy(false);
      setMessage(null);
      setSessionChanged(true);
      setStatus("error");
    };
    const load = async () => {
      const request = ownerGeneration.current;
      try {
        const accessToken = await captureCreatorStreakAccessToken(client, userId);
        if (!active || !authMatchesRef.current || request !== ownerGeneration.current) return;
        const ownerClient = createCreatorStreakOwnerClient(accessToken);
        const value = await resolveMyCreatorTimeZone(ownerClient, detectedZone);
        if (!active || !authMatchesRef.current || request !== ownerGeneration.current) return;
        setPreference(value);
        setSelected(value.time_zone);
        setStatus("ready");
      } catch (error) {
        if (!active || request !== ownerGeneration.current) return;
        if (error instanceof Error && error.message === "creator_streak_owner_mismatch") {
          invalidateOwner();
        } else {
          setStatus("error");
        }
      }
    };
    const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
      const matchesOwner = session?.user.id.toLowerCase() === userId.toLowerCase();
      if (event === "INITIAL_SESSION") {
        if (!matchesOwner) {
          invalidateOwner();
          return;
        }
        ownerInvalidated = false;
        authMatchesRef.current = true;
        setSessionChanged(false);
        setStatus("loading");
        window.setTimeout(() => { if (active) void load(); }, 0);
        return;
      }
      if (matchesOwner && authMatchesRef.current) return;
      invalidateOwner();
    });
    return () => {
      active = false;
      ownerGeneration.current += 1;
      subscription.unsubscribe();
    };
  }, [client, detectedZone, retry, userId]);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!preference || selected === preference.time_zone || busy || !authMatchesRef.current) return;
    const generation = ownerGeneration.current;
    setBusy(true);
    setMessage(null);
    try {
      const accessToken = await captureCreatorStreakAccessToken(client, userId);
      if (!authMatchesRef.current || generation !== ownerGeneration.current) return;
      const ownerClient = createCreatorStreakOwnerClient(accessToken);
      const saved = await setMyCreatorTimeZone(ownerClient, selected.trim());
      if (!authMatchesRef.current || generation !== ownerGeneration.current) return;
      setPreference(saved);
      setSelected(saved.time_zone);
      setMessage({ kind: "status", text: "Time zone saved." });
    } catch (error) {
      if (authMatchesRef.current && generation === ownerGeneration.current) {
        setMessage({ kind: "error", text: saveErrorMessage(error) });
      }
    } finally {
      if (generation === ownerGeneration.current) setBusy(false);
    }
  }

  return <div className={"role-desk role-desk--creator role-desk--" + appearance + " " + styles.shell}>
    <header className={`${styles.topbar} role-desk__header role-desk__header--workspace`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className={styles.back} href="/app/creator/office"><span aria-hidden="true">←</span> Back to Office</Link>
    </header>
    <main className={"role-desk__main " + styles.main} aria-labelledby="creator-time-zone-title">
      <WorkspacePageHeading id="creator-time-zone-title" className={styles.heading} title="Time zone"
        description="Daily check-ins and streaks use this saved time zone."/>
      <section className={styles.panel}>
        {status === "loading" && <p className={styles.state} role="status">Loading saved time zone…</p>}
        {status === "error" && <div className={styles.state} role="alert">
          <p>{sessionChanged ? "Your sign-in changed. Reload to edit this setting."
            : "Your saved time zone couldn’t load."}</p>
          {!sessionChanged && <button type="button" onClick={() => setRetry((value) => value + 1)}>Try again</button>}
        </div>}
        {status === "ready" && preference && <form className={styles.form} onSubmit={save}>
          <label htmlFor="creator-time-zone">Time zone</label>
          <input id="creator-time-zone" name="timeZone" type="text" list="creator-time-zone-options"
            autoComplete="off" spellCheck={false} value={selected}
            onChange={(event) => { setSelected(event.currentTarget.value); setMessage(null); }}
            aria-describedby="creator-time-zone-help" maxLength={80}/>
          <datalist id="creator-time-zone-options">
            {options.map((timeZone) => <option key={timeZone} value={timeZone}/>) }
          </datalist>
          <p id="creator-time-zone-help">Choose an IANA name, such as America/New_York.</p>
          {message && <p className={message.kind === "error" ? styles.error : styles.success}
            role={message.kind === "error" ? "alert" : "status"}>{message.text}</p>}
          <button className={styles.save} type="submit" disabled={busy || selected.trim() === preference.time_zone}>
            {busy ? "Saving…" : "Save time zone"}
          </button>
        </form>}
      </section>
    </main>
    <DeskNavigation role="creator" current="Office" ready={{ Office: true }} identityName={identityName}/>
  </div>;
}
