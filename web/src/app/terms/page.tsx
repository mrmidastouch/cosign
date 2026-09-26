import { PublicStatusPage } from "@/components/public-status-page";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Terms | Cosign",
  "Pre-launch status of Cosign's Terms of Service.",
  "/terms",
);

export default function TermsPage() {
  return <PublicStatusPage title="Terms of Service" intro="Cosign’s Terms of Service are not published or approved yet." sections={[
    {
      heading: "Before use",
      body: "Eligibility, creator and brand responsibilities, content rights, fees, payment obligations, disputes, refunds, termination, and governing provisions still require founder and legal review. This status notice does not establish those terms.",
    },
    {
      heading: "Campaign and deal previews",
      body: "A campaign or deal shown in a preview is not itself a signed contract. Cosign has not connected approved legal templates or a contract send-and-sign service. Do not rely on preview screens as a substitute for a separately reviewed agreement.",
    },
    {
      heading: "Changes before launch",
      body: "Final terms will be published only after the product, payment model, and supporting operational processes are reviewed together. Until then, this page is a status notice rather than a set of user obligations.",
    },
  ]}/>;
}
