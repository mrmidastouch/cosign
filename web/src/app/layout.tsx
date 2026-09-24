import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Cosign",
  description: "A shared home for creator and brand work across TikTok Shop, UGC, and Meta Ads.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
