import Foundation

/// Keeps Staging and Production bound to their own Supabase endpoint while
/// allowing the planned, environment-specific branded hostnames after DNS and
/// provider callback configuration are accepted.
enum SupabaseBackendHostPolicy {
    static let stagingProjectHost = "uezrfdruqotvwzlzglqi.supabase.co"
    static let stagingCustomHost = "auth-staging.join-cosign.com"
    static let productionProjectHost = "hecmarjdbxnconcipnxp.supabase.co"
    static let productionCustomHost = "auth.join-cosign.com"

    static func isStagingHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
        return host == stagingProjectHost || host == stagingCustomHost
    }

    static func isProductionHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
        return host == productionProjectHost || host == productionCustomHost
    }

    static func isStagingOrigin(_ value: String?) -> Bool {
        guard let value, let endpoint = URLComponents(string: value), endpoint.scheme == "https",
              let host = endpoint.host, isStagingHost(host),
              endpoint.user == nil, endpoint.password == nil, endpoint.port == nil,
              endpoint.path.isEmpty || endpoint.path == "/",
              endpoint.query == nil, endpoint.fragment == nil else { return false }
        return true
    }

    static func environmentMatches(host rawHost: String, environment: String) -> Bool {
        let host = rawHost.lowercased()
        if isProductionHost(host) { return environment == "production" }
        if host == stagingCustomHost { return environment == "staging" }
        if environment == "production" { return false }
        // Preserve existing local/QA behavior for the default Staging host and
        // explicitly configured non-production development endpoints.
        return true
    }
}

enum BrandBusinessVerificationMode: String {
    case sandbox
    case live

    static func workspaceMode(info: [String: Any]) -> Self? {
        guard info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production" else { return .sandbox }
        guard let value = info["COSIGN_SUPABASE_URL"] as? String,
              let endpoint = URLComponents(string: value), endpoint.scheme == "https",
              let host = endpoint.host, SupabaseBackendHostPolicy.isProductionHost(host),
              endpoint.user == nil, endpoint.password == nil, endpoint.port == nil,
              endpoint.path.isEmpty || endpoint.path == "/",
              endpoint.query == nil, endpoint.fragment == nil else { return nil }
        return .live
    }

    static func liveStartEnabled(info: [String: Any]) -> Bool {
        let flag = info["COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE"]
        return workspaceMode(info: info) == .live && (flag as? String == "YES" || flag as? Bool == true)
    }

    var statusRPC: String {
        self == .live ? "get_my_brand_business_verification_live_status" : "get_my_brand_business_verification_status"
    }

    var startFunction: String {
        self == .live ? "brand-business-verification-live" : "brand-business-verification"
    }

    func acceptsProvider(_ code: String?) -> Bool {
        guard let code else { return true }
        return self == .live ? code == "persona_production" : code != "persona_production"
    }
}

enum NativeWorkspaceAvailability {
    static let releaseFlag = "COSIGN_ENABLE_IOS_WORKSPACES"

    static func productionEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        guard backendConfigured, info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production",
              info[releaseFlag] as? String == "YES",
              let value = info["COSIGN_SUPABASE_URL"] as? String,
              let endpoint = URLComponents(string: value), endpoint.scheme == "https",
              let host = endpoint.host, SupabaseBackendHostPolicy.isProductionHost(host),
              endpoint.user == nil, endpoint.password == nil, endpoint.port == nil,
              endpoint.path.isEmpty || endpoint.path == "/",
              endpoint.query == nil, endpoint.fragment == nil else { return false }
        return true
    }

    static func deskEnabled(previewFlag: String, info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return productionEnabled(info: info, backendConfigured: backendConfigured)
        case "development", "staging":
            let value = info[previewFlag]
            return value as? String == "YES" || value as? Bool == true
        default:
            return false
        }
    }
}

enum NativeProductAnalyticsCollection {
    static let releaseFlag = "COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES"
                && NativeWorkspaceAvailability.productionEnabled(info: info, backendConfigured: backendConfigured)
        case "staging", "development":
            return backendConfigured
        default:
            return false
        }
    }
}

