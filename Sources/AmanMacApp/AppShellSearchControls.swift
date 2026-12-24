import SwiftUI

struct SearchBar: View {
    @Binding var query: String
    let onSubmit: () -> Void
    var placeholder = "Search items"
    var searchHelp = "Search matching items"
    var isProminent = false
    var recentQueries: [String] = []
    var onSelectRecent: ((String) -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            queryField
                .accessibilityLabel(placeholder)
                .onSubmit(onSubmit)
            if let onSelectRecent {
                Menu {
                    if recentQueries.isEmpty {
                        Text("No recent questions")
                    } else {
                        ForEach(recentQueries, id: \.self) { question in
                            Button {
                                onSelectRecent(question)
                            } label: {
                                Text(question)
                                    .lineLimit(2)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Recent questions")
                .accessibilityLabel("Recent questions")
            }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
            Button(action: onSubmit) {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help(searchHelp)
            .accessibilityLabel(searchHelp)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isProminent ? 8 : 6)
        .frame(maxWidth: isProminent ? .infinity : nil)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var queryField: some View {
        if isProminent {
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 34)
        } else {
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .frame(width: 250)
        }
    }
}

struct SearchTermPicker: View {
    @Binding var selection: SearchTermMode

    var body: some View {
        ZStack {
            Text(widestTitle)
                .hidden()
                .allowsHitTesting(false)
            Picker("Search terms", selection: $selection) {
                ForEach(SearchTermMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Search terms")
    }

    private var widestTitle: String {
        SearchTermMode.allCases.map(\.title).max { $0.count < $1.count } ?? ""
    }
}
