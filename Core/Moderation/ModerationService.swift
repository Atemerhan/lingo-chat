// Owner: ahi — 举报 / 拉黑 / 法律链接（App Store 审核指南 1.2 用户生成内容要求）
//
// 审核要求清单（ahi）：
// - [ ] 举报不当内容（消息、用户）并在 24 小时内处理的流程
// - [ ] 拉黑用户（拉黑后双方都收不到对方消息；服务端由 RLS 保证，见 koki 的 blocks 表）
// - [ ] 用户协议（EULA）里写明对不当内容零容忍
// - [ ] App 内可访问的隐私政策 + 联系方式
// - [ ] 删除账号入口（指南 5.1.1(v)）
//
// 端到端加密下服务器看不到消息内容：举报时由举报人客户端把"被举报消息的解密原文"
// 附在举报里提交（需要在举报弹窗里告知用户）。TODO(ahi + koki) 确认字段。
import Foundation

enum ReportReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case spam
    case harassment
    case hateSpeech
    case sexualContent
    case violence
    case other

    var id: String { rawValue }
    /// Localizable.strings 里的键。
    var localizationKey: String { "report.reason.\(rawValue)" }
}

struct ReportRequest: Codable, Equatable, Sendable {
    let reportedUserId: String
    let messageId: String?
    let reason: ReportReason
    /// 举报人自愿附上的解密原文（可选）。
    let messagePlaintext: String?
    let details: String?
}

protocol ModerationService: Sendable {
    func report(_ request: ReportRequest) async throws
    func block(userId: String) async throws
    func unblock(userId: String) async throws
    func blockedUserIds() async throws -> Set<String>
}

/// 占位实现。TODO(ahi): 接 koki 的 reports / blocks 表。
struct UnimplementedModerationService: ModerationService {
    func report(_ request: ReportRequest) async throws { throw BackendError.notImplemented }
    func block(userId: String) async throws { throw BackendError.notImplemented }
    func unblock(userId: String) async throws { throw BackendError.notImplemented }
    func blockedUserIds() async throws -> Set<String> { [] }
}

enum LegalLinks {
    // TODO(ahi): 换成正式托管的隐私政策 / 用户协议地址（App Store Connect 也要填同一个地址）。
    static let privacyPolicy = URL(string: "https://example.com/lingochat/privacy")!
    static let termsOfUse = URL(string: "https://example.com/lingochat/terms")!
    static let supportEmail = "support@example.com"
}
