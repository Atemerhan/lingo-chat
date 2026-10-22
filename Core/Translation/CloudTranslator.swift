// Owner: zhasi — 云端兜底翻译
//
// App 里不放任何大模型 API Key：请求发到 Supabase Edge Function `translate`
// （见 supabase/functions/translate），由它在服务端持有密钥并调用模型。
// 隐私注意：走云端时，这一条消息的明文会经过 Edge Function 和模型服务商，
// 隐私说明里必须写清楚（ahi），Edge Function 不得记录正文（koki）。
import Foundation

struct CloudTranslatorConfiguration: Sendable {
    /// 例如 https://<project-ref>.supabase.co/functions/v1/translate
    var endpoint: URL
    /// Supabase anon key，放在 `apikey` 头里（这是公开 key，不是模型密钥）。
    var anonKey: String?
    var timeout: TimeInterval = 20
    var maxCharacters: Int = 4000

    /// 从 Supabase 项目地址推导 Edge Function 地址。
    init?(supabaseURL: URL?, anonKey: String?, functionName: String = "translate") {
        guard let supabaseURL else { return nil }
        self.init(
            endpoint: supabaseURL.appendingPathComponent("functions/v1").appendingPathComponent(functionName),
            anonKey: anonKey
        )
    }

    init(endpoint: URL, anonKey: String?) {
        self.endpoint = endpoint
        self.anonKey = anonKey
    }
}

/// HTTP 抽象，单元测试里可以替换。
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    var session: URLSession = .shared

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TranslationError.invalidResponse }
        return (data, http)
    }
}

/// 返回当前登录用户的 Supabase access token（JWT）。由 Backend 模块（koki）提供。
typealias AccessTokenProvider = @Sendable () async throws -> String?

final class CloudTranslator: TranslationService {
    let engine: TranslationEngine = .cloud
    private let configuration: CloudTranslatorConfiguration
    private let transport: HTTPTransport
    private let accessToken: AccessTokenProvider

    struct RequestBody: Codable, Equatable {
        let text: String
        let source: String?
        let target: String
    }

    struct ResponseBody: Codable, Equatable {
        let translatedText: String
        let detectedSourceLanguage: String?
    }

    init(
        configuration: CloudTranslatorConfiguration,
        transport: HTTPTransport = URLSessionTransport(),
        accessToken: @escaping AccessTokenProvider
    ) throws {
        guard configuration.endpoint.scheme?.lowercased() == "https" else {
            throw TranslationError.invalidEndpoint
        }
        self.configuration = configuration
        self.transport = transport
        self.accessToken = accessToken
    }

    func translate(_ text: String, from source: String?, to target: String) async throws -> EngineOutput {
        guard text.count <= configuration.maxCharacters else {
            throw TranslationError.textTooLong(limit: configuration.maxCharacters)
        }

        var request = URLRequest(url: configuration.endpoint, timeoutInterval: configuration.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let anonKey = configuration.anonKey, !anonKey.isEmpty {
            request.setValue(anonKey, forHTTPHeaderField: "apikey")
        }
        // Edge Function 默认 verify_jwt = true，只接受已登录用户。
        if let token = try await accessToken() ?? configuration.anonKey, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(RequestBody(
            text: text,
            source: source.map(LanguageCode.normalize),
            target: LanguageCode.normalize(target)
        ))

        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200..<300:
            break
        case 401, 403:
            throw TranslationError.unauthorized
        case 413:
            throw TranslationError.textTooLong(limit: configuration.maxCharacters)
        case 429:
            throw TranslationError.rateLimited
        default:
            throw TranslationError.http(status: response.statusCode)
        }

        guard let body = try? JSONDecoder().decode(ResponseBody.self, from: data) else {
            throw TranslationError.invalidResponse
        }
        return EngineOutput(
            text: body.translatedText,
            detectedSourceLanguage: body.detectedSourceLanguage.map(LanguageCode.normalize)
        )
    }
}
