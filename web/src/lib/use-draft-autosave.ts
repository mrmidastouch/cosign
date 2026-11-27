"use client";

import { useEffect, useRef, useState } from "react";
import { DraftAutosave, type DraftSaveStatus } from "./draft-autosave";

export function useDraftAutosave<
  Draft extends { revision: number; current_screen: string; profile_id: string },
  Fields extends { current_screen: Draft["current_screen"] },
>(
  draft: Draft,
  initialFields: Fields,
  save: (draft: Draft, fields: Fields) => Promise<Draft>,
  reload: (draft: Draft) => Promise<Draft | null>,
) {
  const [status, setStatus] = useState<DraftSaveStatus>("saved");
  const initial = useRef(initialFields);
  const saveRef = useRef(save);
  saveRef.current = save;
  const reloadRef = useRef(reload);
  reloadRef.current = reload;
  const saver = useRef<DraftAutosave<Draft, Fields> | null>(null);

  useEffect(() => {
    const active = new DraftAutosave(
      draft,
      initial.current,
      (current, fields) => saveRef.current(current, fields),
      setStatus,
      (current) => reloadRef.current(current),
    );
    saver.current = active;
    // Opening an earlier step also moves the server-backed resume pointer there.
    if (draft.current_screen !== initial.current.current_screen) active.update(initial.current, 0);
    const flushWhenHidden = () => {
      if (document.visibilityState === "hidden") void active.flush().catch(() => {});
    };
    document.addEventListener("visibilitychange", flushWhenHidden);
    return () => {
      document.removeEventListener("visibilitychange", flushWhenHidden);
      active.dispose();
      if (saver.current === active) saver.current = null;
    };
  }, [draft]);

  return {
    status,
    update: (fields: Fields) => saver.current?.update(fields),
    currentFields: () => saver.current?.currentFields() ?? initial.current,
    flush: () => {
      if (!saver.current) return Promise.reject(new Error("Draft save is unavailable."));
      return saver.current.flush();
    },
    applyChangesToLatestDraft: () => {
      if (!saver.current) return Promise.reject(new Error("Draft save is unavailable."));
      return saver.current.applyChangesToLatestDraft();
    },
  };
}
