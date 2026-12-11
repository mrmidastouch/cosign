import CryptoKit
import Foundation

@main
enum DealContractSignatureReviewTests {
    private static let dealID = UUID(uuidString: "c8000000-0000-4000-8000-000000000001")!
    private static let campaignID = UUID(uuidString: "c8000000-0000-4000-8000-000000000002")!
    private static let template = "Synthetic sample agreement text for local iOS QA."
    private static let consent = "I agree to sign the sample agreement electronically."
    private static let name = "  Avery Example\n"

    private enum Role: CaseIterable {
        case creator, brand

        func review(_ status: DealContractLifecycleStatus) -> DealContractSignatureReview? {
            switch self {
            case .creator: DealContractSignatureReview(status: status)
            case .brand: DealContractSignatureReview(brandDraft: status)
            }
        }
    }

    static func main() throws {
        for role in Role.allCases {
            let current = try requireReview(role)
            try retainsOnlyTheSameReview(current, role: role)
            try clearsWhenSigningBecomesUnavailable(current, role: role)
            try requiresEachInputForTheCurrentReview(current, role: role)
            verifiesTypedNameBoundaries(current)
        }
        try clearsInputWhenSigningRoleChanges()
        try restoredBrandSendRequiresFreshMatchingInput()
        print("Creator and Brand signature review checks passed for revision changes, consent, stale controls, name bounds, and Brand retry.")
    }

    private static func retainsOnlyTheSameReview(_ current: DealContractSignatureReview, role: Role) throws {
        var draft = signedDraft(for: current)
        let equivalent = try requireReview(role)
        draft.refresh(for: equivalent)
        precondition(draft.signature == name && draft.consentAccepted)
        precondition(draft.confirmedSignature(for: equivalent) == "Avery Example")

        let changes: [(String, [String: Any])] = [
            ("deal", ["deal_id": UUID().uuidString]),
            ("contract version", ["contract_version": 5]),
            ("signing policy", ["signing_policy_version": "qa-policy-v2"]),
            ("commercial terms", ["terms_sha256": hash("Revised commercial terms")]),
            ("template version", ["legal_template_version": "qa-template-v2"]),
            ("template document", ["legal_template": "Changed sample agreement text.",
                                   "legal_template_sha256": hash("Changed sample agreement text.")]),
            ("consent statement", ["consent_statement": "Changed sample consent statement.",
                                   "consent_statement_sha256": hash("Changed sample consent statement.")]),
            ("retention policy", ["retention_policy_version": "qa-retention-v2"]),
            ("signature kind", ["signature_kind": "initials"]),
        ]
        for (label, fields) in changes {
            draft = signedDraft(for: current)
            let revised = try requireReview(role, fields)
            precondition(current != revised, "The review must distinguish a change in \(label).")
            precondition(draft.confirmedSignature(for: revised) == nil, "Input from the earlier review cannot sign \(label).")
            draft.refresh(for: revised)
            precondition(draft.signature.isEmpty && !draft.consentAccepted, "Changing \(label) must reset both inputs.")
            precondition(draft.confirmedSignature(for: current) == nil)
        }
    }

    private static func clearsWhenSigningBecomesUnavailable(_ current: DealContractSignatureReview, role: Role) throws {
        let states: [[String: Any]] = [
            ["contract_state": "sent"],
            ["contract_state": "signed", "deal_stage": "signed_pre_start"],
            ["contract_state": "negotiating"],
            ["contract_state": "brand_review"],
            ["can_sign": false, "can_send": false],
            ["can_sign": false, "can_send": false, "lifecycle_enabled": false, "blocker_code": "legal_approval_required"],
            ["signing_policy_version": ""],
            ["terms_sha256": NSNull()],
            ["legal_template_sha256": NSNull()],
            ["consent_statement": NSNull()],
            ["consent_statement_sha256": NSNull()],
            ["signature_kind": NSNull()],
        ]
        for fields in states {
            let unavailable = try role.review(decodeStatus(role, fields))
            precondition(unavailable == nil, "A non-signable or incomplete status must not create a review.")
            var draft = signedDraft(for: current)
            draft.refresh(for: unavailable)
            precondition(draft.signature.isEmpty && !draft.consentAccepted)
            precondition(draft.confirmedSignature(for: current) == nil)
            draft.refresh(for: current)
            precondition(draft.confirmedSignature(for: current) == nil, "An unavailable review cannot recover earlier input.")
        }
    }

