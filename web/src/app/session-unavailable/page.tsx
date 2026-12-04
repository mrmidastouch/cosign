import WorkspaceError from "@/app/app/error";

export const metadata = { robots: { index: false, follow: false } };

export default function SessionUnavailablePage() {
  return <WorkspaceError />;
}
