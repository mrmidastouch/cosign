const workspaceIdPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function appearanceSettingsBackHref(role?: string, workspace?: string): string {
  if (role === "creator") return "/app/creator/office";
  if (role === "brand") {
    if (workspace && workspaceIdPattern.test(workspace)) {
      return `/app/brand/desk?workspace=${encodeURIComponent(workspace)}`;
    }
    return "/app/brand/desk";
  }
  return "/app";
}
