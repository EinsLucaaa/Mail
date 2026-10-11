import Foundation
import FoundationModels

public enum AIAvailability: Equatable, Sendable {
    case available, disabled, unsupported, preparing, unknown
    public init(_ value: SystemLanguageModel.Availability) {
        switch value {
        case .available: self = .available
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled: self = .disabled
            case .deviceNotEligible: self = .unsupported
            case .modelNotReady: self = .preparing
            @unknown default: self = .unknown
            }
        }
    }
    public var description: String {
        switch self {
        case .available: String(localized: "Apple Intelligence is available on this device.")
        case .disabled: String(localized: "Enable Apple Intelligence in Settings to use on-device AI.")
        case .unsupported: String(localized: "This device does not support the Apple Intelligence language model.")
        case .preparing: String(localized: "The system model is not ready. Check Apple Intelligence in Settings and try again later.")
        case .unknown: String(localized: "Apple Intelligence is temporarily unavailable.")
        }
    }
}
public enum AIError: LocalizedError, Sendable {
    case temporarilyUnavailable, sourceChanged
    case unavailable(AIAvailability), busy, invalidOutput, invalidArguments, permissionDenied, notCached, contextTooLarge, failed, refused, staleDraft
    public var errorDescription: String? {
        switch self {
        case .unavailable(let availability): availability.description
        case .busy: String(localized: "Another AI task is running. Cancel it or try again when it finishes.")
        case .invalidOutput: String(localized: "The model returned an invalid result. Please try again.")
        case .invalidArguments: String(localized: "These search or message arguments are not valid.")
        case .permissionDenied: String(localized: "This message is outside the assistant’s permitted accounts.")
        case .notCached: String(localized: "The message body is not downloaded. Open the email first to cache it.")
        case .contextTooLarge: String(localized: "The model’s context limit was reached. Start a new conversation or use a shorter selection.")
        case .failed: String(localized: "Apple Intelligence could not complete this request. Try again later.")
        case .refused: String(localized: "Apple Intelligence declined this request or does not support its language.")
        case .temporarilyUnavailable: String(localized: "The system model is temporarily busy or unavailable. Try again later.")
        case .sourceChanged: String(localized: "The email changed during generation. Please try again.")
        case .staleDraft: String(localized: "The draft changed since this preview was created. Generate a new preview before replacing it.")
        }
    }
    public static func mapped(_ error: any Error) -> any Error {
        if error is CancellationError { return CancellationError() }
        if let error = error as? AIError { return error }
        if let failure = error as? LanguageModelSession.ToolCallError { return (failure.underlyingError as? AIError) ?? AIError.failed }
        #if compiler(>=6.4)
        if #available(macOS 27, iOS 27, *), error is SystemLanguageModel.Error { return AIError.unavailable(.preparing) }
        if #available(macOS 27, iOS 27, *), let failure = error as? LanguageModelError {
            switch failure {
            case .contextSizeExceeded: return AIError.contextTooLarge
            case .rateLimited, .timeout: return AIError.temporarilyUnavailable
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: return AIError.refused
            default: return AIError.failed
            }
        }
        #endif
        if let failure = error as? LanguageModelSession.GenerationError {
            switch failure {
            case .exceededContextWindowSize: return AIError.contextTooLarge
            case .rateLimited, .concurrentRequests: return AIError.temporarilyUnavailable
            case .assetsUnavailable: return AIError.unavailable(.preparing)
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: return AIError.refused
            default: return AIError.failed
            }
        }
        return AIError.failed // Never expose/log prompts or full framework error descriptions.
    }
}
