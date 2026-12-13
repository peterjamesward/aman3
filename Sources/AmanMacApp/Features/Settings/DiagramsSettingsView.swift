import SwiftUI

struct DiagramsSettingsView: View {
    @AppStorage("krokiURL") private var krokiURL = KrokiDiagramRenderer.defaultBaseURL

    var body: some View {
        Form {
            Section("Kroki") {
                TextField(
                    "URL",
                    text: $krokiURL,
                    prompt: Text(KrokiDiagramRenderer.defaultBaseURL)
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

                Text("Diagram source is sent to this service for rendering.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(24)
    }
}
