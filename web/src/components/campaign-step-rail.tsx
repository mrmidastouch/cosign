import styles from "./campaign-step-rail.module.css";

const steps = [
  {
    title: "Review the brief",
    description: "Check the scope and deliverables.",
    icon: "brief",
  },
  {
    title: "Apply to a campaign",
    description: "Choose your Creator profile and connected account.",
    icon: "creator",
  },
  {
    title: "Confirm the terms",
    description: "Agree before the work begins.",
    icon: "agreement",
  },
  {
    title: "Submit your work",
    description: "Send it to the Brand for review.",
    icon: "delivery",
  },
] as const;

export function CampaignStepRail({ eyebrow, id }: { eyebrow: string; id: string }) {
  return (
    <section className={styles.process} aria-labelledby={id}>
      <h2 className={styles.processEyebrow} id={id}>{eyebrow}</h2>
      <ol className={styles.steps}>
        {steps.map((step, index) => (
          <li key={step.icon}>
            <div className={styles.marker}>
              <span className={styles.number}>{index + 1}</span>
              <span className={`${styles.icon} ${styles[`icon_${step.icon}`]}`} aria-hidden="true">
                {step.icon === "brief" && <><i /><i /></>}
                {step.icon === "creator" && <><i /><b /></>}
                {step.icon === "agreement" && <i />}
                {step.icon === "delivery" && <><i /><b /></>}
              </span>
            </div>
            <h3>{step.title}</h3>
            <p>{step.description}</p>
          </li>
        ))}
      </ol>
    </section>
  );
}
