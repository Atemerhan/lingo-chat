// Owner: zhasi
import Foundation

/// 端侧语言包在本机的状态（对应 Apple `LanguageAvailability.Status`）。
enum OnDeviceAvailability: Equatable, Sendable {
    /// 语言包已下载，可以直接离线翻译。
    case installed
    /// 系统支持，但需要先下载语言包（会弹系统下载提示）。
    case supported
    /// 系统不支持该语言对。
    case unsupported
}

/// 查询端侧可用性的抽象，方便单元测试替换。真实实现见 `AppleLanguageAvailabilityChecker`。
protocol OnDeviceAvailabilityChecking: Sendable {
    func status(from source: String, to target: String) async -> OnDeviceAvailability
}

enum TranslationRoute: Equatable, Sendable {
    case passthrough
    case onDevice
    case cloud
    /// 端侧不可用且不允许云端兜底。
    case unavailable
}

struct TranslationRoutingPolicy: Equatable, Sendable {
    /// 已知 Apple 端侧不支持的语言，直接走云端、不再查询可用性。
    /// 只是优化：即使不在这里，`LanguageAvailability` 返回 unsupported 也会走云端。
    var cloudOnlyLanguages: Set<String> = ["kk"]
    /// 端侧不可用时是否允许走云端。关闭后这些语言对会返回 `.unavailable`。
    var allowCloudFallback: Bool = true
    /// 语言包"支持但未下载"时是否仍走端侧。
    /// 默认 false：收到消息时突然弹系统下载框体验很差，先走云端，
    /// 用户可以在设置页主动下载语言包（TODO(zhasi): 设置页"下载离线语言包"）。
    var useOnDeviceWhenDownloadRequired: Bool = false

    static let `default` = TranslationRoutingPolicy()
}

/// 按语言对决定用端侧还是云端翻译。端侧可用性查询结果按语言对缓存在内存里。
actor TranslationRouter {
    private let availability: OnDeviceAvailabilityChecking?
    let policy: TranslationRoutingPolicy
    private var statusCache: [String: OnDeviceAvailability] = [:]

    /// - Parameter availability: iOS 18 以下传 nil（没有端侧翻译 API），所有翻译走云端。
    init(availability: OnDeviceAvailabilityChecking?, policy: TranslationRoutingPolicy = .default) {
        self.availability = availability
        self.policy = policy
    }

    func route(source: String?, target: String) async -> TranslationRoute {
        let target = LanguageCode.normalize(target)
        let source = source.map(LanguageCode.normalize)

        if let source, source == target { return .passthrough }

        // 源语言未知：端侧的 translationTask 在这种情况下可能弹窗让用户选语言，所以交给云端识别。
        guard let source else { return cloudOrUnavailable }

        if policy.cloudOnlyLanguages.contains(source) || policy.cloudOnlyLanguages.contains(target) {
            return cloudOrUnavailable
        }

        guard let availability else { return cloudOrUnavailable }

        let key = "\(source)>\(target)"
        let status: OnDeviceAvailability
        if let cached = statusCache[key] {
            status = cached
        } else {
            status = await availability.status(from: source, to: target)
            statusCache[key] = status
        }

        switch status {
        case .installed:
            return .onDevice
        case .supported:
            return policy.useOnDeviceWhenDownloadRequired ? .onDevice : cloudOrUnavailable
        case .unsupported:
            return cloudOrUnavailable
        }
    }

    /// 端侧翻译失败后调用，让这个语言对后续直接走云端（直到 `resetAvailabilityCache`）。
    func markOnDeviceFailed(source: String, target: String) {
        statusCache["\(LanguageCode.normalize(source))>\(LanguageCode.normalize(target))"] = .unsupported
    }

    /// 用户下载/删除语言包后调用。
    func resetAvailabilityCache() {
        statusCache.removeAll()
    }

    private var cloudOrUnavailable: TranslationRoute {
        policy.allowCloudFallback ? .cloud : .unavailable
    }
}
