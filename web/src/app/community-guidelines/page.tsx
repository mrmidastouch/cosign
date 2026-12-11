import { LegalDocument, type LegalSection, SUPPORT_EMAIL } from "@/components/legal/legal-document";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Community Guidelines | Cosign",
  "Cosign's community rules for honest, respectful, and safe collaboration between Creators and Brands.",
  "/community-guidelines",
);

const sections: LegalSection[] = [
  {
    heading: "What this community is for",
    paragraphs: [
      "Cosign helps independent Creators and Brands work together on clear, agreed campaigns. Represent yourself honestly, communicate respectfully, and complete the work described in your signed deal. These Guidelines apply to profiles, briefs, applications, campaign and deal messages, deliverables, reviews, Friends, Circles, and reports.",
    ],
  },
  {
    heading: "Be honest about identity, business, and work",
    items: [
      "Use a real account you are authorized to control. Do not impersonate another Creator, Brand, employee, or public figure.",
      "Do not create a fake Brand, campaign, product, audience, follower count, performance result, engagement, review, or payment record.",
      "Do not use bots, purchased engagement, or misleading metrics to qualify for a campaign, rank, reward, or referral.",
      "Do not claim to have tried a product you have not. Do not make health, safety, financial, or performance claims you cannot substantiate.",
      "Clearly disclose any material connection or sponsorship where required, using easy-to-notice language in the content itself.",
    ],
  },
  {
    heading: "Respect people and their information",
    items: [
      "No harassment, threats, hate, stalking, sexual exploitation, targeted abuse, or unwanted repeated contact.",
      "Do not publish another person's private account, message, contact, financial, tax, identity, or campaign information without authorization.",
      "Keep Circle rooms and private campaign or deal conversations within their authorized audience. Do not copy private messages into public channels to shame or retaliate.",
      "Do not ask anyone to send passwords, one-time codes, full card or bank details, tax IDs, or identity documents through messages or Discord.",
    ],
  },
  {
    heading: "Respect content and campaign terms",
    items: [
      "Upload only images, videos, music, writing, and other materials you own or are authorized to use.",
      "Do not copy another Creator's portfolio or deliverable, remove attribution, or reuse Brand materials beyond the license in your signed deal.",
      "Do not evade a signed scope, compensation, exclusivity, deadline, or usage-rights term. Discuss changes in Cosign and record material changes in an updated agreement.",
      "Do not use Cosign to move a match off-platform to avoid the agreed workflow or safety controls.",
    ],
  },
  {
    heading: "Keep campaigns safe and lawful",
    items: [
      "Do not post scams, deceptive offers, prohibited products, illegal services, or campaigns that hide material requirements or payment conditions.",
      "Do not pressure a Creator to make an untrue statement, conceal a paid relationship, or submit work that violates another party's rights.",
      "Do not submit spam, malware, phishing links, stolen credentials, or content meant to disrupt Cosign or a provider.",
      "Do not use any campaign, Circle, referral, review, or support feature to threaten, retaliate against, or manipulate another user.",
    ],
  },
  {
    heading: "Report concerns",
    paragraphs: [
      "Use Cosign's report or support controls, or email " + SUPPORT_EMAIL + ". Include the relevant campaign or case reference and only the details needed to explain the concern. Do not send credentials or payment data.",
      "Discord is a public community channel. Do not share private account, payment, safety, or campaign information there.",
      "A report is a request for review, not proof that a violation happened. If you receive an enforcement notice, follow the appeal instructions and case reference in that notice.",
    ],
  },
  {
    heading: "How Cosign may respond",
    paragraphs: [
      "Cosign may review a report, request more information, preserve necessary evidence, and take proportionate action. Actions can include a warning, a content or feature restriction, temporary suspension, or permanent account removal for serious or repeated conduct. We act in line with these Guidelines, our Terms of Service, and applicable law.",
    ],
  },
  {
    heading: "Contact",
    paragraphs: ["For questions about these Guidelines, contact " + SUPPORT_EMAIL + "."],
  },
];

export default function CommunityGuidelinesPage() {
  return (
    <LegalDocument
      id="guidelines"
      title="Community Guidelines"
      intro="Cosign works when people are honest, respectful, and reliable. These rules apply to everyone who uses the service."
      sections={sections}
    />
  );
}
