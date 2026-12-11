# Cosign Staging e-sign policy and test agreement

**Approval reference** `COSIGN-STAGING-ESIGN-20261127-D1`  
**Status** Draft for Owner and counsel review, November 27, 2026

## Scope of the approval

This draft covers one simulated Brand–Creator agreement in `cosign-staging-20261017`. The parties are the existing **Cosign QA Brand** and **Cosign QA Creator** test accounts. The fixture is **QA: Public UGC Application Workflow 2026-11-13**, deal `ebfdd7d9-cc4b-422a-ad23-8d4427f274a6`, campaign brief version 2. The current agreement is an unsigned version 1 draft with a USD 125 test principal. The amount and all other commercial values are test inputs. The brief has no pinned deliverables for installment assignment. The proposed first run uses **On completion** to verify the signed record, Brand approval, Stripe Test settlement, and Creator balance readback. Installment acceptance uses a separate fixture with pinned deliverables.

The Owner approves the fixture, test scope, and who may sign using each QA account. Counsel reviews the exact template, consent, typed-signature method, evidence, and retention below. If the approved text changes before signing, generate and review a new version. Migration `20261127000100` lets the approver bind a policy to one deal and agreement version. Verify that migration in Staging before installing the approved policy. Finalize the test draft first and bind the approval to its saved agreement version. Production release requires its own approval.

## Agreement text shown to both QA signers

> **Cosign QA agreement - Staging test only**
>
> The QA Brand and QA Creator identified on this screen are exercising Cosign’s agreement, deliverable review, and payment flows. All work, payment obligations, and usage rights in this test are simulated and confined to Staging. Use synthetic deliverables and Stripe Test data for all activity under this agreement.
>
> The campaign brief, deliverables, deadlines, simulated price, and payment schedule displayed with this agreement are the terms of this test. Review them before signing. The Brand signs and sends this version for review. The Creator reads the same version and chooses whether to countersign. The signed record becomes available to both parties. Work starts through the separate Start work action after both signatures are recorded.
>
> Use the approval and dispute controls for test deliverables only. Brand approval and provider-confirmed test settlement are separate events. Test credits are for balance verification only. Before any change to signed terms takes effect in the test, both parties must review and sign a replacement version. Cosign preserves the earlier record and its status.

## Consent text shown next to the signature

> I confirm that I am authorized to act for the QA account shown. I have reviewed this version and agree to sign and receive it electronically. I intend my typed name to be my signature for this Staging agreement. I can save a copy after both signatures are recorded.

The signer enters a typed name and deliberately checks the consent control. Choose **Sign and send to Creator** as the Brand and confirm the signature as the Creator. Each signer can stop before submitting. Recheck the authenticated party and current version before either write. A change to the version, terms, or signing policy requires the signer to review the updated record and consent again.

## Evidence and retention

- Keep the agreement and campaign versions, exact template/consent/terms and their hashes, QA party roles and account references, both typed names and UTC signing timestamps, and the transaction’s audit and retry records. Keep the evidence bound to the exact deal and version. Payment and verification secrets stay with the provider. Use only synthetic identities and test payment data in acceptance.
- Both authorized parties can retrieve a reproducible signed PDF from the app. Verify the original terms and signatures match on both sides. Verify that another QA account cannot view or download the same agreement.
- Retain the Staging evidence through acceptance. Review it **90 days after the recorded close of the test** and document whether a specific hold or approved restricted cleanup applies. Access remains limited to the parties and any expressly authorized reviewer. Keep deletion scheduling and execution disabled under this approval.

## Configuration for the reviewer

| Field | Proposed value |
| --- | --- |
| `policy_version` | `staging-esign-v1` |
| `legal_template_version` | `staging-qa-agreement-v1` |
| `legal_template` | Exact approved text in “Agreement text shown to both QA signers” |
| `legal_template_sha256` | SHA-256 of the exact approved template text |
| `consent_statement` | Exact approved text in “Consent text shown next to the signature” |
| `consent_statement_sha256` | SHA-256 of the exact approved consent text |
| `signature_kind` | `typed_name` |
| `retention_policy_version` | `staging-signature-evidence-v1` |
| `scope_deal_id` | `ebfdd7d9-cc4b-422a-ad23-8d4427f274a6` |
| `scope_contract_version` | Exact saved agreement version approved for both signers |
| `legal_review_reference` | Written counsel approval linked to `COSIGN-STAGING-ESIGN-20261127-D1` |
| `approved_by_user_id` and `approved_at` | Recorded identity and UTC time of the authorized approval |

Generate the SHA-256 hashes from the approved text when preparing the configuration. The document ID identifies this draft for review. Record the actual written approval in the legal review field after it arrives.

**Owner approval for the Staging fixture**  
You can reply “Approve `COSIGN-STAGING-ESIGN-20261127-D1` for the named Staging QA deal only. The authorized Brand and Creator signers are [names or roles].” You can name yourself for both roles if you are authorized to operate both synthetic accounts.

**Counsel review**  
Confirm the approved template and consent text, signature sufficiency, evidence and retention scope, and approval reference, reviewer, and date. For any later real agreement, review jurisdiction, party disclosures and accessibility of electronic records, applicable consumer consent rules, content rights, remedies, and retention separately. [Cosign counsel review packet](COUNSEL_REVIEW_PACKET.md), [Federal E-SIGN Act, 15 U.S.C. § 7001](https://uscode.house.gov/us/usc/119-124/t15/s7001/), [New Jersey Uniform Electronic Transactions Act](https://pub.njleg.state.nj.us/Bills/2000/PL01/116_.HTM).
