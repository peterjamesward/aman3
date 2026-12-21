import CoreGraphics

enum BrowseColumnLayout {
    static let minimumWidths: [CGFloat] = [180, 200, 300]
    static let defaultRatios: [CGFloat] = [1 / 3, 1 / 3, 1 / 3]

    static func ratios(from storedValue: String) -> [CGFloat] {
        let values = storedValue.split(separator: ",").compactMap { Double($0) }
        guard values.count == minimumWidths.count,
              values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            return defaultRatios
        }

        let total = values.reduce(0, +)
        return values.map { CGFloat($0 / total) }
    }

    static func storedValue(for ratios: [CGFloat]) -> String {
        let normalizedRatios = normalized(ratios)
        return normalizedRatios.map { String(Double($0)) }.joined(separator: ",")
    }

    static func widths(for ratios: [CGFloat], availableWidth: CGFloat) -> [CGFloat] {
        let normalizedRatios = normalized(ratios)
        let minimumTotal = minimumWidths.reduce(0, +)
        guard availableWidth > minimumTotal else { return minimumWidths }

        var lowerScale: CGFloat = 0
        guard let minimumRatio = normalizedRatios.min() else { return minimumWidths }
        var upperScale = availableWidth / minimumRatio
        for _ in 0..<48 {
            let scale = (lowerScale + upperScale) / 2
            let widthTotal = zip(normalizedRatios, minimumWidths)
                .reduce(CGFloat.zero) { $0 + max($1.0 * scale, $1.1) }
            if widthTotal > availableWidth {
                upperScale = scale
            } else {
                lowerScale = scale
            }
        }

        return zip(normalizedRatios, minimumWidths)
            .map { max($0 * lowerScale, $1) }
    }

    static func ratios(
        afterResizingDivider dividerIndex: Int,
        by delta: CGFloat,
        startingRatios: [CGFloat],
        availableWidth: CGFloat
    ) -> [CGFloat]? {
        guard startingRatios.count == minimumWidths.count,
              minimumWidths.indices.contains(dividerIndex),
              dividerIndex + 1 < minimumWidths.count,
              availableWidth > minimumWidths.reduce(0, +) else {
            return nil
        }

        var widths = widths(for: startingRatios, availableWidth: availableWidth)
        let pairWidth = widths[dividerIndex] + widths[dividerIndex + 1]
        let leftWidth = min(
            max(widths[dividerIndex] + delta, minimumWidths[dividerIndex]),
            pairWidth - minimumWidths[dividerIndex + 1]
        )
        widths[dividerIndex] = leftWidth
        widths[dividerIndex + 1] = pairWidth - leftWidth
        return normalized(widths)
    }

    private static func normalized(_ values: [CGFloat]) -> [CGFloat] {
        guard values.count == minimumWidths.count,
              values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            return defaultRatios
        }
        let total = values.reduce(0, +)
        return values.map { $0 / total }
    }
}
