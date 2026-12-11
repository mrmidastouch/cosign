import { createHash } from "node:crypto";

// The native app handles this Universal Link. If the browser opens it instead,
// never redeem or display the provider's code; remove it from the visible URL.
const clearCallback = 'history.replaceState(null,"",location.pathname);';
const scriptHash = createHash("sha256").update(clearCallback).digest("base64");
const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer"><meta name="robots" content="noindex,nofollow">
<title>Return to Cosign</title>
<style>body{margin:0;background:#141d18;color:#f1f5ed;font:16px/1.6 system-ui,sans-serif}main{max-width:34rem;margin:12vh auto;padding:0 1.5rem}h1{font-size:2rem;line-height:1.15;letter-spacing:-.03em}p{color:#c4d1c6}a{display:inline-block;margin-top:1rem;color:#c9ed91;text-underline-offset:.2em}</style>
<script>${clearCallback}</script></head><body><main><h1>Return to Cosign</h1>
<p>This connection could not be completed in your browser. Return to the Cosign app and try connecting TikTok again.</p>
<a href="/support">Get support</a></main></body></html>`;

export const dynamic = "force-dynamic";

export function GET() {
  return new Response(html, { headers: {
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Robots-Tag": "noindex, nofollow",
    "Content-Security-Policy": `default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-${scriptHash}'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
  } });
}
