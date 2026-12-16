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
        if let source = message.translation?.detectedSourceLanguage ?? message.sourceLanguageHint {
            return LanguageCode.isRightToLeft(source)
        }
        return Self.firstStrongCharacterIsRightToLeft(text)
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
        if message.isMine {
            EmptyView()
        } else if message.cloudTranslationSuppressed {
            status("chat.status.cloudOff")
        } else if message.isTranslating {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("chat.status.translating")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        } else if message.translationFailed {
            VStack(alignment: .leading, spacing: 2) {
                status("chat.status.failedShowingOriginal")
                Button("chat.retry", action: onRetryTranslation)
                    .font(.caption2)
            }
        } else if message.showsTranslationUnavailableHint {
            status("chat.translationUnavailable")
        } else if message.isTranslated {
            status(showingOriginal ? "chat.badge.original" : "chat.status.translatedHint")
        }
    }

    private func status(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.caption2)
            .foregroundStyle(.secondary)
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

    /// 没有语言标记时，用第一个强方向字符决定阿拉伯文等从右到左排版。
    private static func firstStrongCharacterIsRightToLeft(_ text: String) -> Bool {
        for character in text {
            if character.isWhitespace || character.isNewline || character.isPunctuation || character.isNumber {
                continue
            }
            for scalar in character.unicodeScalars {
                switch scalar.value {
                case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF:
                    return true
                default:
                    break
                }
            }
            return false
        }
        return false
    }
}

#if DEBUG
#Preview("Statuses") {
    VStack(spacing: 12) {
        MessageBubbleView(message: .previewIncoming(state: .translating), targetLanguage: "en")
        MessageBubbleView(message: .previewIncoming(state: .translated), targetLanguage: "en")
        MessageBubbleView(message: .previewIncoming(state: .failed), targetLanguage: "en")
        MessageBubbleView(message: .previewIncoming(state: .cloudOff), targetLanguage: "en")
        MessageBubbleView(message: .previewMine(), targetLanguage: "en")
    }
    .padding()
}

#Preview("Arabic translation") {
    MessageBubbleView(
        message: .previewIncoming(
            original: "Hello",
            source: "en",
            translation: "مرحبًا، كيف حالك؟",
            engine: .onDevice
        ),
        targetLanguage: "ar"
    )
    .padding()
}

#Preview("Arabic original") {
    MessageBubbleView(
        message: .previewIncoming(original: "مرحبًا، كيف حالك؟", source: "ar", translation: nil),
        targetLanguage: "en"
    )
    .padding()
}
#endif
