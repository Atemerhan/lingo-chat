// Owner: kohi
import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ChatViewModel
    @State private var reportingMessage: ChatViewModel.DisplayMessage?
    @State private var showBlockConfirm = false

    init(model: @autoclosure @escaping () -> ChatViewModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.messages) { message in
                            MessageBubbleView(
                                message: message,
                                targetLanguage: model.targetLanguage,
                                onRetryTranslation: { Task { await model.translate(messageId: message.id) } },
                                onReport: { reportingMessage = message }
                            )
                            .id(message.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: model.messages.count) {
                    scrollToLatest(proxy)
                }
                .onAppear { scrollToLatest(proxy) }
            }
            inputBar
        }
        .navigationTitle(model.conversation.peer.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showBlockConfirm = true
                } label: {
                    Image(systemName: "person.slash")
                }
                .accessibilityLabel(Text("chat.block"))
            }
        }
        .task {
            model.adopt(
                targetLanguage: env.preferredLanguage,
                allowsCloudTranslation: env.allowsCloudTranslation,
                translator: env.translation.translator
            )
            await model.start()
        }
        .onChange(of: env.preferredLanguage) { _, newValue in
            Task { await model.setTargetLanguage(newValue) }
        }
        .onChange(of: env.allowsCloudTranslation) { _, allowed in
            Task {
                await model.applyCloudTranslationSetting(allowed, translator: env.translation.translator)
            }
        }
        .sheet(item: $reportingMessage) { message in
            ReportSheetView(
                reportedUserId: message.senderId,
                messageId: message.id,
                messagePlaintext: message.original
            )
        }
        .confirmationDialog(
            "chat.block.confirmTitle",
            isPresented: $showBlockConfirm,
            titleVisibility: .visible
        ) {
            Button(blockButtonTitle, role: .destructive) {
                Task { await blockPeer() }
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("chat.block.confirmMessage")
        }
        .alert("common.error", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("common.ok") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("chat.inputPlaceholder", text: $model.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await model.send() }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .disabled(sendDisabled)
            .accessibilityLabel(Text("chat.send"))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var sendDisabled: Bool {
        model.isSending || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var blockButtonTitle: String {
        let name = model.conversation.peer.displayName.replacingOccurrences(of: "%", with: "%%")
        return String(format: String(localized: "chat.block.confirmAction"), name)
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        guard let last = model.messages.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private func blockPeer() async {
        do {
            try await env.moderation.block(userId: model.conversation.peer.id)
            dismiss()
        } catch {
            model.errorMessage = userFacingMessage(for: error)
        }
    }
}

#if DEBUG
private struct ChatPreviewHost: View {
    @StateObject private var env: AppEnvironment
    private let allowsCloud: Bool

    init(env: AppEnvironment, allowsCloud: Bool) {
        self.allowsCloud = allowsCloud
        _env = StateObject(wrappedValue: env)
    }

    var body: some View {
        NavigationStack {
            if let backend = env.backend as? PreviewBackend, let me = env.currentUser {
                ChatView(model: ChatViewModel(
                    conversation: backend.primaryConversation,
                    me: me,
                    targetLanguage: env.preferredLanguage,
                    allowsCloudTranslation: allowsCloud,
                    backend: backend,
                    crypto: env.crypto,
                    translator: env.translation.translator
                ))
            }
        }
        .environmentObject(env)
    }
}

#Preview("Chat") {
    ChatPreviewHost(env: AppEnvironment.preview(allowsCloud: true), allowsCloud: true)
}

#Preview("Chat, cloud off") {
    ChatPreviewHost(env: AppEnvironment.preview(allowsCloud: false), allowsCloud: false)
}
#endif
