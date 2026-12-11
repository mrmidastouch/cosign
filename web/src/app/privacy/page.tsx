import { LegalDocument, type LegalSection, SUPPORT_EMAIL } from "@/components/legal/legal-document";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Privacy Policy | Cosign",
  "How Cosign collects, uses, shares, and protects your information, and the choices and rights you have.",
  "/privacy",
);

const sections: LegalSection[] = [
  {
    heading: "Scope and eligibility",
    paragraphs: [
      "Cosign is a campaign workspace for adult Creators and Brands. The service is intended for people 18 or older and is not designed for children. If you believe a person under 18 has created an account, contact " + SUPPORT_EMAIL + " and we will review it and take the steps the law requires.",
      "This policy covers the Cosign website and iOS app, including accounts, profiles, campaign and deal workspaces, messages, community features, connected social accounts, analytics, payment records, support, and data requests. It does not replace a provider's own privacy notice for information that provider collects directly.",
    ],
  },
  {
    heading: "Information we collect",
    items: [
      "Account and identity: email address, sign-in and role state, account identifiers, and security events.",
      "Creator and Brand profile: name or display name, handle, business details, biography, niche, preferences, profile image, and work samples.",
      "Social connections and metrics: the account identifier or handle, authorization status, and profile, post, or video metrics returned by a platform such as TikTok or Google after you authorize its official connection flow.",
      "Campaign and deal records: briefs, applications, outreach, deliverables, deadlines, revisions, and approvals.",
      "Contracts and signatures: deal terms and versions, typed signer name or initials, consent, timestamps, and generated signed copies.",
      "Messages and community: campaign and deal messages, friends and Circle membership, posts, reports, support tickets, and notifications.",
      "Payment and verification status: quoted amounts, payment and payout state, provider transaction references, and verification results. Card and bank details are handled by Stripe, not stored by Cosign.",
      "Usage and device data: opt-in product analytics, diagnostics, session tokens, IP and security logs, app version, and a push token if you enable notifications.",
    ],
    after: [
      "Do not send us passwords, full card or bank numbers, raw tax IDs, government-ID images, or unrelated sensitive information in messages, support tickets, profiles, or campaigns. Social login credentials are entered with the provider and are never given to Cosign.",
    ],
  },
  {
    heading: "Public, shared, and private information",
    paragraphs: [
      "Creator profile fields and Brand or campaign information are public only when you publish them. Applications, deal records, deliverables, signed terms, and messages are visible only to the relevant parties and authorized workspace members. Circles and friend features have their own membership and sharing controls, and performance or earnings information is not shared with friends unless you enable it.",
      "Content you choose to publish may be copied, cached, or viewed outside Cosign, and we cannot remove copies that others have already downloaded or that third-party platforms store.",
    ],
  },
  {
    heading: "How we use information",
    items: [
      "Create, authenticate, maintain, and secure accounts and workspaces.",
      "Publish profiles, show campaigns, process applications, and manage outreach.",
      "Record the deal terms and deliverables that parties accept and support their work.",
      "Provide messaging, Circles, notifications, and customer support.",
      "Use data returned by a connected social account only within the permissions you granted.",
      "Calculate payment quotes, reconcile payment status, and meet accounting and legal requirements.",
      "Detect fraud and abuse, enforce our Terms, and keep the service secure and reliable.",
      "Understand product usage, where you have opted in, to improve features.",
    ],
  },
  {
    heading: "How we share information",
    paragraphs: [
      "We do not sell your personal information, and we do not share it for cross-context behavioral advertising.",
      "We share information only as follows:",
    ],
    items: [
      "With the other party to a campaign or deal, to the extent needed to do the work you both agreed to.",
      "With service providers that operate Cosign on our behalf, such as hosting and database (Supabase), payments (Stripe), email, analytics, and identity or business verification, under obligations to protect it.",
      "With social platforms, when you connect or use their official flows.",
      "When required by law, or to protect rights, safety, and security, investigate fraud, or establish or defend a legal claim.",
      "With a successor in a merger, financing, acquisition, or asset transfer, subject to confidentiality and legal requirements.",
    ],
    after: [
      "Staff access to private data is limited by role and assignment and is audited.",
    ],
  },
  {
    heading: "Cookies, sessions, and device storage",
    paragraphs: [
      "Cosign and its providers use session storage and similar technologies to keep you signed in, preserve safe return paths, prevent duplicate form submissions, remember appearance and privacy choices, and maintain security. The iOS app asks for permission before registering for push notifications. Optional analytics are used only where you have opted in.",
    ],
  },
  {
    heading: "Retention and deletion",
    paragraphs: [
      "We keep information as long as needed to operate Cosign, complete campaigns and payments, protect users, resolve disputes, and comply with law. We retain contract and payment records for seven years.",
      "You can request an export or account deletion from account settings or by contacting " + SUPPORT_EMAIL + ". A deletion request is not instant erasure: it may require resolving workspace ownership, active deals, payment obligations, safety matters, or support cases. After deletion, we remove private identity data and de-identify shared campaign and deal history, while retaining records we are required or permitted to keep, such as signed agreements, tax and financial records, fraud records, legal holds, and backups for a limited period.",
    ],
  },
  {
    heading: "Your choices and rights",
    paragraphs: [
      "You can update your profile, control publication and sharing settings, revoke a social authorization with the provider, change analytics preferences, and request an export or deletion.",
      "Depending on where you live, you may have the right to access, correct, delete, or obtain a copy of your information, to restrict or opt out of certain processing, and to appeal a denied request. Email " + SUPPORT_EMAIL + " with your account email and the type of request. We may need to verify your identity before acting, and we will never ask for your password or full payment credentials by email. You will not be treated unfairly for exercising your rights.",
      "Cosign does not sell personal information and the referral program is not currently offering financial incentives for personal data.",
    ],
  },
  {
    heading: "Security",
    paragraphs: [
      "We use access controls and server-side authorization to limit access to private records, and payment, tax, and identity data is kept with the relevant provider or in protected systems. No online service can promise perfect security, but we review and improve our safeguards as the service changes.",
    ],
  },
  {
    heading: "International processing and third-party services",
    paragraphs: [
      "Cosign is operated from the United States, and your information may be processed and stored in the United States or in other locations where our providers operate. When you connect a third-party account or leave Cosign for a provider-hosted service, that provider's notice and terms govern its handling of your information.",
    ],
  },
  {
    heading: "Changes and contact",
    paragraphs: [
      "We will update this policy when the service or legal requirements change, will state the effective date, and will give notice of material changes where required.",
      "Privacy questions and requests: " + SUPPORT_EMAIL + ". Public Discord is not private support; do not post account details, messages, contracts, or payment information there.",
    ],
  },
];

export default function PrivacyPage() {
  return (
    <LegalDocument
      id="privacy"
      title="Privacy Policy"
      intro="This policy explains what information Cosign collects, how we use and share it, and the choices you have."
      sections={sections}
    />
  );
}
