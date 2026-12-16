// Owner: ahi — block list. kohi's chat screen already confirms `moderation.block(userId:)`.
// Settings should navigate here instead of growing a second block button.
import SwiftUI

struct BlockedUsersView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var ids: [String] = []
    @State private var errorMessage: String?

    var body: some View {
        List {
            if ids.isEmpty && errorMessage == nil {
                Text("moderation.blocked.empty")
                    .foregroundStyle(.secondary)
            }
            ForEach(ids, id: \.self) { id in
                HStack {
                    Text(id)
                        .lineLimit(1)
                    Spacer()
                    Button("moderation.unblock") {
                        Task { await unblock(id) }
                    }
                }
            }
        }
        .navigationTitle("moderation.blocked.title")
        .safeAreaInset(edge: .bottom) {
            Text("moderation.blocked.footer")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .task { await reload() }
        .refreshable { await reload() }
        .alert("common.error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("common.ok") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func reload() async {
        do {
            ids = try await env.moderation.blockedUserIds().sorted()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func unblock(_ id: String) async {
        do {
            try await env.moderation.unblock(userId: id)
            await reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
