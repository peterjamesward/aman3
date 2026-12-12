import SwiftUI

struct FeaturePlaceholderView: View {
    let title: String
    let description: String
    let symbol: String
    let compactLayout: Bool

    var body: some View {
        VStack(spacing: compactLayout ? 8 : 12) {
            Image(systemName: symbol)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(description)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(compactLayout ? 24 : 32)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
