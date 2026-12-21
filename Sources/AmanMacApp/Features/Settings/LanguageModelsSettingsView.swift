import SwiftUI
import UniformTypeIdentifiers

struct LanguageModelsSettingsView: View {
    @AppStorage(LanguageModelProvider.foundationModelsPreferenceKey)
    private var useFoundationModels = false
    @AppStorage(LanguageModelProvider.coreAIQwen3PreferenceKey)
    private var useCoreAIQwen3 = false
    @AppStorage(LanguageModelProvider.coreAIQwen3ModelBookmarkKey)
    private var coreAIQwen3ModelBookmark = Data()
    @AppStorage(LanguageModelProvider.coreAIQwen3ModelPathKey)
    private var coreAIQwen3ModelPath = ""
    @AppStorage("ollamaURL") private var ollamaURL = ""
    @AppStorage("ollamaSummarizationModel")
    private var selectedModel = OllamaModel.preferredSummarizationModelName
    @AppStorage("ollamaStartupProblem") private var startupProblem = ""
    @AppStorage("ollamaContextTokenLimit") private var contextTokenLimit = OllamaTokenLimit.defaultContext
    @AppStorage("ollamaOutputTokenLimit") private var outputTokenLimit = OllamaTokenLimit.defaultOutput
    @State private var models: [OllamaModel] = []
    @State private var connectionError: String?
    @State private var isConnecting = false
    @State private var isChoosingCoreAIModel = false
    @State private var isTestingCoreAIModel = false
    @State private var coreAIError: String?
    @State private var coreAITestResult: String?

    var body: some View {
        Form {
            Section("Language model provider") {
                Toggle("Use Apple Foundation Models", isOn: foundationModelsBinding)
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

                Toggle("Use Core AI with Qwen3 4B", isOn: coreAIQwen3Binding)
                Text("Runs an exported, 4-bit Qwen3 4B model with an 8K-token context using Core AI, entirely on this Mac. Requires macOS 27 or later. Choose the model folder below; switching providers does not clear existing content.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Label(
                    LanguageModelProvider.coreAIQwen3AvailabilityMessage,
                    systemImage: LanguageModelProvider.coreAIQwen3Available
                        ? "checkmark.circle"
                        : "exclamationmark.triangle"
                )
                .foregroundColor(LanguageModelProvider.coreAIQwen3Available ? .secondary : .orange)
                .textSelection(.enabled)
            }

            Section("Core AI model") {
                Button(coreAIQwen3ModelPath.isEmpty ? "Choose Qwen3 4B Model Folder…" : "Change Qwen3 4B Model Folder…") {
                    isChoosingCoreAIModel = true
                }

                if !coreAIQwen3ModelPath.isEmpty {
                    LabeledContent("Selected folder", value: URL(fileURLWithPath: coreAIQwen3ModelPath).lastPathComponent)
                        .textSelection(.enabled)
                    Button("Clear Selected Model", role: .destructive) {
                        coreAIQwen3ModelBookmark = Data()
                        coreAIQwen3ModelPath = ""
                        coreAITestResult = nil
                        Task {
                            if #available(macOS 27.0, *) {
                                await CoreAIQwen3Service.unload()
                            }
                        }
                        NotificationCenter.default.post(name: .coreAIModelConfigurationDidChange, object: nil)
                    }
                }

                Button(isTestingCoreAIModel ? "Testing Qwen3…" : "Run Local Model Test") {
                    Task { await testCoreAIModel() }
                }
                .disabled(coreAIQwen3ModelBookmark.isEmpty || isTestingCoreAIModel)

                if isTestingCoreAIModel {
                    ProgressView("Loading Qwen3 and generating a test response…")
                }
                if let coreAIError {
                    Label(coreAIError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if let coreAITestResult {
                    LabeledContent("Qwen3 response", value: coreAITestResult)
                        .textSelection(.enabled)
                }

                Text("""
                    Export Qwen3 from Apple's Core AI Models repository:
                    git clone https://github.com/apple/coreai-models.git
                    cd coreai-models
                    uv run coreai.llm.export Qwen/Qwen3-4B --compression 4bit --max-context-length 8192 --stream-weights --output-dir "$HOME/Library/Application Support/Aman/Models/Qwen3-4B"
                    Choose this bundle folder in the picker:
                    $HOME/Library/Application Support/Aman/Models/Qwen3-4B/qwen3_4b_4bit_dynamic
                    """)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
            }

            Section("Ollama") {
                if useFoundationModels || useCoreAIQwen3 {
                    Text("Ollama settings are retained for when you switch providers. Ollama is not used while an on-device model is selected.")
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
        .fileImporter(
            isPresented: $isChoosingCoreAIModel,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    coreAIQwen3ModelBookmark = try url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                    coreAIQwen3ModelPath = url.path
                    coreAIError = nil
                    coreAITestResult = nil
                    NotificationCenter.default.post(name: .coreAIModelConfigurationDidChange, object: nil)
                } catch {
                    coreAIError = error.localizedDescription
                }
            case .failure(let error):
                coreAIError = error.localizedDescription
            }
        }
        .task {
            if !useFoundationModels && !useCoreAIQwen3 {
                await connect()
            }
        }
    }

    @MainActor
    private func testCoreAIModel() async {
        guard !isTestingCoreAIModel else { return }
        isTestingCoreAIModel = true
        coreAIError = nil
        coreAITestResult = nil
        defer { isTestingCoreAIModel = false }

        do {
            coreAITestResult = try await CoreAIQwen3Service.test()
        } catch {
            coreAIError = error.localizedDescription
        }
    }

    private var foundationModelsBinding: Binding<Bool> {
        Binding(
            get: { useFoundationModels },
            set: { enabled in
                useFoundationModels = enabled
                if enabled { useCoreAIQwen3 = false }
                NotificationCenter.default.post(name: .languageModelProviderDidChange, object: nil)
            }
        )
    }

    private var coreAIQwen3Binding: Binding<Bool> {
        Binding(
            get: { useCoreAIQwen3 },
            set: { enabled in
                useCoreAIQwen3 = enabled
                if enabled { useFoundationModels = false }
                NotificationCenter.default.post(name: .languageModelProviderDidChange, object: nil)
            }
        )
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
