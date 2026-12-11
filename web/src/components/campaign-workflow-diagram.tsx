import styles from "./campaign-workflow-diagram.module.css";

type WorkflowMode = "shared" | "creator" | "brand";
type WorkflowSize = "compact" | "expanded" | "role";

type Stage = {
  title: string;
  description?: string;
  branches?: readonly string[];
};

type Workflow = {
  title: string;
  summary: string;
  stages: readonly Stage[];
};

const workflows: Record<WorkflowMode, Workflow> = {
  shared: {
    title: "Brief to delivery",
    summary: "Review the campaign, choose whether the Creator applies or the Brand invites them, confirm the terms, and submit the work for review.",
    stages: [
      { title: "Review the campaign", description: "Check the scope and deliverables." },
      {
        title: "Choose a route",
        branches: ["Creator applies", "Brand invites"],
      },
      { title: "Confirm the terms", description: "Agree before the work begins." },
      { title: "Submit the work", description: "The Creator sends it for Brand review." },
    ],
  },
  creator: {
    title: "Your campaign steps",
    summary: "Review the campaign, apply with the right Creator profile and connected account, confirm terms, then submit your work.",
    stages: [
      { title: "Review the campaign", description: "Check its scope and deliverables." },
      { title: "Apply to the campaign", description: "Choose your Creator profile and connected account." },
      { title: "Confirm the terms", description: "Agree before work begins." },
      { title: "Submit your work", description: "Send it to the Brand for review." },
    ],
  },
  brand: {
    title: "Campaign flow",
    summary: "Set the campaign scope, choose a Creator through an application or direct invitation, confirm the terms, and review the submitted work.",
    stages: [
      { title: "Set the campaign scope", description: "Define deliverables and compensation." },
      {
        title: "Choose a Creator",
        branches: ["Review applications", "Invite a Creator"],
      },
      { title: "Confirm the terms", description: "Agree before work begins." },
      { title: "Review the work", description: "Respond to the Creator’s submission." },
    ],
  },
};

export function CampaignWorkflowDiagram({
  mode = "shared",
  size = "expanded",
  showHeader = true,
  className,
}: {
  mode?: WorkflowMode;
  size?: WorkflowSize;
  showHeader?: boolean;
  className?: string;
}) {
  const workflow = workflows[mode];

  return (
    <section
      className={`${styles.workDiagram} ${styles[size]} ${className ?? ""}`}
      aria-labelledby={`${mode}-workflow-title`}
      aria-describedby={`${mode}-workflow-summary`}
    >
      <p className={styles.visuallyHidden} id={`${mode}-workflow-summary`}>
        {workflow.summary}
      </p>

      <header className={showHeader ? styles.diagramHeader : styles.visuallyHidden}>
        {showHeader ? <p className={styles.diagramKicker}>Campaign workflow</p> : null}
        <h2 id={`${mode}-workflow-title`} className={styles.diagramTitle}>{workflow.title}</h2>
      </header>

      <div className={styles.routeCanvas}>
        <ol className={styles.stageList} aria-label="Campaign stages">
          {workflow.stages.map((stage, index) => (
            <li className={styles.stage} key={stage.title}>
              <span className={styles.stageIndex} aria-hidden="true">
                {String(index + 1).padStart(2, "0")}
              </span>
              <h3 className={styles.stageTitle}>{stage.title}</h3>
              {stage.description ? (
                <p className={styles.stageDescription}>{stage.description}</p>
              ) : null}
              {stage.branches ? (
                <ul className={styles.routeBranches} aria-label="Selection routes">
                  {stage.branches.map((branch) => <li key={branch}>{branch}</li>)}
                </ul>
              ) : null}
            </li>
          ))}
        </ol>
      </div>
    </section>
  );
}
