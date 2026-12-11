"use client";

import { useEffect, useMemo, useState, type FormEvent } from "react";
import {
  Elements, PaymentElement, useElements, useStripe,
} from "@stripe/react-stripe-js";
import type { Stripe } from "@stripe/stripe-js";
import type { StripeTestPaymentCollectionSession } from "@/lib/supabase/deal-payments";
import styles from "./stripe-test-payment-checkout.module.css";

type Props = Readonly<{
  session: StripeTestPaymentCollectionSession;
  disabled: boolean;
  onSubmitted: () => void;
}>;

function currentRouteURL(obligationID: string): string {
  const returnURL = new URL(window.location.href);
  for (const name of ["payment_intent", "payment_intent_client_secret", "redirect_status"]) {
    returnURL.searchParams.delete(name);
  }
  returnURL.searchParams.set("cosign_test_obligation", obligationID);
  returnURL.hash = "";
  return returnURL.toString();
}

function PaymentForm({ session, disabled, onSubmitted }: Props) {
  const stripe = useStripe();
  const elements = useElements();
  const [submitting, setSubmitting] = useState(false);
  const [submitted, setSubmitted] = useState(false);
  const [notice, setNotice] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!stripe || !elements || submitting || submitted || disabled) return;
    setSubmitting(true);
    setNotice("");
    try {
      const result = await stripe.confirmPayment({
        elements,
        confirmParams: { return_url: currentRouteURL(session.obligation_id) },
        redirect: "if_required",
      });
      if (result.error) {
        setNotice(result.error.type === "validation_error"
          ? "Check the payment details and try again."
          : "Stripe did not confirm this test payment. Review the details and try again.");
        return;
      }
      if (result.paymentIntent?.status === "requires_payment_method") {
        setNotice("The test payment was not confirmed. Review the card details and try again.");
        return;
      }
      if (result.paymentIntent?.status === "requires_action" ||
          result.paymentIntent?.status === "requires_confirmation") {
        setNotice("Stripe needs another authentication step. Complete its secure prompt; Cosign will wait for the signed webhook before updating this deal.");
        return;
      }
      if (result.paymentIntent?.status === "succeeded" ||
          result.paymentIntent?.status === "processing") {
        setSubmitted(true);
        setNotice("Stripe received the test payment. Cosign is waiting for its signed webhook before updating the deal.");
        onSubmitted();
        return;
      }
      setNotice("The result is not verified yet. Refresh the deal status before trying again.");
    } catch {
      setNotice("The result is not verified yet. Refresh the deal status before trying again.");
    } finally {
      setSubmitting(false);
    }
  }

  return <form className={styles.form} onSubmit={(event) => void submit(event)}>
    <PaymentElement />
    {notice && <p className={styles.notice} role="status">{notice}</p>}
    <button className={styles.submit} type="submit"
      disabled={!stripe || !elements || disabled || submitting || submitted}>
      {submitting ? "Submitting test payment…" : submitted ? "Submitted to Stripe" : "Pay with test card"}
    </button>
  </form>;
}

export function StripeTestPaymentCheckout({ session, disabled, onSubmitted }: Props) {
  const [stripePromise, setStripePromise] = useState<Promise<Stripe | null> | null>(null);
  const [loadFailed, setLoadFailed] = useState(false);
  const options = useMemo(() => ({
    clientSecret: session.client_secret,
    appearance: {
      theme: "stripe" as const,
      variables: {
        colorPrimary: "#4f3cc9",
        colorText: "#211c28",
        borderRadius: "12px",
        fontFamily: "Inter, -apple-system, BlinkMacSystemFont, sans-serif",
      },
    },
  }), [session.client_secret]);

  useEffect(() => {
    let active = true;
    setStripePromise(null);
    setLoadFailed(false);
    void import("@stripe/stripe-js").then(({ loadStripe }) =>
      loadStripe(session.publishable_key)).then((stripe) => {
      if (!active) return;
      if (stripe) setStripePromise(Promise.resolve(stripe));
      else setLoadFailed(true);
    }).catch(() => {
      if (active) setLoadFailed(true);
    });
    return () => { active = false; };
  }, [session.publishable_key]);

  return <section className={styles.checkout} aria-label="Staging Stripe test checkout">
    <div className={styles.heading}>
      <strong>Test payment</strong>
      <span>Staging · Stripe Test mode</span>
    </div>
    <p className={styles.detail}>Use Stripe test card details only. This cannot charge a real card or move live funds.</p>
    {loadFailed ? <p className={styles.notice} role="alert">
      The secure test form could not load. No payment was submitted.
    </p> : stripePromise ? <Elements stripe={stripePromise} options={options}>
      <PaymentForm session={session} disabled={disabled} onSubmitted={onSubmitted} />
    </Elements> : <p className={styles.detail} role="status">Loading secure test form…</p>}
  </section>;
}
