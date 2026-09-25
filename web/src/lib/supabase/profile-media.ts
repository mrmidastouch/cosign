import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type ProfileMediaKind = "creator" | "brand";
export type ProfileMediaUploadPlan = {
  profileId: string;
  bucketId: "public-profile-media" | "brand-public-media";
  objectName: string;
  contentType: "image/jpeg" | "image/png" | "image/webp";
  requestId: string;
};

const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
const EXTENSION_BY_TYPE = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
} as const;

// Keep this plan across a retry. A new object name after an unknown upload
// result can leave an orphan; the registration RPC reconciles the first one.
export function createProfileMediaUploadPlan(
  profileId: string,
  kind: ProfileMediaKind,
  file: File,
): ProfileMediaUploadPlan {
  if (file.size < 1 || file.size > MAX_IMAGE_BYTES) {
    throw new Error("Choose an image smaller than 5 MB.");
  }
  if (!(file.type in EXTENSION_BY_TYPE)) {
    throw new Error("Choose a JPEG, PNG, or WebP image.");
  }
  const contentType = file.type as ProfileMediaUploadPlan["contentType"];
  const bucketId = kind === "creator" ? "public-profile-media" : "brand-public-media";
  const objectName = profileId + "/" + crypto.randomUUID() + "." + EXTENSION_BY_TYPE[contentType];
  return { profileId, bucketId, objectName, contentType, requestId: crypto.randomUUID() };
}

export async function uploadProfileMedia(
  client: SupabaseClient<Database>,
  plan: ProfileMediaUploadPlan,
  file: File,
): Promise<void> {
  if (file.size < 1 || file.size > MAX_IMAGE_BYTES || file.type !== plan.contentType) {
    throw new Error("The selected image changed. Create a new upload plan.");
  }
  const { data, error } = await client.storage
    .from(plan.bucketId)
    .upload(plan.objectName, file, { contentType: plan.contentType, upsert: false });
  if (error) throw error;
  if (data?.path !== plan.objectName) {
    throw new Error("Storage returned an unexpected image path.");
  }
}

// The draft should store this full path only after the server confirms it.
export async function registerProfileMedia(
  client: SupabaseClient<Database>,
  plan: ProfileMediaUploadPlan,
): Promise<string> {
  const { data, error } = await client.rpc("register_profile_media", {
    p_profile_id: plan.profileId,
    p_bucket_id: plan.bucketId,
    p_object_name: plan.objectName,
    p_request_id: plan.requestId,
  });
  if (error) throw error;
  const expected = plan.bucketId + "/" + plan.objectName;
  if (data !== expected) throw new Error("Media registration returned an unexpected path.");
  return data;
}

export async function uploadAndRegisterProfileMedia(
  client: SupabaseClient<Database>,
  plan: ProfileMediaUploadPlan,
  file: File,
): Promise<string> {
  if (file.size < 1 || file.size > MAX_IMAGE_BYTES || file.type !== plan.contentType) {
    throw new Error("The selected image changed. Create a new upload plan.");
  }
  try {
    await uploadProfileMedia(client, plan, file);
  } catch (uploadError) {
    // The upload may have committed before its response was lost. An exact
    // registration retry distinguishes that from a file that never arrived.
    try {
      return await registerProfileMedia(client, plan);
    } catch {
      throw uploadError;
    }
  }
  return registerProfileMedia(client, plan);
}

export async function createProfileMediaPreviewUrl(
  client: SupabaseClient<Database>,
  storagePath: string,
): Promise<string> {
  const [bucketId, ...nameParts] = storagePath.split("/");
  if (!["public-profile-media", "brand-public-media"].includes(bucketId)
      || nameParts.length !== 2 || !nameParts.every(Boolean)) {
    throw new Error("Invalid profile image path.");
  }
  const { data, error } = await client.storage
    .from(bucketId)
    .createSignedUrl(nameParts.join("/"), 300);
  if (error) throw error;
  return data.signedUrl;
}
