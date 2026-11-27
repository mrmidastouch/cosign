"use client";

import { createContext, useCallback, useContext, useMemo, useState, type ReactNode } from "react";
import { loadMyCreatorProgression, type CreatorProgressionSnapshot } from "@/lib/creator-progression";
import { loadMyCreatorRankPath, type CreatorRankPathSnapshot } from "@/lib/creator-rank-path";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";

type CreatorProgressionContextValue = {
  progression: CreatorProgressionSnapshot | null;
  rankPath: CreatorRankPathSnapshot | null;
  refresh: () => Promise<void>;
};

const CreatorProgressionContext = createContext<CreatorProgressionContextValue | null>(null);

export function CreatorProgressionProvider({
  mode,
  userId,
  progression: initialProgression,
  rankPath: initialRankPath,
  children,
}: {
  mode: "progression" | "rank-path";
  userId: string;
  progression?: CreatorProgressionSnapshot | null;
  rankPath?: CreatorRankPathSnapshot | null;
  children: ReactNode;
}) {
  const [progression, setProgression] = useState(initialProgression ?? null);
  const [rankPath, setRankPath] = useState(initialRankPath ?? null);

  const refresh = useCallback(async () => {
    const client = createBrowserSupabaseClient();
    if (mode === "progression") {
      const latest = await runWithOwnerAccess(client, userId,
        (ownerClient) => loadMyCreatorProgression(ownerClient));
      if (latest) setProgression(latest);
      return;
    }

    const latest = await runWithOwnerAccess(client, userId,
      (ownerClient) => loadMyCreatorRankPath(ownerClient));
    if (latest) setRankPath(latest);
  }, [mode, userId]);

  const value = useMemo(() => ({ progression, rankPath, refresh }), [progression, rankPath, refresh]);
  return <CreatorProgressionContext.Provider value={value}>{children}</CreatorProgressionContext.Provider>;
}

export function useCreatorProgression() {
  return useContext(CreatorProgressionContext);
}
