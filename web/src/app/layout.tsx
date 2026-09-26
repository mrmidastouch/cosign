import { createPublicMetadata } from "@/lib/public-seo";
import "./globals.css";

const description = "A shared home for creator and brand work across TikTok Shop, UGC, and Meta Ads.";
export const metadata = createPublicMetadata(
  "Cosign | Creator and brand campaign work",
  description,
  "/",
);

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