    private static func requiresEachInputForTheCurrentReview(_ current: DealContractSignatureReview, role: Role) throws {
        let next = try requireReview(role, ["contract_version": 5])
        var draft = signedDraft(for: current)
        draft.refresh(for: next)
        draft.consentAccepted = true
        precondition(draft.confirmedSignature(for: next) == nil, "Current consent alone cannot submit.")
        draft.consentAccepted = false
        draft.signature = "  Other Example  "
        precondition(draft.confirmedSignature(for: next) == nil, "A current name alone cannot submit.")
        draft.consentAccepted = true
        precondition(draft.confirmedSignature(for: next) == "Other Example")
        precondition(draft.confirmedSignature(for: current) == nil,
                     "An earlier rendered button cannot use fresh inputs for the current revision.")

        draft.clearInput()
        draft.refresh(for: next)
        precondition(draft.signature.isEmpty && !draft.consentAccepted)
        precondition(draft.confirmedSignature(for: next) == nil)

        var unreviewed = DealContractSignatureDraft()
        unreviewed.signature = name
        unreviewed.consentAccepted = true
        precondition(unreviewed.confirmedSignature(for: current) == nil, "Input without a bound review cannot submit.")
    }

    private static func clearsInputWhenSigningRoleChanges() throws {
        let creatorStatus = try decodeStatus(.creator, ["can_send": true])
        let brandStatus = try decodeStatus(.brand, ["can_sign": true])
        precondition(Role.brand.review(creatorStatus) == nil)
        precondition(Role.creator.review(brandStatus) == nil)
        let creator = try requireReview(.creator)
        let brand = try requireReview(.brand)
        precondition(creator != brand, "Identical evidence must still distinguish the Brand send from the Creator countersign.")
        var draft = signedDraft(for: creator)
        precondition(draft.confirmedSignature(for: brand) == nil)
        draft.refresh(for: brand)
        precondition(draft.signature.isEmpty && !draft.consentAccepted)
    }

    private static func restoredBrandSendRequiresFreshMatchingInput() throws {
        let review = try requireReview(.brand)
        let savedSignature = "Avery Example"
        var restoredDraft = DealContractSignatureDraft()
        restoredDraft.refresh(for: review)
        precondition(restoredDraft.confirmedSignature(for: review) == nil)

        restoredDraft.signature = name
        precondition(restoredDraft.confirmedSignature(for: review) == nil, "Retyping a stored name still requires fresh consent.")
        restoredDraft.consentAccepted = true
        precondition(restoredDraft.confirmedSignature(for: review) == savedSignature)

        restoredDraft.signature = "Other Example"
        precondition(restoredDraft.confirmedSignature(for: review) == "Other Example")
        precondition(restoredDraft.confirmedSignature(for: review) != savedSignature, "A different name cannot resume the stored attempt.")
    }

    private static func verifiesTypedNameBoundaries(_ current: DealContractSignatureReview) {
        var draft = signedDraft(for: current)
        draft.signature = "\t \n"
        precondition(draft.confirmedSignature(for: current) == nil)
        draft.signature = "\n A  Example\t "
        precondition(draft.confirmedSignature(for: current) == "A  Example", "Trim surrounding whitespace only.")
        draft.signature = "A"
        precondition(draft.confirmedSignature(for: current) == "A")

        let sixtyComposedLetters = String(repeating: "e\u{301}", count: 60)
        draft.signature = " " + sixtyComposedLetters + "\n"
        precondition(draft.confirmedSignature(for: current)?.unicodeScalars.count == 120)
        draft.signature = sixtyComposedLetters + "B"
        precondition(draft.confirmedSignature(for: current) == nil,
                     "The 120-character server limit counts Unicode scalars, including combining marks.")
    }

    private static func signedDraft(for review: DealContractSignatureReview) -> DealContractSignatureDraft {
        var draft = DealContractSignatureDraft()
        draft.refresh(for: review)
        draft.signature = name
        draft.consentAccepted = true
        return draft
    }

    private static func requireReview(_ role: Role, _ changes: [String: Any] = [:]) throws -> DealContractSignatureReview {
        let status = try decodeStatus(role, changes)
        guard let review = role.review(status) else {
            preconditionFailure("The complete synthetic \(role) review status must qualify.")
        }
        return review
    }

    private static func decodeStatus(_ role: Role, _ changes: [String: Any]) throws -> DealContractLifecycleStatus {
        let published: [String: Any] = [
            "deal_id": dealID.uuidString, "contract_version": 4,
            "contract_state": role == .brand ? "draft_generated" : "creator_review",
            "deal_stage": "contract_pending", "lifecycle_enabled": true,
            "can_send": role == .brand, "can_review": false, "can_sign": role == .creator, "can_start": false,
            "commercial_terms": ["campaign_id": campaignID.uuidString, "campaign_version": 3, "kind": "ugc"],
            "legal_template_version": "qa-template-v1", "legal_template": template, "legal_template_sha256": hash(template),
            "signing_policy_version": "qa-policy-v1", "consent_statement": consent, "consent_statement_sha256": hash(consent),
            "signature_kind": "typed_name", "retention_policy_version": "qa-retention-v1", "terms_sha256": hash("Original commercial terms"),
        ]
        let payload = try JSONSerialization.data(withJSONObject: published.merging(changes) { _, updated in updated })
        return try JSONDecoder().decode(DealContractLifecycleStatus.self, from: payload)
    }

    private static func hash(_ message: String) -> String {
        SHA256.hash(data: Data(message.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
