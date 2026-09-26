import Link from "next/link";
import { redirect } from "next/navigation";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createPublicMetadata } from "@/lib/public-seo";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const metadata = createPublicMetadata(
  "Support | Cosign",
  "Current help and support availability for Cosign's pre-launch preview.",
  "/support",
);
export const dynamic = "force-dynamic";

export default async function SupportLandingPage() {
  if (!supportTicketsPreviewReady()) {
    return <main className="support-center support-center--system" aria-labelledby="support-landing-title">
      <p className="eyebrow">Help and support</p>
      <h1 id="support-landing-title">Support is not connected yet</h1>
      <p className="support-center__intro">
        In-app support is still being prepared for Cosign’s pre-launch preview. There is no staffed email or phone channel available here, so we can’t promise a reply time.
      </p>
      <Link className="support-secondary" href="/">Back to Cosign</Link>
    </main>;
  }

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user) redirect("/app/support");
  return <main className="support-center support-center--system" aria-labelledby="support-landing-title">
    <p className="eyebrow">Help and support</p>
    <h1 id="support-landing-title">Contact Cosign Support</h1>
    <p className="support-center__intro">
      Sign in to send a private message and see replies in your account.
    </p>
    <Link className="support-primary" href="/auth?next=%2Fapp%2Fsupport">Sign in to contact support</Link>
  </main>;
}
