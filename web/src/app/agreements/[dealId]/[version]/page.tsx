import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  loadSignedAgreementRecord, parseSignedAgreementTarget, type SignedAgreementRecord,
} from "@/lib/supabase/signed-agreement";
import { PrintAgreementButton } from "./print-button";
import styles from "./page.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Signed agreement | Cosign",
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

function AgreementUnavailable({ retryHref }: { retryHref?: string }) {
  return <main className={styles.sheet}>
    <h1>Signed agreement</h1>
    <p>{retryHref
      ? "The signed copy couldn’t load. Try again."
      : "A verified copy of this agreement version is unavailable. Reopen the agreement in Cosign to check its current status."}</p>
    {retryHref && <a href={retryHref}>Try again</a>}
  </main>;
}

function Signature({ party, name, kind, signedAt, digest }: {
  party: string;
  name: string;
  kind: SignedAgreementRecord["brand_signature_kind"];
  signedAt: string;
  digest: string;
}) {
  return <div className={styles.signature}>
    <h3>{party}</h3>
    <p className={styles.signer}>{name}</p>
    <p>{kind === "initials" ? "Initials" : "Typed name"}</p>
    <p><time dateTime={signedAt}>{signedAt}</time></p>
    <p>Signature record <code>{digest}</code></p>
  </div>;
}

export default async function SignedAgreementPage({ params }: {
  params: Promise<{ dealId: string; version: string }>;
}) {
  const { dealId, version } = await params;
  const target = parseSignedAgreementTarget(dealId, version);
  if (!target) notFound();
  const retryHref = `/agreements/${target.dealId}/${target.contractVersion}`;

  const client = await createServerSupabaseClient();
  const session = await client.auth.getUser().catch(() => null);
  if (!session || session.error?.name === "AuthRetryableFetchError" || (session.error?.status ?? 0) >= 500) {
    return <AgreementUnavailable retryHref={retryHref} />;
  }
  const { data, error } = session;
  if (error || !data.user) await redirectToSignIn();

  const result = await loadSignedAgreementRecord(client, target);
  if (result.kind === "denied") notFound();
  if (result.kind === "retry") return <AgreementUnavailable retryHref={retryHref} />;
  if (result.kind !== "verified") return <AgreementUnavailable />;
  const { record } = result;
  return <main className={styles.sheet}>
    <header className={styles.header}>
      <div>
        <p className={styles.brand}>Cosign</p>
        <h1>Signed agreement</h1>
        <p>Version {record.contract_version}</p>
        {record.contract_state === "withdrawn_pre_start" && <p>Withdrawn before work started</p>}
      </div>
      <PrintAgreementButton className={styles.print} />
    </header>

    <dl className={styles.metadata}>
      <div><dt>Deal</dt><dd>{record.deal_id}</dd></div>
      <div><dt>Signing policy</dt><dd>{record.signing_policy_version}</dd></div>
      <div><dt>Legal template</dt><dd>{record.legal_template_version}</dd></div>
    </dl>

    <section className={styles.section} aria-labelledby="agreement-signatures">
      <h2 id="agreement-signatures">Signatures</h2>
      <div className={styles.signatures}>
        <Signature party="Brand" name={record.brand_signature_value} kind={record.brand_signature_kind}
          signedAt={record.brand_signed_at} digest={record.brand_signature_sha256} />
        <Signature party="Creator" name={record.creator_signature_value} kind={record.creator_signature_kind}
          signedAt={record.creator_signed_at} digest={record.creator_signature_sha256} />
      </div>
    </section>

    <section className={styles.section} aria-labelledby="agreement-terms">
      <h2 id="agreement-terms">Agreement text</h2>
      <p className={styles.originalText}>{record.legal_template}</p>
    </section>
    <section className={styles.section} aria-labelledby="agreement-commercial">
      <h2 id="agreement-commercial">Commercial terms</h2>
      <pre className={styles.originalText}>{record.commercial_terms_json}</pre>
    </section>
    <section className={styles.section} aria-labelledby="agreement-consent">
      <h2 id="agreement-consent">Signing consent</h2>
      <p className={styles.originalText}>{record.consent_statement}</p>
    </section>

    <footer className={styles.footer}>
      <h2>Record checksums</h2>
      <dl className={styles.metadata}>
        <div><dt>Agreement text</dt><dd><code>{record.legal_template_sha256}</code></dd></div>
        <div><dt>Commercial terms</dt><dd><code>{record.terms_sha256}</code></dd></div>
        <div><dt>Signing consent</dt><dd><code>{record.consent_statement_sha256}</code></dd></div>
      </dl>
    </footer>
  </main>;
}
