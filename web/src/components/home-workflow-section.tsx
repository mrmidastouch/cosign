import Image from "next/image";
import styles from "./home-workflow-section.module.css";

const steps = [
  {
    icon: "/images/home-workflow-icon-review-reference.png",
    title: "Review a brief",
    description: "Check the scope, deliverables, and compensation.",
  },
  {
    icon: "/images/home-workflow-icon-invitation-reference.png",
    title: "Apply or accept an invitation",
    description: "Creators apply; brands can invite directly.",
  },
  {
    icon: "/images/home-workflow-icon-terms-reference.png",
    title: "Agree on terms",
    description: "Both sides confirm the terms before work begins.",
  },
  {
    icon: "/images/home-workflow-icon-submit-reference.png",
    title: "Submit work for review",
    description: "Send the finished work to the brand.",
  },
] as const;

export function HomeWorkflowSection() {
  return (
    <section className={styles.workflow} aria-labelledby="home-workflow-title">
      <div className={styles.inner}>
        <header className={styles.heading}>
          <h2 id="home-workflow-title">
            From brief to <span className={styles.headingAccent}>delivery.</span>
          </h2>
          <p>Campaign details, agreed terms, messages, and submitted work stay together through review.</p>
        </header>

        <figure className={styles.visual}>
          <Image
            src="/images/home-workflow-editorial.webp"
              alt="An unbranded skincare tube, brief papers, and a camera on a sunlit vanity."
            fill
            priority={false}
            sizes="(max-width: 760px) 100vw, 1264px"
            quality={84}
          />
        </figure>

        <ol className={styles.steps}>
          {steps.map((step) => (
            <li className={styles.step} key={step.title}>
              <span className={styles.iconTile} aria-hidden="true">
                <Image src={step.icon} alt="" width={56} height={56} />
              </span>
              <h3>{step.title}</h3>
              <p>{step.description}</p>
            </li>
          ))}
        </ol>

      </div>
    </section>
  );
}
