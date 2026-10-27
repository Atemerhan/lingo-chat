// Owner: zhasi — 为当前偏好语言下载 Apple 离线语言包（TranslationSession.prepareTranslation）。
import SwiftUI
import Translation

struct OfflineLanguagePacksView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var rows: [PackRow] = []
    @State private var targetCode = ""
    @State private var configuration: TranslationSession.Configuration?
    @State private var queue: [String] = []
    @State private var preparingSource: String?
    @State private var showError = false

    private struct PackRow: Identifiable, Equatable {
        let sourceCode: String
        var status: OnDeviceAvailability
        var id: String { sourceCode }
        var name: String { AppLanguage(code: sourceCode)?.nativeName ?? sourceCode }
    }

    var body: some View {
        Form {
            Section {
                if rows.isEmpty {
                    ProgressView()
                } else {
                    ForEach(rows) { row in
                        HStack {
                            Text(row.name)
                            Spacer()
                            statusControl(for: row)
                        }
                    }
                    if rows.contains(where: { $0.status == .supported }) {
                        Button("settings.offlinePacks.downloadAll") {
                            for row in rows where row.status == .supported {
                                enqueue(row.sourceCode)
                            }
                        }
                        .disabled(preparingSource != nil)
                    }
                }
            } footer: {
                Text("settings.offlinePacks.footer")
            }
        }
        .navigationTitle("settings.offlinePacks")
        .task { await refresh() }
        .onChange(of: env.preferredLanguage) { _, _ in
            Task { await refresh() }
        }
        .onDisappear {
            Task { await env.translation.router.resetAvailabilityCache() }
        }
        .translationTask(configuration) { session in
            await prepare(session)
        }
        .alert("settings.offlinePacks.error", isPresented: $showError) {
            Button("common.ok") {}
        }
    }

    @ViewBuilder
    private func statusControl(for row: PackRow) -> some View {
        if preparingSource == row.sourceCode {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(Text("settings.offlinePacks.downloading"))
        } else {
            switch row.status {
            case .installed:
                Text("settings.offlinePacks.installed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .supported:
                Button("settings.offlinePacks.download") {
                    enqueue(row.sourceCode)
                }
                .disabled(preparingSource != nil)
            case .unsupported:
                Text("settings.offlinePacks.unsupported")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func refresh() async {
        let preferred = LanguageCode.normalize(env.preferredLanguage)
        targetCode = preferred
        let checker = AppleLanguageAvailabilityChecker()
        var next: [PackRow] = []
        for code in OfflineLanguagePacks.sourceCodes(preferred: preferred) {
            let status = await checker.status(from: code, to: preferred)
            next.append(PackRow(sourceCode: code, status: status))
        }
        rows = next
    }

    private func enqueue(_ source: String) {
        guard source != preparingSource, !queue.contains(source) else { return }
        queue.append(source)
        if preparingSource == nil {
            startNext()
        }
    }

    private func startNext() {
        guard preparingSource == nil, !queue.isEmpty else { return }
        let source = queue.removeFirst()
        preparingSource = source
        let sourceLanguage = LanguageCode.localeLanguage(source)
        let targetLanguage = LanguageCode.localeLanguage(targetCode)
        // `TranslationSession.Configuration` 是结构体：`source` / `target` / `invalidate()`
        // 都会改副本。必须改完再写回 `@State`，不能在 `if let` 出来的常量上改。
        if var updated = configuration,
           updated.source == sourceLanguage,
           updated.target == targetLanguage {
            updated.invalidate()
            configuration = updated
        } else {
            configuration = TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
        }
    }

    private func prepare(_ session: TranslationSession) async {
        guard preparingSource != nil else { return }
        do {
            try await session.prepareTranslation()
            await env.translation.router.resetAvailabilityCache()
            await refresh()
        } catch is CancellationError {
        } catch {
            showError = true
        }
        preparingSource = nil
        // 等当前 translationTask 结束再改 configuration，避免会话还在用时换语言对。
        if !queue.isEmpty {
            Task { @MainActor in
                startNext()
            }
        }
    }
}
