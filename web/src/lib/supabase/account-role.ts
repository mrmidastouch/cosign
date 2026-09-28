export type CosignAccountRole = "creator" | "brand" | "conflict" | "unassigned";
export type CosignWorkspaceSection = "creator" | "brand";

export function resolveAccountRole(hasCreatorAccount: boolean, hasBrandAccount: boolean): CosignAccountRole {
  if (hasCreatorAccount && hasBrandAccount) return "conflict";
  if (hasCreatorAccount) return "creator";
  if (hasBrandAccount) return "brand";
  return "unassigned";
}

export function accountRoleAllowsSection(
  accountRole: CosignAccountRole,
  section: CosignWorkspaceSection,
): boolean {
  return accountRole === section;
}
