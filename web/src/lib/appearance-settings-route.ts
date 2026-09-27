const workspaceIdPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function appearanceSettingsBackHref(role?: string, workspace?: string, from?: string): string {
  if (role === "creator") {
    return from === "profile" ? "/app/creator/profile/edit" : "/app/creator/office";
  }
  if (role === "brand") {
    if (workspace && workspaceIdPattern.test(workspace)) {
      const destination = from === "profile" ? "/app/brand/profile/edit" : "/app/brand/desk";
      return `${destination}?workspace=${encodeURIComponent(workspace)}`;
    }
    return "/app/brand/desk";
  }
  return "/app";
}
