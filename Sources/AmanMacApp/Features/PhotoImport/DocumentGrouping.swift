import Foundation

enum DocumentGrouping {
    static func group(_ pages: [OCRSearchDocument]) -> [[OCRSearchDocument]] {
        let ordered = pages.sorted { $0.albumPosition < $1.albumPosition }
        guard let first = ordered.first else { return [] }

        var groups: [[OCRSearchDocument]] = [[first]]
        for page in ordered.dropFirst() {
            guard let previous = groups.last?.last else {
                groups.append([page])
                continue
            }
            if shouldCombine(previous, page) {
                groups[groups.count - 1].append(page)
            } else {
                groups.append([page])
            }
        }
        return groups
    }

    private static func shouldCombine(_ previous: OCRSearchDocument, _ page: OCRSearchDocument) -> Bool {
        let pageNumberContinuity = numbersAreIncreasing(
            previous.summaryPageNumber,
            next: page.summaryPageNumber
        )
        let textContinuity = hasTextContinuity(previous.summaryText, page.summaryText)
        let subjectSimilarity = similarity(previous.summaryText, page.summaryText)

        // A single weak signal is not enough to merge two documents.
        return (pageNumberContinuity && subjectSimilarity >= 0.25)
            || (textContinuity && subjectSimilarity >= 0.15)
            || (pageNumberContinuity && textContinuity)
    }

    private static func numbersAreIncreasing(_ previous: String?, next: String?) -> Bool {
        guard let previous, let next,
              let previousNumber = Int(previous.trimmingCharacters(in: .whitespacesAndNewlines)),
              let nextNumber = Int(next.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return nextNumber > previousNumber
    }

    private static func hasTextContinuity(_ previous: String?, _ next: String?) -> Bool {
        guard let previous, let next else { return false }
        let previousWords = words(previous)
        let nextWords = words(next)
        guard previousWords.count >= 3, nextWords.count >= 3 else { return false }
        return Set(previousWords.suffix(4)).intersection(Set(nextWords.prefix(4))).count >= 2
    }

    private static func similarity(_ first: String?, _ second: String?) -> Double {
        let firstWords = Set(words(first ?? ""))
        let secondWords = Set(words(second ?? ""))
        guard !firstWords.isEmpty, !secondWords.isEmpty else { return 0 }
        return Double(firstWords.intersection(secondWords).count)
            / Double(firstWords.union(secondWords).count)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 2 }
    }
}
