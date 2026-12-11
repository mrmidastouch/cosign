import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

const bucket = "private-support-attachments";
const contentType = "image/jpeg";
const maxBytes = 2 * 1024 * 1024;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

type Location = { attachment_id: string; bucket_id: string; object_name: string };
type Registered = Location & { content_type: string; uploaded_at: string };
export type SupportScreenshot = Registered & { byte_count: number };
export type ScreenshotAttempt = { requestId: string; bytes: number; digest: string };
type AttachmentDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      support_ticket_attachments_available: { Args: never; Returns: boolean };
      create_support_ticket_attachment_intent: {
        Args: { p_ticket_id: string; p_request_id: string; p_content_type: string;
          p_expected_bytes: number; p_consent: boolean };
        Returns: Location[];
      };
      register_support_ticket_attachment: {
        Args: { p_attachment_id: string; p_request_id: string }; Returns: Registered[];
      };
      list_support_ticket_attachments: {
        Args: { p_ticket_id: string }; Returns: SupportScreenshot[];
      };
    };
  };
};
type Client = SupabaseClient<Database>;

function attachments(client: Client) {
  return client as unknown as SupabaseClient<AttachmentDatabase>;
}

function validLocation(value: Location, ticketId: string) {
  const prefix = `${ticketId.toLowerCase()}/`;
  return value.bucket_id === bucket && uuid.test(value.attachment_id)
    && typeof value.object_name === "string" && value.object_name.startsWith(prefix)
    && value.object_name.endsWith(".jpg") && uuid.test(value.object_name.slice(prefix.length, -4));
}

export function isScreenshotAttempt(value: unknown): value is ScreenshotAttempt {
  if (!value || typeof value !== "object") return false;
  const attempt = value as Partial<ScreenshotAttempt>;
  return typeof attempt.requestId === "string" && uuid.test(attempt.requestId)
    && typeof attempt.bytes === "number" && Number.isInteger(attempt.bytes)
    && attempt.bytes > 0 && attempt.bytes <= maxBytes
    && typeof attempt.digest === "string" && /^[0-9a-f]{64}$/.test(attempt.digest);
}

export async function prepareSupportScreenshot(file: File) {
  if (!["image/png", "image/jpeg", "image/webp"].includes(file.type)
      || file.size < 1 || file.size > 10 * 1024 * 1024) {
    throw new Error("Choose a PNG, JPEG or WebP image up to 10 MB.");
  }
  const image = await createImageBitmap(file);
  const canvas = document.createElement("canvas");
  try {
    const scale = Math.min(1, 1600 / Math.max(image.width, image.height));
    canvas.width = Math.max(1, Math.round(image.width * scale));
    canvas.height = Math.max(1, Math.round(image.height * scale));
    const context = canvas.getContext("2d", { alpha: false });
    if (!context) throw new Error("Couldn’t prepare this screenshot.");
    context.fillStyle = "white";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    const jpeg = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, contentType, 0.84));
    if (!jpeg || jpeg.type !== contentType || jpeg.size < 1 || jpeg.size > maxBytes) {
      throw new Error("Choose a screenshot that fits within 2 MB after conversion.");
    }
    const data = await jpeg.arrayBuffer();
    const hash = await crypto.subtle.digest("SHA-256", data);
    const digest = Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, "0")).join("");
    return { data, digest };
  } finally {
    image.close();
    canvas.width = canvas.height = 0;
  }
}

export class SupportScreenshotError extends Error {
  constructor(readonly reason: "unavailable" | "expired" | "occupied" | "fileRequired" | "retry") {
    super(reason);
  }
}

function screenshotError(error: { message: string; code?: string }) {
  switch (error.message) {
    case "support_attachment_intent_expired":
      return new SupportScreenshotError("expired");
    case "support_attachment_slot_in_use":
      return new SupportScreenshotError("occupied");
    case "support_attachment_object_unavailable":
      return new SupportScreenshotError("fileRequired");
    default:
      return new SupportScreenshotError(error.code === "42501" ? "unavailable" : "retry");
  }
}

export async function supportScreenshotsAvailable(client: Client): Promise<boolean> {
  const result = await attachments(client).rpc("support_ticket_attachments_available");
  return !result.error && result.data === true;
}

export async function getSupportScreenshot(client: Client, ticketId: string): Promise<SupportScreenshot | null> {
  const { data, error } = await attachments(client).rpc("list_support_ticket_attachments", { p_ticket_id: ticketId });
  if (error) throw screenshotError(error);
  if (data.length === 0) return null;
  const [row] = data;
  if (data.length !== 1 || !validLocation(row, ticketId) || row.content_type !== contentType
      || !Number.isInteger(row.byte_count) || row.byte_count < 1 || row.byte_count > maxBytes
      || !Number.isFinite(Date.parse(row.uploaded_at))) throw new SupportScreenshotError("retry");
  return row;
}

export async function openSupportScreenshot(client: Client, ticketId: string): Promise<Blob | null> {
  const row = await getSupportScreenshot(client, ticketId);
  if (!row) return null;
  const { data, error } = await client.storage.from(bucket).download(row.object_name, {}, { cache: "no-store" });
  if (error) throw new SupportScreenshotError("retry");
  const prefix = new Uint8Array(await data.slice(0, 3).arrayBuffer());
  if (data.size !== row.byte_count || prefix[0] !== 255 || prefix[1] !== 216 || prefix[2] !== 255) {
    throw new SupportScreenshotError("retry");
  }
  return new Blob([data], { type: contentType });
}

export async function saveSupportScreenshot(client: Client, ticketId: string, attempt: ScreenshotAttempt,
  file?: Awaited<ReturnType<typeof prepareSupportScreenshot>>,
): Promise<SupportScreenshot> {
  const { data, error } = await attachments(client).rpc("create_support_ticket_attachment_intent", {
    p_ticket_id: ticketId, p_request_id: attempt.requestId, p_content_type: contentType,
    p_expected_bytes: attempt.bytes, p_consent: true,
  });
  if (error) throw screenshotError(error);
  const [intent] = data;
  if (data.length !== 1 || !validLocation(intent, ticketId)
      || intent.object_name !== `${ticketId.toLowerCase()}/${attempt.requestId}.jpg`) {
    throw new SupportScreenshotError("retry");
  }
  if (file) {
    if (file.data.byteLength !== attempt.bytes || file.digest !== attempt.digest) {
      throw new SupportScreenshotError("fileRequired");
    }
    // Registration verifies this exact immutable object if the upload response is lost.
    await client.storage.from(bucket).upload(intent.object_name, file.data, { contentType, cacheControl: "0", upsert: false })
      .catch(() => null);
  }
  const registered = await attachments(client).rpc("register_support_ticket_attachment", {
    p_attachment_id: intent.attachment_id, p_request_id: attempt.requestId,
  });
  if (registered.error) throw screenshotError(registered.error);
  const [row] = registered.data;
  if (registered.data.length !== 1 || row.attachment_id !== intent.attachment_id
      || row.object_name !== intent.object_name || row.bucket_id !== bucket || row.content_type !== contentType
      || !Number.isFinite(Date.parse(row.uploaded_at))) throw new SupportScreenshotError("retry");
  return { ...row, byte_count: attempt.bytes };
}
