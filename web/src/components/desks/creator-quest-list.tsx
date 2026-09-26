import Link from "next/link";

export function CreatorQuestList({ appearance }: {
  appearance: "light" | "dark" | "system";
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-quests creator-quests--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className="creator-quests__back" href="/app/creator/office">Back to Office</Link>
    </header>
    <main className="role-desk__main" aria-labelledby="creator-quests-title">
      <p className="role-desk__eyebrow">Creator progression</p>
      <h1 id="creator-quests-title">Daily quests</h1>
      <section className="creator-quests__state" role="status" aria-labelledby="creator-quests-state-title">
        <span className="creator-quests__badge">Not live</span>
        <h2 id="creator-quests-state-title">Quest assignments aren’t live yet.</h2>
        <p>There are no active targets or quest awards on your account. When quests launch, this page will show each assigned target, its verified progress, and the single award for completing it.</p>
      </section>
      <p className="creator-quests__footer">Your account and Credits haven’t been changed.</p>
    </main>
  </div>;
}
