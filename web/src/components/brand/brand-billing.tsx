"use client";

import Link from "next/link";
import { useId, useRef } from "react";

function BillingInformation({ prefix, headingLevel }: { prefix: string; headingLevel: "h1" | "h2" }) {
  const Heading = headingLevel;
  return <>
    <Heading id={`${prefix}-title`}>Billing &amp; plan</Heading>
    <section className="brand-billing__card" aria-labelledby={`${prefix}-subscription`}>
      <h3 id={`${prefix}-subscription`}>No subscription is active</h3>
      <p>Cosign has no paid subscription plan at launch.</p>
      <div className="brand-billing__divider"/>
      <div className="brand-billing__funding">
        <h4>Campaign funding</h4>
        <p id={`${prefix}-funding-status`}>
          Funding setup is unavailable until Cosign selects and configures a payment provider.
        </p>
        <button type="button" disabled aria-describedby={`${prefix}-funding-status`}>
          Configure funding
        </button>
      </div>
    </section>
  </>;
}

export function BrandBillingTrigger({ label = "Billing & plan", appearance = "system" }: {
  label?: string;
  appearance?: "light" | "dark" | "system";
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const prefix = useId();
  return <>
    <button type="button" className={`brand-billing__trigger brand-billing__trigger--${appearance}`}
      aria-haspopup="dialog" onClick={() => dialog.current?.showModal()}>
      {label}
    </button>
    <dialog ref={dialog} className={`brand-billing__sheet brand-billing__sheet--${appearance}`}
      aria-labelledby={`${prefix}-title`}
      onClick={(event) => {
        if (event.target === event.currentTarget) dialog.current?.close();
      }}>
      <form method="dialog">
        <button className="brand-billing__close" aria-label="Close billing and plan">×</button>
      </form>
      <BillingInformation prefix={prefix} headingLevel="h2"/>
    </dialog>
  </>;
}

export function BrandBillingPage({ workspaceId, appearance = "system" }: {
  workspaceId: string;
  appearance?: "light" | "dark" | "system";
}) {
  const prefix = useId();
  const settingsHref = `/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-billing`}>
    <header className="brand-campaigns__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span>Brand settings</span>
    </header>
    <main className="brand-billing__main" aria-labelledby={`${prefix}-title`}>
      <Link className="brand-billing__back" href={settingsHref}>Back to Brand settings</Link>
      <p className="brand-contracts__eyebrow">Brand settings</p>
      <BillingInformation prefix={prefix} headingLevel="h1"/>
    </main>
  </div>;
}
