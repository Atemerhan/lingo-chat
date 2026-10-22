// Owner: zhasi — 仅 DEBUG：不依赖后端和加密，直接在真机上试翻译链路（端侧 / 云端 / 缓存）。
#if DEBUG
import SwiftUI

struct TranslationPlaygroundView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var text = "Сәлем! Қалың қалай?"
    @State private var target = AppLanguage.chineseSimplified.code
    @State private var output: String?
    @State private var running = false

    var body: some View {
        Form {
            TextField("Text", text: $text, axis: .vertical)
            Picker("Target", selection: $target) {
                ForEach(AppLanguage.allCases) { Text($0.nativeName).tag($0.code) }
            }
            Button("Translate") { Task { await run() } }
                .disabled(running || text.isEmpty)
            if let output {
                Text(output)
                    .environment(\.layoutDirection, LanguageCode.isRightToLeft(target) ? .rightToLeft : .leftToRight)
            }
        }
        .navigationTitle("Translation")
    }

    private func run() async {
        running = true
        defer { running = false }
        do {
            // 相同文本用固定 id，第二次点击应命中缓存（fromCache = true）。
            let result = try await env.translation.translator.translate(
                messageId: "playground-\(text.hashValue)",
                text: text,
                sourceLanguage: nil,
                targetLanguage: target
            )
            let hint = result.showsUnavailableHint ? "\nhint: translation unavailable, original shown" : ""
            output = """
            \(result.translatedText)

            engine: \(result.engine.rawValue) · source: \(result.detectedSourceLanguage ?? "?") · cache: \(result.fromCache)\(hint)
            """
        } catch {
            output = "error: \(error)"
        }
    }
}
#endif
