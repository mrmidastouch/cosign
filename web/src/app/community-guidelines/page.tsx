import { PublicStatusPage } from "@/components/public-status-page";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Community guidelines | Cosign",
  "Pre-launch status of Cosign's community safety rules.",
  "/community-guidelines",
);

export default function CommunityGuidelinesPage() {
  return <PublicStatusPage title="Community guidelines" intro="Cosign’s community rules and enforcement process are still being prepared." sections={[
    {
      heading: "Safety and moderation",
      body: "The full rules for respectful conduct, harassment, spam, impersonation, fraudulent campaigns, and unsafe content have not been published. The review tools being developed do not mean a staffed moderation operation is available.",
    },
    {
      heading: "Reports and appeals",
      body: "A complete reporting, enforcement, and appeal process is not available in this preview. Do not assume a report is monitored or that action or a response will follow. The in-product Community preview remains closed by default.",
    },
    {
      heading: "Sharing in previews",
      body: "Avoid posting personal or confidential information in any test experience. Final community rules will be published after the safety process and moderation ownership are in place and reviewed.",
    },
  ]}/>;
}
