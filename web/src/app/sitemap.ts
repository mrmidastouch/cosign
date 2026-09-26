import type { MetadataRoute } from "next";
import { createPublicSitemap } from "@/lib/public-seo";

export default function sitemap(): MetadataRoute.Sitemap {
  return createPublicSitemap();
}
