// Owner: kohi
import SwiftUI

struct ConversationListView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var rows: [ConversationRow] = []
    @State private var isLoading = false
    @State private var hasLoadedOnce = false

    var body: some View {
        List(rows) { row in
            NavigationLink {
                chatDestination(for: row.conversation)
            } label: {
                ConversationRowView(row: row)
            }
        }
        .overlay {
            if rows.isEmpty {
                if isLoading {
                    ProgressView()
                } else {
                    ContentUnavailableView(
                        "chats.empty.title",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("chats.empty.description")
                    )
                }
            }
        }
        .navigationTitle("tab.chats")
        .toolbar {
            // TODO(kohi + koki): 新建会话（邀请链接 / 用户名搜索）。
            Button { } label: { Image(systemName: "square.and.pencil") }
                .disabled(true)
        }
        .task { await load() }
        .refreshable { await load() }
        .onAppear {
            guard hasLoadedOnce else { return }
            Task { await load() }
        }
    }

    @ViewBuilder
    private func chatDestination(for conversation: Conversation) -> some View {
        if let me = env.currentUser {
            ChatView(model: ChatViewModel(
                conversation: conversation,
                me: me,
                targetLanguage: env.preferredLanguage,
                allowsCloudTranslation: env.allowsCloudTranslation,
                backend: env.backend,
                crypto: env.crypto,
                translator: env.translation.translator
            ))
        }
    }

    private func load() async {
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        let blocked = (try? await env.moderation.blockedUserIds()) ?? []
        let conversations = ((try? await env.backend.conversations()) ?? [])
            .filter { !blocked.contains($0.peer.id) }
            .sorted { ($0.lastMessageAt ?? .distantPast) > ($1.lastMessageAt ?? .distantPast) }
        var loaded: [ConversationRow] = []
        for conversation in conversations {
            loaded.append(ConversationRow(
                conversation: conversation,
                lastMessagePreview: await lastMessagePreview(for: conversation)
            ))
        }
        rows = loaded
    }

    /// 服务器只存密文，列表预览在本机解密。
    /// TODO(kohi): 会话多了会变成逐个拉取。等 koki 有批量接口再换。
    private func lastMessagePreview(for conversation: Conversation) async -> String {
        do {
            let history = try await env.backend.messages(in: conversation.id, before: nil, limit: 30)
            guard let latest = history.max(by: { $0.createdAt < $1.createdAt }) else {
                return String(localized: "chats.preview.none")
            }
            guard let peerKey = conversation.peer.publicKey else {
                return String(localized: "chats.preview.unavailable")
            }
            let envelope = try await env.crypto.decrypt(latest.payload, peer: peerKey)
            return Self.singleLine(envelope.text) ?? String(localized: "chats.preview.none")
        } catch {
            return String(localized: "chats.preview.unavailable")
        }
    }

    private static func singleLine(_ text: String) -> String? {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count > 140 {
            return String(collapsed.prefix(140)) + "…"
        }
        return collapsed
    }
}

struct ConversationRow: Identifiable, Equatable {
    let conversation: Conversation
    var lastMessagePreview: String
    var id: String { conversation.id }
}

private struct ConversationRowView: View {
    let row: ConversationRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.conversation.peer.displayName)
                    .font(.headline)
                Spacer(minLength: 8)
                Text(languageName)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Text(row.lastMessagePreview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var languageName: String {
        AppLanguage(code: row.conversation.peer.preferredLanguage)?.nativeName
            ?? row.conversation.peer.preferredLanguage
    }
}

#if DEBUG
#Preview("Conversation list") {
    NavigationStack { ConversationListView() }
        .environmentObject(AppEnvironment.preview())
}
#endif
