// Owner: kohi
import SwiftUI

struct ConversationListView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var conversations: [Conversation] = []
    @State private var isLoading = false

    var body: some View {
        List(conversations) { conversation in
            NavigationLink {
                if let me = env.currentUser {
                    ChatView(model: ChatViewModel(
                        conversation: conversation,
                        me: me,
                        targetLanguage: env.preferredLanguage,
                        backend: env.backend,
                        crypto: env.crypto,
                        translator: env.translation.translator,
                        moderation: env.moderation,
                        contentFilter: env.contentFilter
                    ))
                }
            } label: {
                VStack(alignment: .leading) {
                    Text(conversation.peer.displayName).font(.headline)
                    if let language = AppLanguage(code: conversation.peer.preferredLanguage) {
                        Text(language.nativeName).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if conversations.isEmpty && !isLoading {
                ContentUnavailableView("chats.empty.title", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("chats.empty.description"))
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
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let all = (try? await env.backend.conversations()) ?? []
        // 名单接口失败时不把收件箱清空；本地内容过滤不依赖这次查询。
        let blocked = (try? await env.moderation.blockedUserIds()) ?? []
        conversations = Blocklist.visibleConversations(all, blockedIds: blocked)
    }
}
