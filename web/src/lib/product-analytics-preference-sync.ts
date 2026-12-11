export type ProductAnalyticsRole = "creator" | "brand";

export type ProductAnalyticsPreferenceChange = {
  type: "product_analytics_preference_changed";
  userId: string;
  role: ProductAnalyticsRole;
  enabled: boolean;
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function isProductAnalyticsPreferenceChange(
  value: unknown,
  userId: string,
  role: ProductAnalyticsRole,
): value is ProductAnalyticsPreferenceChange {
  if (!value || typeof value !== "object" || !uuidPattern.test(userId)) return false;
  const change = value as Partial<ProductAnalyticsPreferenceChange>;
  return change.type === "product_analytics_preference_changed"
    && typeof change.userId === "string"
    && uuidPattern.test(change.userId)
    && change.userId.toLowerCase() === userId.toLowerCase()
    && change.role === role
    && typeof change.enabled === "boolean";
}
