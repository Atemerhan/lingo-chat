// Owner: ahi — 举报界面（App Store 审核要求）
import SwiftUI

struct ReportSheetView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    let reportedUserId: String
    let messageId: String?
    let messagePlaintext: String?

    @State private var reason: ReportReason = .harassment
    @State private var alsoBlock = true
    @State private var details = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("report.reason", selection: $reason) {
                    ForEach(ReportReason.allCases) { reason in
                        Text(LocalizedStringKey(reason.localizationKey)).tag(reason)
                    }
                }
                if let messagePlaintext, !messagePlaintext.isEmpty {
                    Text("report.evidenceDisclosure")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Toggle("report.alsoBlock", isOn: $alsoBlock)
                TextField("report.details", text: $details, axis: .vertical)
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .navigationTitle("chat.report")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("report.submit") { Task { await submit() } }
                }
            }
        }
    }

    private func submit() async {
        do {
            try await env.moderation.report(ReportRequest(
                reportedUserId: reportedUserId,
                messageId: messageId,
                reason: reason,
                messagePlaintext: messagePlaintext,
                details: details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : details
            ))
            if alsoBlock {
                try await env.moderation.block(userId: reportedUserId)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
