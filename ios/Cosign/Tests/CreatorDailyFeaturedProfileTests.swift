import Foundation

@main
enum CreatorDailyFeaturedProfileTests {
    static func main() {
        let profile = CreatorDailyFeaturedProfile(
            creator_handle: "  creator_one  ",
            creator_display_name: "  Creator One  ",
            creator_avatar_path: nil,
            creator_bio: "  A published creator profile.  ",
            creator_experience: "Experienced",
            creator_campaign_types: ["UGC"],
            creator_niches: ["Beauty", " Beauty ", "Lifestyle"],
            creator_signature: ["Honest", "Playful"]
        )

        precondition(profile.isValid)
        precondition(profile.handle == "creator_one")
        precondition(profile.displayName == "Creator One")
        precondition(profile.bio == "A published creator profile.")
        precondition(profile.niches == ["Beauty", "Lifestyle"])
        precondition(profile.signature == ["Honest", "Playful"])
        precondition(profile.context == "Beauty")

        let blankHandle = CreatorDailyFeaturedProfile(
            creator_handle: "  ", creator_display_name: "Creator", creator_avatar_path: nil,
            creator_bio: nil, creator_experience: nil, creator_campaign_types: nil,
            creator_niches: nil, creator_signature: nil
        )
        precondition(!blankHandle.isValid, "Blank handles must never be linked as profiles.")

        let controlCharacter = CreatorDailyFeaturedProfile(
            creator_handle: "creator\nforged", creator_display_name: "Creator", creator_avatar_path: nil,
            creator_bio: nil, creator_experience: nil, creator_campaign_types: nil,
            creator_niches: nil, creator_signature: nil
        )
        precondition(!controlCharacter.isValid, "Profile routes must reject control characters.")

        let longDisplayName = CreatorDailyFeaturedProfile(
            creator_handle: "creator", creator_display_name: String(repeating: "x", count: 121),
            creator_avatar_path: nil, creator_bio: nil, creator_experience: nil,
            creator_campaign_types: nil, creator_niches: nil, creator_signature: nil
        )
        precondition(!longDisplayName.isValid, "Oversized display names must be rejected.")

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let justBeforeUTCDateChange = utcCalendar.date(from: DateComponents(
            year: 2026, month: 10, day: 28, hour: 23, minute: 59, second: 59
        ))!
        precondition(CreatorDailyFeaturedDay.key(for: justBeforeUTCDateChange) == "2026-10-28")
        precondition(CreatorDailyFeaturedDay.key(for: justBeforeUTCDateChange.addingTimeInterval(1)) == "2026-10-29",
                     "Foreground refreshes must recognize the next UTC rotation day.")

        print("Daily featured Creator profile validation tests passed.")
    }
}
