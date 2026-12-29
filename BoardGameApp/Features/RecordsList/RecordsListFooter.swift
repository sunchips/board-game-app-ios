import SwiftUI

/// Last row of a paged records list: a spinner while loading, a Retry row after
/// a failure, otherwise an invisible sentinel that loads the next page when it
/// scrolls into view. The sentinel must stay away after a failure: it would
/// reappear on screen and retry at once, over and over.
struct RecordsListFooter: View {
    let isLoading: Bool
    let errorMessage: String?
    let hasMore: Bool
    let loadMore: @MainActor () async -> Void
    let retry: @MainActor () async -> Void

    var body: some View {
        if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
        } else if let errorMessage {
            VStack(spacing: 8) {
                Text("Couldn't load more records")
                    .font(.subheadline)
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    Task { await retry() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
        } else if hasMore {
            Color.clear
                .frame(height: 1)
                .onAppear {
                    Task { await loadMore() }
                }
                .listRowSeparator(.hidden)
        }
    }
}
