import Foundation

@main
enum BrandWorkEmailVerificationPreviewPolicyTests {
    static func main() async throws {
        checkProductionOptIn()
        checkPreviewIsolation()
        try await checkRetry()
        print("Brand work-email Release/Preview policy and verification retry checks passed.")
    }

    private static func checkProductionOptIn() {
        let projectURL = "https://hecmarjdbxnconcipnxp.supabase.co"
        let brandedURL = "https://auth.join-cosign.com"

        for url in [projectURL, brandedURL] {
            let authInfo = productionInfo(url: url)
            let productionAuthAvailable = NativeWorkspaceAvailability.productionEnabled(
                info: authInfo, backendConfigured: true
            )
            precondition(productionAuthAvailable, "The validated Production workspace gate should accept \(url).")
            precondition(
                !BrandWorkEmailVerificationAvailability.isEnabled(
                    info: authInfo, productionAuthAvailable: productionAuthAvailable
                ),
                "Release work-email verification must default off without its dedicated opt-in."
            )

            var enabledInfo = authInfo
            enabledInfo["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = "YES"
            precondition(
                BrandWorkEmailVerificationAvailability.isEnabled(
                    info: enabledInfo,
                    productionAuthAvailable: productionAuthAvailable
                ),
                "The exact Release opt-in should enable work-email verification after validated Production Auth."
            )
        }

        var base = productionInfo(url: projectURL)
        base["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = "YES"
        precondition(
            !BrandWorkEmailVerificationAvailability.isEnabled(
                info: base, productionAuthAvailable: false
            ),
            "The work-email flag must not bypass the existing validated Production Auth requirement."
        )
        precondition(BrandWorkEmailVerificationAvailability.isEnabled(
            info: base, productionAuthAvailable: true
        ), "The exact Release opt-in should work when Production Auth is validated.")

        for value: Any in ["NO", "yes", "true", true, 1] {
            var missingOptIn = base
            missingOptIn["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = value
            precondition(
                !BrandWorkEmailVerificationAvailability.isEnabled(
                    info: missingOptIn, productionAuthAvailable: true
                ),
                "Release must require the exact YES string, got \(value)."
            )
        }

        var workspaceDisabled = base
        workspaceDisabled["COSIGN_ENABLE_IOS_WORKSPACES"] = "NO"
        precondition(
            !BrandWorkEmailVerificationAvailability.isEnabled(
                info: workspaceDisabled,
                productionAuthAvailable: NativeWorkspaceAvailability.productionEnabled(
                    info: workspaceDisabled, backendConfigured: true
                )
            ),
            "Release work-email verification must remain closed when Production workspaces are closed."
        )

        for url in [
            "https://uezrfdruqotvwzlzglqi.supabase.co",
            "https://auth-staging.join-cosign.com",
            "https://auth.join-cosign.com.evil.example",
            "http://auth.join-cosign.com",
            "https://auth.join-cosign.com:443",
            "https://auth.join-cosign.com/path",
            "https://auth.join-cosign.com/?next=/",
            "https://user@auth.join-cosign.com",
            "https://auth.join-cosign.com#fragment",
        ] {
            var invalidHost = productionInfo(url: url)
            invalidHost["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = "YES"
            let productionAuthAvailable = NativeWorkspaceAvailability.productionEnabled(
                info: invalidHost, backendConfigured: true
            )
            precondition(!productionAuthAvailable, "The workspace gate accepted an invalid Production URL: \(url)")
            precondition(
                !BrandWorkEmailVerificationAvailability.isEnabled(
                    info: invalidHost, productionAuthAvailable: productionAuthAvailable
                ),
                "Work-email verification must inherit Production host validation: \(url)"
            )
        }

        let missingBackend = base
        precondition(
            !BrandWorkEmailVerificationAvailability.isEnabled(
                info: missingBackend,
                productionAuthAvailable: NativeWorkspaceAvailability.productionEnabled(
                    info: missingBackend, backendConfigured: false
                )
            ),
            "A missing configured Production client must keep the Release feature off."
        )
    }

    private static func checkPreviewIsolation() {
        let stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co"
        var stagingInfo: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": stagingURL,
            "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW": "YES",
            "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION": "NO",
            "COSIGN_ENABLE_IOS_WORKSPACES": "NO",
        ]
        precondition(BrandWorkEmailVerificationAvailability.isEnabled(
            info: stagingInfo, productionAuthAvailable: false
        ), "The Staging Preview flag should work independently from Release and Production Auth.")

        var missingPreview = stagingInfo
        missingPreview["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = "YES"
        missingPreview.removeValue(forKey: "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW")
        precondition(!BrandWorkEmailVerificationAvailability.isEnabled(
            info: missingPreview, productionAuthAvailable: true
        ), "Staging Preview must default off without its own feature flag.")
        for value: Any in ["NO", true, 1] {
            var disabledPreview = stagingInfo
            disabledPreview["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW"] = value
            precondition(!BrandWorkEmailVerificationAvailability.isEnabled(
                info: disabledPreview, productionAuthAvailable: true
            ), "Staging Preview must require its own enabled string flag.")
        }

        for previewFlag in ["YES", "TRUE", "1"] {
            var acceptedPreview = stagingInfo
            acceptedPreview["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW"] = previewFlag
            precondition(BrandWorkEmailVerificationAvailability.isEnabled(
                info: acceptedPreview, productionAuthAvailable: false
            ), "Staging Preview should accept the supported value \(previewFlag).")
        }

        for url in [
            "https://auth-staging.join-cosign.com",
            stagingURL + "/",
        ] {
            stagingInfo["COSIGN_SUPABASE_URL"] = url
            precondition(BrandWorkEmailVerificationAvailability.isEnabled(
                info: stagingInfo, productionAuthAvailable: false
            ), "Staging Preview should allow its exact approved endpoint: \(url)")
        }
        for url in [
            "http://uezrfdruqotvwzlzglqi.supabase.co",
            "https://auth.join-cosign.com",
            "https://uezrfdruqotvwzlzglqi.supabase.co:443",
            "https://uezrfdruqotvwzlzglqi.supabase.co/rest/v1",
            "https://uezrfdruqotvwzlzglqi.supabase.co?apikey=not-allowed",
            "https://uezrfdruqotvwzlzglqi.supabase.co#fragment",
            "https://user@uezrfdruqotvwzlzglqi.supabase.co",
        ] {
            stagingInfo["COSIGN_SUPABASE_URL"] = url
            precondition(!BrandWorkEmailVerificationAvailability.isEnabled(
                info: stagingInfo, productionAuthAvailable: false
            ), "Staging Preview accepted an invalid URL: \(url)")
        }

        var developmentInfo: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "development",
            "COSIGN_SUPABASE_URL": "http://localhost:54321",
            "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW": "YES",
        ]
        precondition(BrandWorkEmailVerificationAvailability.isEnabled(
            info: developmentInfo, productionAuthAvailable: false
        ), "Development Preview should remain available on the supported local endpoint.")
        developmentInfo["COSIGN_SUPABASE_URL"] = "http://localhost:54322"
        precondition(!BrandWorkEmailVerificationAvailability.isEnabled(
            info: developmentInfo, productionAuthAvailable: false
        ), "Development Preview must require the supported local Supabase port.")

        for environment in ["production", "", "qa"] {
            var unsupportedEnvironment = stagingInfo
            unsupportedEnvironment["COSIGN_BACKEND_ENVIRONMENT"] = environment
            unsupportedEnvironment["COSIGN_SUPABASE_URL"] = stagingURL
            unsupportedEnvironment["COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"] = "NO"
            precondition(!BrandWorkEmailVerificationAvailability.isEnabled(
                info: unsupportedEnvironment, productionAuthAvailable: false
            ), "Preview flags must not open environment \(environment).")
        }
    }

    private static func productionInfo(url: String) -> [String: Any] {
        [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_SUPABASE_URL": url,
        ]
    }

    private static func checkRetry() async throws {
        var calls = 0
        try await BrandWorkEmailVerificationRetryPolicy.verify { calls += 1 }
        precondition(calls == 1)

        calls = 0
        try await BrandWorkEmailVerificationRetryPolicy.verify {
            calls += 1
            if calls == 1 { throw BrandWorkEmailVerificationError.unavailable }
        }
        precondition(calls == 2, "A lost response should recover through the original link receipt.")

        calls = 0
        do {
            try await BrandWorkEmailVerificationRetryPolicy.verify {
                calls += 1
                if calls == 1 { throw BrandWorkEmailVerificationError.unavailable }
                throw BrandWorkEmailVerificationError.invalidChallenge
            }
            preconditionFailure("Legacy one-time consumption returned no confirmation")
        } catch BrandWorkEmailVerificationError.unconfirmed {
            precondition(calls == 2)
        }

        calls = 0
        do {
            try await BrandWorkEmailVerificationRetryPolicy.verify {
                calls += 1
                throw BrandWorkEmailVerificationError.unavailable
            }
            preconditionFailure("No response was confirmed")
        } catch BrandWorkEmailVerificationError.unconfirmed {
            precondition(calls == 2, "An ambiguous callback performs at most one retry.")
        }

        calls = 0
        do {
            try await BrandWorkEmailVerificationRetryPolicy.verify {
                calls += 1
                throw BrandWorkEmailVerificationError.emailChanged
            }
            preconditionFailure("A replaced email cannot be verified by the old link")
        } catch BrandWorkEmailVerificationError.emailChanged {
            precondition(calls == 1)
        }

        calls = 0
        do {
            try await BrandWorkEmailVerificationRetryPolicy.verify {
                calls += 1
                throw CancellationError()
            }
            preconditionFailure("Cancellation was swallowed")
        } catch is CancellationError {
            precondition(calls == 1)
        }
    }
}
