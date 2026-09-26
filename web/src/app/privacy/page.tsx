import { PublicStatusPage } from "@/components/public-status-page";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Privacy | Cosign",
  "Pre-launch status of Cosign's privacy notice.",
  "/privacy",
);

export default function PrivacyPage() {
  return <PublicStatusPage title="Privacy" intro="Cosign’s final Privacy Policy has not been published." sections={[
    {
      heading: "What is still being prepared",
      body: "The complete description of information collected, how it is used and shared, security practices, analytics and diagnostics, and the rights available by region is still under review. It must match the service that actually ships.",
    },
    {
      heading: "Retention and requests",
      body: "Cosign has not published a complete retention schedule or working account deletion and data export process. The account deletion route describes current availability. The Discord invite is a public community support entry, not a private channel for account or privacy requests. Do not share sensitive account, payment, or campaign information there.",
    },
    {
      heading: "Using the preview",
      body: "Do not treat this status notice as a complete description of data handling. If you have access to a test account, use test information and avoid uploading sensitive personal, financial, tax, or confidential business data until the final notice and operating processes are available.",
    },
  ]}/>;
}
