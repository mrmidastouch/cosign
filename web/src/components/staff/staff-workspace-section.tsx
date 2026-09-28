import Link from "next/link";
import type { CosignWorkspaceSection } from "@/lib/supabase/account-role";

export function StaffWorkspaceSection({
  section,
  appearance,
}: {
  section: CosignWorkspaceSection;
  appearance: "light" | "dark" | "system";
}) {
  const creatorSelected = section === "creator";
  return <div className={`role-desk role-desk--${appearance} staff-workspace`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <nav className="staff-workspace__switch" aria-label="Workspace section">
        <Link href="/app/creator/desk" aria-current={creatorSelected ? "page" : undefined}
          className={creatorSelected ? "is-current" : undefined}>Creator</Link>
        <Link href="/app/brand/desk" aria-current={!creatorSelected ? "page" : undefined}
          className={!creatorSelected ? "is-current" : undefined}>Brand</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>
    <main className="role-desk__main staff-workspace__main">
      <p className="role-desk__eyebrow">Staff workspace</p>
      <h1>{creatorSelected ? "Creator section" : "Brand section"}</h1>
      <p>This switch changes which Cosign section you are viewing. Creator profiles, Brand workspaces, and private account actions remain protected by their own access rules.</p>
    </main>
  </div>;
}
