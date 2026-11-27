import Image from "next/image";
import styles from "./home-workspace-preview.module.css";

export function HomeWorkspacePreview() {
  return <figure className={styles.frame}>
    <Image
      className={styles.image}
      src="/images/home-campaign-workspace-angled.webp"
      alt="Cosign campaign workspace showing a campaign brief, product photography, details, and deliverables."
      width={1817}
      height={866}
      priority
      sizes="(max-width: 720px) calc(100vw - 40px), (max-width: 1050px) 70vw, 56vw"
    />
  </figure>;
}
