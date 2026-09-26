import Foundation
import Supabase

enum BrandContractState: String, Decodable {
    case draftGenerated = "draft_generated"
    case brandReview = "brand_review"
    case sent
    case creatorReview = "creator_review"
    case negotiating
    case superseded
    case signed
    case withdrawnPreStart = "withdrawn_pre_start"
    case voided
    case completedArchive = "completed_archive"

    var title: String {
        switch self {
        case .draftGenerated: "Unsent draft"
        case .brandReview: "Brand review"
        case .sent: "Sent to Creator"
        case .creatorReview: "Creator review"
        case .negotiating: "In discussion"
        case .superseded: "Superseded"
        case .signed: "Signed"
        case .withdrawnPreStart: "Withdrawn"
        case .voided: "Voided"
        case .completedArchive: "Archived"
        }
    }
}

enum BrandContractDealStage: String, Decodable {
    case acceptedOrOutreach = "accepted_or_outreach"
    case contractPending = "contract_pending"
    case signedPreStart = "signed_pre_start"
    case inProgress = "in_progress"
    case creatorMarkedComplete = "creator_marked_complete"
    case brandDispute = "brand_dispute"
    case approved
    case paymentDue = "payment_due"
    case paymentInProgress = "payment_in_progress"
    case completed
    case readOnlyArchive = "read_only_archive"

    var isEditableDraft: Bool {
        self == .acceptedOrOutreach || self == .contractPending
    }
}

enum BrandContractPaymentSchedule: String, CaseIterable, Decodable, Identifiable {
    case weekly
    case biweekly
    case monthly
    case onCompletion = "on_completion"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .weekly: "Weekly"
        case .biweekly: "Bi-weekly"
        case .monthly: "Monthly"
        case .onCompletion: "On completion"
        }
    }
}

struct BrandContractCard: Decodable, Identifiable {
    let deal_id: UUID
    let creator_profile_id: UUID
    let creator_handle: String
    let creator_display_name: String
    let campaign_kind: CosignCampaignType
    let campaign_title: String?
    let flat_pay_minor: Int64?
    let currency_code: String?
    let commission_terms: String?
    let deliverables_summary: String?
    let due_at: String?
    let deal_stage: BrandContractDealStage
    let contract_version: Int
    let contract_state: BrandContractState
    let payment_schedule: BrandContractPaymentSchedule?
    let additional_terms: String?
    let accepted_at: String

    var id: UUID { deal_id }

    var isEditableDraft: Bool {
        contract_state == .draftGenerated && deal_stage.isEditableDraft
    }
}

struct BrandContractCursor {
    let acceptedAt: String
    let dealID: UUID
}

struct BrandContractPage {
    let contracts: [BrandContractCard]
    let nextCursor: BrandContractCursor?
}

struct BrandContractDraftAttempt: Equatable {
    let dealID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let paymentSchedule: BrandContractPaymentSchedule
    let additionalTerms: String
}

struct BrandContractDraftSaveResult: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: BrandContractState
    let payment_schedule: BrandContractPaymentSchedule
    let additional_terms: String?
}

struct BrandContractTemplate: Decodable, Identifiable, Equatable {
    let template_id: UUID
    let name: String
    let campaign_kind: CosignCampaignType
    let payment_schedule: BrandContractPaymentSchedule
    let additional_terms: String?
    let version: Int
    let created_at: String
    let updated_at: String

    var id: UUID { template_id }
}

struct BrandContractTemplateCursor {
    let updatedAt: String
    let templateID: UUID
}

struct BrandContractTemplatePage {
    let templates: [BrandContractTemplate]
    let nextCursor: BrandContractTemplateCursor?
}

struct BrandContractTemplateSaveAttempt: Equatable {
    let workspaceID: UUID
    let templateID: UUID?
    let expectedVersion: Int
    let requestID: UUID
    let name: String
    let campaignKind: CosignCampaignType
    let paymentSchedule: BrandContractPaymentSchedule
    let additionalTerms: String
}

