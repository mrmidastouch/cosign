import Foundation

@main
enum CreatorAccountSettingsTests {
    static func main() {
        let ownerID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherOwnerID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let original = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID())
        let replacement = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID())
        let otherOwner = EmailRecoverySessionPolicy.Identity(ownerID: otherOwnerID, sessionID: original.sessionID)
        let invalid = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: nil)

        precondition(CreatorAccountSettingsSessionPolicy.matches(expected: original, active: original))
        precondition(!CreatorAccountSettingsSessionPolicy.matches(expected: original, active: replacement))
        precondition(!CreatorAccountSettingsSessionPolicy.matches(expected: original, active: otherOwner))
        precondition(!CreatorAccountSettingsSessionPolicy.matches(expected: original, active: nil))
        precondition(!CreatorAccountSettingsSessionPolicy.matches(expected: invalid, active: invalid))

        precondition(CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestSession: original, currentSession: original, displayedSession: original
        ))
        precondition(!CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: 3, currentGeneration: 4,
            requestSession: original, currentSession: original, displayedSession: original
        ))
        precondition(!CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestSession: original, currentSession: replacement, displayedSession: original
        ))
        precondition(!CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestSession: original, currentSession: original, displayedSession: replacement
        ))
        precondition(!CreatorAccountSettingsRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestSession: original, currentSession: nil, displayedSession: original
        ))

        precondition(CreatorAccountSettingsSessionTransition.action(displayed: original, next: original) == .unchanged)
        precondition(CreatorAccountSettingsSessionTransition.action(displayed: original, next: replacement) == .clearAndReload)
        precondition(CreatorAccountSettingsSessionTransition.action(displayed: original, next: otherOwner) == .clearAndReload)
        precondition(CreatorAccountSettingsSessionTransition.action(displayed: original, next: nil) == .clearAndRequireSignIn)
        precondition(CreatorAccountSettingsSessionTransition.action(displayed: original, next: invalid) == .clearAndRequireSignIn)

        precondition(CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: true, currentlyConnected: false
        ), "Disconnecting the last account must clear the panel's optimistic connected outcome.")
        precondition(!CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: false, currentlyConnected: false
        ), "A successful current-attempt result stays visible until the loaded account state catches up.")
        precondition(!CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: false, currentlyConnected: true
        ), "A new connection must retain its successful panel outcome.")
        precondition(!CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: true, currentlyConnected: true
        ), "Connecting an additional account must not clear a valid connected state.")
        precondition(CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: false, currentlyConnected: false,
            hasSuccessfulConnectedOutcome: true
        ), "A successful OAuth result must clear when a fresh, successful account read confirms disconnected.")
        precondition(!CreatorAccountPanelOutcomePolicy.shouldClearConnectedOutcome(
            previouslyConnected: false, currentlyConnected: false
        ), "A failed or initial empty read must not clear unrelated feedback.")

        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: false, isLoading: true, states: []
        ) == .checking, "Do not present an unresolved account read as disconnected.")
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: false, isLoading: false, states: []
        ) == .unavailable, "A failed account read must not invite a duplicate OAuth connection.")
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true, isLoading: false, states: []
        ) == .disconnected, "Only a successful empty account read confirms disconnection.")
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true, isLoading: false, states: [.connected]
        ) == .connected)
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true, isLoading: false, states: [.healthy]
        ) == .connected)
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true, isLoading: false, states: [.authorizationPending]
        ) == .checking)
        precondition(CreatorSocialConnectionStatus.resolve(
            hasSnapshot: true, isLoading: false, states: [.providerUnavailable]
        ) == .unavailable)
        precondition(CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: true, isLoading: false, hasFailed: false, states: []
        ) == .disconnected, "Only a successful empty account snapshot confirms disconnection.")
        precondition(CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: true, isLoading: true, hasFailed: false, states: []
        ) == .checking, "An account reload must not leave a stale Connect action visible.")
        precondition(CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: true, isLoading: false, hasFailed: true, states: []
        ) == .unavailable, "A failed reload must not reuse a stale empty snapshot as disconnected.")
        precondition(CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: true, isLoading: false, hasFailed: true, states: [.disconnected]
        ) == .unavailable, "A failed reload must not show stale disconnected provider state.")
        precondition(CreatorAccountSettingsSocialStatusPolicy.resolve(
            hasSnapshot: true, isLoading: false, hasFailed: true, states: [.connected]
        ) == .connected, "A failed reload may preserve a previously confirmed active channel.")
        precondition(CreatorAccountSettingsSessionTransition.action(displayed: nil, next: otherOwner) == .clearAndReload)

        let verified = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .healthy,
            ownership_verified_at: "2026-10-17T10:15:30.125Z",
            last_synced_at: nil,
            is_featured: false
        )
        precondition(verified.isOwnershipVerified)
        precondition(verified.canBeFeatured)
        precondition(verified.ownershipDescription == "Ownership verified")
        precondition(verified.stateDescription == "Connected and synced")
        precondition(verified.publicAvailabilityDescription == nil)

        let malformedVerification = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .healthy,
            ownership_verified_at: "not-a-date",
            last_synced_at: nil,
            is_featured: false
        )
        precondition(!malformedVerification.isOwnershipVerified)
        precondition(!malformedVerification.canBeFeatured)
        precondition(malformedVerification.ownershipDescription == "Ownership not verified")
        precondition(malformedVerification.stateDescription == "Connected and synced")
        precondition(malformedVerification.publicAvailabilityDescription
                     == "Not shown publicly until ownership is verified.")

        let futureVerification = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .healthy,
            ownership_verified_at: "2999-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: true
        )
        precondition(!futureVerification.isOwnershipVerified)
        precondition(!futureVerification.canBeFeatured)
        precondition(futureVerification.publicAvailabilityDescription
                     == "Not shown publicly until ownership is verified.")

        let futureFacebookVerification = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .facebook,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .healthy,
            ownership_verified_at: "2999-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: true
        )
        precondition(!futureFacebookVerification.isOwnershipVerified)
        precondition(!futureFacebookVerification.canBeFeatured)

        let connectedWithoutVerification = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .connected,
            ownership_verified_at: nil,
            last_synced_at: nil,
            is_featured: false
        )
        precondition(!connectedWithoutVerification.isOwnershipVerified)
        precondition(!connectedWithoutVerification.canBeFeatured)
        precondition(connectedWithoutVerification.ownershipDescription == "Ownership not verified")
        precondition(connectedWithoutVerification.stateDescription == "Connected")
        precondition(connectedWithoutVerification.publicAvailabilityDescription
                     == "Not shown publicly until ownership is verified.")

        let disconnected = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .disconnected,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: true
        )
        precondition(disconnected.isOwnershipVerified)
        precondition(!disconnected.canBeFeatured)
        precondition(disconnected.ownershipDescription == "Ownership verified")
        precondition(disconnected.stateDescription == "Disconnected")
        precondition(disconnected.publicAvailabilityDescription
                     == "Not shown publicly. Reconnect with Instagram to verify ownership again.")
        precondition(disconnected.disconnectionConfirmationMessage.contains("Instagram connected apps"))

        let disconnectedTikTok = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .tiktok,
            display_handle: nil,
            provider_display_name: "Creator",
            state: .disconnected,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: false
        )
        precondition(disconnectedTikTok.publicAvailabilityDescription
                     == "Not shown publicly. Reconnect with TikTok to verify ownership again.")
        precondition(disconnectedTikTok.disconnectionConfirmationMessage.contains("TikTok to revoke"))

        let youtubeConnection = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .youtube,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .connected,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: false
        )
        precondition(youtubeConnection.disconnectionConfirmationMessage.contains("YouTube connection"))
        precondition(youtubeConnection.disconnectionConfirmationMessage.contains("performance snapshots"))
        precondition(youtubeConnection.disconnectionConfirmationMessage.contains("Google to revoke access"))
        precondition(!youtubeConnection.disconnectionConfirmationMessage.contains("TikTok"),
                     "YouTube disconnect confirmation must not mention TikTok.")

        let revoked = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .facebook,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .revoked,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: true
        )
        precondition(revoked.isOwnershipVerified)
        precondition(!revoked.canBeFeatured)
        precondition(revoked.ownershipDescription == "Ownership verified")
        precondition(revoked.stateDescription == "Provider access revoked")
        precondition(revoked.publicAvailabilityDescription
                     == "Not shown publicly. Reconnection isn’t available yet.")

        let unavailable = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .youtube,
            display_handle: nil,
                provider_display_name: nil,
            state: .providerUnavailable,
            ownership_verified_at: nil,
            last_synced_at: nil,
            is_featured: false
        )
        precondition(!unavailable.isOwnershipVerified)
        precondition(!unavailable.canBeFeatured)
        precondition(unavailable.ownershipDescription == "Ownership not verified")
        precondition(unavailable.stateDescription == "Provider unavailable")
        precondition(unavailable.publicAvailabilityDescription
                     == "Not shown publicly while the provider is unavailable.")

        let unavailableInstagram = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .instagram,
            display_handle: "@creator",
            provider_display_name: nil,
            state: .providerUnavailable,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: true
        )
        precondition(unavailableInstagram.isOwnershipVerified)
        precondition(!unavailableInstagram.canBeFeatured)
        precondition(unavailableInstagram.publicAvailabilityDescription
                     == "Not shown publicly while the provider is unavailable.")
        precondition(CreatorAccountSettingsConnection.publiclyFeaturedIDs(
            in: [unavailableInstagram]
        ).isEmpty)
        precondition(CreatorAccountSettingsConnection.selectableFeaturedIDs(
            in: [unavailableInstagram]
        ).isEmpty)

        let unavailableWithVerificationOnRecord = CreatorAccountSettingsConnection(
            connection_id: UUID(),
            platform: .youtube,
            display_handle: nil,
                provider_display_name: nil,
            state: .providerUnavailable,
            ownership_verified_at: "2026-10-17T10:15:30Z",
            last_synced_at: nil,
            is_featured: false
        )
        precondition(unavailableWithVerificationOnRecord.isOwnershipVerified)
        precondition(!unavailableWithVerificationOnRecord.canBeFeatured)
        precondition(unavailableWithVerificationOnRecord.ownershipDescription == "Ownership verified")
        precondition(unavailableWithVerificationOnRecord.stateDescription == "Provider unavailable")

        let eligibleFeaturedID = UUID()
        let eligibleUnfeaturedID = UUID()
        let unverifiedFeaturedID = UUID()
        let inactiveFeaturedID = UUID()
        let mixedSettings = [
            CreatorAccountSettingsConnection(
                connection_id: eligibleFeaturedID, platform: .instagram,
                display_handle: nil, provider_display_name: nil, state: .connected,
                ownership_verified_at: "2026-10-17T10:15:30Z", last_synced_at: nil,
                is_featured: true
            ),
            CreatorAccountSettingsConnection(
                connection_id: eligibleUnfeaturedID, platform: .youtube,
                display_handle: nil, provider_display_name: nil, state: .healthy,
                ownership_verified_at: "2026-10-17T10:15:30Z", last_synced_at: nil,
                is_featured: false
            ),
            CreatorAccountSettingsConnection(
                connection_id: unverifiedFeaturedID, platform: .tiktok,
                display_handle: nil, provider_display_name: nil, state: .connected,
                ownership_verified_at: nil, last_synced_at: nil,
                is_featured: true
            ),
            CreatorAccountSettingsConnection(
                connection_id: inactiveFeaturedID, platform: .facebook,
                display_handle: nil, provider_display_name: nil, state: .disconnected,
                ownership_verified_at: "2026-10-17T10:15:30Z", last_synced_at: nil,
                is_featured: true
            ),
        ]
        precondition(CreatorAccountSettingsConnection.publiclyFeaturedIDs(in: mixedSettings)
                     == [eligibleFeaturedID])
        precondition(CreatorAccountSettingsConnection.selectableFeaturedIDs(
            in: mixedSettings,
            preserving: [eligibleFeaturedID, eligibleUnfeaturedID, unverifiedFeaturedID]
        ) == [eligibleFeaturedID, eligibleUnfeaturedID])

        for state: CosignSocialConnectionState in [.connected, .syncPending, .healthy, .permissionLimited] {
            let active = CreatorAccountSettingsConnection(
                connection_id: UUID(),
                platform: .tiktok,
                display_handle: nil,
                provider_display_name: nil,
                state: state,
                ownership_verified_at: "2026-10-17T10:15:30Z",
                last_synced_at: nil,
                is_featured: false
            )
            precondition(active.canBeFeatured, "Verified active state should be eligible: \(state)")
        }

        for state: CosignSocialConnectionState in [.authorizationPending, .disconnected, .revoked, .providerUnavailable] {
            let inactive = CreatorAccountSettingsConnection(
                connection_id: UUID(),
                platform: .youtube,
                display_handle: nil,
                provider_display_name: nil,
                state: state,
                ownership_verified_at: "2026-10-17T10:15:30Z",
                last_synced_at: nil,
                is_featured: false
            )
            precondition(!inactive.canBeFeatured, "Inactive state must not be eligible: \(state)")
        }

        let selectedConnectionID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let connectedStates: [CosignSocialConnectionState] = [
            .connected, .healthy, .syncPending, .permissionLimited,
        ]
        for state in connectedStates {
            let selectedConnection = makeConnection(
                id: selectedConnectionID, platform: .instagram, state: state
            )
            let snapshot = CreatorAccountSettingsSnapshot(
                profile_revision: 1,
                connections: [selectedConnection]
            )
            precondition(
                CreatorAccountDisconnectionState.resolve(
                    connection: selectedConnection, in: snapshot
                ) == .connected,
                "Exact linked account status should stay connected for \(state)."
            )
        }

        for state: CosignSocialConnectionState in [.disconnected, .revoked] {
            let selectedConnection = makeConnection(
                id: selectedConnectionID, platform: .instagram, state: state
            )
            let snapshot = CreatorAccountSettingsSnapshot(
                profile_revision: 2,
                connections: [selectedConnection]
            )
            precondition(
                CreatorAccountDisconnectionState.resolve(
                    connection: selectedConnection, in: snapshot
                ) == .disconnected,
                "Exact disconnected or revoked account should resolve disconnected: \(state)."
            )
        }

        for state: CosignSocialConnectionState in [.authorizationPending, .providerUnavailable] {
            let selectedConnection = makeConnection(
                id: selectedConnectionID, platform: .instagram, state: state
            )
            let snapshot = CreatorAccountSettingsSnapshot(
                profile_revision: 3,
                connections: [selectedConnection]
            )
            precondition(
                CreatorAccountDisconnectionState.resolve(
                    connection: selectedConnection, in: snapshot
                ) == .unconfirmed,
                "Pending or unavailable provider state must remain unconfirmed: \(state)."
            )
        }

        let selectedAccount = makeConnection(
            id: selectedConnectionID, platform: .instagram, state: .connected
        )
        let otherActiveAccount = makeConnection(
            id: UUID(), platform: .instagram, state: .healthy
        )
        let otherAccountSnapshot = CreatorAccountSettingsSnapshot(
            profile_revision: 4,
            connections: [otherActiveAccount]
        )
        precondition(
            CreatorAccountDisconnectionState.resolve(
                connection: selectedAccount, in: otherAccountSnapshot
            ) == .unconfirmed,
            "Another active account on the same platform must not confirm the selected account."
        )

        let wrongPlatformSnapshot = CreatorAccountSettingsSnapshot(
            profile_revision: 5,
            connections: [makeConnection(
                id: selectedConnectionID, platform: .youtube, state: .connected
            )]
        )
        precondition(
            CreatorAccountDisconnectionState.resolve(
                connection: selectedAccount, in: wrongPlatformSnapshot
            ) == .unconfirmed,
            "A matching connection ID with a different platform must not confirm the account."
        )
        precondition(
            CreatorAccountDisconnectionState.resolve(connection: selectedAccount, in: nil)
                == .unconfirmed,
            "Missing snapshot cannot confirm a disconnect or active connection."
        )
        let detached = CreatorAccountSettingsSnapshot(
            profile_revision: 6,
            connections: [makeConnection(id: selectedConnectionID, platform: .instagram, state: .disconnected)]
        )
        precondition(CreatorAccountDisconnectionState.matchesAcknowledgment(
            connection: selectedAccount, state: .disconnected, in: detached
        ))
        precondition(!CreatorAccountDisconnectionState.matchesAcknowledgment(
            connection: selectedAccount, state: .revoked, in: detached
        ), "A local disconnection cannot serve as a matching provider-revoked row.")
        let reauthorized = CreatorAccountSettingsSnapshot(
            profile_revision: 7,
            connections: [makeConnection(
                id: selectedConnectionID, platform: .instagram, state: .disconnected,
                verifiedAt: "2026-11-27T10:15:30Z"
            )]
        )
        precondition(CreatorAccountDisconnectionState.resolve(
            connection: selectedAccount, in: reauthorized
        ) == .disconnected)
        precondition(!CreatorAccountDisconnectionState.matchesAcknowledgment(
            connection: selectedAccount, state: .disconnected, in: reauthorized
        ), "A new authorization can reuse the ID without inheriting an older receipt.")
        let otherDetached = CreatorAccountSettingsSnapshot(
            profile_revision: 8,
            connections: [makeConnection(id: UUID(), platform: .instagram, state: .revoked)]
        )
        precondition(CreatorAccountDisconnectionState.resolve(
            connection: selectedAccount, in: otherDetached
        ) == .unconfirmed)

        print("Creator account settings model tests passed.")
    }

    private static func makeConnection(
        id: UUID,
        platform: CosignSocialPlatform,
        state: CosignSocialConnectionState,
        verifiedAt: String? = "2026-10-17T10:15:30Z"
    ) -> CreatorAccountSettingsConnection {
        CreatorAccountSettingsConnection(
            connection_id: id,
            platform: platform,
            display_handle: "@creator",
            provider_display_name: nil,
            state: state,
            ownership_verified_at: verifiedAt,
            last_synced_at: nil,
            is_featured: false
        )
    }
}
