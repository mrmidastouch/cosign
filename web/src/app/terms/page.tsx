import { LegalDocument, type LegalSection, SUPPORT_EMAIL } from "@/components/legal/legal-document";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Terms of Service | Cosign",
  "The terms that govern your use of Cosign, the campaign workspace for Creators and Brands.",
  "/terms",
);

const sections: LegalSection[] = [
  {
    heading: "Who may use Cosign",
    paragraphs: [
      "Cosign is for people who are at least 18 years old and for businesses acting through an authorized representative. By creating an account, you confirm that you meet this age requirement, can enter into an agreement, and have authority to act for any business you represent.",
      "Give accurate account, business, profile, social-account, and payment information and keep it current. Do not impersonate anyone or share access in a way that defeats account security. We may ask you or a verification provider to confirm identity, age, business authority, or account ownership before certain features are available.",
      "Never send Cosign passwords, full payment-card or bank details, tax identifiers, or identity documents through messages or public community channels.",
    ],
  },
  {
    heading: "What Cosign does",
    paragraphs: [
      "Cosign is a workspace where independent Brands and Creators discover campaigns, discuss terms, sign agreements, manage deliverables, communicate, and review completed work. Cosign is not an employer, talent agency, or party to a Creator's endorsement of a Brand's product. Each Creator and Brand is responsible for its own statements, business decisions, taxes, legal compliance, and relationship with the other party.",
      "Cosign does not promise that a campaign will be available, that a Creator will be selected, that content will achieve a particular result, or that any user will earn a particular amount. Profiles, rankings, provider metrics, and estimates may change and are not guarantees.",
    ],
  },
  {
    heading: "Accounts and access",
    paragraphs: [
      "Protect your sign-in credentials and tell us promptly at " + SUPPORT_EMAIL + " if you believe someone has accessed your account without permission. You are responsible for activity authorized through your account, subject to applicable law.",
      "Do not bypass verification, role, workspace, campaign-assignment, consent, or feature-access controls. Brand workspace owners are responsible for choosing authorized members and granting only the permissions those members need.",
    ],
  },
  {
    heading: "Campaigns, deals, and signed agreements",
    paragraphs: [
      "A campaign listing or application is not a signed deal. The Creator and Brand must review and sign deal-specific terms in Cosign before work begins. The signed deal controls scope, deliverables, schedule, compensation, approval process, and campaign-specific content rights. If a listing and a signed deal conflict, the signed deal controls, subject to applicable law. You agree that electronic signatures made in Cosign are binding.",
      "Brands must describe campaigns accurately, have authority to offer the product or service, state material requirements and compensation, and review work under the signed terms. Creators must submit work they have the right to provide, meet agreed deadlines, and not misrepresent their identity, audience, results, or use of a product.",
      "Creators are responsible for truthful endorsements and for clear and conspicuous disclosure of any material connection to a Brand. Do not assume a social platform's built-in label is enough. Do not make unsupported performance, health, safety, or financial claims.",
    ],
  },
  {
    heading: "Content and permissions",
    paragraphs: [
      "You keep ownership of the content you create, except for rights expressly granted in a signed deal or other written agreement. You give Cosign a limited, non-exclusive permission to host, store, reproduce, display, transmit, and process content you submit as needed to operate, secure, support, and improve the service and to show it to the people you authorize. This permission ends when the content is removed from Cosign, except for backup copies and records we are required or permitted to keep.",
      "Upload only material that you own or are authorized to use. Do not upload content that infringes another person's rights or violates the law.",
    ],
  },
  {
    heading: "Fees and payments",
    paragraphs: [
      "At launch, Cosign charges a $0 platform fee and has no subscription plans. Compensation for a campaign is the amount agreed in the signed deal between the Brand and Creator. If we introduce fees or subscriptions in the future, we will show them before you commit and give notice of the change.",
      "Payments are processed by our payment provider, Stripe. Their terms apply to payment processing, and a provider may delay, hold, or decline a transaction for compliance or risk reasons. You are responsible for any taxes owed on amounts you pay or receive. Contract and payment records are retained for seven years, as described in our Privacy Policy.",
    ],
  },
  {
    heading: "Referrals, credits, and reviews",
    paragraphs: [
      "Referral rewards and similar features are subject to eligibility and anti-abuse rules shown in Cosign and are available only while the relevant program is open. A pending balance is not a guaranteed payment.",
      "Credits, ranks, quests, featured placement, and profile metrics are service features. They are not cash or a promise of selection or earnings. Reviews must be honest and reflect real experience.",
    ],
  },
  {
    heading: "Community and prohibited conduct",
    paragraphs: [
      "Follow our Community Guidelines. Do not scam or impersonate users, create fake Brands or campaigns, buy or fabricate engagement, harass or threaten anyone, post stolen or unauthorized work, manipulate reviews, send spam, or publish confidential information. Do not probe, disrupt, scrape, reverse engineer, or bypass access controls, except where applicable law gives you a right that cannot be waived.",
      "A report is a request for review, not a finding that a user broke a rule. We may preserve evidence and take proportionate action, including warnings, restrictions, suspension, or removal.",
    ],
  },
  {
    heading: "Third-party services",
    paragraphs: [
      "Cosign connects to services such as Supabase, Stripe, social platforms (for example TikTok and Google), email, hosting, and app stores. Their own terms and privacy notices apply to your use of them. A social connection works only after you authorize it with the provider, and you may revoke it at any time with that provider, although doing so may disable a Cosign feature.",
    ],
  },
  {
    heading: "Suspension, termination, and account deletion",
    paragraphs: [
      "You may stop using Cosign at any time and may request an export or account deletion from account settings or by contacting " + SUPPORT_EMAIL + ". Deletion may require resolving workspace ownership, active deals, payment obligations, or safety matters, and certain records are retained as described in our Privacy Policy.",
      "We may restrict or suspend access to investigate credible security, fraud, safety, legal, or policy concerns, or to protect users and the service. Where appropriate and legally permitted, we will give notice and a way to seek review. Termination does not erase amounts owed or rights already granted.",
    ],
  },
  {
    heading: "Disclaimers and limits",
    paragraphs: [
      "To the extent permitted by law, Cosign is provided \"as is\" and \"as available.\" We do not promise that the service will be uninterrupted or error-free, or that it will suit every campaign. Provider data can be delayed, unavailable, or changed by the provider. To the extent permitted by law, Cosign is not liable for indirect, incidental, or consequential damages arising from your use of the service. Nothing in these Terms excludes a warranty or remedy that cannot legally be excluded.",
    ],
  },
  {
    heading: "Governing law and disputes",
    paragraphs: [
      "These Terms are governed by the laws of the State of New Jersey, without regard to conflict-of-law rules. If a dispute arises between you and Cosign, or between users about a campaign, you agree to first try to resolve it through Cosign-facilitated mediation before starting court proceedings. Nothing in these Terms limits any right you have under law that cannot be waived.",
    ],
  },
  {
    heading: "Changes and contact",
    paragraphs: [
      "We may update these Terms. We will give notice of material changes and state the updated effective date before they apply. Continuing to use Cosign after the effective date is acceptance where the law allows.",
      "Questions about these Terms or your account: " + SUPPORT_EMAIL + ". Public Discord is not private support; do not post account, payment, contract, or personal information there.",
    ],
  },
];

export default function TermsPage() {
  return (
    <LegalDocument
      id="terms"
      title="Terms of Service"
      intro="These Terms govern your use of the Cosign website and iOS app. By creating an account or using Cosign, you agree to them."
      sections={sections}
    />
  );
}
