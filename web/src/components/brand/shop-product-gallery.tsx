"use client";

import { useEffect, useMemo, useRef, useState, type ChangeEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  createShopMediaPreviewUrl, createShopMediaUploadPlan,
  uploadAndRegisterShopMedia, type ShopMediaUploadPlan,
} from "@/lib/supabase/shop-media";

type PendingPhoto = { plan: ShopMediaUploadPlan; file: File; replaceIndex: number | null };

export function ShopProductGallery({ campaignId, userId, paths, onChange }: {
  campaignId: string;
  userId: string;
  paths: string[];
  onChange: (paths: string[]) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [previewUrls, setPreviewUrls] = useState<Record<string, string>>({});
  const [pending, setPending] = useState<PendingPhoto | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const addRef = useRef<HTMLInputElement>(null);
  const replaceRef = useRef<HTMLInputElement>(null);
  const replaceIndex = useRef<number | null>(null);

  useEffect(() => {
    if (paths.length === 0) {
      setPreviewUrls({});
      return;
    }
    let active = true;
    const uniquePaths = [...new Set(paths)];
    runWithOwnerAccess(client, userId, (owner) => Promise.allSettled(uniquePaths.map(async (path) => [
      path, await createShopMediaPreviewUrl(owner, campaignId, path),
    ] as const))).then((results) => {
      if (!active) return;
      const next: Record<string, string> = {};
      for (const result of results) {
        if (result.status === "fulfilled") next[result.value[0]] = result.value[1];
      }
      setPreviewUrls(next);
    }, () => {
      if (active) setPreviewUrls({});
    });
    return () => { active = false; };
  }, [client, campaignId, paths, userId]);

  async function sendPhoto(attempt: PendingPhoto) {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      const path = await runWithOwnerAccess(client, userId, (owner) =>
        uploadAndRegisterShopMedia(owner, attempt.plan, attempt.file));
      if (attempt.replaceIndex === null) {
        onChange([...paths, path]);
      } else {
        onChange(paths.map((previous, index) => index === attempt.replaceIndex ? path : previous));
      }
      setPending(null);
    } catch {
      setError("Photo upload could not be confirmed. Retry this exact photo, or discard the pending upload.");
    } finally { setBusy(false); }
  }

  function selectPhoto(event: ChangeEvent<HTMLInputElement>, targetIndex: number | null) {
    const file = event.target.files?.[0];
    event.target.value = "";
    if (!file || busy || pending) return;
    if (targetIndex === null && paths.length >= 10) return;
    try {
      const plan = createShopMediaUploadPlan(campaignId, file);
      const attempt = { plan, file, replaceIndex: targetIndex };
      setPending(attempt);
      void sendPhoto(attempt);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Choose a valid product photo.");
    }
  }

  function move(index: number, direction: -1 | 1) {
    const next = [...paths];
    [next[index], next[index + direction]] = [next[index + direction], next[index]];
    onChange(next);
  }

  return <div className="campaign-editor__media" aria-label="Product photos">
    <h3>Product photos</h3>
    <p>Shop listings need 3–10 product photos before publication. Add JPEG, PNG, or WebP images up to 5 MB each.</p>
    <div className="campaign-editor__gallery">
      {paths.map((path, index) => <div className="campaign-editor__gallery-item" key={path}>
        <div className="campaign-editor__photo">
          {previewUrls[path] ? <img src={previewUrls[path]} alt={`Product photo ${index + 1}`} />
            : <span>Photo {index + 1}</span>}
        </div>
        <div className="campaign-editor__photo-actions">
          <button type="button" aria-label={`Move photo ${index + 1} left`}
            disabled={!!pending || index === 0} onClick={() => move(index, -1)}>←</button>
          <button type="button" aria-label={`Move photo ${index + 1} right`}
            disabled={!!pending || index === paths.length - 1}
            onClick={() => move(index, 1)}>→</button>
          <button type="button" aria-label={`Replace photo ${index + 1}`}
            disabled={!!pending} onClick={() => {
              replaceIndex.current = index;
              replaceRef.current?.click();
            }}>Replace</button>
          <button type="button" aria-label={`Remove photo ${index + 1}`}
            disabled={!!pending} onClick={() => onChange(paths.filter((_, item) => item !== index))}>×</button>
        </div>
      </div>)}
      {paths.length < 10 && <button className="campaign-editor__photo campaign-editor__photo-add"
        type="button" disabled={!!pending} onClick={() => addRef.current?.click()}>
        <span aria-hidden="true">+</span><span>Add photo</span>
      </button>}
    </div>
    <input ref={addRef} className="campaign-editor__file" type="file"
      accept="image/jpeg,image/png,image/webp" aria-label="Choose product photo"
      onChange={(event) => selectPhoto(event, null)} />
    <input ref={replaceRef} className="campaign-editor__file" type="file"
      accept="image/jpeg,image/png,image/webp" aria-label="Choose replacement product photo"
      onChange={(event) => selectPhoto(event, replaceIndex.current)} />
    {busy && <p role="status">Uploading photo…</p>}
    {error && <p className="campaign-editor__media-error" role="alert">{error}</p>}
    {pending && !busy && <div className="campaign-editor__media-retry">
      <button type="button" onClick={() => void sendPhoto(pending)}>Retry same photo</button>
      <button type="button" onClick={() => { setPending(null); setError(null); }}>Discard pending upload</button>
    </div>}
    <small>Reordering, replacing, and removing photos changes this draft when you save. Previously uploaded objects remain private.</small>
  </div>;
}
