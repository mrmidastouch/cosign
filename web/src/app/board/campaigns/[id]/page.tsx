import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { boardPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createAnonymousSupabaseClient } from "@/lib/supabase/public-profiles";
import { campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";
import { applicationsOpen } from "@/lib/campaign-intake";
import { CampaignApplication } from "@/components/board/campaign-application";
import { getApplicationReceipt, listCreatorConnections } from "@/lib/supabase/applications";
import {
  getPublicCampaignDetail, getPublicCampaignDetailMedia,
  type PublicCampaignDetail,
} from "@/lib/supabase/public-campaign-detail";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { params: Promise<{ id: string }> };

const kindLabels = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};

function safeExternalUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return ["https:", "http:"].includes(url.protocol) && url.hostname ? url.href : null;
  } catch {
    return null;
  }
}

function money(minor: number | null, currency: string | null): string | null {
  return formatMinorCurrency(minor, currency);
}

function DetailSection({ title, children }: { title: string; children: React.ReactNode }) {
  return <section className="campaign-detail__section">
    <h2>{title}</h2>{children}
  </section>;
}

function Terms({ detail }: { detail: PublicCampaignDetail }) {
  const flat = money(detail.flat_pay_minor, detail.currency_code);
  return <DetailSection title="Compensation & deliverables">
    <div className="campaign-detail__terms">
      {flat && <p><strong>{flat} flat</strong></p>}
      {detail.commission_terms && <p><strong>Commission</strong><span>{detail.commission_terms}</span></p>}
      {detail.product_terms && <p><strong>Product</strong><span>{detail.product_terms}</span></p>}
      {detail.reimbursement_terms && <p><strong>Reimbursement</strong><span>{detail.reimbursement_terms}</span></p>}
      {detail.deliverables_summary && <p><strong>Deliverables overview</strong><span>{detail.deliverables_summary}</span></p>}
      {detail.deliverable_items.length > 0 && <div>
        <strong>Deliverable checklist</strong>
        <ol>{detail.deliverable_items.map((item) => <li key={item.id}>
          <span>{item.title}</span>{item.instructions && <p>{item.instructions}</p>}
        </li>)}</ol>
      </div>}
      {!flat && !detail.commission_terms && !detail.product_terms && !detail.reimbursement_terms
        && <p>Compensation details are not available in this brief.</p>}
    </div>
  </DetailSection>;
}