enum NativeBrandBillingRecords {
    static let flag = "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        guard backendConfigured, info[flag] as? String == "YES" else { return false }
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return NativeWorkspaceAvailability.productionEnabled(info: info, backendConfigured: backendConfigured)
        case "staging":
            guard SupabaseBackendHostPolicy.isStagingOrigin(info["COSIGN_SUPABASE_URL"] as? String) else { return false }
            return NativeWorkspaceAvailability.deskEnabled(
                previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW", info: info, backendConfigured: backendConfigured
            )
        default:
            return false
        }
    }
}

enum NativeDealPaymentRecords {
    static let flag = "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        guard backendConfigured, info[flag] as? String == "YES" else { return false }
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return NativeCampaignMarketplace.isEnabled(.creatorDealBrief, info: info, backendConfigured: backendConfigured)
        case "staging":
            return SupabaseBackendHostPolicy.isStagingOrigin(info["COSIGN_SUPABASE_URL"] as? String)
        default:
            return false
        }
    }
}

enum NativeCampaignMarketplace {
    static let releaseFlag = "COSIGN_ENABLE_IOS_MARKETPLACE"

    enum Surface: CaseIterable {
        case creatorBoard, brandCampaigns, brandCreators, publicBrandCampaigns, publicCampaignLink
        case creatorDeals, creatorDealBrief

        var previewFlags: [String] {
            switch self {
            case .creatorBoard: ["COSIGN_ENABLE_BOARD_PREVIEW"]
            case .brandCampaigns: ["COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW"]
            case .brandCreators: ["COSIGN_ENABLE_BRAND_CREATORS_PREVIEW"]
            case .publicBrandCampaigns: ["COSIGN_ENABLE_PUBLIC_BRAND_CAMPAIGNS_PREVIEW", "COSIGN_ENABLE_BOARD_PREVIEW"]
            case .publicCampaignLink: []
            case .creatorDeals: ["COSIGN_ENABLE_CREATOR_DEALS_PREVIEW"]
            case .creatorDealBrief: ["COSIGN_ENABLE_CREATOR_DEALS_PREVIEW", "COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW"]
            }
        }
    }

    static func isEnabled(_ surface: Surface, info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES" && NativeWorkspaceAvailability.productionEnabled(
                info: info, backendConfigured: backendConfigured
            )
        case "development", "staging":
            return surface.previewFlags.allSatisfy { flag in
                info[flag] as? String == "YES" || info[flag] as? Bool == true
            }
        default:
            return false
        }
    }
}

enum NativeBrandCreatorRanking {
    static let releaseFlag = "COSIGN_ENABLE_IOS_BRAND_CREATOR_RANKING"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES"
                && NativeCampaignMarketplace.isEnabled(.brandCreators, info: info, backendConfigured: backendConfigured)
        case "development", "staging":
            let value = info["COSIGN_ENABLE_BRAND_CREATOR_BRIEF_RANKING_PREVIEW"]
            return value as? String == "YES" || value as? Bool == true
        default:
            return false
        }
    }
}

enum NativeDealCommunication {
    static let releaseFlag = "COSIGN_ENABLE_IOS_DEAL_COMMUNICATION"

    enum Surface: CaseIterable {
        case creatorConversation, creatorRoom, brandInbox, brandRoom

        var previewFlag: String {
            switch self {
            case .creatorConversation: "COSIGN_ENABLE_DEAL_CHAT_PREVIEW"
            case .creatorRoom: "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW"
            case .brandInbox: "COSIGN_ENABLE_BRAND_INBOX_PREVIEW"
            case .brandRoom: "COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW"
            }
        }

        var marketplaceSurface: NativeCampaignMarketplace.Surface {
            switch self {
            case .creatorConversation, .creatorRoom: .creatorDealBrief
            case .brandInbox, .brandRoom: .brandCampaigns
            }
        }
    }

    static func isEnabled(_ surface: Surface, info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES" && NativeCampaignMarketplace.isEnabled(
                surface.marketplaceSurface, info: info, backendConfigured: backendConfigured
            )
        case "development", "staging":
            let value = info[surface.previewFlag]
            return value as? String == "YES" || value as? Bool == true
        default:
            return false
        }
    }
}

enum NativeDealAgreements {
    static let releaseFlag = "COSIGN_ENABLE_IOS_DEAL_AGREEMENTS"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production" &&
            info[releaseFlag] as? String == "YES" &&
            NativeCampaignMarketplace.isEnabled(.creatorDealBrief, info: info, backendConfigured: backendConfigured)
    }
}

