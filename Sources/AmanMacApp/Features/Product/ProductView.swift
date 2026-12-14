import SwiftUI

@MainActor
private final class ProductEditorModel: ObservableObject {
    @Published var productName = ""
    @Published var contentCards: [ProductContentCard] = []
    @Published private(set) var products: [Product] = []
    @Published private(set) var errorMessage: String?

    private let repository = ProductRepository()
    private var productID: UUID?
    private var savedProduct: Product?

    var consolidatedMarkdown: String {
        Product.markdown(for: contentCards)
    }

    var hasUnsavedChanges: Bool {
        guard let savedProduct else {
            return !productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !contentCards.isEmpty
        }
        return Product(
            id: savedProduct.id,
            name: productName,
            contentCards: contentCards
        ) != savedProduct
    }

    func refreshProducts() {
        do {
            products = try repository.products()
            errorMessage = nil
        } catch {
            errorMessage = "Could not read the product repository: \(error.localizedDescription)"
        }
    }

    func openProduct(id: UUID) {
        do {
            guard let product = try repository.load(id: id) else {
                throw ProductRepositoryError.notFound
            }
            productID = product.id
            savedProduct = product
            productName = product.name
            contentCards = product.contentCards
            errorMessage = nil
        } catch {
            errorMessage = "Could not open the product: \(error.localizedDescription)"
        }
    }

    func saveProduct() {
        let name = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = ProductRepositoryError.emptyName.localizedDescription
            return
        }

        let product = Product(
            id: productID ?? UUID(),
            name: name,
            contentCards: contentCards
        )
        do {
            try repository.save(product)
            productID = product.id
            savedProduct = product
            productName = name
            if let index = products.firstIndex(where: { $0.id == product.id }) {
                products[index] = product
            } else {
                products.append(product)
            }
            products.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            errorMessage = nil
            NotificationCenter.default.post(name: .productsDidChange, object: nil)
        } catch {
            errorMessage = "Could not save the product: \(error.localizedDescription)"
        }
    }

    func startNewProduct() {
        productID = nil
        savedProduct = nil
        productName = ""
        contentCards = []
        errorMessage = nil
    }

    func addCards(_ cards: [ContentCard]) {
        contentCards.append(contentsOf: cards.map { ProductContentCard(card: $0) })
    }

    func moveCard(id: UUID, by offset: Int) {
        guard let index = contentCards.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard contentCards.indices.contains(destination) else { return }
        contentCards.swapAt(index, destination)
    }

    func removeCard(id: UUID) {
        contentCards.removeAll { $0.id == id }
    }

    func clearError() {
        errorMessage = nil
    }
}

struct ProductView: View {
    private enum PendingAction {
        case newProduct
        case openProduct(UUID)
    }

    @StateObject private var model = ProductEditorModel()
    @State private var isOpenSheetPresented = false
    @State private var isDiscardConfirmationPresented = false
    @State private var pendingAction: PendingAction?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Product name", text: $model.productName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Product name")

                Button {
                    request(.newProduct)
                } label: {
                    Label("New", systemImage: "plus")
                }

                Button {
                    model.refreshProducts()
                    isOpenSheetPresented = true
                } label: {
                    Label("Open…", systemImage: "folder")
                }

                Button {
                    model.saveProduct()
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .disabled(model.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            HSplitView {
                VStack(spacing: 0) {
                    HStack {
                        Text("Content Cards")
                            .font(.headline)
                        Spacer()
                        Text(model.contentCards.count.formatted())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider()

                    Group {
                        if model.contentCards.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "rectangle.stack.badge.plus")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("Drop content cards here")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            List {
                                ForEach(model.contentCards) { productCard in
                                    let index = model.contentCards.firstIndex { $0.id == productCard.id } ?? 0
                                    ProductCardRow(
                                        productCard: productCard,
                                        index: index,
                                        count: model.contentCards.count,
                                        move: { model.moveCard(id: productCard.id, by: $0) },
                                        remove: { model.removeCard(id: productCard.id) }
                                    )
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
                                }
                            }
                            .listStyle(.inset)
                        }
                    }
                    .dropDestination(for: ContentCard.self) { cards, _ in
                        guard !cards.isEmpty else { return false }
                        model.addCards(cards)
                        return true
                    }
                }
                .frame(minWidth: 250, idealWidth: 380, maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 0) {
                    HStack {
                        Text("Consolidated Markdown")
                            .font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider()

                    if model.consolidatedMarkdown.isEmpty {
                        Text("The consolidated content will appear here.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            MarkdownAnswerView(markdown: model.consolidatedMarkdown)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(16)
                        }
                    }
                }
                .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $isOpenSheetPresented) {
            NavigationStack {
                Group {
                    if model.products.isEmpty {
                        Text("No saved products yet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(model.products) { product in
                            Button {
                                isOpenSheetPresented = false
                                request(.openProduct(product.id))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(product.name)
                                        .font(.headline)
                                    Text("\(product.contentCards.count.formatted()) content cards")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .navigationTitle("Open Product")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            isOpenSheetPresented = false
                        }
                    }
                }
            }
            .frame(minWidth: 420, minHeight: 320)
        }
        .confirmationDialog(
            "Discard unsaved changes?",
            isPresented: $isDiscardConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                performPendingAction()
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text("Your unsaved product changes will be lost.")
        }
        .alert(
            "Product Error",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.clearError() } }
            )
        ) {
            Button("OK", role: .cancel) {
                model.clearError()
            }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .task {
            model.refreshProducts()
        }
    }

    private func request(_ action: PendingAction) {
        guard model.hasUnsavedChanges else {
            perform(action)
            return
        }
        pendingAction = action
        isDiscardConfirmationPresented = true
    }

    private func performPendingAction() {
        guard let pendingAction else { return }
        perform(pendingAction)
        self.pendingAction = nil
    }

    private func perform(_ action: PendingAction) {
        switch action {
        case .newProduct:
            model.startNewProduct()
        case .openProduct(let id):
            model.openProduct(id: id)
        }
    }
}

private struct ProductCardRow: View {
    let productCard: ProductContentCard
    let index: Int
    let count: Int
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(productCard.card.title)
                    .font(.headline)
                    .lineLimit(2)
                if !productCard.card.context.isEmpty {
                    Text(productCard.card.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(productCard.card.content)
                    .font(.callout)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 5) {
                Button {
                    move(-1)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .disabled(index == 0)
                .help("Move card up")
                .accessibilityLabel("Move card up")

                Button {
                    move(1)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .disabled(index == count - 1)
                .help("Move card down")
                .accessibilityLabel("Move card down")

                Button(role: .destructive, action: remove) {
                    Image(systemName: "trash")
                }
                .help("Remove card from product")
                .accessibilityLabel("Remove card from product")
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .draggable(productCard.card)
    }
}