export default async function CampaignDetailPage({ params }: PageProps) {
  if (!boardPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();

  const { id } = await params;
  const publicClient = createAnonymousSupabaseClient();
  const detail = await getPublicCampaignDetail(publicClient, id);
  if (!detail) notFound();
  const existingReceipt = await getApplicationReceipt(client, detail.campaign_id,
    detail.published_version);
  const connections = !existingReceipt && applicationsOpen(detail.application_intake,
    detail.applications_close_at)
    ? await listCreatorConnections(client, data.user.id) : [];
  const media = await getPublicCampaignDetailMedia(publicClient, detail);
  const productURL = safeExternalUrl(detail.shop?.shop_product_url ?? null);
  const videoURL = safeExternalUrl(detail.shop?.product_video_url ?? null);
  const applicationDeadline = futureApplicationDeadline(detail.applications_close_at);
  const examples = detail.examples.map((example) => ({
    ...example, url: safeExternalUrl(example.reference_url),
  })).filter((example) => example.url !== null);

  return <main className={`campaign-detail-backdrop campaign-detail-backdrop--${appearance}`}>
    <article className={`campaign-detail campaign-detail--${appearance}`} aria-labelledby="campaign-title">
      <header className="campaign-detail__header">
        <a href="/board" className="campaign-detail__close" aria-label="Close campaign detail">×</a>
        <div className="campaign-detail__brand-row">
          <a href={`/profiles/${encodeURIComponent(detail.brand_handle)}`} className="campaign-detail__brand">
            <span className="campaign-detail__avatar" aria-hidden="true">
              {media.brandAvatarUrl ? <img src={media.brandAvatarUrl} alt="" />
                : detail.brand_display_name.slice(0, 1).toUpperCase()}
            </span>
            {detail.brand_display_name}
          </a>
          <span className={`creator-board__type creator-board__type--${detail.campaign_type}`}>
            {kindLabels[detail.campaign_type]}
          </span>
        </div>
        <h1 id="campaign-title">{detail.title || "Campaign"}</h1>
        <p className="campaign-detail__status">
          {campaignIntakeLabel(detail.application_intake, detail.applications_close_at)}
          {applicationDeadline && <> · Closes {applicationDeadline.toLocaleDateString()}</>}
        </p>
      </header>

      {detail.campaign_type === "tiktok_shop" && <DetailSection title="The product">
        {detail.shop?.product_name && <p>{detail.shop.product_name}</p>}
        {media.shopImageUrls.length > 0 && <div className="campaign-detail__gallery">
          {media.shopImageUrls.map((url, index) => <img key={url} src={url}
            alt={`Product image ${index + 1}`} />)}
        </div>}
        {productURL && <a className="campaign-detail__external" href={productURL}
          target="_blank" rel="noopener noreferrer">View product <span className="visually-hidden">(opens in a new tab)</span></a>}
        {videoURL && <a className="campaign-detail__external" href={videoURL}
          target="_blank" rel="noopener noreferrer">View product video <span className="visually-hidden">(opens in a new tab)</span></a>}
      </DetailSection>}

      <Terms detail={detail} />
      {detail.brief && <DetailSection title="The brief"><p>{detail.brief}</p></DetailSection>}
      {detail.requirements && <DetailSection title="Requirements"><p>{detail.requirements}</p></DetailSection>}
      {detail.account_requirements && <DetailSection title="Accounts"><p>{detail.account_requirements}</p></DetailSection>}
      {detail.required_two_account_platforms.length > 0 && <DetailSection title="Required verified accounts">
        <p>Two distinct verified accounts on {detail.required_two_account_platforms.map((platform) => ({
          tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
          facebook: "Facebook", youtube: "YouTube",
        })[platform]).join(", ")}.</p>
      </DetailSection>}
      {detail.rights_summary && <DetailSection title="Rights & usage"><p>{detail.rights_summary}</p></DetailSection>}
      {detail.ugc && <DetailSection title="UGC details">
        {detail.ugc.posting_model && <p>Posting model: {detail.ugc.posting_model}</p>}
        {detail.ugc.required_platform && <p>Platform: {detail.ugc.required_platform}</p>}
        {detail.ugc.usage_terms && <p>{detail.ugc.usage_terms}</p>}
        {detail.ugc.revision_rounds !== null && <p>Revision rounds: {detail.ugc.revision_rounds}</p>}
      </DetailSection>}
      {detail.meta_ads && <DetailSection title="Meta Ads details">
        {detail.meta_ads.creative_scope && <p>{detail.meta_ads.creative_scope}</p>}
        {detail.meta_ads.usage_terms && <p>{detail.meta_ads.usage_terms}</p>}
        {money(detail.meta_ads.planned_ad_budget_minor, detail.meta_ads.ad_budget_currency_code)
          && <p>Planned ad budget: {money(detail.meta_ads.planned_ad_budget_minor,
            detail.meta_ads.ad_budget_currency_code)}</p>}
      </DetailSection>}
      {examples.length > 0 && <DetailSection title="Examples">
        <ul className="campaign-detail__examples">{examples.map((example) => <li key={example.position}>
          <a href={example.url!} target="_blank" rel="noopener noreferrer">
            Example {example.position} <span className="visually-hidden">(opens in a new tab)</span>
          </a>
          {example.note && <p>{example.note}</p>}
        </li>)}</ul>
      </DetailSection>}
      <CampaignApplication detail={detail} connections={connections}
        existingReceipt={existingReceipt} />
    </article>
  </main>;
}
