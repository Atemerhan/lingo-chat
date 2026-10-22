// Owner: zhasi
import Foundation
import NaturalLanguage

protocol LanguageDetecting: Sendable {
    /// 返回归一化后的语言代码；文本太短或置信度太低时返回 nil。
    func detectLanguage(of text: String) -> String?
}

/// 基于 NaturalLanguage 的本地语言识别（离线、免费）。
/// 注意：一两个字的短消息、表情、混合语言识别不可靠，此时返回 nil，交给云端模型判断。
struct NLLanguageDetector: LanguageDetecting {
    var minimumConfidence: Double = 0.6
    var minimumLength: Int = 2

    func detectLanguage(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumLength else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 1)
        guard let best = hypotheses.max(by: { $0.value < $1.value }),
              best.value >= minimumConfidence,
              best.key != .undetermined
        else { return nil }
        return LanguageCode.normalize(best.key.rawValue)
    }
}
