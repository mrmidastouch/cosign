import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { HomeWorkspacePreview } from "@/components/home-workspace-preview";
import { HomeWorkflowSection } from "@/components/home-workflow-section";
import Link from "next/link";
import styles from "./home.module.css";

export default function Home() {
  return (
    <div className={`public-marketing-shell ${styles.site}`}>
      <SiteHeader />

      <main id="main-content" className={styles.main} tabIndex={-1}>
        <section className={styles.hero} aria-labelledby="hero-title">
          <div className={styles.heroInner}>
            <div className={styles.heroCopy}>
              <p className="eyebrow">For creators and brands</p>
              <h1 className={styles.heroTitle} id="hero-title">
                <span>A workspace for</span>
                <span>creator campaigns</span>
              </h1>
              <p className={styles.heroLede}>
                Brands publish briefs, choose creators, agree on terms, and review submitted work. Creators browse campaigns, apply, and deliver in the same workspace.
              </p>
              <div className={styles.heroActions}>
                <PublicPrimaryAction fallbackHref="/campaigns" fallbackLabel="Browse campaigns" />
                <Link className={styles.browseLink} href="/campaigns">
                  Browse campaigns <span aria-hidden="true">→</span>
                </Link>
              </div>
            </div>

            <div className={styles.productPreview}><HomeWorkspacePreview /></div>
          </div>
        </section>

        <HomeWorkflowSection />
      </main>

      <SiteFooter />
    </div>
  );
}
