import Foundation

@main
enum CreatorBoardPaginationPolicyTests {
    static func main() {
        precondition(CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: true,
            isLoading: false,
            isRefreshing: false,
            isLoadingMore: false
        ), "A settled Board with a cursor should allow the next page.")

        precondition(!CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: false,
            isLoading: false,
            isRefreshing: false,
            isLoadingMore: false
        ), "The Board must not request another page without a cursor.")

        precondition(!CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: true,
            isLoading: false,
            isRefreshing: true,
            isLoadingMore: false
        ), "A retained-results refresh must finish before paging with its old cursor.")

        precondition(!CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: true,
            isLoading: true,
            isRefreshing: false,
            isLoadingMore: false
        ), "The Board must not page before its first result set has loaded.")

        precondition(!CreatorBoardPaginationPolicy.canLoadMore(
            hasNextPage: true,
            isLoading: false,
            isRefreshing: false,
            isLoadingMore: true
        ), "The Board must not start a duplicate page request.")

        let merged = CreatorBoardPaginationPolicy.appendingUnique(
            existing: ["campaign-a", "campaign-b"],
            incoming: ["campaign-b", "campaign-c", "campaign-c", "campaign-d"],
            id: { $0 }
        )
        precondition(
            merged == ["campaign-a", "campaign-b", "campaign-c", "campaign-d"],
            "Paging must preserve visible order and append each campaign only once."
        )

        print("Creator Board pagination policy tests passed.")
    }
}
