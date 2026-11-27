import Link from "next/link";
import { SignOutControl } from "@/components/auth/sign-out-control";

type NotificationStatus = {
  href: string;
  unreadCount: number | null;
  loadFailed: boolean;
};

function BellIcon() {
  return <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
    <path d="M18 9a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4"/>
  </svg>;
}

export function RoleWorkspaceHeader({ role, name, profileHref, avatarUrl, notifications }: {
  role: "creator" | "brand";
  name: string;
  profileHref: string;
  avatarUrl: string | null;
  notifications: NotificationStatus | null;
}) {
  const roleName = role === "creator" ? "Creator" : "Brand";
  const profileLabel = `Edit your ${roleName} profile`;
  const identityName = name.trim() || roleName;
  const hasAvatar = Boolean(avatarUrl);

  return <header className="role-desk__header role-desk__header--workspace">
    <Link href="/" aria-label="Cosign home">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign"/>
    </Link>
    <span className="role-desk__role">{identityName}</span>
    <div className="role-desk__header-actions">
      <Link className={`role-desk__profile-action${hasAvatar ? "" : " role-desk__profile-action--text"}`}
        href={profileHref} aria-label={profileLabel}>
        {hasAvatar && <span className="role-desk__profile-avatar" aria-hidden="true">
          {avatarUrl ? <img src={avatarUrl} alt=""/> : (name.trim()[0]?.toUpperCase() || "C")}
        </span>}
        <span className="role-desk__profile-label">Edit profile</span>
      </Link>
      {notifications && (notifications.loadFailed
        ? <span className="role-desk__notice" role="status">Notifications unavailable</span>
        : <Link className="role-desk__bell" href={notifications.href}
            aria-label={notifications.unreadCount
              ? `${notifications.unreadCount} unread notifications` : "Notifications"}>
          <BellIcon/>
          {notifications.unreadCount
            ? <b>{notifications.unreadCount}</b> : null}
        </Link>)}
      {role === "brand" && <SignOutControl destination="/auth?mode=signin" placement="inline" />}
    </div>
  </header>;
}
