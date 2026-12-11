import { ConnectedCreatorBoard } from "@/components/board/creator-board";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "../home.module.css";

export const dynamic = "force-dynamic";
export const metadata = createPublicMetadata(
  "Creator campaigns | Cosign",
  "Browse published creator campaign briefs and review terms before applying.",
  "/campaigns",
);

export default function PublicCampaignsPage() {
  return <div className={`public-marketing-shell ${styles.site}`}>
    <SiteHeader />
    <ConnectedCreatorBoard appearance="dark" browseOnly publicBrowse />
    <SiteFooter />
  </div>;
}
