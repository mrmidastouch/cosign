import Foundation

struct OnboardingValidationIssue: Equatable {
    let field: String
    let message: String
}

struct OnboardingValidationError: Error {
    let issues: [OnboardingValidationIssue]
}

enum OnboardingValidation {
    // Form guidance only. Database constraints and authenticated completion
    // operations remain authoritative for persistent state.
    static func identity(handle: String, displayName: String) -> [OnboardingValidationIssue] {
        var issues: [OnboardingValidationIssue] = []
        let handleLength = handle.trimmed.unicodeScalars.count
        let nameLength = displayName.trimmed.unicodeScalars.count

        if !(1...80).contains(handleLength) {
            issues.append(.init(field: "handle", message: "Enter a handle of 1–80 characters."))
        }
        if !(1...120).contains(nameLength) {
            issues.append(.init(field: "displayName", message: "Enter a name of 1–120 characters."))
        }
        return issues
    }

    static func creator(
        _ fields: CreatorOnboardingDraftFields,
        screen: String
    ) -> [OnboardingValidationIssue] {
        switch screen {
        case "CON-ONB-001":
            return [] // Identity is validated before this draft exists.
        case "CON-ONB-002":
            return required(fields.experience, field: "experience", label: "your experience")
                + campaignTypes(fields.campaignTypes)
        case "CON-ONB-003":
            return count(fields.niches, field: "niches", label: "niches", minimum: 1, maximum: 5)
                + count(
                    fields.creativeSignature,
                    field: "creative_signature",
                    label: "Creative Signature traits",
                    minimum: 3,
                    maximum: 5
                )
        case "CON-ONB-004":
            var issues = count(
                fields.workExampleURLs,
                field: "work_example_urls",
                label: "work examples",
                minimum: 3,
                maximum: 6
            )
            for (index, value) in fields.workExampleURLs.enumerated()
                where !value.trimmed.isEmpty && !isWebURL(value) {
                issues.append(.init(
                    field: "work_example_urls.\(index)",
                    message: "Enter a valid web link starting with http:// or https://."
                ))
            }
            return issues
        case "CON-ONB-005":
            return creator(fields, screen: "CON-ONB-002")
                + creator(fields, screen: "CON-ONB-003")
                + creator(fields, screen: "CON-ONB-004")
        default:
            return [.init(field: "current_screen", message: "Choose a valid creator setup step.")]
        }
    }

    static func brand(
        _ fields: BrandOnboardingDraftFields,
        screen: String
    ) -> [OnboardingValidationIssue] {
        switch screen {
        case "BR-ONB-001":
            var issues = required(fields.logoPath, field: "logo_path", label: "a brand logo")
                + required(fields.workEmail, field: "work_email", label: "a work email")
                + required(fields.industry, field: "industry", label: "an industry or focus")
                + required(fields.about, field: "about", label: "an about description")
            if let email = fields.workEmail, !email.trimmed.isEmpty,
               email.trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil {
                issues.append(.init(field: "work_email", message: "Enter a valid work email address."))
            }
            if fields.yearsInBusiness.map({ $0 < 0 }) ?? true {
                issues.append(.init(
                    field: "years_in_business",
                    message: "Enter years in business as zero or more."
                ))
            }
            if let website = fields.website, !website.trimmed.isEmpty, !isWebURL(website) {
                issues.append(.init(
                    field: "website",
                    message: "Enter a valid website starting with http:// or https://."
                ))
            }
            return issues
        case "BR-ONB-002":
            return campaignTypes(fields.campaignTypes)
                + required(fields.partnershipGoal, field: "partnership_goal", label: "a partnership goal")
        case "BR-ONB-003":
            return brand(fields, screen: "BR-ONB-001")
                + brand(fields, screen: "BR-ONB-002")
        default:
            return [.init(field: "current_screen", message: "Choose a valid brand setup step.")]
        }
    }

    static func toggleCreativeSignatureTrait(
        _ values: [String],
        trait: String
    ) -> (values: [String], limitReached: Bool) {
        if values.contains(trait) {
            return (values.filter { $0 != trait }, false)
        }
        if values.count >= 5 {
            return (values, true)
        }
        return (values + [trait], false)
    }

    private static func required(
        _ value: String?,
        field: String,
        label: String
    ) -> [OnboardingValidationIssue] {
        value?.trimmed.isEmpty == false ? [] : [.init(field: field, message: "Enter \(label).")]
    }

    private static func campaignTypes(_ values: [String]) -> [OnboardingValidationIssue] {
        if values.isEmpty {
            return [.init(field: "campaign_types", message: "Choose at least one campaign type.")]
        }
        let allowed: Set<String> = ["tiktok_shop", "ugc", "meta_ads"]
        return values.allSatisfy(allowed.contains) && Set(values).count == values.count
            ? []
            : [.init(field: "campaign_types", message: "Choose from TikTok Shop, UGC, and Meta Ads.")]
    }

    private static func count(
        _ values: [String],
        field: String,
        label: String,
        minimum: Int,
        maximum: Int
    ) -> [OnboardingValidationIssue] {
        let populated = values.filter { !$0.trimmed.isEmpty }.count
        return (minimum...maximum).contains(populated) && values.count <= maximum
            ? []
            : [.init(field: field, message: "Choose \(minimum)–\(maximum) \(label).")]
    }

    private static func isWebURL(_ value: String) -> Bool {
        guard let parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else { return false }
        return parts.host?.isEmpty == false
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
