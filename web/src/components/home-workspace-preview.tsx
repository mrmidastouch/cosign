import styles from "./home-workspace-preview.module.css";

/** An illustrative overview of the real campaign workflow, without sample metrics. */
export function HomeWorkspacePreview() {
  return <figure className={styles.frame} aria-label="Illustration of the Cosign campaign workspace">
    <div className={styles.window} aria-hidden="true">
      <div className={styles.topbar}><strong>cosign.</strong><span>Campaign workspace</span><i /></div>
      <div className={styles.workspace}>
        <div className={styles.sidebar}>
          <span className={styles.selected}>Campaigns</span><span>Messages</span><span>Deliverables</span>
        </div>
        <div className={styles.content}>
          <div className={styles.heading}><div><small>CAMPAIGN</small><strong>Campaign overview</strong></div><span>Workspace</span></div>
          <div className={styles.tabs}><b>Overview</b><span>Creators</span><span>Deliverables</span><span>Messages</span></div>
          <div className={styles.grid}>
            <div className={styles.brief}><small>THE BRIEF</small><strong>Bring the idea to life.</strong><p>Review the campaign details and deliverables in one place.</p><div className={styles.lines}><i /><i /><i /></div></div>
            <div className={styles.steps}><small>CAMPAIGN WORKFLOW</small><div><b>01</b><span>Review the brief</span></div><div><b>02</b><span>Connect with creators</span></div><div><b>03</b><span>Submit the work</span></div></div>
          </div>
        </div>
      </div>
    </div>
  </figure>;
}
