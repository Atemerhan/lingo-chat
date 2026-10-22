// Owner: kohi
import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: ChatViewModel
    @State private var reportingMessage: ChatViewModel.DisplayMessage?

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
                    if let last = model.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            inputBar
        }
        .navigationTitle(model.conversation.peer.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                BlockUserButton(userId: model.conversation.peer.id)
            }
        }
        .task { await model.start() }
        .onChange(of: env.preferredLanguage) { _, newValue in
            Task { await model.setTargetLanguage(newValue) }
        }
        .sheet(item: $reportingMessage) { message in
            ReportSheetView(
                reportedUserId: message.senderId,
                messageId: message.id,
                messagePlaintext: message.original
            )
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
            .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(Text("chat.send"))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
