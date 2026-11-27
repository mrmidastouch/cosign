import type { Metadata, MetadataRoute } from "next";
import { getOptionalSiteOrigin } from "./site-origin.mjs";

export const PUBLIC_SITE_PATHS = [
  { path: "/", priority: 1, changeFrequency: "monthly" },
  { path: "/campaigns", priority: 0.9, changeFrequency: "daily" },
  { path: "/creators", priority: 0.8, changeFrequency: "monthly" },
  { path: "/brands", priority: 0.8, changeFrequency: "monthly" },
  { path: "/how-it-works", priority: 0.8, changeFrequency: "monthly" },
  { path: "/support", priority: 0.5, changeFrequency: "yearly" },
  { path: "/privacy", priority: 0.3, changeFrequency: "yearly" },
  { path: "/terms", priority: 0.3, changeFrequency: "yearly" },
  { path: "/community-guidelines", priority: 0.3, changeFrequency: "yearly" },
  { path: "/account-deletion", priority: 0.3, changeFrequency: "yearly" },
] as const;

export const PRIVATE_CRAWL_PATHS = [
  "/app",
  "/app/",
  "/auth",
  "/auth/",
  "/board",
  "/board/",
  "/brand/",
  "/deals",
  "/deals/",
  "/notifications",
  "/notifications/",
  "/onboarding",
  "/onboarding/",
  "/settings",
  "/settings/",
  "/staff",
  "/staff/",
] as const;

export function createPublicSitemap(): MetadataRoute.Sitemap {
  const origin = getOptionalSiteOrigin();
  if (!origin) return [];

  return PUBLIC_SITE_PATHS.map(({ path, priority, changeFrequency }) => ({
    url: new URL(path, origin).toString(),
    priority,
    changeFrequency,
  }));
}

export function createRobotsMetadata(): MetadataRoute.Robots {
  const origin = getOptionalSiteOrigin();
  return {
    rules: {
      userAgent: "*",
      allow: "/",
      disallow: [...PRIVATE_CRAWL_PATHS],
    },
    ...(origin
      ? { host: origin, sitemap: new URL("/sitemap.xml", origin).toString() }
      : {}),
  };
}

export function getPublicMetadataBase(): URL | undefined {
  const origin = getOptionalSiteOrigin();
  return origin ? new URL(origin) : undefined;
}

export function createPublicMetadata(
  title: string,
  description: string,
  path: string,
): Metadata {
  const metadataBase = getPublicMetadataBase();
  const url = metadataBase ? new URL(path, metadataBase) : undefined;
  const image = metadataBase ? new URL("/cosign-icon.png", metadataBase) : undefined;

  return {
    title,
    description,
    icons: { icon: "/cosign-icon.png", apple: "/cosign-icon.png" },
    ...(metadataBase ? { metadataBase, alternates: { canonical: url } } : {}),
    openGraph: {
      type: "website",
      siteName: "Cosign",
      title,
      description,
      ...(url ? { url } : {}),
      ...(image ? { images: [{ url: image, width: 1024, height: 1024, alt: "Cosign" }] } : {}),
    },
    twitter: {
      card: "summary",
      title,
      description,
      ...(image ? { images: [image] } : {}),
    },
  };
}
