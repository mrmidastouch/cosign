"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import {
  listDiscoverableCreators, signedCreatorPortraitUrl,
  type CreatorDiscoveryCursor, type DiscoverableCreator,
} from "@/lib/supabase/brand-creator-discovery";
import {
  CampaignOutreachSendSession, canSubmitCampaignOutreach, isCampaignOutreachAccessDenied,
  type CampaignOutreachAttempt,
} from "@/lib/campaign-outreach-send-session";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { listBrandCampaignSummaries, type BrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import {
  isLegacyOutreachOwner, listBrandOutreachCampaigns, loadCreatorPrivateCampaignAccess,
  sendCampaignOutreachOffer, type OutreachCampaign, type OutreachCatalog,
} from "@/lib/supabase/campaign-outreach";
import { BrandCreatorDiscoveryOwnerFence } from "@/lib/brand-creator-discovery-owner-fence";
import { emailAuthSignInHref } from "@/lib/supabase/email-auth-routing.mjs";
import {
  loadCampaignSnapshot, type CampaignSnapshot, type CampaignType,
} from "@/lib/supabase/campaigns";
import styles from "./brand-creator-discovery.module.css";

type DiscoveryResult = {
  creators: DiscoverableCreator[];
  nextCursor: CreatorDiscoveryCursor | null;
  portraits: Record<string, string>;
};

type CreatorFitScore = {
  total: number | null;
  missingInputs: string[];
  campaignTypeAvailable: boolean;
  campaignTypeMatches: boolean;
  matchedNiches: string[];
  nicheCount: number;
  nichePoints: number;
  experienceAvailable: boolean;
  matchedExperienceTerms: string[];
  experienceTermCount: number;
  experiencePoints: number;
};

type DiscoveryServices = {
  getOwner: () => Promise<string | null>;
  subscribeOwner: (listener: (ownerId: string | null) => void) => () => void;
  list: (before: CreatorDiscoveryCursor | null, search: string,
    kind: CampaignType | null) => Promise<DiscoveryResult>;
  portrait?: (creator: DiscoverableCreator) => Promise<string | null>;
  listCampaigns: () => Promise<BrandCampaignSummary[]>;
  listOutreachCampaigns: () => Promise<OutreachCatalog | null>;
  loadPrivateCampaignAccess: (creatorProfileId: string) => Promise<boolean>;
  loadPublishedCampaign: (campaignId: string) => Promise<CampaignSnapshot | null>;
  sendOffer: (attempt: CampaignOutreachAttempt, legacy: boolean) => Promise<string>;
};

const experienceStopWords = new Set([
  "a", "about", "and", "are", "as", "at", "be", "been", "being", "by", "can", "content",
  "creator", "creating", "for", "from", "have", "has", "in", "into", "is", "it", "my", "of",
  "on", "or", "our", "social", "the", "their", "to", "with", "work", "year", "years",
]);

function normalizedWords(value: string): string {
  return value.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLocaleLowerCase("en-US")
    .replace(/[^\p{L}\p{N}]+/gu, " ").trim().replace(/\s+/g, " ");
}

function uniqueValues(values: string[]): string[] {
  const seen = new Set<string>();
  return values.filter((value) => {
    const key = normalizedWords(value);
    if (!key || seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function creatorBioSummary(value: string): string {
  const bio = value.trim();
  const firstSentence = /^([\s\S]+?[.!?])(?:\s|$)/u.exec(bio)?.[1];
  return firstSentence ?? bio;
}

function calculateCreatorFit(campaign: CampaignSnapshot, creator: DiscoverableCreator): CreatorFitScore {
  const campaignText = [campaign.version.brief,
    campaign.version.requirements, campaign.version.deliverables_summary,
    campaign.version.account_requirements]
    .filter((part): part is string => typeof part === "string" && !!part.trim())
    .join(" ");
  const normalizedCriteria = normalizedWords(campaignText);
  const paddedCriteria = ` ${normalizedCriteria} `;
  const criteriaTerms = new Set(normalizedCriteria.split(" ").filter(Boolean));
  const niches = uniqueValues(creator.creator_niches);
  const matchedNiches = niches.filter((niche) => {
    const phrase = normalizedWords(niche);
    return !!phrase && paddedCriteria.includes(` ${phrase} `);
  });
  const experienceTerms = new Set(normalizedWords(creator.creator_experience).split(" ")
    .filter((term) => [...term].length >= 4 && !experienceStopWords.has(term)));
  const matchedExperienceTerms = [...experienceTerms].filter((term) => criteriaTerms.has(term)).sort();
  const campaignTypeMatches = creator.creator_campaign_types.includes(campaign.campaign.kind);
  const nichePoints = niches.length === 0 ? 0 : Math.round(35 * matchedNiches.length / niches.length);
  const experiencePoints = experienceTerms.size === 0 ? 0
    : Math.round(15 * matchedExperienceTerms.length / experienceTerms.size);
  const campaignTextAvailable = !!normalizedCriteria;
  const experienceTermsAvailable = experienceTerms.size > 0;
  const missingInputs = [
    creator.creator_campaign_types.length > 0 ? null : "Creator campaign formats",
    campaignTextAvailable ? null : "published brief criteria",
    niches.length > 0 ? null : "Creator niches",
    experienceTermsAvailable ? null : "matchable Creator experience",
  ].filter((input): input is string => input !== null);
  return {
    total: missingInputs.length === 0
      ? (campaignTypeMatches ? 50 : 0) + nichePoints + experiencePoints
      : null,
    missingInputs,
    campaignTypeAvailable: creator.creator_campaign_types.length > 0,
    campaignTypeMatches,
    matchedNiches,
    nicheCount: niches.length,
    nichePoints,
    experienceAvailable: !!creator.creator_experience.trim(),
    matchedExperienceTerms,
    experienceTermCount: experienceTerms.size,
    experiencePoints,
  };
}

function hasFitTextCriteria(campaign: CampaignSnapshot): boolean {
  return [campaign.version.brief, campaign.version.requirements,
    campaign.version.deliverables_summary, campaign.version.account_requirements]
    .some((part) => typeof part === "string" && !!part.trim());
}

function fitAccessibleLabel(score: CreatorFitScore, textCriteriaAvailable = true): string {
  const type = !score.campaignTypeAvailable ? "no campaign formats saved, 0 of 50 points"
    : score.campaignTypeMatches ? "campaign type matches, 50 of 50 points"
      : "campaign type does not match, 0 of 50 points";
  const niche = !textCriteriaAvailable
    ? `${score.nicheCount === 0 ? "no saved niches; " : ""}campaign has no text criteria, 0 of 35 points`
    : score.nicheCount === 0 ? "no saved niches, 0 of 35 points"
      : `${score.matchedNiches.length} of ${score.nicheCount} saved niches match, ${score.nichePoints} of 35 points`;
  const experience = !textCriteriaAvailable
    ? `${score.experienceAvailable ? "" : "no experience saved; "}campaign has no text criteria, 0 of 15 points`
    : !score.experienceAvailable ? "no experience saved, 0 of 15 points"
    : score.experienceTermCount === 0 ? "no matchable experience terms, 0 of 15 points"
      : `${score.matchedExperienceTerms.length} of ${score.experienceTermCount} experience terms match, ${score.experiencePoints} of 15 points`;
  const estimate = score.total === null
    ? `Fit estimate unavailable. Missing ${score.missingInputs.join(", ")}.`
    : `Estimated Creator fit from saved profile fields and the published campaign: ${score.total} of 100 points.`;
  return `${estimate} This is a profile-to-campaign estimate, not a verified performance measure. ${type}. ${niche}. ${experience}.`;
}

function CreatorFitChart({ score, className, label, decorative = false, textCriteriaAvailable = true }: {
  score: CreatorFitScore;
  className: string;
  label: string;
  decorative?: boolean;
  textCriteriaAvailable?: boolean;
}) {
  const weights = [
    { key: "type", label: "Campaign type", weight: 50, color: "var(--creator-fit-type)",
      points: score.campaignTypeMatches ? 50 : 0, available: score.campaignTypeAvailable,
      status: !score.campaignTypeAvailable ? "No campaign formats saved on profile"
        : score.campaignTypeMatches ? "Format matches this campaign" : "Saved formats do not include this type" },
    { key: "niche", label: "Niche overlap", weight: 35, color: "var(--creator-fit-niche)", points: score.nichePoints,
      available: score.nicheCount > 0,
      status: !textCriteriaAvailable ? score.nicheCount === 0
        ? "No niches saved; campaign has no text criteria" : "Campaign has no text criteria"
        : score.nicheCount === 0 ? "No niches saved on profile"
        : score.matchedNiches.length === 0 ? "No saved niches match the brief text"
          : `${score.matchedNiches.length} of ${score.nicheCount} saved niches match the brief text` },
    { key: "experience", label: "Relevant experience", weight: 15,
      color: "var(--creator-fit-experience)", points: score.experiencePoints,
      available: score.experienceAvailable,
      status: !textCriteriaAvailable ? score.experienceAvailable
        ? "Campaign has no text criteria" : "No experience saved; campaign has no text criteria"
        : !score.experienceAvailable ? "No experience saved on profile"
        : score.experienceTermCount === 0 ? "Saved experience has no searchable terms"
          : score.matchedExperienceTerms.length === 0 ? "No experience terms match the brief text"
            : `${score.matchedExperienceTerms.length} of ${score.experienceTermCount} experience terms match the brief text` },
  ] as const;
  const segments = weights.map((segment) => ({
    ...segment,
    completion: Math.max(0, Math.min(1, segment.points / segment.weight)),
  }));
  const gapDegrees = 1.4;
  let startAngle = 0;
  const gradientStops = [`var(--creator-surface) 0deg ${gapDegrees / 2}deg`];
  segments.forEach((segment, index) => {
    const endAngle = index === segments.length - 1
      ? 360 : startAngle + segment.weight * 3.6;
    const segmentStart = startAngle + gapDegrees / 2;
    const segmentEnd = endAngle - gapDegrees / 2;
    const progressEnd = startAngle + segment.points * 3.6;
    const fillEnd = Math.max(segmentStart, Math.min(progressEnd, segmentEnd));
    if (segment.points > 0) {
      gradientStops.push(`${segment.color} ${segmentStart}deg ${fillEnd}deg`);
    }
    if (progressEnd < segmentEnd) {
      gradientStops.push(`var(--creator-fit-track) ${Math.max(segmentStart, progressEnd)}deg ${segmentEnd}deg`);
    }
    gradientStops.push(index < segments.length - 1
      ? `var(--creator-surface) ${segmentEnd}deg ${endAngle + gapDegrees / 2}deg`
      : `var(--creator-surface) ${segmentEnd}deg 360deg`);
    startAngle = endAngle;
  });
  const ringBackground = `conic-gradient(from -90deg, ${gradientStops.join(", ")})`;

  return <div className={className} aria-hidden={decorative || undefined}>
    <div className="brand-creators__fit-ring" role={decorative ? undefined : "img"}
      aria-label={decorative ? undefined : label} aria-hidden={decorative || undefined}
      style={{ background: ringBackground }}>
      <span className="brand-creators__fit-ring-center" aria-hidden="true">
        <strong>{score.total ?? "—"}</strong><small>{score.total === null ? "incomplete" : "/100 pts"}</small>
      </span>
    </div>
    {!decorative && <ol className="brand-creators__fit-evidence" aria-label="Creator fit score breakdown">
      {segments.map((segment) => <li key={segment.key}
        className={`brand-creators__fit-evidence--${segment.key}${segment.available ? "" : " brand-creators__fit-evidence--missing"}`}>
        <div className="brand-creators__fit-evidence-heading">
          <strong>{segment.label}</strong>
          <span>{segment.points}<small> / {segment.weight} pts</small></span>
        </div>
        <span className="brand-creators__fit-evidence-track">
          <span style={{ width: `${segment.completion * 100}%` }} />
        </span>
        <span className="brand-creators__fit-evidence-status">{segment.status}</span>
      </li>)}
    </ol>}
  </div>;
}

const categories: { key: CampaignType | null; label: string }[] = [
  { key: null, label: "All" },
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

function campaignTypeLabel(kind: CampaignType): string {
  return categories.find((category) => category.key === kind)?.label ?? kind;
}

export function ConnectedBrandCreatorDiscovery({ appearance = "system", workspaceId, userId, brandName,
  campaignsReady = false, inboxReady = false, outreachReady = false,
  contractsReady = false, deskReady = false }: {
    workspaceId: string; userId: string;
  brandName: string;
  appearance?: "light" | "dark" | "system";
  campaignsReady?: boolean;
  inboxReady?: boolean;
  outreachReady?: boolean;
  contractsReady?: boolean;
  deskReady?: boolean;
}) {
  const services = useMemo<DiscoveryServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      getOwner: async () => {
        const { data, error } = await client.auth.getUser();
        return error ? null : data.user?.id ?? null;
      },
      subscribeOwner: (listener) => {
        const { data } = client.auth.onAuthStateChange((_event, session) => {
          listener(session?.user.id ?? null);
        });
        return () => data.subscription.unsubscribe();
      },
      list: async (before, search, kind) => {
        const page = await runWithOwnerAccess(client, userId, (owner) =>
          listDiscoverableCreators(owner, workspaceId, { before, search, campaignType: kind }));
        return { ...page, portraits: {} };
      },
      portrait: (creator) => signedCreatorPortraitUrl(client, creator),
      listCampaigns: async () => {
        const page = await runWithOwnerAccess(client, userId, (owner) =>
          listBrandCampaignSummaries(owner, workspaceId, null, 50));
        return page.campaigns.filter((campaign) => campaign.campaign_state === "published" && campaign.published_version !== null);
      },
      listOutreachCampaigns: () => runWithOwnerAccess(client, userId, (ownerClient) =>
        listBrandOutreachCampaigns(ownerClient, workspaceId, userId)),
      loadPrivateCampaignAccess: (creatorProfileId) => runWithOwnerAccess(client, userId, (owner) =>
        loadCreatorPrivateCampaignAccess(owner, workspaceId, creatorProfileId)),
      loadPublishedCampaign: async (campaignId) => {
        const snapshot = await loadCampaignSnapshot(client, campaignId, "published");
        if (!snapshot || snapshot.campaign.visibility !== "public"
            || snapshot.campaign.state !== "published"
            || snapshot.campaign.published_version === null
            || snapshot.campaign.published_version !== snapshot.version.version) return null;
        return snapshot;
      },
      sendOffer: (attempt, legacy) => runWithOwnerAccess(client, userId, async (ownerClient) => {
        if (legacy && !await isLegacyOutreachOwner(ownerClient, workspaceId, userId)) {
          throw Object.assign(new Error("campaign_outreach_unavailable"), { code: "42501" });
        }
        return sendCampaignOutreachOffer(ownerClient, { ...attempt, expectedActorId: userId });
      }),
    };
  }, [userId, workspaceId]);
  return <BrandCreatorDiscovery appearance={appearance} workspaceId={workspaceId} userId={userId} brandName={brandName}
    services={services} campaignsReady={campaignsReady} inboxReady={inboxReady}
    outreachReady={outreachReady} contractsReady={contractsReady} deskReady={deskReady} />;
}

export function BrandCreatorDiscovery({ appearance = "system", workspaceId, userId, brandName, services,
  campaignsReady = false, inboxReady = false, outreachReady = false,
  contractsReady = false, deskReady = false }: {
  workspaceId: string;
  userId: string;
  brandName: string;
  appearance?: "light" | "dark" | "system";
  services: DiscoveryServices;
  campaignsReady?: boolean;
  inboxReady?: boolean;
  outreachReady?: boolean;
  contractsReady?: boolean;
  deskReady?: boolean;
}) {
  const [draftSearch, setDraftSearch] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<CampaignType | null>(null);
  const [creators, setCreators] = useState<DiscoverableCreator[]>([]);
  const [portraits, setPortraits] = useState<Record<string, string>>({});
  const [cursor, setCursor] = useState<CreatorDiscoveryCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [resultCriteriaKey, setResultCriteriaKey] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);
  const [outreachCreator, setOutreachCreator] = useState<DiscoverableCreator | null>(null);
  const [outreachWorkspaceId, setOutreachWorkspaceId] = useState<string | null>(null);
  const [fitCampaigns, setFitCampaigns] = useState<BrandCampaignSummary[]>([]);
  const [selectedFitCampaignId, setSelectedFitCampaignId] = useState("");
  const [fitCampaign, setFitCampaign] = useState<CampaignSnapshot | null>(null);
  const [fitCampaignWorkspaceId, setFitCampaignWorkspaceId] = useState<string | null>(null);
  const [fitCampaignState, setFitCampaignState] = useState<"idle" | "loading" | "ready" | "error">("idle");
  const [fitCampaignsState, setFitCampaignsState] = useState<"idle" | "loading" | "ready" | "error">("idle");
  const [fitCampaignsWorkspaceId, setFitCampaignsWorkspaceId] = useState<string | null>(null);
  const [fitCreator, setFitCreator] = useState<DiscoverableCreator | null>(null);
  const [fitCreatorWorkspaceId, setFitCreatorWorkspaceId] = useState<string | null>(null);
  const [fitCampaignsRetry, setFitCampaignsRetry] = useState(0);
  const generation = useRef(0);
  const outreachReturnFocus = useRef<HTMLButtonElement | null>(null);
  const fitGeneration = useRef(0);
  const selectedFitCampaignRef = useRef("");
  const fitDialogRef = useRef<HTMLDialogElement>(null);
  const ownerFence = useRef(new BrandCreatorDiscoveryOwnerFence());
  const [sessionOwnerId, setSessionOwnerId] = useState<string | null>(null);
  const [ownerSessionReady, setOwnerSessionReady] = useState(false);
  const ownerMatches = ownerSessionReady
    && sessionOwnerId?.toLowerCase() === userId.toLowerCase();
  const currentCriteriaKey = JSON.stringify([userId, workspaceId, search, kind, retry]);
  const resultsAreCurrent = resultCriteriaKey === currentCriteriaKey;
  const resultState = !ownerSessionReady ? "loading" : !ownerMatches ? "owner_mismatch"
    : resultsAreCurrent ? state : "loading";
  const currentFitCampaigns = ownerMatches && fitCampaignsWorkspaceId === workspaceId ? fitCampaigns : [];
  const currentFitCampaignsState = ownerMatches && fitCampaignsWorkspaceId === workspaceId
    ? fitCampaignsState : "loading";
  const currentFitCampaign = ownerMatches && campaignsReady && fitCampaignWorkspaceId === workspaceId
    ? fitCampaign : null;
  const currentFitCampaignState = ownerMatches && fitCampaignWorkspaceId === workspaceId
    ? fitCampaignState : "idle";
  const currentFitCreator = ownerMatches && fitCreatorWorkspaceId === workspaceId ? fitCreator : null;
  const currentOutreachCreator = ownerMatches && outreachWorkspaceId === workspaceId ? outreachCreator : null;

  useEffect(() => {
    let active = true;
    let authEventGeneration = 0;
    const adoptOwner = (nextOwnerId: string | null) => {
      if (!active) return;
      const normalized = nextOwnerId?.trim().toLowerCase() || null;
      if (ownerFence.current.setOwner(normalized)) {
        generation.current += 1;
        fitGeneration.current += 1;
        selectedFitCampaignRef.current = "";
        setCreators([]); setPortraits({}); setCursor(null); setResultCriteriaKey(null);
        setState("loading");
        setDraftSearch(""); setSearch(""); setKind(null);
        setOutreachCreator(null); setOutreachWorkspaceId(null);
        setFitCampaigns([]); setFitCampaignsWorkspaceId(null); setFitCampaignsState("idle");
        setSelectedFitCampaignId(""); setFitCampaign(null); setFitCampaignWorkspaceId(null);
        setFitCampaignState("idle"); setFitCreator(null); setFitCreatorWorkspaceId(null);
      }
      setSessionOwnerId(normalized);
      setOwnerSessionReady(true);
    };
    const unsubscribe = services.subscribeOwner((nextOwnerId) => {
      authEventGeneration += 1;
      adoptOwner(nextOwnerId);
    });
    const bootstrapGeneration = authEventGeneration;
    void services.getOwner().then((nextOwnerId) => {
      if (authEventGeneration === bootstrapGeneration) adoptOwner(nextOwnerId);
    }, () => {
      if (authEventGeneration === bootstrapGeneration) adoptOwner(null);
    });
    return () => {
      active = false;
      generation.current += 1;
      fitGeneration.current += 1;
      unsubscribe();
    };
  }, [services, userId]);

  const previousWorkspaceId = useRef(workspaceId);
  useEffect(() => {
    if (previousWorkspaceId.current === workspaceId) return;
    previousWorkspaceId.current = workspaceId;
    generation.current += 1;
    setCreators([]);
    setPortraits({});
    setCursor(null);
    setResultCriteriaKey(null);
    setState("loading");
    setOutreachCreator(null);
    setOutreachWorkspaceId(null);
    fitGeneration.current += 1;
    selectedFitCampaignRef.current = "";
    setSelectedFitCampaignId("");
    setFitCampaign(null);
    setFitCampaignWorkspaceId(null);
    setFitCampaignState("idle");
    setFitCreator(null);
    setFitCreatorWorkspaceId(null);
  }, [workspaceId]);

  useEffect(() => {
    if (!campaignsReady || !ownerMatches) {
      setFitCampaigns([]);
      setFitCampaignsWorkspaceId(null);
      setFitCampaignsState("idle");
      fitGeneration.current += 1;
      selectedFitCampaignRef.current = "";
      setSelectedFitCampaignId("");
      setFitCampaign(null);
      setFitCampaignWorkspaceId(null);
      setFitCampaignState("idle");
      setFitCreator(null);
      setFitCreatorWorkspaceId(null);
      return;
    }
    const ownerRead = ownerFence.current.begin(userId);
    if (!ownerRead) return;
    let active = true;
    const isCurrentOwner = () => active && ownerFence.current.isCurrent(ownerRead, userId);
    setFitCampaigns([]);
    setFitCampaignsWorkspaceId(null);
    setFitCampaignsState("loading");
    services.listCampaigns().then((loadedCampaigns) => {
      if (!isCurrentOwner()) return;
      const campaigns = loadedCampaigns.filter(({ visibility }) => visibility === "public");
      setFitCampaigns(campaigns);
      setFitCampaignsWorkspaceId(workspaceId);
      setFitCampaignsState("ready");
      if (selectedFitCampaignRef.current
          && !campaigns.some((campaign) => campaign.campaign_id === selectedFitCampaignRef.current)) {
        fitGeneration.current += 1;
        selectedFitCampaignRef.current = "";
        setSelectedFitCampaignId("");
        setFitCampaign(null);
        setFitCampaignState("idle");
      }
    }, () => {
      if (isCurrentOwner()) {
        setFitCampaigns([]);
        setFitCampaignsWorkspaceId(workspaceId);
        setFitCampaignsState("error");
      }
    });
    return () => { active = false; };
  }, [campaignsReady, ownerMatches, services, userId, workspaceId, fitCampaignsRetry]);

  useEffect(() => {
    if (currentFitCreator && fitDialogRef.current && !fitDialogRef.current.open) {
      fitDialogRef.current.showModal();
    }
  }, [currentFitCreator]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    setCreators([]);
    setPortraits({});
    setCursor(null);
    setState("loading");
    if (!ownerMatches) return () => { active = false; };
    const ownerRead = ownerFence.current.begin(userId);
    if (!ownerRead) return () => { active = false; };
    const isCurrentOwner = () => active && generation.current === current
      && ownerFence.current.isCurrent(ownerRead, userId);
    services.list(null, search, kind).then((page) => {
      if (!isCurrentOwner()) return;
      setCreators(page.creators);
      setPortraits(page.portraits);
      setCursor(page.nextCursor);
      setResultCriteriaKey(currentCriteriaKey);
      setState("ready");
      if (services.portrait) for (const creator of page.creators) {
        void services.portrait(creator).then((url) => {
          if (url && isCurrentOwner()) setPortraits((previous) => ({
            ...previous, [creator.creator_profile_id]: url,
          }));
        }).catch(() => {});
      }
    }, () => {
      if (isCurrentOwner()) {
        setResultCriteriaKey(currentCriteriaKey);
        setState("error");
      }
    });
    return () => { active = false; };
  }, [services, search, kind, retry, currentCriteriaKey, ownerMatches, userId]);

  async function loadMore() {
    if (!ownerMatches || !cursor || state === "more") return;
    const ownerRead = ownerFence.current.begin(userId);
    if (!ownerRead) return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list(cursor, search, kind);
      if (current !== generation.current || !ownerFence.current.isCurrent(ownerRead, userId)) return;
      setCreators((previous) => {
        const seen = new Set(previous.map((creator) => creator.creator_profile_id));
        return [...previous, ...page.creators.filter((creator) =>
          !seen.has(creator.creator_profile_id))];
      });
      setPortraits((previous) => ({ ...previous, ...page.portraits }));
      setCursor(page.nextCursor);
      setState("ready");
      if (services.portrait) for (const creator of page.creators) {
        void services.portrait(creator).then((url) => {
          if (url && current === generation.current && ownerFence.current.isCurrent(ownerRead, userId)) {
            setPortraits((previous) => ({ ...previous, [creator.creator_profile_id]: url }));
          }
        }).catch(() => {});
      }
    } catch {
      if (current === generation.current && ownerFence.current.isCurrent(ownerRead, userId)) setState("more_error");
    }
  }

  function submitSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const query = draftSearch.trim();
    invalidateDiscoveryResults();
    if (query === search) setRetry((value) => value + 1);
    else setSearch(query);
  }

  function invalidateDiscoveryResults() {
    generation.current += 1;
    setCreators([]);
    setPortraits({});
    setCursor(null);
    setResultCriteriaKey(null);
    setState("loading");
  }

  function clearDiscoveryFilters() {
    invalidateDiscoveryResults();
    setDraftSearch("");
    setSearch("");
    setKind(null);
  }

  function closeOutreach() {
    setOutreachCreator(null);
    setOutreachWorkspaceId(null);
    window.requestAnimationFrame(() => outreachReturnFocus.current?.focus());
  }

  async function selectFitCampaign(campaignId: string) {
    if (!ownerMatches) return;
    const ownerRead = ownerFence.current.begin(userId);
    if (!ownerRead) return;
    selectedFitCampaignRef.current = campaignId;
    setSelectedFitCampaignId(campaignId);
    setFitCampaign(null);
    setFitCampaignWorkspaceId(workspaceId);
    const current = ++fitGeneration.current;
    if (!campaignId) {
      setFitCampaignState("idle");
      return;
    }
    setFitCampaignState("loading");
    try {
      const snapshot = await services.loadPublishedCampaign(campaignId);
      if (current !== fitGeneration.current || !ownerFence.current.isCurrent(ownerRead, userId)) return;
      if (!snapshot) throw new Error("The published campaign is unavailable.");
      setFitCampaign(snapshot);
      setFitCampaignWorkspaceId(workspaceId);
      setFitCampaignState("ready");
    } catch {
      if (current === fitGeneration.current && ownerFence.current.isCurrent(ownerRead, userId)) setFitCampaignState("error");
    }
  }

  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-creators ${styles.theme}`}>
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-creators__main">
      <WorkspacePageHeading className="brand-creators__heading"
        title="Find creators" description="Browse published profiles."/>
      {currentOutreachCreator && outreachReady && <BrandOutreachComposer
        key={currentOutreachCreator.creator_profile_id}
        workspaceId={workspaceId} userId={userId} creator={currentOutreachCreator}
        services={services} inboxReady={inboxReady}
        onClose={closeOutreach} />}
      <div className="brand-creators__controls">
        <form className="brand-creators__search" role="search" onSubmit={submitSearch}>
          <label htmlFor="brand-creator-search">Search creators</label>
          <div>
            <svg aria-hidden="true" viewBox="0 0 20 20" fill="none">
              <circle cx="8.8" cy="8.8" r="5.7" stroke="currentColor" strokeWidth="1.6" />
              <path d="m13 13 4 4" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
            </svg>
            <input id="brand-creator-search" type="search" maxLength={80}
              value={draftSearch} onChange={(event) => setDraftSearch(event.target.value)}
              placeholder="Name, handle, or niche" />
            <button type="submit">Search</button>
          </div>
        </form>
        <div className="brand-creators__filters" role="group" aria-label="Filter by campaign format">
          {categories.map((category) => <button key={category.label} type="button"
            aria-pressed={kind === category.key}
            onClick={() => {
              if (kind === category.key) return;
              invalidateDiscoveryResults();
              setKind(category.key);
            }}>{category.label}</button>)}
        </div>
      </div>
      {campaignsReady && <div className="brand-creators__fit-control">
        <label htmlFor="brand-creator-fit-campaign">Compare with a brief</label>
        <select id="brand-creator-fit-campaign"
          value={fitCampaignsWorkspaceId === workspaceId ? selectedFitCampaignId : ""}
          disabled={!ownerMatches || currentFitCampaignsState === "loading" || currentFitCampaignsState === "error" || currentFitCampaigns.length === 0}
          onChange={(event) => void selectFitCampaign(event.target.value)}>
          <option value="">Choose a campaign</option>
          {currentFitCampaigns.map((campaign) => <option key={campaign.campaign_id} value={campaign.campaign_id}>
            {campaign.title?.trim() || campaignTypeLabel(campaign.campaign_type)}
          </option>)}
        </select>
        {currentFitCampaignsState === "loading" && <span role="status">Loading published campaigns…</span>}
        {currentFitCampaignsState === "ready" && currentFitCampaigns.length === 0
          && <span>No published campaigns are available to compare.</span>}
        {currentFitCampaignsState === "error" && <span role="alert">
          Published campaigns could not load. <button type="button"
            onClick={() => setFitCampaignsRetry((value) => value + 1)}>Retry</button>
        </span>}
        {currentFitCampaignState === "loading" && <span role="status">Loading campaign brief…</span>}
        {currentFitCampaignState === "error" && <span role="alert">
          Published campaign details could not load. <button type="button" onClick={() => {
            if (selectedFitCampaignId) void selectFitCampaign(selectedFitCampaignId);
          }}>Retry</button>
        </span>}
      </div>}
      <section className="brand-creators__results" aria-label="Creator profiles"
        aria-busy={resultState === "loading" || resultState === "more"}>
        {resultState === "owner_mismatch" && <div className="brand-creators__message" role="status">
          <p>Sign in with the Brand account that has access to this workspace to view Creator profiles.</p>
          <Link href={emailAuthSignInHref(`/brand/creators?workspace=${encodeURIComponent(workspaceId)}`, "/")}>
            Sign in
          </Link>
        </div>}
        {resultState === "loading" && <p className="brand-creators__message" role="status">
          Loading profiles…</p>}
        {resultState === "error" && <div className="brand-creators__message" role="alert">
          <p>Profiles could not load.</p>
          <button type="button" onClick={() => setRetry((value) => value + 1)}>
            Try again
          </button>
        </div>}
        {resultState !== "loading" && resultState !== "error" && resultState !== "owner_mismatch" && creators.length === 0 &&
          <div className="brand-creators__message" role="status">
            <p>{search && kind
              ? `No profiles match “${search}” in ${categories.find((category) => category.key === kind)?.label ?? "this format"}.`
              : search
                ? `No profiles match “${search}”.`
                : kind
                  ? `No profiles are available for ${categories.find((category) => category.key === kind)?.label ?? "this format"}.`
                  : "No Creator profiles are available to browse right now."}</p>
            {(search || kind) && <button type="button" onClick={clearDiscoveryFilters}>
              Clear search and filters
            </button>}
          </div>}
        {resultState !== "loading" && resultState !== "error" && resultState !== "owner_mismatch" && creators.length > 0 && <>
          <div className="brand-creators__result-summary" aria-live="polite">
            <p className="brand-creators__result-count">
              {creators.length} {creators.length === 1 ? "profile" : "profiles"} loaded
            </p>
            {(search || kind) && <div className="brand-creators__result-filters">
              <span className="visually-hidden">Active filters:</span>
              {search && <span>Search: “{search}”</span>}
              {kind && <span>Format: {categories.find((category) => category.key === kind)?.label}</span>}
              <button type="button" onClick={clearDiscoveryFilters}>Clear</button>
            </div>}
          </div>
          <ul className="brand-creators__list">{creators.map((creator) => {
            const score = currentFitCampaign ? calculateCreatorFit(currentFitCampaign, creator) : null;
            const textCriteriaAvailable = currentFitCampaign ? hasFitTextCriteria(currentFitCampaign) : true;
            const bioSummary = creator.creator_bio ? creatorBioSummary(creator.creator_bio) : "";
            return <li key={creator.creator_profile_id}
              className={score ? "brand-creators__profile--fit" : undefined}
              aria-labelledby={`creator-${creator.creator_profile_id}-name`}>
              <div className="brand-creators__avatar" aria-hidden="true">
                {portraits[creator.creator_profile_id]
                  ? <img src={portraits[creator.creator_profile_id]} alt="" />
                  : creator.creator_display_name.slice(0, 1).toUpperCase()}
              </div>
              <div className="brand-creators__identity">
                <h2 id={`creator-${creator.creator_profile_id}-name`}>{creator.creator_display_name}</h2>
                <span>@{creator.creator_handle}</span>
                {!!creator.creator_campaign_types.length && <div className="brand-creators__formats"
                  aria-label="Campaign formats">
                  {creator.creator_campaign_types.map((format) => <span key={format}>
                    {categories.find((category) => category.key === format)?.label ?? format}
                  </span>)}
                </div>}
                {!!creator.creator_niches.length && <p className="brand-creators__niches">
                  {creator.creator_niches.slice(0, 3).join(" · ")}</p>}
                {bioSummary
                  ? <p className="brand-creators__bio">{bioSummary}</p>
                  : creator.creator_experience
                    ? <p className="brand-creators__experience">{creator.creator_experience}</p>
                    : null}
              </div>
              {score && <button className="brand-creators__fit-score" type="button"
                aria-label={fitAccessibleLabel(score, textCriteriaAvailable)}
                aria-haspopup="dialog"
                onClick={() => {
                  setFitCreator(creator);
                  setFitCreatorWorkspaceId(workspaceId);
                }}>
                <CreatorFitChart score={score} className="brand-creators__fit-score-graphic"
                  label={fitAccessibleLabel(score, textCriteriaAvailable)} decorative
                  textCriteriaAvailable={textCriteriaAvailable} />
                <em>Estimate</em>
              </button>}
              <div className="brand-creators__actions">
                <Link href={`/profiles/${encodeURIComponent(creator.creator_handle)}`}>
                  View profile<span aria-hidden="true">→</span>
                  <span className="visually-hidden"> for {creator.creator_display_name}</span>
                </Link>
                {outreachReady && <button type="button" onClick={(event) => {
                  outreachReturnFocus.current = event.currentTarget;
                  setOutreachCreator(creator);
                  setOutreachWorkspaceId(workspaceId);
                }}>
                  Invite<span className="visually-hidden"> {creator.creator_display_name}</span>
                </button>}
              </div>
            </li>;
          })}</ul>
        </>}
        {resultState === "more_error" && <p className="brand-creators__more-error" role="alert">
          More profiles could not load.
        </p>}
        {cursor && resultState !== "loading" && resultState !== "error" &&
          <button className="brand-creators__more" type="button"
            disabled={resultState === "more"} onClick={() => void loadMore()}>
            {resultState === "more" ? "Loading…" : resultState === "more_error"
              ? "Try again" : "Load more profiles"}
          </button>}
      </section>
    </main>
    <DeskNavigation role="brand" current="Creators" workspaceId={workspaceId} identityName={brandName}
      ready={{ Desk: deskReady, Campaigns: campaignsReady, Creators: true,
        Contracts: contractsReady, Inbox: inboxReady }}/>
    {currentFitCreator && currentFitCampaign && (() => {
      const score = calculateCreatorFit(currentFitCampaign, currentFitCreator);
      const campaignTitle = currentFitCampaign.version.title?.trim()
        || currentFitCampaigns.find((campaign) => campaign.campaign_id === currentFitCampaign.campaign.id)?.title?.trim()
        || campaignTypeLabel(currentFitCampaign.campaign.kind);
      const hasTextCriteria = hasFitTextCriteria(currentFitCampaign);
      return <dialog ref={fitDialogRef} className="brand-creators__fit-dialog"
        aria-labelledby="brand-creator-fit-title" aria-describedby="brand-creator-fit-method"
        onClose={() => setFitCreator(null)}>
        <button type="button" className="brand-creators__fit-close" aria-label="Close creator fit details"
          onClick={() => fitDialogRef.current?.close()}>×</button>
        <div className="brand-creators__fit-dialog-heading">
          <div className="brand-creators__fit-total" aria-hidden="true">
            <strong>{score.total ?? "—"}</strong><span>{score.total === null ? "estimate unavailable" : "/ 100"}</span>
          </div>
          <div><p>Estimated profile-to-campaign fit</p>
            <h2 id="brand-creator-fit-title">{currentFitCreator.creator_display_name}</h2>
            <span>{campaignTitle}</span></div>
        </div>
        <CreatorFitChart score={score} className="brand-creators__fit-large"
          label={fitAccessibleLabel(score, hasTextCriteria)} textCriteriaAvailable={hasTextCriteria} />
        <p className="brand-creators__fit-method" id="brand-creator-fit-method">
          The estimate compares saved profile details with the published brief. Campaign type contributes up to 50 points, niche overlap 35, and relevant experience 15. The total is unavailable if required details are missing. This estimate does not measure performance.
        </p>
        {!hasTextCriteria && <p className="brand-creators__fit-limited">
          This brief has no text criteria. Only campaign type is scored, for a maximum of 50 points.
        </p>}
        {!!score.matchedNiches.length && <p className="brand-creators__fit-matches">
          <strong>Matched niches</strong>{score.matchedNiches.join(", ")}</p>}
        {!!score.matchedExperienceTerms.length && <p className="brand-creators__fit-matches">
          <strong>Matched experience terms</strong>{score.matchedExperienceTerms.join(", ")}</p>}
      </dialog>;
    })()}
  </div>;
}

function outreachError(cause: unknown, uncertain: boolean): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "55000") return "This campaign is no longer available for outreach.";
  if (cause && typeof cause === "object" && "message" in cause
      && cause.message === "creator_not_eligible_for_private_campaign") {
    return "This Creator can no longer receive invite-only campaigns.";
  }
  if (isCampaignOutreachAccessDenied(cause)) {
    return "This campaign is no longer available for outreach.";
  }
  if (code === "42501" || code === "28000") {
    return "The Brand workspace or Creator is no longer available.";
  }
  if (code === "22023") return "Write an initial message of 1–4000 characters.";
  if (code === "23505") return "This outreach conflicts with a previous request. Reload and check the conversation.";
  return uncertain
    ? "The result is uncertain. Retry this same outreach to confirm it."
    : "The outreach could not be sent.";
}

function BrandOutreachComposer({ workspaceId, userId, creator, services, inboxReady,
  onClose }: {
  workspaceId: string;
  userId: string;
  creator: DiscoverableCreator;
  services: DiscoveryServices;
  inboxReady: boolean;
  onClose: () => void;
}) {
  const productAnalytics = useProductAnalytics();
  const [campaigns, setCampaigns] = useState<OutreachCampaign[]>([]);
  const [campaignState, setCampaignState] = useState<"loading" | "ready" | "error" | "unavailable">("loading");
  const [eligibilityError, setEligibilityError] = useState(false);
  const [campaignRetry, setCampaignRetry] = useState(0);
  const [campaignId, setCampaignId] = useState("");
  const [message, setMessage] = useState("");
  const [messageLimitNotice, setMessageLimitNotice] = useState(false);
  const [pending, setPending] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [dealId, setDealId] = useState("");
  const headingRef = useRef<HTMLHeadingElement>(null);
  const catalogMode = useRef<"legacy" | "scoped" | null>(null);
  const canRetry = pending && catalogMode.current !== null && campaignState !== "unavailable";
  const campaign = campaigns.find((candidate) => candidate.campaign_id === campaignId);
  const storageKey = `cosign:campaign-outreach:${userId}:${workspaceId}:${creator.creator_profile_id}`;
  const canSubmit = canSubmitCampaignOutreach({
    busy,
    hasPendingAttempt: pending,
    campaignId,
    campaignVersion: campaign?.published_version ?? null,
    message,
  });
  const submitLabel = busy ? "Sending…" : pending ? "Retry same outreach"
    : !campaign?.published_version ? "Choose a campaign"
      : !message.trim() ? "Write a message" : "Send outreach";
  const session = useMemo(() => new CampaignOutreachSendSession(
    (attempt) => services.sendOffer(attempt, catalogMode.current === "legacy"),
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [services, storageKey]);

  useEffect(() => {
    let active = true;
    let inFlight = false;
    setCampaignState("loading");
    setEligibilityError(false);
    const refresh = async (initial = false) => {
      if (!active || inFlight) return;
      inFlight = true;
      try {
        const catalog = await services.listOutreachCampaigns();
        if (!active) return;
        if (!catalog) {
          catalogMode.current = null;
          setCampaigns([]);
          setCampaignState("unavailable");
          return;
        }
        const privateAccess = catalog.campaigns.some(({ visibility }) => visibility === "invite_only")
          ? await services.loadPrivateCampaignAccess(creator.creator_profile_id).catch(() => null)
          : false;
        if (!active) return;
        catalogMode.current = catalog.legacy ? "legacy" : "scoped";
        const eligible = catalog.campaigns.filter(({ visibility }) => visibility === "public" || privateAccess === true);
        setCampaigns(eligible);
        setEligibilityError(privateAccess === null);
        setCampaignId((current) => session.pendingAttempt?.campaignId
          ?? (eligible.some(({ campaign_id }) => campaign_id === current) ? current
            : initial && !current ? eligible[0]?.campaign_id ?? "" : ""));
        setCampaignState("ready");
      } catch {
        if (active) {
          setCampaigns([]);
          setCampaignState("error");
        }
      } finally {
        inFlight = false;
      }
    };
    void refresh(true);
    const onFocus = () => { void refresh(); };
    const stopPoll = startVisibleOnlineRefreshPoll(onFocus);
    window.addEventListener("focus", onFocus);
    return () => {
      active = false;
      stopPoll();
      window.removeEventListener("focus", onFocus);
    };
  }, [services, campaignRetry, creator.creator_profile_id, session]);

  useEffect(() => {
    const heading = headingRef.current;
    if (!heading) return;
    heading.closest("section")?.scrollIntoView({ behavior: "auto", block: "start" });
    heading.focus({ preventScroll: true });
  }, []);

  useEffect(() => {
    setPending(false);
    setMessage("");
    setMessageLimitNotice(false);
    setDealId("");
    setError("");
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (!saved) return;
      const attempt = JSON.parse(saved) as CampaignOutreachAttempt;
      if (attempt.workspaceId !== workspaceId || attempt.creatorProfileId !== creator.creator_profile_id) {
        throw new Error("Saved outreach does not match this Creator and workspace.");
      }
      session.restorePending(attempt);
      setCampaignId(attempt.campaignId);
      setMessage(attempt.message);
      setPending(true);
      setError("This invitation may already have sent. Retry the same request to check.");
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage is optional. */ }
    }
  }, [creator.creator_profile_id, session, storageKey, workspaceId]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const pendingAttempt = session.pendingAttempt;
    if (busy || (campaignState !== "ready" && !canRetry)) return;
    if (!pendingAttempt && (!campaign?.published_version || !campaignId)) {
      setError("Choose a published campaign before sending.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      let sentDeal: string;
      if (session.pendingAttempt) {
        sentDeal = await session.retryPending();
      } else {
        const selected = campaigns.find((item) => item.campaign_id === campaignId);
        if (!selected?.published_version) throw new Error("Select a published campaign.");
        sentDeal = await session.sendNew({
          workspaceId, campaignId, expectedVersion: selected.published_version,
          creatorProfileId: creator.creator_profile_id, message,
        });
      }
      productAnalytics?.track("brand_outreach_sent");
      setPending(false);
      setMessage("");
      setMessageLimitNotice(false);
      setDealId(sentDeal);
    } catch (cause) {
      const uncertain = session.pendingAttempt !== null;
      setPending(uncertain);
      setError(outreachError(cause, uncertain));
    } finally { setBusy(false); }
  }

  return <section className="brand-outreach" aria-labelledby="brand-outreach-title">
    <div className="brand-outreach__heading">
      <div><h2 id="brand-outreach-title" ref={headingRef} tabIndex={-1}>Reach out to {creator.creator_display_name}</h2>
        <p>Send a published brief with a private message.</p></div>
      <button type="button" onClick={onClose} aria-label="Close outreach">Close</button>
    </div>
    {campaignState === "loading" && <p role="status">Loading published campaigns…</p>}
    {campaignState === "unavailable" && <p role="status">A workspace owner can send outreach on this build.</p>}
    {campaignState === "error" && <div className="brand-outreach__campaign-error" role="alert">
      <p>Published campaigns could not load.</p>
      <button type="button" onClick={() => setCampaignRetry((value) => value + 1)}>
        Retry campaigns
      </button>
    </div>}
    {eligibilityError && <div className="brand-outreach__campaign-error" role="alert">
      <p>Couldn’t check access to invite-only campaigns.</p>
      <button type="button" onClick={() => setCampaignRetry((value) => value + 1)}>Check again</button>
    </div>}
    {campaignState === "ready" && !campaigns.length && !pending &&
      <p>No published campaigns are available for this Creator.</p>}
    {((campaignState === "ready" && campaigns.length > 0) || canRetry) && !dealId && <form onSubmit={submit}>
      <label htmlFor="outreach-campaign">Campaign</label>
      <select id="outreach-campaign" value={campaignId}
        disabled={pending || busy} onChange={(event) => setCampaignId(event.target.value)}>
        {!campaignId && <option value="">Choose a campaign</option>}
        {pending && session.pendingAttempt
          && !campaigns.some((item) => item.campaign_id === session.pendingAttempt?.campaignId)
          && <option value={session.pendingAttempt.campaignId}>Original campaign</option>}
        {campaigns.map((item) => <option key={item.campaign_id} value={item.campaign_id}>
          {item.title || campaignTypeLabel(item.campaign_type)}
          {item.visibility === "invite_only" ? " · Invite-only" : ""}
        </option>)}
      </select>
      <label htmlFor="outreach-message">Private message</label>
      <textarea id="outreach-message" value={message} required aria-describedby="outreach-message-count"
        disabled={pending || busy} onChange={(event) => {
          const value = event.target.value;
          if (Array.from(value).length > 4000) {
            setMessageLimitNotice(true);
            return;
          }
          setMessageLimitNotice(false);
          setMessage(value);
        }}
        placeholder="Introduce your invitation and what you'd like to discuss." />
      <div className="brand-outreach__actions">
        <span id="outreach-message-count">{Array.from(message).length}/4,000</span>
        <button type="submit" disabled={!canSubmit}>{submitLabel}</button>
      </div>
      {messageLimitNotice && <p role="status">That text wasn’t added. Messages can be up to 4,000 characters.</p>}
    </form>}
    {error && <p role="alert">{error}</p>}
    {dealId && <div role="status">
      <p>Invitation sent. Your message is in a private conversation.</p>
      {inboxReady && <Link href={`/brand/inbox/${dealId}?workspace=${encodeURIComponent(workspaceId)}`}>
        Open conversation
      </Link>}
    </div>}
  </section>;
}
