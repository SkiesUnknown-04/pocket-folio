import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes the short monthly review with Apple's on-device model (Apple Intelligence).
/// Nothing leaves the iPhone. On phones without Apple Intelligence it simply isn't shown.
enum MonthWriter {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static func write(facts: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let instructions = """
            You write a short review of one month of a family's budget for the person who keeps it. \
            Use only the facts you are given and never invent numbers. Amounts are in AED; write them as AED 1,234. \
            Write two or three plain sentences, at most 70 words: how the month went against the plan, \
            and the one or two things worth watching. No greeting, no headings, no lists.
            """
            let session = LanguageModelSession(instructions: instructions)
            do {
                let response = try await session.respond(to: facts)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}
