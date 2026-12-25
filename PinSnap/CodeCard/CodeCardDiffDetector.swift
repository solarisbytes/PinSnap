import Foundation

enum CodeCardDiffDetector {
    static func looksLikeGitDiff(_ text: String) -> Bool {
        let lines = CodeCardDocument.splitLines(text)
        guard lines.count >= 2 else { return false }
        var addedCount = 0
        var removedCount = 0
        var contextCount = 0
        var hasSpaceContext = false
        var hasBulletOnly = true
        for line in lines {
            if line.hasPrefix("diff --git ") || (line.hasPrefix("@@ ") && line.contains(" @@")) {
                return true
            }
            if isAddedLine(line) {
                addedCount += 1
                hasBulletOnly = false
            } else if isRemovedLine(line) {
                removedCount += 1
                if !line.hasPrefix("- ") { hasBulletOnly = false }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                contextCount += 1
                if line.hasPrefix(" ") { hasSpaceContext = true }
            }
        }
        if addedCount >= 1, removedCount >= 1, contextCount >= 1 { return true }
        return (addedCount + removedCount) >= 2 && hasSpaceContext && !hasBulletOnly
    }

    static func detectDiffLines(in text: String) -> (added: Set<Int>, removed: Set<Int>) {
        let lines = CodeCardDocument.splitLines(text)
        var added: Set<Int> = []
        var removed: Set<Int> = []
        for (index, line) in lines.enumerated() {
            if isAddedLine(line) {
                added.insert(index)
            } else if isRemovedLine(line) {
                removed.insert(index)
            }
        }
        return (added, removed)
    }

    private static func isAddedLine(_ line: String) -> Bool {
        line.hasPrefix("+") && !line.hasPrefix("+++") && !line.hasPrefix("+ (")
    }

    private static func isRemovedLine(_ line: String) -> Bool {
        line.hasPrefix("-") && !line.hasPrefix("---") && !line.hasPrefix("--") && !line.hasPrefix("- (")
    }
}