enum BrandContractTemplateError: Error, Equatable {
    case invalidPage
    case invalidInput
    case mismatchedResult
    case conflict
    case duplicateName
    case unavailable
    case retryable

    var userMessage: String {
        switch self {
        case .invalidPage: "Saved terms could not be loaded."
        case .invalidInput: "Check the name, payment schedule, and 5,000-character extra-terms limit."
        case .mismatchedResult: "Cosign could not confirm the saved terms."
        case .conflict: "This template changed in another session. Reload it before saving again."
        case .duplicateName: "A template with this name and campaign category already exists."
        case .unavailable: "This Brand workspace or template is no longer available."
        case .retryable: "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .duplicateName, .unavailable: true
        case .invalidPage, .mismatchedResult, .retryable: false
        }
    }

    static func mapped(_ error: Error) -> BrandContractTemplateError {
        if let error = error as? BrandContractTemplateError { return error }
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023": .invalidInput
        case "23505": .duplicateName
        case "40001": .conflict
        case "42501": .unavailable
        default: .retryable
        }
    }
}

enum BrandContractsError: Error, Equatable {
    case invalidPage
    case invalidInput
    case mismatchedResult
    case conflict
    case unavailable
    case notEditable
    case retryable

    var userMessage: String {
        switch self {
        case .invalidPage: "The contract list could not be loaded."
        case .invalidInput: "Check the payment schedule and keep extra terms under 5,000 characters."
        case .mismatchedResult: "Cosign could not confirm the contract draft."
        case .conflict: "This draft changed in another session. The latest version is being loaded."
        case .unavailable: "This Brand workspace or contract is no longer available."
        case .notEditable: "This contract is no longer an editable unsent draft."
        case .retryable: "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidInput, .conflict, .unavailable, .notEditable: true
        case .invalidPage, .mismatchedResult, .retryable: false
        }
    }

    static func mapped(_ error: Error) -> BrandContractsError {
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023": .invalidInput
        case "23505", "40001": .conflict
        case "42501": .unavailable
        case "55000": .notEditable
        default: .retryable
        }
    }
}

private struct BrandContractListParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandContractDraftParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
    let p_payment_schedule: String
    let p_additional_terms: String
}

private struct BrandContractTemplateListParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandContractTemplateSaveParameters: Encodable {
    let p_workspace_id: UUID
    let p_template_id: UUID?
    let p_expected_version: Int
    let p_request_id: UUID
    let p_name: String
    let p_campaign_kind: String
    let p_payment_schedule: String
    let p_additional_terms: String
}

enum BrandContractsService {
    static func listTemplates(
        workspaceID: UUID,
        before: BrandContractTemplateCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandContractTemplatePage {
        guard (1...49).contains(limit) else {
            throw BrandContractTemplateError.invalidPage
        }
        if let before, !validTimestamp(before.updatedAt) {
            throw BrandContractTemplateError.invalidPage
        }
        let rows: [BrandContractTemplate] = try await CosignBackend.client
            .rpc("list_brand_contract_templates", params: BrandContractTemplateListParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.updatedAt,
                p_before_id: before?.templateID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.version > 0 && row.name == row.name.trimmingCharacters(in: .whitespacesAndNewlines)
                && (1...80).contains(row.name.unicodeScalars.count)
                && (row.additional_terms.map { $0.unicodeScalars.count <= 5000 } ?? true)
                && validTimestamp(row.created_at) && validTimestamp(row.updated_at)
        }) else { throw BrandContractTemplateError.mismatchedResult }

        let templates = Array(rows.prefix(limit))
        let next = rows.count > limit ? templates.last.map {
            BrandContractTemplateCursor(updatedAt: $0.updated_at, templateID: $0.template_id)
        } : nil
        return BrandContractTemplatePage(templates: templates, nextCursor: next)
    }

