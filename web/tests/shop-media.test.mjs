import assert from "node:assert/strict";
import test from "node:test";
import {
  createShopMediaUploadPlan,
  uploadAndRegisterShopMedia,
  createShopMediaPreviewUrl,
} from "../src/lib/supabase/shop-media.ts";
import {
  createProfileMediaUploadPlan,
  uploadAndRegisterProfileMedia,
} from "../src/lib/supabase/profile-media.ts";

const campaignId = "11111111-1111-1111-1111-111111111111";
const image = new File([new Uint8Array([137, 80, 78, 71])], "product.png", {
  type: "image/png",
});

function mockClient({ upload, register, sign } = {}) {
  return {
    storage: { from(bucket) {
      assert.equal(bucket, "campaign-shop-media");
      return {
        upload: upload ?? (async (path) => ({ data: { path }, error: null })),
        createSignedUrl: sign ?? (async () => ({
          data: { signedUrl: "https://example.test/signed" }, error: null,
        })),
      };
    } },
    rpc: register ?? (async (_, args) => ({
      data: "campaign-shop-media/" + args.p_object_name, error: null,
    })),
  };
}

test("upload plan binds a valid campaign, image type, and reusable IDs", () => {
  const plan = createShopMediaUploadPlan(campaignId.toUpperCase(), image);
  assert.equal(plan.campaignId, campaignId);
  assert.match(plan.objectName, new RegExp(`^${campaignId}/[0-9a-f-]{36}\\.png$`));
  assert.match(plan.requestId, /^[0-9a-f-]{36}$/);
  assert.throws(() => createShopMediaUploadPlan("../another-campaign", image), /Campaign ID/);
  assert.throws(() => createShopMediaUploadPlan(campaignId,
    new File(["x"], "product.svg", { type: "image/svg+xml" })), /JPEG, PNG, or WebP/);
  assert.throws(() => createShopMediaUploadPlan(campaignId,
    new File([new Uint8Array(5 * 1024 * 1024 + 1)], "large.png", { type: "image/png" })), /smaller than 5 MB/);
});

test("upload commits one object and returns only the server-confirmed path", async () => {
  const plan = createShopMediaUploadPlan(campaignId, image);
  let registered;
  const client = mockClient({ register: async (name, args) => {
    registered = { name, args };
    return { data: "campaign-shop-media/" + plan.objectName, error: null };
  } });
  assert.equal(await uploadAndRegisterShopMedia(client, plan, image),
    "campaign-shop-media/" + plan.objectName);
  assert.deepEqual(registered, { name: "register_shop_campaign_media", args: {
    p_campaign_id: campaignId,
    p_object_name: plan.objectName,
    p_request_id: plan.requestId,
  } });
});

test("uncertain upload retries registration with the same object and request", async () => {
  const plan = createShopMediaUploadPlan(campaignId, image);
  const uploadError = new Error("response lost");
  let registrationCalls = 0;
  const client = mockClient({
    upload: async () => { throw uploadError; },
    register: async (_, args) => {
      registrationCalls++;
      assert.equal(args.p_object_name, plan.objectName);
      assert.equal(args.p_request_id, plan.requestId);
      return { data: "campaign-shop-media/" + plan.objectName, error: null };
    },
  });
  assert.equal(await uploadAndRegisterShopMedia(client, plan, image),
    "campaign-shop-media/" + plan.objectName);
  assert.equal(registrationCalls, 1);
  await assert.rejects(uploadAndRegisterShopMedia(mockClient({
    upload: async () => { throw uploadError; },
    register: async () => ({ data: null, error: new Error("not stored") }),
  }), plan, image), (error) => error === uploadError);

  let registrationCallsForChangedFile = 0;
  await assert.rejects(uploadAndRegisterShopMedia(mockClient({
    register: async () => { registrationCallsForChangedFile++; return { data: null, error: null }; },
  }), plan, new File(["different"], "changed.jpg", { type: "image/jpeg" })),
  /selected image changed/);
  assert.equal(registrationCallsForChangedFile, 0);
});

test("preview and registration reject paths outside the selected campaign", async () => {
  const plan = createShopMediaUploadPlan(campaignId, image);
  await assert.rejects(uploadAndRegisterShopMedia(mockClient({
    register: async () => ({ data: "campaign-shop-media/other/object.png", error: null }),
  }), plan, image), /unexpected path/);
  await assert.rejects(createShopMediaPreviewUrl(
    mockClient(), campaignId, "campaign-shop-media/another/object.png",
  ), /Invalid Shop image path/);
  assert.equal(await createShopMediaPreviewUrl(
    mockClient(), campaignId, "campaign-shop-media/" + plan.objectName,
  ), "https://example.test/signed");
});

test("changed profile image is rejected before retry reconciliation", async () => {
  const plan = createProfileMediaUploadPlan(campaignId, "creator", image);
  let registerCalls = 0;
  const client = { rpc: async () => {
    registerCalls++;
    return { data: null, error: null };
  } };
  await assert.rejects(uploadAndRegisterProfileMedia(client, plan,
    new File(["different"], "changed.jpg", { type: "image/jpeg" })),
  /selected image changed/);
  assert.equal(registerCalls, 0);
});
