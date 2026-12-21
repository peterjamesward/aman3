import SwiftUI

struct LanguageModelsSettingsView: View {
    var body: some View {
        Form {
            Section("On-device language model") {
                Label(
                    FoundationModelService.availabilityMessage,
                    systemImage: FoundationModelService.isAvailable
                        ? "checkmark.circle"
                        : "exclamationmark.triangle"
                )
                .foregroundColor(FoundationModelService.isAvailable ? .secondary : .orange)
                .textSelection(.enabled)

                Text("Apple Foundation Models handles summaries, question answering, knowledge extraction, sourced facts, and product abstracts. Prompts and OCR text are processed on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Model limits") {
                Text("The system model has a smaller context window than large server models. Aman keeps inputs concise for reliable on-device generation.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(24)
    }
}
