import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

// This one RPC belongs to local migration sixteen. Keep the hosted generated
// Database type unchanged until that migration is approved and applied.
type ShopMediaDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "register_shop_campaign_media"> & {
      register_shop_campaign_media: {
        Args: { p_campaign_id: string; p_object_name: string; p_request_id: string };
        Returns: string;
      };
    };
  };
};

export type ShopMediaUploadPlan = {
  campaignId: string;
  objectName: string;
  contentType: "image/jpeg" | "image/png" | "image/webp";
  requestId: string;
};

const BUCKET = "campaign-shop-media";
const MAX_BYTES = 5 * 1024 * 1024;
const UUID_PATTERN = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const EXTENSION_BY_TYPE = {
  "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp",
} as const;

function assertPlanFile(plan: ShopMediaUploadPlan, file: File): void {
  if (file.size < 1 || file.size > MAX_BYTES || file.type !== plan.contentType) {
    throw new Error("The selected image changed. Create a new upload plan.");
  }
}

// Keep this exact plan across retries. Creating a fresh object after an
// unknown upload result can strand the first one in private Storage.
export function createShopMediaUploadPlan(
  campaignId: string,
  file: File,
): ShopMediaUploadPlan {
  if (!UUID_PATTERN.test(campaignId)) throw new Error("Campaign ID is invalid.");
  if (file.size < 1 || file.size > MAX_BYTES) {
    throw new Error("Choose an image smaller than 5 MB.");
  }
  if (!(file.type in EXTENSION_BY_TYPE)) {
    throw new Error("Choose a JPEG, PNG, or WebP image.");
  }
  const contentType = file.type as ShopMediaUploadPlan["contentType"];
  const canonicalId = campaignId.toLowerCase();
  return {
    campaignId: canonicalId,
    objectName: canonicalId + "/" + crypto.randomUUID() + "." + EXTENSION_BY_TYPE[contentType],
    contentType,
    requestId: crypto.randomUUID(),
  };
}

export async function uploadShopMedia(
  client: SupabaseClient<Database>,
  plan: ShopMediaUploadPlan,
  file: File,
): Promise<void> {
  assertPlanFile(plan, file);
  const { data, error } = await client.storage.from(BUCKET)
    .upload(plan.objectName, file, { contentType: plan.contentType, upsert: false });
  if (error) throw error;
  if (data?.path !== plan.objectName) {
    throw new Error("Storage returned an unexpected Shop image path.");
  }
}

export async function registerShopMedia(
  client: SupabaseClient<Database>,
  plan: ShopMediaUploadPlan,
): Promise<string> {
  const pendingClient = client as unknown as SupabaseClient<ShopMediaDatabase>;
  const { data, error } = await pendingClient.rpc("register_shop_campaign_media", {
    p_campaign_id: plan.campaignId,
    p_object_name: plan.objectName,
    p_request_id: plan.requestId,
  });
  if (error) throw error;
  const expected = BUCKET + "/" + plan.objectName;
  if (data !== expected) {
    throw new Error("Shop image registration returned an unexpected path.");
  }
  return data;
}

export async function uploadAndRegisterShopMedia(
  client: SupabaseClient<Database>,
  plan: ShopMediaUploadPlan,
  file: File,
): Promise<string> {
  assertPlanFile(plan, file);
  try {
    await uploadShopMedia(client, plan, file);
  } catch (uploadError) {
    // Storage may have committed before its response was lost. Registration
    // checks authoritative object ownership before deciding whether it exists.
    try { return await registerShopMedia(client, plan); }
    catch { throw uploadError; }
  }
  return registerShopMedia(client, plan);
}

export async function createShopMediaPreviewUrl(
  client: SupabaseClient<Database>,
  campaignId: string,
  storagePath: string,
): Promise<string> {
  const canonicalId = campaignId.toLowerCase();
  const prefix = BUCKET + "/" + canonicalId + "/";
  const filename = storagePath.slice(prefix.length);
  if (!UUID_PATTERN.test(canonicalId) || !storagePath.startsWith(prefix)
      || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/i.test(filename)) {
    throw new Error("Invalid Shop image path.");
  }
  const { data, error } = await client.storage.from(BUCKET)
    .createSignedUrl(canonicalId + "/" + filename, 300);
  if (error) throw error;
  return data.signedUrl;
}
