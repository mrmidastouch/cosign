export type CosignAccountRole = "creator" | "brand" | "staff" | "conflict" | "unassigned";
export type CosignWorkspaceSection = "creator" | "brand";

export function resolveAccountRole(
  hasCreatorAccount: boolean,
  hasBrandAccount: boolean,
  hasStaffAccount = false,
): CosignAccountRole {
  if ((hasCreatorAccount && hasBrandAccount) || (hasStaffAccount && (hasCreatorAccount || hasBrandAccount))) {
    return "conflict";
  }
  if (hasStaffAccount) return "staff";
  if (hasCreatorAccount) return "creator";
  if (hasBrandAccount) return "brand";
  return "unassigned";
}

export function accountRoleAllowsSection(
  accountRole: CosignAccountRole,
  section: CosignWorkspaceSection,
): boolean {
  return accountRole === section || accountRole === "staff";
}
