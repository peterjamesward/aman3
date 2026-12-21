import SwiftUI

struct LanguageModelsSettingsView: View {
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaStartupProblem") private var startupProblem = ""
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @State private var models: [OllamaModel] = []
    @State private var connectionError: String?
    @State private var isConnecting = false

    var body: some View {
        Form {
            Section("Language model provider") {
                Toggle("Use Apple Foundation Models", isOn: $useFoundationModels)
                Text("Foundation Models processes prompts and archive content on this Mac; no archive content leaves the machine. It requires macOS 26 or later, an M1-or-later Mac, and Apple Intelligence availability. Switching providers leaves existing content stored and visible; run analysis explicitly to generate new summaries with the selected provider.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Label(
                    LanguageModelProvider.foundationModelsAvailabilityMessage,
                    systemImage: LanguageModelProvider.foundationModelsAvailable
                        ? "checkmark.circle"
                        : "exclamationmark.triangle"
                )
                .foregroundColor(LanguageModelProvider.foundationModelsAvailable ? .secondary : .orange)
                .textSelection(.enabled)
            }

            Section("Ollama") {
                if useFoundationModels {
                    Text("Ollama settings are retained for when you switch providers. Ollama is not used while Apple Foundation Models is selected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                TextField("URL", text: $ollamaURL, prompt: Text("http://127.0.0.1:11434"))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()

                Button("Connect / Refresh Models") {
                    Task { await connect() }
                }
                .disabled(isConnecting)

                if isConnecting {
                    ProgressView("Connecting to Ollama…")
                }
                if let problem = connectionError ?? (startupProblem.isEmpty ? nil : startupProblem) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else if !isConnecting && !models.isEmpty {
                    Label("Connected to \(ollamaURL)", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section("Summarisation") {
                if models.isEmpty {
                    Text("Connect to Ollama to load available text-generation models.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Picker("Model", selection: $selectedModel) {
                    Text("Choose a model").tag("")
                    ForEach(models) { model in
                        Text(model.isCloud ? "\(model.name) (Cloud)" : model.name)
                            .tag(model.name)
                    }
                    if models.isEmpty {
                        Text("No models available").tag("")
                    }
                }
                .disabled(models.isEmpty || isConnecting)

                if let selectedModelInfo, selectedModelInfo.isCloud {
                    Label(
                        "Privacy notice: summarisation sends OCR text to \(selectedModelInfo.remoteHost ?? "Ollama Cloud").",
                        systemImage: "cloud.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                }
            }

            Section("Token limits") {
                tokenLimitSlider("Context window", value: $contextTokenLimit)
                tokenLimitSlider("Output limit", value: $outputTokenLimit)
                Text("Context includes the input and generated response. Higher limits may use more memory.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(24)
        .task {
            if !useFoundationModels {
                await connect()
            }
        }
    }

    @MainActor
    private func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        connectionError = nil
        defer { isConnecting = false }

        do {
            let connection = try await OllamaService.shared.connectOrStart(preferredURL: ollamaURL)
            ollamaURL = connection.baseURL.absoluteString
            models = connection.models
            guard !models.isEmpty else {
                throw OllamaServiceError.noSummarizationModels
            }
            if !models.contains(where: { $0.name == selectedModel }) {
                selectedModel = OllamaModel.preferredSummarizationModel(in: models)
            }
            NotificationCenter.default.post(name: .photoSummaryConfigurationDidChange, object: nil)
        } catch {
            connectionError = error.localizedDescription
            startupProblem = error.localizedDescription
        }
    }

    private var selectedModelInfo: OllamaModel? {
        models.first { $0.name == selectedModel }
    }

    private func tokenLimitSlider(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue / 1_024)k tokens")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0) }
                ),
                in: Double(OllamaTokenLimit.minimum)...Double(OllamaTokenLimit.maximum),
                step: Double(OllamaTokenLimit.step),
                onEditingChanged: { isEditing in
                    if !isEditing {
                        NotificationCenter.default.post(name: .photoSummaryConfigurationDidChange, object: nil)
                    }
                }
            )
            .accessibilityLabel(title)
            .accessibilityValue("\(value.wrappedValue / 1_024)k tokens")
        }
    }
}
