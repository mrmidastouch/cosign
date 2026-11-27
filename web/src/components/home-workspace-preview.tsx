import Image from "next/image";
import styles from "./home-workspace-preview.module.css";

/** A generated presentation based on the current campaign workspace. */
export function HomeWorkspacePreview() {
  return <figure className={styles.frame}>
    <Image
      className={styles.image}
      src="/images/campaign-workspace-presentation-v3.png"
      alt="An angled presentation of a Cosign skincare campaign workspace, showing its brief, campaign details, and deliverables."
      width={1752}
      height={897}
      sizes="(max-width: 720px) 100vw, (max-width: 1250px) 54vw, 760px"
      priority
    />
  </figure>;
}