enum NativeDealCompletion {
    static let releaseFlag = "COSIGN_ENABLE_IOS_DEAL_COMPLETION"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "production" &&
            info[releaseFlag] as? String == "YES" &&
            NativeCampaignMarketplace.isEnabled(.creatorDealBrief, info: info, backendConfigured: backendConfigured)
    }
}

enum NativeCreatorCommunity {
    static let releaseFlag = "COSIGN_ENABLE_IOS_CREATOR_COMMUNITY"

    enum Surface {
        case friends, circles
    }

    static func isEnabled(_ surface: Surface, info: [String: Any], backendConfigured: Bool) -> Bool {
        let schemaReady = info["COSIGN_CREATOR_CIRCLES_SCHEMA_READY"] as? String == "YES"
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES"
                && NativeWorkspaceAvailability.productionEnabled(info: info, backendConfigured: backendConfigured)
                && (surface == .friends || schemaReady)
        case "development", "staging":
            let preview = info["COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW"]
            if surface == .friends {
                return preview as? String == "YES" || preview as? Bool == true
            }
            return preview as? String == "YES" && schemaReady
                && info["COSIGN_ENABLE_CREATOR_CIRCLES_PREVIEW"] as? String == "YES"
        default:
            return false
        }
    }
}

enum NativePublicContentReporting {
    static let releaseFlag = "COSIGN_ENABLE_IOS_CONTENT_REPORTS"
    static let previewFlag = "COSIGN_ENABLE_CONTENT_REPORTS_PREVIEW"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES" && NativeWorkspaceAvailability.productionEnabled(
                info: info, backendConfigured: backendConfigured
            )
        case "development", "staging":
            return backendConfigured && info[previewFlag] as? String == "YES"
        default:
            return false
        }
    }
}

enum NativeDealDeliverables {
    static let releaseFlag = "COSIGN_ENABLE_IOS_DEAL_DELIVERABLES"

    enum Surface: CaseIterable {
        case creator, brand
    }

    static func isEnabled(_ surface: Surface, info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            let marketplace: NativeCampaignMarketplace.Surface = surface == .creator ? .creatorDealBrief : .brandCampaigns
            return info[releaseFlag] as? String == "YES" && NativeCampaignMarketplace.isEnabled(
                marketplace, info: info, backendConfigured: backendConfigured
            )
        case "development", "staging":
            let value = info["COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW"]
            guard value as? String == "YES" || value as? Bool == true else { return false }
            switch surface {
            case .creator:
                return NativeCampaignMarketplace.isEnabled(
                    .creatorDealBrief, info: info, backendConfigured: backendConfigured
                )
            case .brand:
                return NativeDealCommunication.isEnabled(
                    .brandInbox, info: info, backendConfigured: backendConfigured
                )
            }
        default:
            return false
        }
    }
}

enum NativeInAppNotifications {
    static let releaseFlag = "COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS"
    static let previewFlag = "COSIGN_ENABLE_NOTIFICATIONS_PREVIEW"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        NativeWorkspaceAvailability.deskEnabled(
            previewFlag: previewFlag, info: info, backendConfigured: backendConfigured
        ) && (info["COSIGN_BACKEND_ENVIRONMENT"] as? String != "production" ||
              info[releaseFlag] as? String == "YES")
    }
}

enum NativeNotificationPreferences {
    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return NativeInAppNotifications.isEnabled(info: info, backendConfigured: backendConfigured)
        case "development", "staging":
            return info[NativeInAppNotifications.previewFlag] as? String == "YES"
                && info["COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW"] as? String == "YES"
        default:
            return false
        }
    }
}

enum NativePushRegistrationAvailability {
    static let releaseFlag = "COSIGN_ENABLE_IOS_PUSH_REGISTRATION"

    static func isEnabled(info: [String: Any], backendConfigured: Bool) -> Bool {
        switch info["COSIGN_BACKEND_ENVIRONMENT"] as? String {
        case "production":
            return info[releaseFlag] as? String == "YES"
                && NativeInAppNotifications.isEnabled(info: info, backendConfigured: backendConfigured)
        case "development", "staging":
            return true
        default:
            return false
        }
    }
}
