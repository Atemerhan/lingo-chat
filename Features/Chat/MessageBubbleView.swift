// Owner: kohi
import SwiftUI
import UIKit

/// 单条消息气泡：默认显示译文，长按菜单可切换原文 / 复制 / 举报。
struct MessageBubbleView: View {
    let message: ChatViewModel.DisplayMessage
    /// 接收者的偏好语言，用来决定译文的书写方向（阿拉伯语从右到左）。
    let targetLanguage: String
    var onRetryTranslation: () -> Void = {}
    var onReport: () -> Void = {}

    @State private var showingOriginal = false

    private var text: String { showingOriginal ? message.original : message.displayText }

    private var textIsRightToLeft: Bool {
        if message.isTranslated && !showingOriginal {
            return LanguageCode.isRightToLeft(targetLanguage)
        }
        let source = message.translation?.detectedSourceLanguage ?? message.sourceLanguageHint
        return source.map(LanguageCode.isRightToLeft) ?? false
    }

    var body: some View {
        HStack {
            if message.isMine { Spacer(minLength: 48) }
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .multilineTextAlignment(.leading)
                    .environment(\.layoutDirection, textIsRightToLeft ? .rightToLeft : .leftToRight)
                footer
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(message.isMine ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
            .foregroundStyle(message.isMine ? Color.white : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contextMenu { menu }
            if !message.isMine { Spacer(minLength: 48) }
        }
    }

    @ViewBuilder private var footer: some View {
        if message.isObjectionable || message.isTranslating || message.translationFailed || message.isTranslated {
            VStack(alignment: .leading, spacing: 2) {
                if message.isObjectionable {
                    Text("moderation.filter.incoming")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if message.isTranslating {
                    ProgressView().controlSize(.mini)
                } else if message.translationFailed {
                    Button("chat.retryTranslation", action: onRetryTranslation)
                        .font(.caption2)
                } else if message.isTranslated {
                    Text(showingOriginal ? LocalizedStringKey("chat.badge.original") : LocalizedStringKey("chat.badge.translated"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if message.isTranslated {
            Button {
                showingOriginal.toggle()
            } label: {
                Label(
                    showingOriginal ? LocalizedStringKey("chat.showTranslation") : LocalizedStringKey("chat.showOriginal"),
                    systemImage: "character.bubble"
                )
            }
        }
        Button {
            UIPasteboard.general.string = text
        } label: {
            Label("chat.copy", systemImage: "doc.on.doc")
        }
        if !message.isMine {
            Button(role: .destructive, action: onReport) {
                Label("chat.report", systemImage: "exclamationmark.bubble")
            }
        }
    }
}
