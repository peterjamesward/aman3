import SwiftUI
import MarkdownUI

struct MarkdownAnswerView: View {
    let markdown: String

    var body: some View {
        Group {
            if (try? AttributedString(markdown: markdown)) != nil {
                Markdown(markdown)
                    .markdownTheme(.gitHub)
            } else {
                Text(markdown)
            }
        }
        .foregroundStyle(.primary)
    }
}
