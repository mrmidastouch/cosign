export function profileEditorRetryPath(role: "creator" | "brand", workspaceId?: string): string {
  if (role === "creator") return "/app/creator/profile/edit";
  const base = "/app/brand/profile/edit";
  return workspaceId ? `${base}?workspace=${encodeURIComponent(workspaceId)}` : base;
}
