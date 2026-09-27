const workspaceIdPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function workspaceParameter(role: "creator" | "brand", workspace?: string): string | null {
  return role === "brand" && workspace && workspaceIdPattern.test(workspace)
    ? `workspace=${encodeURIComponent(workspace.toLowerCase())}` : null;
}

export function notificationPreferencesHref(role: "creator" | "brand", workspace?: string): string {
  const parameter = workspaceParameter(role, workspace);
  return `/settings/notifications?role=${role}${parameter ? `&${parameter}` : ""}`;
}

export function notificationPreferencesBackHref(role: "creator" | "brand", workspace?: string): string {
  if (role === "creator") return "/notifications";
  const parameter = workspaceParameter(role, workspace);
  return `/brand/notifications${parameter ? `?${parameter}` : ""}`;
}
