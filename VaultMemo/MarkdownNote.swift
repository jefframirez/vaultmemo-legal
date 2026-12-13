import Foundation
import NaturalLanguage

enum MarkdownNote {
    static func render(_ text: String, tasks: Bool, date: Date) throws -> String {
        let tokenizer = NLTokenizer(unit: .sentence)
        let prefix = tasks ? "- [ ] " : "- "
        var lines: [String] = []
        for paragraph in text.split(whereSeparator: \.isNewline) {
            let line = String(paragraph)
            tokenizer.string = line
            tokenizer.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
                let words = line[range].split(whereSeparator: \.isWhitespace)
                if !words.isEmpty { lines.append(prefix + words.joined(separator: " ")) }
                return true
            }
        }
        guard !lines.isEmpty else { throw VaultError.empty }
        let stamp = date.ISO8601Format()
        return "---\ndate: \(stamp)\nsource: VaultMemo\ntags: [voice-capture, inbox]\n---\n\n"
            + lines.joined(separator: "\n") + "\n"
    }
}
