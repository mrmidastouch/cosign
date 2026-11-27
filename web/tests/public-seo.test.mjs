import assert from "node:assert/strict";
import test from "node:test";
import {
  createPublicSitemap,
  createPublicMetadata,
  createRobotsMetadata,
  getPublicMetadataBase,
  PRIVATE_CRAWL_PATHS,
  PUBLIC_SITE_PATHS,
} from "../src/lib/public-seo.ts";

test("SEO metadata omits absolute URLs until a trusted site origin is configured", () => {
  const previousOrigin = process.env.COSIGN_SITE_ORIGIN;
  const previousEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  try {
    delete process.env.COSIGN_SITE_ORIGIN;
    assert.equal(getPublicMetadataBase(), undefined);
    assert.deepEqual(createPublicSitemap(), []);
    const metadata = createPublicMetadata("For creators | Cosign", "Creator campaigns.", "/creators");
    assert.equal(metadata.icons.icon, "/cosign-icon.png");
    assert.equal(metadata.icons.apple, "/cosign-icon.png");
    assert.equal(metadata.openGraph.title, "For creators | Cosign");
    assert.equal(metadata.openGraph.description, "Creator campaigns.");
    assert.equal(metadata.openGraph.url, undefined);
    assert.equal(metadata.openGraph.images, undefined);
    assert.equal(metadata.alternates, undefined);
    const robots = createRobotsMetadata();
    assert.deepEqual(robots.rules, {
      userAgent: "*", allow: "/", disallow: [...PRIVATE_CRAWL_PATHS],
    });
    assert.equal(robots.sitemap, undefined);
    assert.equal(robots.host, undefined);
  } finally {
    if (previousOrigin === undefined) delete process.env.COSIGN_SITE_ORIGIN;
    else process.env.COSIGN_SITE_ORIGIN = previousOrigin;
    if (previousEnvironment === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previousEnvironment;
  }
});

test("the configured site origin yields absolute public-only sitemap URLs", () => {
  const previousOrigin = process.env.COSIGN_SITE_ORIGIN;
  const previousEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  try {
    process.env.COSIGN_SITE_ORIGIN = "https://cosign.example/";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    assert.equal(getPublicMetadataBase()?.toString(), "https://cosign.example/");

    const sitemap = createPublicSitemap();
    assert.deepEqual(sitemap.map(({ url }) => url),
      PUBLIC_SITE_PATHS.map(({ path }) => new URL(path, "https://cosign.example").toString()));
    assert.ok(sitemap.every(({ url }) => url.startsWith("https://cosign.example/")));
    assert.ok(sitemap.some(({ url }) => new URL(url).pathname === "/campaigns"));
    assert.equal(sitemap.some(({ url }) => PRIVATE_CRAWL_PATHS.some((path) =>
      new URL(url).pathname.startsWith(path))), false);
    assert.equal(sitemap.some(({ url }) => new URL(url).pathname === "/contact"), false);

    const metadata = createPublicMetadata("For creators | Cosign", "Creator campaigns.", "/creators");
    assert.equal(metadata.metadataBase?.toString(), "https://cosign.example/");
    assert.equal(metadata.alternates.canonical.toString(), "https://cosign.example/creators");
    assert.equal(metadata.openGraph.title, "For creators | Cosign");
    assert.equal(metadata.openGraph.description, "Creator campaigns.");
    assert.equal(metadata.openGraph.url.toString(), "https://cosign.example/creators");
    assert.equal(metadata.openGraph.images[0].url.toString(), "https://cosign.example/cosign-icon.png");
    assert.equal(metadata.twitter.title, "For creators | Cosign");

    const robots = createRobotsMetadata();
    assert.equal(robots.host, "https://cosign.example");
    assert.equal(robots.sitemap, "https://cosign.example/sitemap.xml");
  } finally {
    if (previousOrigin === undefined) delete process.env.COSIGN_SITE_ORIGIN;
    else process.env.COSIGN_SITE_ORIGIN = previousOrigin;
    if (previousEnvironment === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previousEnvironment;
  }
});

test("a configured but invalid site origin fails closed", () => {
  const previousOrigin = process.env.COSIGN_SITE_ORIGIN;
  const previousEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  try {
    process.env.COSIGN_SITE_ORIGIN = "http://cosign.example";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    assert.throws(getPublicMetadataBase, /trusted HTTPS origin/);
  } finally {
    if (previousOrigin === undefined) delete process.env.COSIGN_SITE_ORIGIN;
    else process.env.COSIGN_SITE_ORIGIN = previousOrigin;
    if (previousEnvironment === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previousEnvironment;
  }
});

test("published profile metadata identifies the profile in canonical and sharing URLs", () => {
  const previousOrigin = process.env.COSIGN_SITE_ORIGIN;
  const previousEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  try {
    process.env.COSIGN_SITE_ORIGIN = "https://cosign.example";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    const metadata = createPublicMetadata("Creator QA | Cosign", "Creator portfolio.", "/profiles/creator_qa");
    assert.equal(metadata.alternates.canonical.href, "https://cosign.example/profiles/creator_qa");
    assert.equal(metadata.openGraph.url.href, metadata.alternates.canonical.href);
    assert.equal(metadata.openGraph.title, "Creator QA | Cosign");
    assert.equal(metadata.openGraph.description, "Creator portfolio.");
    assert.equal(metadata.twitter.title, "Creator QA | Cosign");
  } finally {
    if (previousOrigin === undefined) delete process.env.COSIGN_SITE_ORIGIN;
    else process.env.COSIGN_SITE_ORIGIN = previousOrigin;
    if (previousEnvironment === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previousEnvironment;
  }
});
