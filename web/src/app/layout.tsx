import { createPublicMetadata } from "@/lib/public-seo";
import "./globals.css";

const description = "Campaign briefs, creator partnerships, and delivery for TikTok Shop, UGC, and Meta Ads.";
export const metadata = createPublicMetadata(
  "Cosign | Creator and brand campaign work",
  description,
  "/",
);

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en" data-scroll-behavior="smooth">
      <body>{children}</body>
    </html>
  );
}
