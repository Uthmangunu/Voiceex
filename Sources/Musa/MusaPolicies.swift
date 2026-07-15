import Foundation

enum InsertionDecision: Equatable {
    case type
    case wait
    case fail
}

struct MusaSafetyPolicy {
    static func insertionDecision(targetExists: Bool, targetIsActive: Bool, attemptsRemaining: Int) -> InsertionDecision {
        guard targetExists else { return .fail }
        if targetIsActive { return .type }
        return attemptsRemaining > 0 ? .wait : .fail
    }

    static func modeGuidance(_ mode: DictationMode) -> String {
        switch mode {
        case .work:
            return "This is WORK MODE: use clear sentence boundaries and standard punctuation, but keep the speaker's exact vocabulary and level of formality. Do not professionalize or replace casual words."
        case .chat:
            return "This is CHAT MODE: keep contractions, casual phrasing, slang, and sentence fragments. Make punctuation fixes only; do not formalize or smooth out the speaker's voice."
        }
    }

    static func preservesSpeakerWords(original: String, edited: String) -> Bool {
        guard !edited.isEmpty else { return false }
        let words: (String) -> [String] = { value in
            value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let ignored: Set<String> = ["um", "uh", "erm", "scratch", "that", "no", "i", "mean", "list", "format"]
        let source = words(original).filter { !ignored.contains($0) }
        let result = words(edited)
        guard !source.isEmpty else { return true }
        var remaining = result
        var kept = 0
        for word in source {
            if let index = remaining.firstIndex(of: word) {
                kept += 1
                remaining.remove(at: index)
            }
        }
        let ratio = Double(kept) / Double(source.count)
        return ratio >= (source.count < 7 ? 0.74 : 0.82)
    }
}

