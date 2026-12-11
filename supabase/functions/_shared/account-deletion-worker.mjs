const STAGING_URL = "https://uezrfdruqotvwzlzglqi.supabase.co";

const STORAGE_BUCKETS = new Set([
  "public-profile-media",
  "brand-public-media",
  "campaign-shop-media",
  "private-support-attachments",
]);

const SUPPORT_ATTACHMENT_OBJECT = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.jpg$/i;

export function isPinnedStagingTarget(environment, rawURL) {
  if (environment !== "staging" || typeof rawURL !== "string" || !rawURL) return false;
  try {
    const parsed = new URL(rawURL);
    return parsed.origin === STAGING_URL && parsed.pathname === "/"
      && !parsed.username && !parsed.password && !parsed.search && !parsed.hash;
  } catch {
    return false;
  }
}

export function accountDeletionStorageObjectURL(bucket, objectName) {
  if (typeof bucket !== "string" || !STORAGE_BUCKETS.has(bucket)
      || typeof objectName !== "string" || !objectName || objectName.startsWith("/")) {
    throw new Error("invalid_storage_manifest");
  }

  const segments = objectName.split("/");
  // URL parsers normalize literal dot segments before the request is sent. A
  // manifest key containing one could otherwise target a different object in
  // the same allowlisted bucket. Fail closed for malformed or ambiguous keys.
  if (segments.some((segment) => !segment || segment === "." || segment === "..")) {
    throw new Error("invalid_storage_manifest");
  }
  if (bucket === "private-support-attachments" && !SUPPORT_ATTACHMENT_OBJECT.test(objectName)) {
    throw new Error("invalid_storage_manifest");
  }

  const encodedName = segments.map(encodeURIComponent).join("/");
  return `${STAGING_URL}/storage/v1/object/${encodeURIComponent(bucket)}/${encodedName}`;
}

export async function readBoundedRequestBody(request, maxBytes) {
  if (!Number.isInteger(maxBytes) || maxBytes < 0) throw new Error("invalid_body_limit");
  const declaredLength = request.headers.get("content-length");
  if (declaredLength !== null) {
    if (!/^\d+$/.test(declaredLength) || Number(declaredLength) > maxBytes) {
      throw new Error("invalid_request");
    }
  }

  const reader = request.body?.getReader();
  if (!reader) return "";

  const chunks = [];
  let byteLength = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    byteLength += value.byteLength;
    if (byteLength > maxBytes) {
      await reader.cancel().catch(() => {});
      throw new Error("invalid_request");
    }
    chunks.push(value);
  }

  const bytes = new Uint8Array(byteLength);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new Error("invalid_request");
  }
}
