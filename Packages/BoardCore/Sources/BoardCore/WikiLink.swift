import Foundation

/// `[[Board title]]` links inside document cards. `[[Title|shown text]]` links to "Title".
public enum WikiLink {
    nonisolated(unsafe) private static let regex = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]+?)\]\]"#)

    /// Linked board titles in order of first appearance, without duplicates.
    public static func titles(in markdown: String) -> [String] {
        let range = NSRange(markdown.startIndex..., in: markdown)
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: markdown, range: range) {
            guard let inner = Range(match.range(at: 1), in: markdown) else { continue }
            let target = markdown[inner]
                .split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !target.isEmpty, seen.insert(target).inserted {
                result.append(target)
            }
        }
        return result
    }
}
