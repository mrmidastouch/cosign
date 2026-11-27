"use client";

import { useEffect, useId, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  getSupportScreenshot, isScreenshotAttempt, openSupportScreenshot, prepareSupportScreenshot,
  saveSupportScreenshot, SupportScreenshotError, supportScreenshotsAvailable,
  type ScreenshotAttempt, type SupportScreenshot,
} from "@/lib/supabase/support-screenshots";
import styles from "./support-case-screenshot.module.css";

function pendingScreenshot(key: string): ScreenshotAttempt | null {
  try {
    const saved: unknown = JSON.parse(sessionStorage.getItem(key) ?? "null");
    return isScreenshotAttempt(saved) ? saved : null;
  } catch { return null; }
}

function rememberScreenshot(key: string, attempt: ScreenshotAttempt | null) {
  try {
    if (attempt) sessionStorage.setItem(key, JSON.stringify(attempt));
    else sessionStorage.removeItem(key);
  } catch {
    // The current tab can still retry from memory when session storage is unavailable.
  }
}

export function SupportCaseScreenshot({ ticketId, userId, canUpload }: {
  ticketId: string; userId: string; canUpload: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const inputId = useId();
  const key = `cosign:support-screenshot:v1:${userId.toLowerCase()}:${ticketId.toLowerCase()}`;
  const [available, setAvailable] = useState(false);
  const [attachment, setAttachment] = useState<SupportScreenshot | null>(null);
  const [pending, setPending] = useState<ScreenshotAttempt | null>(null);
  const [file, setFile] = useState<Awaited<ReturnType<typeof prepareSupportScreenshot>> | null>(null);
  const [consent, setConsent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [preview, setPreview] = useState<string | null>(null);
  const url = useRef<string | null>(null);
  const mounted = useRef(false);
  const inFlight = useRef(false);

  useEffect(() => {
    let active = true;
    mounted.current = true;
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === userId.toLowerCase()) return;
      mounted.current = false;
      closePreview();
      setAvailable(false);
      setPending(null);
      setFile(null);
      setConsent(false);
      rememberScreenshot(key, null);
    });
    void runWithOwnerAccess(client, userId, async (owner) => {
      if (!await supportScreenshotsAvailable(owner)) return null;
      return { attachment: await getSupportScreenshot(owner, ticketId) };
    }).then((result) => {
      if (!active || !mounted.current || !result) return;
      setAttachment(result.attachment);
      if (result.attachment) rememberScreenshot(key, null);
      else setPending(pendingScreenshot(key));
      setAvailable(true);
    }).catch(() => null);
    return () => {
      active = false;
      mounted.current = false;
      subscription.unsubscribe();
      if (url.current) URL.revokeObjectURL(url.current);
      url.current = null;
    };
  }, [client, key, ticketId, userId]);

  function closePreview() {
    if (url.current) URL.revokeObjectURL(url.current);
    url.current = null;
    setPreview(null);
  }

  useEffect(() => {
    if (!preview) return;
    async function checkPreview() {
      const current = await runWithOwnerAccess(client, userId, (owner) =>
        getSupportScreenshot(owner, ticketId)).catch(() => null);
      if (!mounted.current || url.current !== preview) return;
      if (current?.attachment_id === attachment?.attachment_id) return;
      closePreview();
      setAttachment(null);
      setAvailable(false);
    }
    function hideWhenBackgrounded() {
      if (document.hidden) closePreview();
    }
    const timer = window.setInterval(() => { void checkPreview(); }, 15000);
    document.addEventListener("visibilitychange", hideWhenBackgrounded);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", hideWhenBackgrounded);
    };
  }, [attachment, client, preview, ticketId, userId]);

  async function choose(selection?: File) {
    if (!selection || inFlight.current) return;
    inFlight.current = true;
    setBusy(true);
    setNotice("");
    setFile(null);
    setConsent(false);
    try {
      const selected = await prepareSupportScreenshot(selection);
      if (!mounted.current) return;
      if (pending && pending.digest !== selected.digest) {
        setNotice("Choose the same screenshot to resume this upload.");
        return;
      }
      setFile(selected);
    } catch {
      if (mounted.current) setNotice("Choose a readable PNG, JPEG or WebP screenshot up to 10 MB.");
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  async function upload() {
    if (!canUpload || inFlight.current) return;
    let attempt = pending;
    if (!attempt) {
      if (!file || !consent) return;
      attempt = { requestId: crypto.randomUUID(), bytes: file.data.byteLength, digest: file.digest };
    }
    inFlight.current = true;
    setBusy(true);
    setNotice("");
    setPending(attempt);
    rememberScreenshot(key, attempt);
    try {
      const result = await runWithOwnerAccess(client, userId, (owner) =>
        saveSupportScreenshot(owner, ticketId, attempt, file ?? undefined));
      if (!mounted.current) return;
      setAttachment(result);
      setFile(null);
      setConsent(false);
      setPending(null);
      rememberScreenshot(key, null);
    } catch (cause) {
      if (!mounted.current) return;
      const reason = cause instanceof SupportScreenshotError ? cause.reason : "retry";
      if (reason === "expired" || reason === "occupied" || reason === "unavailable") {
        setPending(null);
        setFile(null);
        setConsent(false);
        rememberScreenshot(key, null);
        const current = await runWithOwnerAccess(client, userId, (owner) =>
          getSupportScreenshot(owner, ticketId)).catch(() => null);
        if (!mounted.current) return;
        setAttachment(current);
        if (!current) setNotice(reason === "expired"
          ? "This upload expired. Try again after the pending upload is cleared."
          : "A screenshot can’t be added to this case right now.");
      } else if (reason === "fileRequired" && !file) {
        setNotice("Choose the same screenshot to resume this upload.");
      } else {
        setNotice("Couldn’t confirm the upload. Retry the same screenshot.");
      }
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  async function open() {
    if (inFlight.current) return;
    inFlight.current = true;
    setBusy(true);
    setNotice("");
    try {
      const image = await runWithOwnerAccess(client, userId, (owner) => openSupportScreenshot(owner, ticketId));
      if (!mounted.current || document.hidden) return;
      if (!image) {
        setAttachment(null);
        setNotice("This screenshot is no longer available.");
        return;
      }
      url.current = URL.createObjectURL(image);
      setPreview(url.current);
    } catch {
      if (mounted.current) setNotice("Couldn’t open this screenshot.");
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  if (!available || (!attachment && !canUpload && !notice)) return null;
  return <section className={styles.panel} aria-labelledby={inputId + "-title"} aria-busy={busy}>
    <h3 id={inputId + "-title"}>{attachment ? "Case screenshot" : "Screenshot (optional)"}</h3>
    {attachment ? <>
      <button className="support-secondary" type="button" disabled={busy}
        onClick={() => { if (preview) closePreview(); else void open(); }}>
        {preview ? "Hide screenshot" : "View screenshot"}
      </button>
      {preview && <img src={preview} alt="Screenshot attached to this case" className={styles.preview}/>}
    </> : canUpload && <>
      <label htmlFor={inputId}>Choose a screenshot</label>
      <input id={inputId} type="file" accept="image/png,image/jpeg,image/webp" disabled={busy}
        onChange={(event) => { void choose(event.currentTarget.files?.[0]); event.currentTarget.value = ""; }}/>
      {file && <p role="status">Screenshot selected.</p>}
      {file && !pending && <label className={styles.consent}>
        <input type="checkbox" checked={consent} disabled={busy} onChange={(event) => setConsent(event.currentTarget.checked)}/>
        I agree to share this screenshot with authorized Cosign Support staff. I’ve removed sensitive information.
      </label>}
      <button className="support-secondary" type="button" disabled={busy || (!pending && (!file || !consent))}
        onClick={() => { void upload(); }}>
        {pending ? file ? "Retry screenshot upload" : "Check screenshot upload" : "Attach screenshot"}
      </button>
    </>}
    {notice && <p role="status">{notice}</p>}
  </section>;
}
