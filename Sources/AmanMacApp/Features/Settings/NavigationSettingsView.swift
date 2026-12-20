import SwiftUI

enum ImageDoubleClickBehavior: String, CaseIterable, Identifiable {
    case inPlace
    case newWindow

    static let storageKey = "imageDoubleClickBehavior"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inPlace: "Open in place"
        case .newWindow: "Open in new window"
        }
    }

    var explanation: String {
        switch self {
        case .inPlace: "Show the selected image in the current window."
        case .newWindow: "Open the image in a separate window."
        }
    }
}

struct NavigationSettingsView: View {
    @AppStorage(ImageDoubleClickBehavior.storageKey)
    private var imageDoubleClickBehavior = ImageDoubleClickBehavior.newWindow.rawValue

    private var selectedBehavior: ImageDoubleClickBehavior {
        ImageDoubleClickBehavior(rawValue: imageDoubleClickBehavior) ?? .newWindow
    }

    var body: some View {
        Form {
            Section("Images") {
                Picker("Double-click an image", selection: $imageDoubleClickBehavior) {
                    ForEach(ImageDoubleClickBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)

                Text(selectedBehavior.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(24)
    }
}