    static func saveTemplate(
        _ attempt: BrandContractTemplateSaveAttempt
    ) async throws -> BrandContractTemplate {
        let name = attempt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = attempt.additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ((attempt.templateID == nil && attempt.expectedVersion == 0)
            || (attempt.templateID != nil && attempt.expectedVersion > 0)),
            (1...80).contains(name.unicodeScalars.count),
            terms.unicodeScalars.count <= 5000 else {
            throw BrandContractTemplateError.invalidInput
        }
        let rows: [BrandContractTemplate] = try await CosignBackend.client
            .rpc("save_brand_contract_template", params: BrandContractTemplateSaveParameters(
                p_workspace_id: attempt.workspaceID,
                p_template_id: attempt.templateID,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID,
                p_name: name,
                p_campaign_kind: attempt.campaignKind.rawValue,
                p_payment_schedule: attempt.paymentSchedule.rawValue,
                p_additional_terms: terms
            ))
            .execute()
            .value
        guard rows.count == 1, let row = rows.first,
              row.template_id == (attempt.templateID ?? row.template_id),
              row.version == attempt.expectedVersion + 1,
              row.name == name,
              row.campaign_kind == attempt.campaignKind,
              row.payment_schedule == attempt.paymentSchedule,
              row.additional_terms == (terms.isEmpty ? nil : terms),
              validTimestamp(row.created_at), validTimestamp(row.updated_at) else {
            throw BrandContractTemplateError.mismatchedResult
        }
        return row
    }

    static func list(
        workspaceID: UUID,
        before: BrandContractCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandContractPage {
        guard (1...49).contains(limit) else { throw BrandContractsError.invalidPage }
        if let before, !validTimestamp(before.acceptedAt) {
            throw BrandContractsError.invalidPage
        }
        let rows: [BrandContractCard] = try await CosignBackend.client
            .rpc("list_brand_contract_cards", params: BrandContractListParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.acceptedAt,
                p_before_id: before?.dealID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.contract_version > 0 && (row.flat_pay_minor.map { $0 >= 0 } ?? true)
                && !row.creator_handle.isEmpty && !row.creator_display_name.isEmpty
                && row.creator_handle.unicodeScalars.count <= 64
                && row.creator_display_name.unicodeScalars.count <= 120
                && validTimestamp(row.accepted_at)
                && (row.due_at.map(validTimestamp) ?? true)
                && (row.currency_code.map { $0.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil } ?? true)
                && (row.campaign_title.map { $0.unicodeScalars.count <= 160 } ?? true)
                && (row.commission_terms.map { $0.unicodeScalars.count <= 4000 } ?? true)
                && (row.deliverables_summary.map { $0.unicodeScalars.count <= 4000 } ?? true)
                && (row.additional_terms.map { $0.unicodeScalars.count <= 5000 } ?? true)
        }) else { throw BrandContractsError.mismatchedResult }

        let contracts = Array(rows.prefix(limit))
        let next = rows.count > limit ? contracts.last.map {
            BrandContractCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id)
        } : nil
        return BrandContractPage(contracts: contracts, nextCursor: next)
    }

    static func saveDraft(
        _ attempt: BrandContractDraftAttempt
    ) async throws -> Int {
        let terms = attempt.additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
        guard attempt.expectedVersion > 0, terms.unicodeScalars.count <= 5000 else {
            throw BrandContractsError.invalidInput
        }
        let rows: [BrandContractDraftSaveResult] = try await CosignBackend.client
            .rpc("save_brand_contract_draft_terms", params: BrandContractDraftParameters(
                p_deal_id: attempt.dealID,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID,
                p_payment_schedule: attempt.paymentSchedule.rawValue,
                p_additional_terms: terms
            ))
            .execute()
            .value
        guard rows.count == 1, let row = rows.first,
              row.deal_id == attempt.dealID,
              row.contract_version == attempt.expectedVersion + 1,
              row.contract_state == .draftGenerated,
              row.payment_schedule == attempt.paymentSchedule,
              row.additional_terms == (terms.isEmpty ? nil : terms) else {
            throw BrandContractsError.mismatchedResult
        }
        return row.contract_version
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
